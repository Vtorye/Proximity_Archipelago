class_name CampaignIsland
extends Node
## Authored objectives and persistent chapter state for a campaign island.

signal changed

@export_range(1, 3) var number := 1
@export var title: String
@export var objective: String
@export var left_cargo: ResourceAmount
@export var right_cargo: ResourceAmount
@export var departure_requirements: Array[ResourceAmount] = []
## Maximum surplus carried for each type when the tribute chapter ends.
@export var departure_limits: Array[ResourceAmount] = []
@export var dialogue: DialogueResource
@export var timed := false
@export var hostile := false
@export var initial_zoom_level := 1
@export var upkeep_clock: Timer
@export var finale: CampaignFinale

var world: World
var introduction_seen := false
var won := false
var _upkeep_interval := 0.0

func configure(colony: World) -> void:
	world = colony
	world.inventory.changed.connect(changed.emit)
	if world.tasks != null:
		world.tasks.changed.connect(changed.emit)
	if upkeep_clock != null:
		_upkeep_interval = upkeep_clock.wait_time
		upkeep_clock.timeout.connect(_collect_upkeep)
	world.registry.changed.connect(refresh_tribute_effects)
	refresh_tribute_effects()
	if finale != null:
		finale.configure(world)
		finale.changed.connect(changed.emit)
		finale.queen_defeated.connect(_finish_campaign)

func _finish_campaign() -> void:
	won = true
	world.match_controller.complete_campaign()

func refresh_tribute_effects() -> void:
	var pressure := 0.0
	for building in world.registry.all():
		if building.royal_order and building.option is TributeBuildOption:
			pressure += (building.option as TributeBuildOption).countdown_pressure
	world.match_controller.countdown_rate = 1.0 + pressure

func _collect_upkeep() -> void:
	upkeep_clock.start(_upkeep_interval)
	if not world.match_controller.is_active():
		return
	var food := 0
	for building in world.registry.all():
		if building.royal_order and building.option is TributeBuildOption:
			food += (building.option as TributeBuildOption).upkeep_food
	_spend_up_to(&"food", food)

func tribute_destroyed(building: Building) -> void:
	if not building.royal_order or not building.option is TributeBuildOption:
		return
	var tribute := building.option as TributeBuildOption
	world.match_controller.reduce_time(tribute.lost_time)
	_spend_up_to(&"royal", tribute.lost_crowns)

func _spend_up_to(id: StringName, amount: int) -> void:
	var type := world.inventory.type_by_id(id)
	if type == null or amount <= 0:
		return
	var cost := ResourceAmount.new()
	cost.type = type
	cost.amount = mini(amount, world.inventory.available(type))
	if cost.amount > 0:
		world.inventory.try_spend(cost)

func can_depart(cargo: ResourceAmount = null) -> bool:
	if not world.match_controller.is_active() or world.voyage.departed:
		return false
	if number == 1:
		if cargo == null:
			return false
		var manifest := departure_requirements.duplicate()
		manifest.append(cargo)
		return world.inventory.can_afford_all(manifest)
	return timed and world.tasks.campaign_done

func depart(cargo: ResourceAmount = null) -> void:
	if not can_depart(cargo):
		return
	if timed:
		for limit in departure_limits:
			var carried := mini(limit.amount, world.inventory.available(limit.type))
			if carried > 0:
				world.voyage.departure_manifest[str(limit.type.id)] = carried
		world.voyage.complete_departure()
		return
	var requirements := departure_requirements.duplicate()
	requirements.append(cargo)
	if world.inventory.try_spend_all(requirements):
		world.voyage.departure_manifest = {str(cargo.type.id): cargo.amount}
		world.voyage.complete_departure()

func capture_state() -> Dictionary:
	var state := {"introduction_seen": introduction_seen, "won": won}
	if finale != null:
		state["finale"] = finale.capture_state()
	if upkeep_clock != null:
		state["upkeep_remaining"] = upkeep_clock.time_left
	return state

func restore_state(state: Dictionary) -> void:
	introduction_seen = state.get("introduction_seen", false)
	won = state.get("won", false)
	if finale != null:
		finale.restore_state(state.get("finale", {}))
	if upkeep_clock != null:
		upkeep_clock.start(maxf(0.01, float(state.get("upkeep_remaining", _upkeep_interval))))
