class_name TripPlanner
extends Node

const TIMING := preload("res://game/navigation/navigation_timing.gd")
## World-local assignment policy. Geometry remains in RouteService; hunger stays in AntNeeds.

signal opportunities_changed

## Speed as a fraction of normal movement while carrying goods.
@export_range(0.05, 1.0, 0.05) var carry_speed_ratio := 0.8
## Additional score cost in seconds for each worker assigned to a workplace.
@export_range(0.0, 60.0, 0.1) var load_penalty_seconds := 0.5
var satiety_rules: SatietyRules
var walk_speed_multiplier := 1.0
var walk_energy_rate: float:
	get:
		return satiety_rules.walk_rate * _walk_energy_multiplier
var _walk_energy_multiplier := 1.0
var registry: BuildingRegistry
var navigation: RouteService
var inventory: WorldInventory
var logistics: ColonyLogistics
var food_type: ResourceType
var _canteens_by_entry: Dictionary[Vector2i, Canteen] = {}
var _opportunities_queued := false
var _storage_had_room := true
var _home_fields: Dictionary[Vector2i, NavigationField] = {}
var _revision := -1
var _workplace_revision := -1
var _workplaces_dirty := true
var _work_fields: Dictionary[Vector2i, NavigationField] = {}
var _workplace_components: Dictionary[int, Array] = {}

func configure(buildings: BuildingRegistry, routes: RouteService, stock: WorldInventory, food: ResourceType, colony: ColonyLogistics, rules: SatietyRules) -> void:
	registry = buildings
	navigation = routes
	inventory = stock
	logistics = colony
	food_type = food
	satiety_rules = rules
	registry.changed.connect(refresh_food)
	inventory.changed.connect(_on_inventory_changed)
	registry.added.connect(_on_workplace_membership_changed)
	registry.removed.connect(_on_building_removed)
	navigation.navigation_changed.connect(_on_navigation_changed)

func set_walking_modifiers(speed_multiplier: float, energy_multiplier: float) -> void:
	if walk_speed_multiplier == speed_multiplier and _walk_energy_multiplier == energy_multiplier:
		return
	walk_speed_multiplier = speed_multiplier
	_walk_energy_multiplier = energy_multiplier
	queue_workplace_refresh()

func _on_navigation_changed() -> void:
	if not navigation.last_change_only_cheaper:
		queue_workplace_refresh()

func refresh_food() -> void:
	_canteens_by_entry.clear()
	for canteen in registry.canteens():
		for cell in canteen.entry_cells():
			if not _canteens_by_entry.has(cell):
				_canteens_by_entry[cell] = canteen
	navigation.set_food_cells(_canteens_by_entry.keys())

func canteen_at_entry(cell: Vector2i) -> Canteen:
	return _canteens_by_entry.get(cell)

func reserve_meal() -> StockReservation:
	return inventory.reserve(food_type, 1)

func escape_energy(cell: Vector2i, speed: float) -> float:
	return travel_energy(navigation.food_field().cost(cell), speed) + satiety_rules.meal_energy()

func food_within_range(cell: Vector2i, speed: float, capacity: float) -> bool:
	return escape_energy(cell, speed) + satiety_rules.safety_margin <= capacity

func travel_seconds(cost: float, speed: float) -> float:
	return cost * navigation.cell_size() / maxf(speed, 0.01)

func travel_energy(cost: float, speed: float) -> float:
	return travel_seconds(cost, speed) * walk_energy_rate

## One harvested unit or one complete recipe cycle is the smallest useful job.
func minimum_work_energy(workplace: Workplace, work_seconds: float) -> float:
	if workplace.recipe != null:
		return work_seconds * satiety_rules.work_rate
	var rate := workplace.resource_rate()
	return satiety_rules.work_rate / rate if rate > 0.0 else INF

func approach_energy(position: Vector2, cell: Vector2i, speed: float) -> float:
	return _approach_seconds(position, cell, speed) * walk_energy_rate

func _approach_seconds(position: Vector2, cell: Vector2i, speed: float) -> float:
	return position.distance_to(navigation.cell_to_world(cell)) * navigation.entry_cost(cell) / maxf(speed, 0.01)

func plan_work(agent: Node2D, home: Building, needs: AntNeeds, speed: float, work_time: float, ticket: StockReservation, current: Workplace = null, carry_capacity: int = 2) -> WorkPlan:
	if not TIMING.enabled: return _plan_work(agent, home, needs, speed, work_time, ticket, current, carry_capacity)
	TIMING.begin(&"worker_plan")
	var result := _plan_work(agent, home, needs, speed, work_time, ticket, current, carry_capacity)
	TIMING.end()
	return result

func _plan_work(agent: Node2D, home: Building, needs: AntNeeds, speed: float, work_time: float, ticket: StockReservation, current: Workplace = null, carry_capacity: int = 2) -> WorkPlan:
	if not is_instance_valid(home) or (agent is AntAgent and agent.role != AntAgent.Role.WORKER):
		return null
	var home_has_room := logistics.accepts_home(home as House, 1)
	var home_cell: Vector2i = accessible_entry(home)
	if not navigation.walkable(home_cell):
		return null
	var from_cell: Vector2i = navigation.world_to_cell(agent.global_position)
	var from_node: int = navigation.snapshot().index(from_cell)
	if from_node < 0:
		return null
	var foodless: bool = not inventory.can_consume(ticket) or not food_within_range(from_cell, speed, needs.capacity)
	var radius: int = agent.definition.assignment_radius if agent is AntAgent else 0
	var workplaces: Dictionary[Workplace, Array] = {}
	for workplace: Workplace in _reachable_workplaces(from_node):
		var entries := AntProfile.assignment_entries(workplace.entry_cells(), home_cell, radius)
		if not entries.is_empty(): workplaces[workplace] = entries
	if not home_has_room and not workplaces.keys().any(func(workplace: Workplace) -> bool: return workplace.uses_local_inputs()):
		var full := WorkPlan.new()
		full.waiting_for_slot = true
		full.waiting_reason = WorkPlan.WaitReason.STORAGE_FULL
		return full
	if foodless and workplaces.is_empty():
		return null
	var return_field: NavigationField
	var outward_field: NavigationField
	if not workplaces.is_empty():
		prepare_home(home)
		return_field = _home_fields[home_cell]
		# A worker can be replanned away from home after construction or wandering.
		outward_field = _work_field(home_cell) if from_cell == home_cell else navigation.distances_from(from_cell)
	var approach := _approach_seconds(agent.global_position, from_cell, speed)
	var food_after_home: float = escape_energy(home_cell, speed) if not foodless else INF
	var best_score := INF
	var best: WorkPlan
	var feasible_busy := false
	var missing_inputs := false
	var possible_at_full_satiety := false
	var work_energy_from_entry: Dictionary[Vector2i, float] = {}
	for workplace: Workplace in workplaces:
		var carries_output := not workplace.uses_local_inputs()
		if carries_output and not home_has_room:
			continue
		if not workplace.can_run_recipe():
			missing_inputs = true
			continue
		var rate := workplace.resource_rate()
		if workplace.recipe == null and rate <= 0.0:
			continue
		var workers := workplace.workers
		var already_assigned := workers.has(agent)
		var slot_available := already_assigned or workers.size() < workplace.work_slots
		for entry: Vector2i in workplaces[workplace]:
			var cost := outward_field.cost(entry)
			if not is_finite(cost): continue
			var to_work: float = approach + travel_seconds(cost, speed)
			var energy: float = to_work * walk_energy_rate
			var delivery_cost := return_field.cost(entry)
			if not is_finite(delivery_cost): continue
			var return_speed := speed * carry_speed_ratio if carries_output else speed
			var return_energy := travel_energy(delivery_cost, return_speed) + satiety_rules.travel_reserve
			if not foodless:
				return_energy += food_after_home
			if not foodless:
				var minimum_energy := minimum_work_energy(workplace, work_time) + return_energy + satiety_rules.safety_margin
				possible_at_full_satiety = possible_at_full_satiety or energy + minimum_energy <= needs.capacity
				if slot_available and minimum_energy <= needs.capacity:
					work_energy_from_entry[entry] = minf(work_energy_from_entry.get(entry, INF), minimum_energy)
			var work_seconds := work_time
			if workplace.recipe == null:
				var units := carry_capacity
				if satiety_rules.work_rate > 0.0:
					var hunger_budget := needs.satiety - energy - return_energy
					if not foodless:
						hunger_budget -= satiety_rules.safety_margin
					units = mini(units, workplace.harvest_units(hunger_budget / satiety_rules.work_rate))
					# With no meal, the worker must reach home with positive satiety.
					var trip_energy := energy + (float(units) / rate * satiety_rules.work_rate + return_energy)
					if foodless and trip_energy >= needs.satiety:
						units -= 1
				if units <= 0: continue
				work_seconds = float(units) / rate
			energy += work_seconds * satiety_rules.work_rate + return_energy
			if foodless:
				if energy >= needs.satiety:
					continue
			else:
				if not needs.can_afford(energy):
					continue
			if not slot_available:
				feasible_busy = true
				continue
			# Compare other ants; the deciding ant would occupy one slot at either choice.
			var load_count: int = workers.size() - (1 if already_assigned else 0)
			var score: float = to_work + load_penalty_seconds * load_count
			if score < best_score or is_equal_approx(score, best_score) and workplace == current:
				best_score = score
				best = WorkPlan.new()
				best.foodless = foodless
				best.workplace = workplace
				best.job_cell = entry
				best.estimated_energy = energy
				best.work_seconds = work_seconds
	if best == null and not work_energy_from_entry.is_empty():
		var meal_route := _plan_work_meal(outward_field, approach, speed, needs, work_energy_from_entry)
		if meal_route != null:
			best = WorkPlan.new()
			best.meal_route = meal_route
	if not foodless and best == null and (feasible_busy or not possible_at_full_satiety and needs.can_afford(food_after_home + satiety_rules.travel_reserve)):
		best = WorkPlan.new()
		best.waiting_for_slot = true
		best.waiting_reason = WorkPlan.WaitReason.SLOTS_FULL if feasible_busy else (WorkPlan.WaitReason.MISSING_INPUTS if missing_inputs else WorkPlan.WaitReason.NO_SAFE_WORK)
	if best != null and best.workplace != null:
		if not best.workplace.has_worker(agent) and not best.workplace.reserve_worker(agent):
			return null
		best.outward = navigation.make_route(outward_field.path(best.job_cell))
	if best != null and is_instance_valid(current) and current != best.workplace:
		current.release_worker(agent)
	return best

## Only send a worker for an extra meal if there is an affordable job from that canteen.
func _plan_work_meal(outward_field: NavigationField, approach: float, speed: float, needs: AntNeeds, work_energy_from_entry: Dictionary[Vector2i, float]) -> Route:
	var best_entry := TileGrid.NO_CELL
	var best_cost := INF
	for meal_entry: Vector2i in _canteens_by_entry:
		var meal_cost := outward_field.cost(meal_entry)
		if meal_cost >= best_cost:
			continue
		if meal_cost == 0.0 and is_zero_approx(approach) and needs.satiety >= needs.capacity:
			continue
		var meal_energy := travel_energy(meal_cost, speed) + approach * walk_energy_rate
		meal_energy += satiety_rules.meal_energy() + satiety_rules.travel_reserve
		if not needs.can_afford(meal_energy):
			continue
		var from_meal := navigation.distances_from(meal_entry)
		for job_entry: Vector2i in work_energy_from_entry:
			if travel_energy(from_meal.cost(job_entry), speed) + work_energy_from_entry[job_entry] <= needs.capacity:
				best_entry = meal_entry
				best_cost = meal_cost
				break
	return navigation.make_route(outward_field.path(best_entry)) if best_entry != TileGrid.NO_CELL else null

## Wake waiting workers only when base storage transitions between full and not full.
func _on_inventory_changed() -> void:
	var has_room: bool = inventory.has_base_room(1)
	if has_room != _storage_had_room:
		_storage_had_room = has_room
		queue_workplace_refresh()

func _on_workplace_membership_changed(building: Building) -> void:
	if not building is Workplace: return
	_workplaces_dirty = true
	queue_workplace_refresh()

func _on_building_removed(building: Building) -> void:
	if building is House:
		for cell in building.entry_cells():
			_work_fields.erase(cell)
			_home_fields.erase(cell)
	_on_workplace_membership_changed(building)

func queue_workplace_refresh() -> void:
	if _opportunities_queued: return
	_opportunities_queued = true
	_refresh_workplaces.call_deferred()

func _refresh_workplaces() -> void:
	_opportunities_queued = false
	prepare_workplaces()
	opportunities_changed.emit()

func accessible_entry(building: Building) -> Vector2i:
	for cell in building.entry_cells():
		if navigation.walkable(cell):
			return cell
	return TileGrid.NO_CELL

func food_route(from_cell: Vector2i) -> Route:
	return navigation.make_route(navigation.food_field().path(from_cell))

func can_finish_work(cell: Vector2i, home: Building, needs: AntNeeds, speed: float, remaining_work: float, foodless: bool, carries_output := true) -> bool:
	if not is_instance_valid(home):
		return false
	var delivery := home_route(home, cell)
	if not delivery.is_valid():
		return false
	var return_speed := speed * carry_speed_ratio if carries_output else speed
	var energy := remaining_work * satiety_rules.work_rate + travel_energy(delivery.cost, return_speed)
	return needs.satiety > energy if foodless else needs.can_afford(energy + escape_energy(delivery.cells.back(), speed))

func prepare_home(home: Building) -> void:
	if _revision != navigation.field_epoch:
		_home_fields.clear()
		_revision = navigation.field_epoch
	var cell: Vector2i = accessible_entry(home)
	if not navigation.walkable(cell):
		return
	_home_fields[cell] = navigation.reverse_field([cell], _home_fields.get(cell))

func home_route(home: Building, from_cell: Vector2i) -> Route:
	prepare_home(home)
	var cell: Vector2i = accessible_entry(home)
	if not _home_fields.has(cell):
		return Route.invalid()
	return navigation.make_route(_home_fields[cell].path(from_cell))

func _work_field(home_cell: Vector2i) -> NavigationField:
	_work_fields[home_cell] = navigation.distances_from(home_cell, _work_fields.get(home_cell))
	return _work_fields[home_cell]

## Work selection starts at the home entrance, so one forward field serves every
## reachable workplace. Only graph invalidation requires a new component index.
func prepare_workplaces() -> void:
	if not _workplaces_dirty and _workplace_revision == navigation.field_epoch:
		return
	var grid: TileGrid = navigation.snapshot()
	if _workplace_revision != navigation.field_epoch:
		_work_fields.clear()
	_workplace_components.clear()
	for workplace in registry.workplaces():
		for entry in workplace.entry_cells():
			var component: int = grid.component(entry)
			if component < 0:
				continue
			if not _workplace_components.has(component):
				_workplace_components[component] = []
			if not _workplace_components[component].has(workplace):
				_workplace_components[component].append(workplace)
	_workplace_revision = navigation.field_epoch
	_workplaces_dirty = false

func _reachable_workplaces(node_id: int) -> Array:
	prepare_workplaces()
	return _workplace_components.get(navigation.snapshot().component_id(node_id), [])
