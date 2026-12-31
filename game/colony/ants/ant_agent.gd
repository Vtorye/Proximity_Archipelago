class_name AntAgent
extends Node2D

const TIMING := preload("res://game/navigation/navigation_timing.gd")
## Executes plans; needs, route execution, and assignment policy are separate objects.

enum Role { WORKER, CARRIER, WARRIOR, SHIP }
enum DeathCause { STARVATION, DEMOLISHED, OTHER, PLAYER, ENEMY, TRAP }
enum Status { HOME, WALKING, WORKING, EATING, WAITING_FOR_FOOD, DEAD, WANDERING, CONSTRUCTING, GUARDING, FIGHTING }
signal work_completed(human: Node2D, workplace: Node2D)
signal died(human: Node2D, cause: DeathCause)
signal status_changed(status: Status)
signal cell_changed(old: Vector2i, next: Vector2i)
signal waiting_changed
signal simulation_advanced(delta: float)
signal health_changed
signal state_restored

const DEFAULT_PROFILE: AntProfile = preload("res://game/colony/ants/worker.tres")

@export var profile: AntProfile
var definition: AntProfile:
	get:
		return profile if profile != null else DEFAULT_PROFILE
var speed: float = DEFAULT_PROFILE.speed
## Speed before terrain and cargo, including the island's active commission effects.
var unloaded_speed: float:
	get:
		return speed * (planner.walk_speed_multiplier if planner != null else 1.0)
var work_time: float = DEFAULT_PROFILE.work_seconds
var carry_capacity: int = DEFAULT_PROFILE.carry_capacity
var combat: AntCombat
var max_health := 1
var health := 1
var attack_damage := 1
var construction: AntConstruction
var role: Role = Role.WORKER
var home: StockDepot
## Fleet membership stays with the shipyard even when the current berth changes.
var home_port: Port:
	set(value):
		if is_instance_valid(home_port): home_port.ship_count -= 1
		home_port = value
		if home_port != null: home_port.ship_count += 1
var berth: Port
## Re-evaluated for each proposed route, not a second store of food.
var needs_longer_range := false
var meal_before_trip := false
var planner: TripPlanner
var route_service: RouteService
var logistics: ColonyLogistics
var needs := AntNeeds.new()
var motion := AntMotion.new()
var status: Status = Status.HOME
var work := AntWork.new()
var transport := AntTransport.new()
var _meal: StockReservation
var _destination: StringName = &"home"
var _timer := 0.0
var departure_delay := 0.0
var _last_direction := Vector2.UP
var facing_direction: Vector2:
	get: return _last_direction
var _waiting_reason: WorkPlan.WaitReason = WorkPlan.WaitReason.NONE
var waiting_reason: WorkPlan.WaitReason:
	get: return _waiting_reason
var _reconsider_queued := false
var _navigation_pending := false

func apply_profile() -> void:
	needs.configure(definition.satiety_capacity)
	speed = definition.speed
	work_time = definition.work_seconds
	carry_capacity = definition.carry_capacity
	max_health = definition.health
	health = max_health
	attack_damage = definition.damage

func meal_fraction() -> float:
	return definition.meal_fraction

func is_hungry() -> bool:
	return needs.fraction() <= meal_fraction()

func configure(nest: StockDepot, policy: TripPlanner, navigation: RouteService, storage: ColonyLogistics) -> void:
	home = nest
	work.ant = self
	transport.ant = self
	planner = policy
	needs.rules = policy.satiety_rules
	route_service = navigation
	motion.navigation = navigation
	logistics = storage

func _ready() -> void:
	assert((home != null or role == Role.SHIP) and planner != null and route_service != null, "Ant dependencies must be configured before entering the tree")
	route_service.navigation_changed.connect(_on_navigation_changed)
	route_service.food_sources_changed.connect(_on_food_sources_changed)
	planner.opportunities_changed.connect(_on_work_opportunities_changed)
	_timer = departure_delay + randf_range(definition.departure_wait_range.x, definition.departure_wait_range.y)
	refresh_meal_reservation()

func refresh_meal_reservation() -> void:
	if role == Role.SHIP: return
	if not _can_reach_canteen():
		planner.inventory.release(_meal)
		_meal = null
	elif _meal == null or not _meal.active:
		_meal = planner.reserve_meal()

func _can_reach_canteen() -> bool:
	return planner.food_within_range(route_service.world_to_cell(global_position), unloaded_speed, needs.capacity)

func _is_foodless() -> bool:
	if role == Role.WORKER:
		var stock := planner.inventory
		if not stock.can_consume(_meal) and stock.available(planner.food_type) < 1:
			return true
	return not _can_reach_canteen()

func _exit_tree() -> void:
	home_port = null
	if combat != null: combat.leave_tower()
	if construction != null: construction.release()
	work.release()
	if planner != null and is_instance_valid(planner.inventory):
		transport.discard()
		planner.inventory.release(_meal)
	if is_instance_valid(home):
		home.remove_resident(self)

func _physics_process(delta: float) -> void:
	if status == Status.DEAD:
		return
	var rate: float = needs.rules.rest_rate
	if status == Status.WALKING:
		rate = planner.walk_energy_rate
	elif status in [Status.WORKING, Status.CONSTRUCTING]:
		rate = needs.rules.work_rate
	elif status == Status.EATING:
		rate = needs.rules.eat_rate
	if role != Role.SHIP: needs.consume(delta, rate)
	if needs.satiety <= 0.0:
		die(DeathCause.STARVATION)
		return
	if combat != null and combat.physics(delta):
		simulation_advanced.emit(delta)
		return
	match status:
		Status.HOME:
			_timer -= delta
			if _timer <= 0.0:
				_decide()
		Status.WALKING:
			var before: Vector2 = global_position
			global_position = motion.step(global_position, movement_speed(), delta)
			if role == Role.SHIP:
				needs.consume(motion.distance_moved / route_service.cell_size(), definition.sailing_cost)
			var old_cell: Vector2i = route_service.world_to_cell(before)
			var next_cell: Vector2i = route_service.world_to_cell(global_position)
			if old_cell != next_cell:
				cell_changed.emit(old_cell, next_cell)
				if status == Status.DEAD: return
			if not before.is_equal_approx(global_position):
				_last_direction = (global_position - before).normalized()
			if motion.finished:
				_arrive()
		Status.WORKING:
			if not work.tick(delta):
				return
		Status.CONSTRUCTING:
			construction.tick(delta)
		Status.EATING:
			_timer -= delta
			if _timer <= 0.0:
				var ate := _finish_meal()
				_meal = null
				if role == Role.SHIP:
					_decide()
				elif role == Role.WARRIOR:
					_set_status(Status.HOME)
					_timer = definition.warrior_meal_wait_seconds
				elif _destination == &"work_meal" and ate:
					_decide()
				elif transport.cargo.is_empty() and not (construction != null and construction.has_cargo()):
					transport.carrying = false
					_go_home()
				else:
					resume_delivery()
		Status.WANDERING:
			_timer -= delta
			if _timer <= 0.0:
				_decide()
		Status.WAITING_FOR_FOOD:
			_timer -= delta
			if _timer <= 0.0:
				_decide()
	simulation_advanced.emit(delta)

func _decide() -> void:
	if not TIMING.enabled:
		_decide_inner()
		return
	TIMING.begin(&"ant_decide")
	_decide_inner()
	TIMING.end()

func _decide_inner() -> void:
	if role == Role.SHIP:
		_decide_ship()
		return
	if combat != null and role == Role.WARRIOR:
		combat.decide()
		return
	if construction != null and construction.has_cargo():
		resume_delivery()
		return
	if not transport.cargo.is_empty():
		resume_delivery()
		return
	refresh_meal_reservation()
	var foodless := _is_foodless()
	if construction != null and status in [Status.HOME, Status.WAITING_FOR_FOOD, Status.WANDERING] and construction.decide(): return
	if role == Role.CARRIER:
		transport.decide_pickup(foodless)
		return
	work.decide(foodless)

func can_sail(distance: float, destination: Vector2i, excluded_food: Port = null) -> bool:
	var food := logistics.nearest_port(destination, true, 0, excluded_food)
	if food == null:
		if excluded_food == null: meal_before_trip = true
		return false
	var steps := distance + route_service.get_path_cost(destination, food.cell)
	var energy := steps * definition.sailing_cost
	if needs.can_afford(energy): return true
	if energy + needs.safety_margin > needs.capacity:
		needs_longer_range = true
	else:
		meal_before_trip = true
	return false

func _decide_ship() -> void:
	var cell := route_service.world_to_cell(global_position)
	berth = logistics.port_at(cell)
	needs_longer_range = false
	meal_before_trip = false
	if construction != null and construction.job != null:
		if construction.resume(): return
		construction.release()
	if not transport.cargo.is_empty():
		transport.deliver()
		return
	if is_hungry() and logistics.nearest_port(cell, true) != null:
		_seek_port_meal(cell)
		return
	if construction != null and construction.decide(): return
	if transport.claim_port_order(): return
	if meal_before_trip or is_hungry():
		_seek_port_meal(cell)
		return
	_wait_at_port(cell)

func _wait_at_port(cell: Vector2i) -> void:
	if berth == null:
		var nearest := logistics.nearest_port(cell)
		if nearest != null:
			var route := route_service.request_route(cell, nearest.berth_cell())
			if route.is_valid() and needs.can_afford(route.cost * definition.sailing_cost):
				_walk(route, &"berth")
				return
	_set_status(Status.HOME)
	_timer = definition.retry_seconds

func _seek_port_meal(cell: Vector2i) -> void:
	var port := logistics.nearest_port(cell, true)
	if port != null and needs.satiety < needs.capacity:
		var route := route_service.request_route(cell, port.berth_cell())
		if route.is_valid() and (port == berth or needs.satiety > route.cost * definition.sailing_cost):
			_meal = planner.inventory.reserve_port_meal(port)
			if _meal != null:
				if port == berth:
					_set_status(Status.EATING)
					_timer = needs.rules.meal_seconds
				else:
					_walk(route, &"port_meal")
				return
	_set_status(Status.WAITING_FOR_FOOD)
	_timer = definition.retry_seconds

## Construction carries reserved materials; transport delivers normal stock.
func resume_delivery() -> void:
	if construction != null and construction.has_cargo():
		if not construction.resume():
			_set_status(Status.WAITING_FOR_FOOD)
			_timer = definition.retry_seconds
		return
	transport.deliver()

func assignment_origin() -> Vector2i:
	return planner.accessible_entry(home) if is_instance_valid(home) else TileGrid.NO_CELL

func _wander() -> void:
	var cell: Vector2i = route_service.world_to_cell(global_position)
	var origin: Vector2i = planner.accessible_entry(home) if is_instance_valid(home) else cell
	var radius: int = maxi(definition.wander_radius, absi(cell.x - origin.x) + absi(cell.y - origin.y))
	var neighbors: Array[Vector2i] = route_service.snapshot().neighbors(cell)
	var nearby := neighbors.filter(func(next: Vector2i) -> bool:
		return absi(next.x - origin.x) + absi(next.y - origin.y) <= radius and (
			role != Role.WARRIOR or AntProfile.in_assignment_radius(origin, next, definition.assignment_radius)))
	if not _is_foodless():
		var approach := planner.approach_energy(global_position, cell, unloaded_speed)
		nearby = nearby.filter(func(next: Vector2i) -> bool:
			var step_energy: float = planner.travel_energy(route_service.entry_cost(next), unloaded_speed)
			return needs.can_afford(approach + step_energy + planner.escape_energy(next, unloaded_speed) + needs.rules.travel_reserve))
		if nearby.is_empty() and not neighbors.is_empty() and (role != Role.WORKER or is_hungry()):
			_seek_food()
			return
	if nearby.is_empty():
		_set_status(Status.WANDERING)
		_timer = definition.retry_seconds
	else:
		_walk(route_service.make_route([cell, nearby.pick_random()]), &"wander")

func _can_recover() -> bool:
	if not needs.can_afford(planner.escape_energy(route_service.world_to_cell(global_position), unloaded_speed)):
		return false
	refresh_meal_reservation()
	return planner.inventory.can_consume(_meal)

func _finish_meal() -> bool:
	if role == Role.SHIP:
		if not planner.inventory.consume_port_meal(_meal, berth): return false
		needs.eat()
		return true
	var cell := route_service.world_to_cell(global_position)
	var meal_site: Building = home if _destination == &"combat_meal" else planner.canteen_at_entry(cell)
	var ticket := _meal
	if _destination == &"work_meal" and not is_instance_valid(meal_site):
		planner.inventory.release(ticket)
		return false
	if not planner.inventory.consume(ticket, meal_site as Canteen):
		return false
	needs.eat()
	if is_instance_valid(meal_site):
		meal_site.stock_changed.emit(ticket.type, -ticket.amount)
	return true

func _seek_food() -> void:
	if combat != null and role == Role.WARRIOR:
		combat.seek_meal()
		return
	if role == Role.WORKER and not is_hungry():
		if not transport.cargo.is_empty() or (construction != null and construction.has_cargo()):
			_set_status(Status.WANDERING)
			_timer = definition.retry_seconds
		else:
			var reason := waiting_reason if work.waiting_for_work else WorkPlan.WaitReason.NO_SAFE_WORK
			work.wait_for_work(reason)
		return
	if transport.cargo.is_empty() and not (construction != null and construction.has_cargo()) and _is_foodless() and is_instance_valid(home):
		_decide()
		return
	work.waiting_for_work = false
	_set_waiting_reason(WorkPlan.WaitReason.NONE)
	work.release()
	if _meal == null or not _meal.active:
		_meal = planner.reserve_meal()
	if _meal == null:
		_set_status(Status.WAITING_FOR_FOOD)
		_timer = definition.retry_seconds
		return
	var route: Route = planner.food_route(route_service.world_to_cell(global_position))
	if not route.is_valid():
		_set_status(Status.WAITING_FOR_FOOD)
		_timer = definition.retry_seconds
		return
	_walk(route, &"food")

func _go_home() -> void:
	if not is_instance_valid(home):
		_seek_food()
		return
	var cell := route_service.world_to_cell(global_position)
	var route := planner.home_route(home, cell)
	var foodless := _is_foodless()
	if route.is_valid():
		var pace := movement_speed()
		var energy := planner.travel_energy(route.cost, pace) + planner.approach_energy(global_position, cell, pace)
		var can_return := needs.satiety > energy if foodless else needs.can_afford(energy + planner.escape_energy(route.cells.back(), unloaded_speed))
		if can_return:
			_walk(route, &"home")
			return
	if foodless:
		# Seeking a meal here would immediately repeat the same decision.
		_set_status(Status.WAITING_FOR_FOOD)
		_timer = definition.retry_seconds
	else:
		_seek_food()

func _walk(route: Route, destination: StringName) -> void:
	if role == Role.SHIP: berth = null
	_destination = destination
	motion.follow(route, global_position)
	_set_status(Status.WALKING)

func _arrive() -> void:
	if role == Role.SHIP:
		berth = logistics.port_at(route_service.world_to_cell(global_position))
		if _destination == &"berth":
			_decide()
			return
		if _destination == &"port_meal":
			_set_status(Status.EATING)
			_timer = needs.rules.meal_seconds
			return
	if _destination == &"flee":
		_set_status(Status.WANDERING)
		_timer = definition.flee_wait_seconds
		return
	if _destination in [&"combat_chase", &"combat_tower", &"combat_meal", &"combat_patrol"]:
		combat.arrive(_destination)
		return
	if _destination in [&"site_pickup", &"site_delivery", &"site_assembly"]:
		construction.arrive(_destination)
		return
	match _destination:
		&"work":
			work.arrive()
		&"delivery":
			transport.unload()
		&"pickup":
			transport.load_pickup()
		&"wander":
			_set_status(Status.WANDERING)
			_timer = definition.work_queue_wait_seconds if work.waiting_for_work else randf_range(definition.wander_wait_range.x, definition.wander_wait_range.y)
		&"food", &"work_meal":
			if _destination == &"food" and role == Role.WORKER and not is_hungry():
				_seek_food()
				return
			_set_status(Status.EATING)
			_timer = needs.rules.meal_seconds
		&"home":
			transport.carrying = false
			_set_status(Status.HOME)
			_timer = definition.return_home_wait_seconds

func movement_speed() -> float:
	return unloaded_speed * (planner.carry_speed_ratio if transport.carrying else 1.0)

## Remaining route in world space, starting at the ant's current position.
func walking_route_points() -> PackedVector2Array:
	var points := PackedVector2Array()
	if status != Status.WALKING or motion.finished or motion.route == null:
		return points
	points.append(global_position)
	for index in range(motion.route.current_index, motion.route.cells.size()):
		var point := route_service.cell_to_world(motion.route.cells[index])
		if not points[-1].is_equal_approx(point):
			points.append(point)
	return points

func is_wandering_for_work() -> bool:
	return work.waiting_for_work and (status == Status.WANDERING or (status == Status.WALKING and _destination == &"wander"))

func step_clear_of_construction(cell: Vector2i) -> void:
	var previous := route_service.world_to_cell(global_position)
	global_position = route_service.cell_to_world(cell)
	_queue_reconsideration(true)
	cell_changed.emit(previous, cell)

func _on_navigation_changed() -> void:
	if not route_service.last_change_only_cheaper:
		_queue_reconsideration(true)

func _on_food_sources_changed() -> void:
	if _destination == &"work_meal":
		_queue_reconsideration(true)
	elif status == Status.WALKING and _destination == &"food" or status == Status.EATING:
		_seek_food()
	else:
		_queue_reconsideration(true)

func _on_work_opportunities_changed() -> void:
	if status == Status.WANDERING or (status == Status.HOME and work.waiting_for_work):
		_timer = 0.0
	elif status == Status.WALKING and _destination in [&"work", &"work_meal"]:
		_queue_reconsideration(false)

func _queue_reconsideration(navigation_changed: bool) -> void:
	_navigation_pending = _navigation_pending or navigation_changed
	if not _reconsider_queued:
		_reconsider_queued = true
		_reconsider_route.call_deferred()

func _reconsider_route() -> void:
	# Registry and navigation notifications can arrive inside one build command.
	# Wait for its commit and combine the notifications into one decision.
	var geometry_changed: bool = _navigation_pending
	_navigation_pending = false
	_reconsider_queued = false
	if status == Status.DEAD:
		return
	if combat != null and role == Role.WARRIOR:
		combat.navigation_changed()
		return
	if construction != null and construction.job != null:
		if geometry_changed and status != Status.EATING:
			if not construction.resume():
				construction.release()
				_decide()
		return
	if status == Status.WORKING:
		if geometry_changed:
			work.reconsider()
	elif status == Status.WALKING:
		if _destination in [&"work", &"work_meal"]:
			_decide()
		elif geometry_changed and _destination == &"home":
			_go_home()
		elif geometry_changed and _destination == &"food":
			_seek_food()
		elif geometry_changed and _destination in [&"wander", &"pickup"]:
			_decide()
		elif geometry_changed and _destination == &"delivery":
			resume_delivery()

func workplace_removed(workplace: Workplace) -> void:
	if work.workplace == workplace:
		work.release()
		_go_home()

func _set_waiting_reason(reason: WorkPlan.WaitReason) -> void:
	if _waiting_reason != reason:
		_waiting_reason = reason
		waiting_changed.emit()

func _set_status(value: Status) -> void:
	if status != value:
		status = value
		status_changed.emit(status)

func take_damage(amount: int, cause: DeathCause = DeathCause.ENEMY) -> void:
	if status == Status.DEAD or amount <= 0: return
	health = maxi(0, health - amount)
	health_changed.emit()
	if health == 0: die(cause)

## Removes the unit from the game. No further consequences.
func die(cause: DeathCause = DeathCause.OTHER) -> void:
	if status == Status.DEAD:
		return
	home_port = null
	_set_status(Status.DEAD)
	if combat != null: combat.leave_tower()
	if construction != null: construction.release()
	work.release()
	transport.discard()
	planner.inventory.release(_meal)
	if is_instance_valid(home):
		home.remove_resident(self)
	died.emit(self, cause)
	queue_free()

func debug_snapshot() -> Dictionary:
	return {"role": Role.keys()[role], "status": Status.keys()[status], "satiety": needs.satiety, "destination": _destination, "route_cells": motion.route.cells.size() if motion.route != null else 0}

## Preserve the version 1 snapshot fields. Scene references are stored as indices.
func capture_state(buildings: Array[Building], sites: Array[ConstructionSite]) -> Dictionary:
	var state := {
		"role": role, "position": position, "speed": speed,
		"work_time": work_time, "carry_capacity": carry_capacity, "max_health": max_health,
		"health": health, "attack_damage": attack_damage, "status": status,
		"_destination": _destination, "_timer": _timer, "_last_direction": _last_direction,
		"_waiting_reason": _waiting_reason,
	}
	state["home"] = buildings.find(home)
	if role == Role.SHIP:
		state["home_port"] = buildings.find(home_port) if is_instance_valid(home_port) else -1
		state["berth"] = buildings.find(berth) if is_instance_valid(berth) else -1
		state["meal_port"] = buildings.find(_meal.port) if _meal != null and _meal.active else -1
	# Standing figurines are restored from the island layout.
	state["satiety"] = needs.satiety / needs.capacity_multiplier
	state["capacity"] = needs.capacity / needs.capacity_multiplier
	state["meal"] = _meal != null and _meal.active
	work.capture_state(state, buildings)
	transport.capture_state(state, buildings)
	if motion.route != null:
		state["route"] = motion.route.cells.duplicate()
		state["route_index"] = motion.route.current_index
		state["finished"] = motion.finished
	if construction != null and construction.job != null:
		var job: ConstructionJob = construction.job
		state["job"] = {"site": sites.find(job.site), "source": buildings.find(job.source), "materials": ResourceAmount.pack(job.materials), "picked_up": job.picked_up, "assembly": job.assembly}
		if job.handoff != null: state.job.handoff = buildings.find(job.handoff)
	if combat != null:
		state["tower"] = buildings.find(combat.tower)
		state["combat_attack"] = combat.attack_cooldown()
	return state

func restore_state(state: Dictionary, buildings: Array[Building], sites: Array[ConstructionSite]) -> void:
	planner.inventory.release(_meal)
	if role == Role.SHIP:
		berth = buildings[state.berth] as Port if state.get("berth", -1) >= 0 else null
		home_port = buildings[state.home_port] as Port if state.get("home_port", -1) >= 0 else null
		_meal = planner.inventory.reserve_port_meal(buildings[state.meal_port], true) if state.meal else null
	else:
		_meal = planner.inventory.reserve(planner.food_type, 1, true) if state.meal else null
	needs.capacity = state.capacity * needs.capacity_multiplier
	needs.satiety = state.satiety * needs.capacity_multiplier
	transport.restore_state(state, buildings)
	work.restore_state(state, buildings)
	if state.has("route"):
		var cells: Array[Vector2i] = []
		cells.assign(state.route)
		motion.route = route_service.make_route(cells)
		motion.route.current_index = state.route_index
		motion.finished = state.finished
	if state.has("job"):
		var job := ConstructionJob.new()
		job.site = sites[state.job.site] if state.job.site >= 0 else null
		job.source = buildings[state.job.source] as StockDepot if state.job.source >= 0 else null
		job.materials = ResourceAmount.unpack(state.job.materials, planner.inventory.type_by_id)
		if state.job.has("handoff"):
			job.handoff = buildings[state.job.handoff] as Port
			job.handoff.construction_load += WorldInventory.cargo_size(job.materials)
		job.picked_up = state.job.picked_up
		if not job.picked_up and job.source is Port:
			job.source.construction_load += WorldInventory.cargo_size(job.materials)
		job.assembly = state.job.assembly
		construction.job = job
		if job.assembly and job.live(): job.site.builder = self
	if combat != null:
		var occupied_tower: DefenseBuilding
		if state.get("tower", -1) >= 0:
			occupied_tower = buildings[state.tower] as DefenseBuilding
		combat.restore_state(state.get("combat_attack", 0.0), occupied_tower)
	position = state.position
	speed = state.speed
	work_time = state.work_time
	carry_capacity = state.carry_capacity
	max_health = state.max_health
	health = state.health
	attack_damage = state.attack_damage
	status = state.status
	_destination = state._destination
	_timer = state._timer
	_last_direction = state._last_direction
	_waiting_reason = state._waiting_reason
	state_restored.emit()
