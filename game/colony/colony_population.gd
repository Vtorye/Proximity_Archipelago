class_name ColonyPopulation
extends Node
## Owns spawning, homes, and removal; buildings do not create or destroy agents.

signal changed
signal spawned(agent: AntAgent)
var units: Node2D
var navigation: RouteService
var planner: TripPlanner
var logistics: ColonyLogistics
var construction: ConstructionService
## Seconds between the initial departures of residents spawned together in one nest.
@export_range(0.0, 10.0, 0.05, "or_greater", "suffix:s") var departure_interval := 1.25
@export var recruitment: RecruitmentCatalog = preload("res://game/colony/nests/recruitment.tres")
@export var worker_scene: PackedScene
@export var carrier_scene: PackedScene
@export var ship_scene: PackedScene
var sea_routes: RouteService
@export var warrior_scene: PackedScene
var allow_warriors := false
var starting_main_nest_carriers := 1
var worker_speed_multiplier := 1.0
var satiety_multiplier := 1.0
var _recruiting := false
var _fulfilling_orders := false
var _removing := false
var _carrier_definitions: Dictionary[PackedScene, AntProfile] = {}

func configure(root: Node2D, routes: RouteService, policy: TripPlanner, registry: BuildingRegistry, storage: ColonyLogistics) -> void:
	units = root
	navigation = routes
	planner = policy
	logistics = storage
	logistics.recruitment = recruitment
	planner.inventory.changed.connect(fulfil_orders)
	navigation.navigation_changed.connect(fulfil_orders)
	registry.added.connect(_on_building_added)
	registry.removed.connect(_on_building_removed)

func _on_building_added(building: Building) -> void:
	if not building is House:
		return
	var house: House = building as House
	var entry: Vector2i = planner.accessible_entry(house)
	if not navigation.walkable(entry):
		return
	var initial_count: int = mini(house.capacity, house.resident_limit())
	var carrier_count := starting_main_nest_carriers if house.is_main_nest else 1
	carrier_count = mini(carrier_count, initial_count - 1)
	for index in range(initial_count):
		var role: AntAgent.Role = AntAgent.Role.CARRIER if index >= initial_count - carrier_count else AntAgent.Role.WORKER
		var ant: AntAgent = _create_resident(house, role)
		if ant == null:
			push_error("Nest scene must contain an AntAgent root")
			return
		ant.departure_delay = index * departure_interval
		_add_resident(house, ant)
	changed.emit()

func roles(house: StockDepot = null) -> Array[int]:
	if house is Port: return [AntAgent.Role.CARRIER]
	return [AntAgent.Role.WORKER, AntAgent.Role.CARRIER, AntAgent.Role.WARRIOR] if allow_warriors else [AntAgent.Role.WORKER, AntAgent.Role.CARRIER]

## Use the same authored profile for construction coverage and recruitment.
func carrier_definition(house: StockDepot) -> AntProfile:
	var scene := carrier_scene
	if scene == null and house is House: scene = house.human_scene
	if scene == null: return null
	if not _carrier_definitions.has(scene):
		var resident := scene.instantiate()
		_carrier_definitions[scene] = resident.definition if resident is AntAgent else null
		resident.free()
	return _carrier_definitions[scene]

func can_order_recruit(house: StockDepot, role: AntAgent.Role) -> bool:
	return (
		not _recruiting and not _removing and recruitment != null and logistics.owns(house)
		and role in roles(house) and (not house is Port or carrier_scene != null)
		and house.has_space() and navigation.walkable(planner.accessible_entry(house))
	)

func can_recruit(house: StockDepot, role: AntAgent.Role) -> bool:
	return can_order_recruit(house, role) and planner.inventory.nest_can_pay(logistics.store_of(house), recruitment.price(role))

## Count only goods that can pay for residents at this store right now.
func hire_shortage(house: StockDepot, type: ResourceType) -> int:
	if house.pending_hires.is_empty(): return 0
	var available := planner.inventory.unclaimed(logistics.store_of(house), type)
	return maxi(0, house.hire_demand(type, recruitment) - available)

## Immediate purchase remains available to scripts that require a resident now.
func order_recruit(house: StockDepot, role: AntAgent.Role) -> bool:
	if not can_order_recruit(house, role): return false
	if can_recruit(house, role): return recruit(house, role)
	house.pending_hires[role] = house.pending_hires.get(role, 0) + 1
	changed.emit()
	return true

func cancel_recruit(house: StockDepot, role: AntAgent.Role) -> void:
	if not logistics.owns(house) or not house.pending_hires.has(role): return
	house.remove_hire(role)
	changed.emit()

## One attempt per role per pass. Missing ingredients never block another role.
func fulfil_orders() -> void:
	if _fulfilling_orders or _recruiting or _removing: return
	_fulfilling_orders = true
	for house in logistics.depots():
		if house is Port: house.start_waiting_ship()
		if house.pending_hires.is_empty(): continue
		var hired := true
		while hired and not house.pending_hires.is_empty():
			hired = false
			for role in house.pending_hires.keys():
				if not planner.inventory.nest_can_pay(logistics.store_of(house), recruitment.price(role)): continue
				house.remove_hire(role)
				if recruit(house, role):
					hired = true
				else:
					house.pending_hires[role] = house.pending_hires.get(role, 0) + 1
	_fulfilling_orders = false

func recruit(house: StockDepot, role: AntAgent.Role) -> bool:
	if not can_recruit(house, role):
		return false
	_recruiting = true
	var ant: AntAgent = _create_resident(house, role)
	if ant == null:
		_recruiting = false
		return false
	planner.inventory.begin_update()
	if not planner.inventory.pay_at(logistics.store_of(house), recruitment.price(role)):
		ant.free()
		_recruiting = false
		planner.inventory.end_update()
		return false
	_add_resident(house, ant)
	_recruiting = false
	planner.inventory.end_update()
	changed.emit()
	return true

func kill_resident(house: StockDepot, role: AntAgent.Role) -> bool:
	if _recruiting or _removing or not logistics.owns(house):
		return false
	if house.pending_hires.has(role):
		cancel_recruit(house, role)
		return true
	for ant: AntAgent in house.residents:
		if ant.home == house and ant.role == role and ant.status != AntAgent.Status.DEAD and ant.get_parent() == units:
			_removing = true
			ant.die(AntAgent.DeathCause.PLAYER)
			_removing = false
			changed.emit()
			return true
	return false

func _create_resident(house: StockDepot, role: AntAgent.Role) -> AntAgent:
	if role == AntAgent.Role.SHIP or (house is Port and role != AntAgent.Role.CARRIER): return null
	var scene: PackedScene = [worker_scene, carrier_scene, warrior_scene][role]
	if scene == null and house is House: scene = house.human_scene
	if scene == null: return null
	var instance: Node = scene.instantiate()
	if not instance is AntAgent:
		instance.free()
		return null
	var ant: AntAgent = instance as AntAgent
	ant.role = role
	ant.apply_profile()
	ant.needs.capacity_multiplier = satiety_multiplier
	if ant.profile == null and house.option is SceneBuildOption and house.option.spawn_count > 0:
		ant.speed = house.option.spawn_speed
	if ant.profile == null and role == AntAgent.Role.CARRIER and house is House:
		ant.speed *= house.carrier_speed_multiplier
		ant.carry_capacity = house.carrier_capacity
	if role == AntAgent.Role.WORKER:
		ant.speed *= worker_speed_multiplier
	ant.configure(house, planner, navigation, logistics)
	_attach_construction(ant)
	return ant

func _attach_construction(ant: AntAgent) -> void:
	if construction != null:
		ant.construction = AntConstruction.new()
		ant.construction.ant = ant
		ant.construction.service = construction

func _add_resident(house: StockDepot, ant: AntAgent) -> void:
	var entry: Vector2i = planner.accessible_entry(house)
	house.add_resident(ant)
	ant.position = units.to_local(navigation.cell_to_world(entry))
	_add_agent(ant)

func _add_agent(ant: AntAgent) -> void:
	units.add_child(ant)
	ant.status_changed.connect(func(_status: AntAgent.Status): changed.emit())
	ant.waiting_changed.connect(func(): changed.emit())
	ant.died.connect(func(_ant: Node2D, _cause: int): changed.emit())
	spawned.emit(ant)

func _on_building_removed(building: Building) -> void:
	if building is Port:
		for ant in agents():
			if ant.role != AntAgent.Role.SHIP: continue
			if ant.home_port == building: ant.home_port = null
			if ant.berth == building: ant.berth = null
			ant.transport.port_removed(building)
	if building is StockDepot:
		for resident in building.residents:
			if is_instance_valid(resident) and resident is AntAgent:
				resident.die(AntAgent.DeathCause.DEMOLISHED)
	elif building is Workplace:
		for ant in agents():
			ant.workplace_removed(building)
	changed.emit()

func residents() -> Array[AntAgent]:
	return agents().filter(func(agent: AntAgent) -> bool: return agent.role != AntAgent.Role.SHIP)

func count() -> int:
	return residents().size()

func spawn_ship(port: Port) -> AntAgent:
	if port.occupied_ship_slots() >= port.ship_capacity: return null
	var ship := _create_ship()
	ship.home_port = port
	ship.berth = port
	ship.position = units.to_local(sea_routes.cell_to_world(port.berth_cell()))
	_add_agent(ship)
	return ship

func restore_ship() -> AntAgent:
	var ship := _create_ship()
	_add_agent(ship)
	return ship

func _create_ship() -> AntAgent:
	var ship := ship_scene.instantiate() as AntAgent
	ship.role = AntAgent.Role.SHIP
	ship.apply_profile()
	ship.configure(null, planner, sea_routes, logistics)
	_attach_construction(ship)
	return ship

func set_satiety_multiplier(multiplier: float) -> void:
	if is_equal_approx(satiety_multiplier, multiplier):
		return
	satiety_multiplier = multiplier
	for ant in residents():
		ant.needs.capacity_multiplier = multiplier
		ant.refresh_meal_reservation.call_deferred()
	planner.queue_workplace_refresh()
	changed.emit()

func agents() -> Array[AntAgent]:
	var result: Array[AntAgent] = []
	for child in units.get_children():
		if child is AntAgent and child.status != AntAgent.Status.DEAD:
			result.append(child)
	return result

## Restore uses the same scene, dependencies and signal connections as recruitment.
func restore_resident(house: StockDepot, role: AntAgent.Role) -> AntAgent:
	if house is Port and not house.has_space(): return null
	var ant: AntAgent = _create_resident(house, role)
	if ant != null:
		_add_resident(house, ant)
	return ant
