class_name AntCombat
extends RefCounted
## Civilian escape and warrior duty never reserve production slots.
var ant: AntAgent
var director: CombatDirector
var tower: DefenseBuilding
var _enemy: SpiderAgent
var _attack := 0.0
var _rethink := 0.0
var _patrol: Building
var _visited: Dictionary[Building, int] = {}
var _visit := 0

func physics(delta: float) -> bool:
	if not director.running(): return false
	_attack = maxf(0.0, _attack - delta)
	_rethink -= delta
	if ant.role != AntAgent.Role.WARRIOR: return _civilian()
	if ant.status == AntAgent.Status.EATING or (ant.status == AntAgent.Status.WALKING and ant._destination == &"combat_meal"): return false
	if _meal_due():
		if ant.status != AntAgent.Status.WAITING_FOR_FOOD: seek_meal()
		return false
	var queen := director.active_assault_target()
	if queen != null:
		var guard := director.nearest_spider(ant.global_position, director.rules.melee_reach_cells)
		if guard != null and director.can_melee(ant.global_position, guard):
			return _strike(guard)
		if director.can_melee(ant.global_position, queen):
			return _strike(queen)
		if ant.status == AntAgent.Status.WALKING and ant._destination == &"assault" and _rethink > 0:
			return false
		if _march_on_queen(queen):
			return false
	if ant.status == AntAgent.Status.GUARDING:
		if not is_instance_valid(tower) or tower.gunner != ant or not _within_radius(_cell()):
			leave_tower()
			decide()
		return true
	if ant.status == AntAgent.Status.WALKING and ant._destination in [&"combat_patrol", &"combat_tower"]:
		var route: Route = ant.motion.route
		if route != null and route.is_valid() and not _within_radius(route.cells.back()):
			decide()
			return false
	if ant.status == AntAgent.Status.FIGHTING:
		if not is_instance_valid(_enemy) or not _enemy_in_range(_enemy):
			decide()
			return false
		if _within_radius(_cell()) and director.can_melee(ant.global_position, _enemy):
			if _attack <= 0:
				director.damage(_enemy, ant.attack_damage)
				_attack = director.rules.attack_seconds
			return true
		if not _chase(_enemy): decide()
	elif ant.status == AntAgent.Status.WALKING and ant._destination == &"combat_chase":
		if not is_instance_valid(_enemy) or not _enemy_in_range(_enemy): decide()
		elif _within_radius(_cell()) and director.can_melee(ant.global_position, _enemy):
			ant._set_status(AntAgent.Status.FIGHTING)
			return true
		elif _rethink <= 0 and not _chase(_enemy): decide()
	elif tower == null and _rethink <= 0 and ant.status != AntAgent.Status.WAITING_FOR_FOOD:
		_rethink = director.rules.warrior_rethink_seconds
		if _claim_tower(): return false
		var enemy: SpiderAgent = _reachable_enemy()
		if enemy != null: _chase(enemy)

	return false

func _civilian() -> bool:
	var threat := director.nearest_spider(ant.global_position, director.rules.detection_cells, true)
	if threat == null: return false
	# Defend in reach without interrupting flight or chasing the attacker.
	if _attack <= 0 and director.can_melee(ant.global_position, threat):
		director.damage(threat, ant.attack_damage)
		_attack = director.rules.attack_seconds
		if not director.alive(threat): return false
	if ant.status == AntAgent.Status.WALKING and ant._destination == &"flee" and _rethink > 0: return false
	_rethink = director.rules.flee_rethink_seconds
	var navigation: RouteService = ant.route_service
	var cell: Vector2i = navigation.world_to_cell(ant.global_position)
	var escape := cell
	var distance: float = ant.global_position.distance_squared_to(threat.global_position)
	for next in navigation.snapshot().neighbors(cell):
		var value: float = navigation.cell_to_world(next).distance_squared_to(threat.global_position)
		if value > distance:
			distance = value
			escape = next
	ant.work.release()
	if ant.construction != null and ant.construction.job != null and not ant.construction.has_cargo(): ant.construction.release()
	if escape != cell:
		ant._walk(navigation.make_route([cell, escape]), &"flee")
	else:
		ant._set_status(AntAgent.Status.WANDERING)
		ant._timer = director.rules.cornered_flee_wait_seconds
	return false

func decide() -> void:
	ant.work.release()
	ant.work.waiting_for_work = false
	ant._set_waiting_reason(WorkPlan.WaitReason.NONE)
	if _meal_due():
		seek_meal()
		return
	var queen := director.active_assault_target()
	if queen != null:
		if director.can_melee(ant.global_position, queen):
			ant._set_status(AntAgent.Status.FIGHTING)
			return
		if _march_on_queen(queen):
			return
	if is_instance_valid(tower):
		var route := _duty_route(tower)
		if route.is_valid():
			ant._walk(route, &"combat_tower")
			return
		leave_tower()
	if _claim_tower(): return
	var enemy: SpiderAgent = _reachable_enemy()
	if enemy != null and _chase(enemy): return
	_enemy = null
	if not _patrol_next():
		if _within_radius(_cell()): ant._wander()
		else: ant._go_home()

func _strike(target: Node2D) -> bool:
	leave_tower()
	ant._set_status(AntAgent.Status.FIGHTING)
	if _attack <= 0.0:
		director.damage(target, ant.attack_damage)
		_attack = director.rules.attack_seconds
	return true

func _march_on_queen(queen: QueenActor) -> bool:
	var route := director.approach(queen, _cell())
	if not route.is_valid() or route.cost < 0.01:
		return false
	var energy := ant.planner.travel_energy(route.cost, ant.unloaded_speed) + _home_energy(route.cells.back())
	if energy + ant.needs.rules.combat_reserve + ant.needs.safety_margin > ant.needs.capacity:
		return false
	if not ant.needs.can_afford(energy + ant.needs.rules.combat_reserve):
		seek_meal()
		return true
	leave_tower()
	_rethink = director.rules.warrior_rethink_seconds
	ant._walk(route, &"assault")
	return true

# An unstaffed tower reserves this warrior before any chase, even while spiders are on the map.
func _claim_tower() -> bool:
	var best: DefenseBuilding
	var approach: Route
	var lowest := INF
	for building in director.world.registry.all():
		if not building is DefenseBuilding or building.kind != DefenseBuilding.Kind.TOWER or is_instance_valid(building.gunner): continue
		var route := _duty_route(building)
		if route.is_valid() and route.cost < lowest and ant.needs.can_afford(ant.planner.travel_energy(route.cost, ant.unloaded_speed) + _home_energy(route.cells.back()) + ant.needs.rules.combat_reserve):
			best = building
			approach = route
			lowest = route.cost
	if best == null: return false
	tower = best
	best.gunner = ant
	ant._walk(approach, &"combat_tower")
	return true

func _chase(enemy: SpiderAgent) -> bool:
	var route := _duty_route(enemy)
	if not route.is_valid(): return false
	var energy: float = ant.planner.travel_energy(route.cost, ant.unloaded_speed) + _home_energy(route.cells.back())
	if energy + ant.needs.rules.combat_reserve + ant.needs.safety_margin > ant.needs.capacity: return false
	if not ant.needs.can_afford(energy + ant.needs.rules.combat_reserve):
		seek_meal()
		return true
	leave_tower()
	_enemy = enemy
	_rethink = director.rules.warrior_rethink_seconds
	ant._walk(route, &"combat_chase")
	return true

func _reachable_enemy() -> SpiderAgent:
	var best: SpiderAgent
	var lowest := INF
	var cell := _cell()
	for spider in director.spiders:
		if not _enemy_in_range(spider): continue
		var distance: float = ant.global_position.distance_squared_to(spider.global_position)
		if distance < lowest and ant.route_service.snapshot().connected(cell, ant.route_service.world_to_cell(spider.global_position)):
			lowest = distance
			best = spider
	return best

func _meal_due() -> bool:
	return ant.needs.satiety <= maxf(ant.needs.capacity * ant.meal_fraction(), _home_energy(_cell()) + ant.needs.safety_margin + ant.needs.rules.combat_reserve)

func _patrol_next() -> bool:
	var best: Building
	var route: Route
	var oldest := 2147483647
	var cost := INF
	for building in director.world.registry.all():
		if not (building is Workplace or building is House or building is Canteen) or building == _patrol: continue
		var path := _duty_route(building)
		if not path.is_valid() or path.cost < 0.01: continue
		var energy: float = ant.planner.travel_energy(path.cost, ant.unloaded_speed) + _home_energy(path.cells.back()) + ant.needs.rules.combat_reserve
		if not ant.needs.can_afford(energy): continue
		var visited: int = _visited.get(building, 0)
		if visited < oldest or (visited == oldest and path.cost < cost):
			best = building
			route = path
			oldest = visited
			cost = path.cost
	if best == null: return false
	_patrol = best
	_visit += 1
	_visited[best] = _visit
	ant._walk(route, &"combat_patrol")
	return true

func _home_energy(cell: Vector2i) -> float:
	var route: Route = ant.logistics.route_to(ant.home, cell)
	return ant.planner.travel_energy(route.cost, ant.unloaded_speed) if route.is_valid() else INF

func seek_meal() -> void:
	leave_tower()
	_enemy = null
	ant.refresh_meal_reservation()
	# Warriors eat at their nest, including on islands without a canteen.
	if ant._meal == null or not ant._meal.active: ant._meal = ant.planner.reserve_meal()
	var route: Route = ant.logistics.route_to(ant.home, _cell())
	if ant._meal == null or not route.is_valid():
		ant._set_status(AntAgent.Status.WAITING_FOR_FOOD)
		ant._timer = ant.definition.retry_seconds
	else:
		ant._walk(route, &"combat_meal")

func arrive(destination: StringName) -> void:
	if destination == &"combat_meal":
		ant._set_status(AntAgent.Status.EATING)
		ant._timer = ant.needs.rules.meal_seconds
	elif destination == &"combat_tower" and is_instance_valid(tower) and tower.gunner == ant and _within_radius(_cell()):
		ant._set_status(AntAgent.Status.GUARDING)
	else:
		decide()

func leave_tower() -> void:
	if is_instance_valid(tower) and tower.gunner == ant: tower.gunner = null
	tower = null

func navigation_changed() -> void:
	_rethink = 0
	if ant.status == AntAgent.Status.EATING: return
	if ant.role == AntAgent.Role.WARRIOR: decide()

func _cell() -> Vector2i:
	return ant.route_service.world_to_cell(ant.global_position)

func _duty_route(target: Node2D) -> Route:
	return director.approach(target, _cell(), ant.assignment_origin(), ant.definition.assignment_radius)

func _within_radius(cell: Vector2i) -> bool:
	return AntProfile.in_assignment_radius(ant.assignment_origin(), cell, ant.definition.assignment_radius)

func _enemy_in_range(enemy: SpiderAgent) -> bool:
	return director.alive(enemy) and _within_radius(ant.route_service.world_to_cell(enemy.global_position))

func attack_cooldown() -> float:
	return _attack

func restore_state(cooldown: float, occupied_tower: DefenseBuilding) -> void:
	_attack = cooldown
	leave_tower()
	if occupied_tower != null and occupied_tower.entry_cells().any(_within_radius):
		tower = occupied_tower
		tower.gunner = ant
