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
@export var warrior_scene: PackedScene
var allow_warriors := false
var starting_main_nest_carriers := 1
var worker_speed_multiplier := 1.0
var satiety_multiplier := 1.0
var _recruiting := false
var _removing := false
var _carrier_definitions: Dictionary[PackedScene, AntProfile] = {}

func configure(root: Node2D, routes: RouteService, policy: TripPlanner, registry: BuildingRegistry, storage: ColonyLogistics) -> void:
	units = root
	navigation = routes
	planner = policy
	logistics = storage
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

func roles() -> Array[int]:
	return [AntAgent.Role.WORKER, AntAgent.Role.CARRIER, AntAgent.Role.WARRIOR] if allow_warriors else [AntAgent.Role.WORKER, AntAgent.Role.CARRIER]

## Use the same authored profile for construction coverage and recruitment.
func carrier_definition(house: House) -> AntProfile:
	if house.human_scene == null:
		return null
	var scene := carrier_scene if carrier_scene != null else house.human_scene
	if not _carrier_definitions.has(scene):
		var resident := scene.instantiate()
		_carrier_definitions[scene] = resident.definition if resident is AntAgent else null
		resident.free()
	return _carrier_definitions[scene]

func can_recruit(house: House, role: AntAgent.Role) -> bool:
	return (
		not _recruiting and not _removing and recruitment != null and logistics.owns(house)
		and role in roles()
		and house.has_space() and navigation.walkable(planner.accessible_entry(house))
		and planner.inventory.nest_can_pay(logistics.store_of(house), recruitment.price(role))
	)

func recruit(house: House, role: AntAgent.Role) -> bool:
	if not can_recruit(house, role):
		return false
	var ant: AntAgent = _create_resident(house, role)
	if ant == null:
		return false
	_recruiting = true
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

func kill_resident(house: House, role: AntAgent.Role) -> bool:
	if _recruiting or _removing or not logistics.owns(house):
		return false
	for ant: AntAgent in house.residents:
		if ant.home == house and ant.role == role and ant.status != AntAgent.Status.DEAD and ant.get_parent() == units:
			_removing = true
			ant.die(AntAgent.DeathCause.PLAYER)
			_removing = false
			changed.emit()
			return true
	return false

func _create_resident(house: House, role: AntAgent.Role) -> AntAgent:
	if house.human_scene == null:
		return null
	var scene: PackedScene = [worker_scene, carrier_scene, warrior_scene][role]
	var instance: Node = (scene if scene != null else house.human_scene).instantiate()
	if not instance is AntAgent:
		instance.free()
		return null
	var ant: AntAgent = instance as AntAgent
	ant.role = role
	ant.apply_profile()
	ant.needs.capacity_multiplier = satiety_multiplier
	if ant.profile == null and house.option is SceneBuildOption and house.option.spawn_count > 0:
		ant.speed = house.option.spawn_speed
	if ant.profile == null and role == AntAgent.Role.CARRIER:
		ant.speed *= house.carrier_speed_multiplier
		ant.carry_capacity = house.carrier_capacity
	if role == AntAgent.Role.WORKER:
		ant.speed *= worker_speed_multiplier
	ant.configure(house, planner, navigation, logistics)
	if construction != null:
		ant.construction = AntConstruction.new()
		ant.construction.ant = ant
		ant.construction.service = construction
	return ant

func _add_resident(house: House, ant: AntAgent) -> void:
	var entry: Vector2i = planner.accessible_entry(house)
	house.add_resident(ant)
	ant.position = units.to_local(navigation.cell_to_world(entry))
	units.add_child(ant)
	ant.status_changed.connect(func(_status: AntAgent.Status): changed.emit())
	ant.waiting_changed.connect(func(): changed.emit())
	ant.died.connect(func(_ant: Node2D, _cause: int): changed.emit())
	spawned.emit(ant)

func _on_building_removed(building: Building) -> void:
	if building is House:
		for resident in building.residents:
			if is_instance_valid(resident) and resident is AntAgent:
				resident.die(AntAgent.DeathCause.DEMOLISHED)
	elif building is Workplace:
		for ant in agents():
			ant.workplace_removed(building)
	changed.emit()

func count() -> int:
	return agents().size()

func set_satiety_multiplier(multiplier: float) -> void:
	if is_equal_approx(satiety_multiplier, multiplier):
		return
	satiety_multiplier = multiplier
	for ant in agents():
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
func restore_resident(house: House, role: AntAgent.Role) -> AntAgent:
	var ant: AntAgent = _create_resident(house, role)
	if ant != null:
		_add_resident(house, ant)
	return ant
