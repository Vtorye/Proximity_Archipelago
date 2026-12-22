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
## Permit a player-built ship on this island, including before the final commission.
@export var can_build_ship := false
@export var dialogue: DialogueResource
## Overrides a character's conversation cue on this island. Keys are StoryCharacter IDs.
@export var conversation_cues: Dictionary[StringName, StringName] = {}
@export var timed := false
## Limit time earned per order here. Zero keeps the shared deck's rewards.
@export_range(0, 600, 1, "suffix:s") var order_time_cap := 0
@export var royal_orders_enabled := false
@export var hostile := false
@export var initial_zoom_level := 1
@export var finale: CampaignFinale

var world: World
var introduction_seen := false
var won := false
var selected_cargo: ResourceAmount
var ship: CargoShip

func configure(colony: World) -> void:
	world = colony
	world.inventory.changed.connect(changed.emit)
	if can_build_ship:
		world.build_controller.unlock_option(world.voyage_rules.ship)
	world.registry.added.connect(_register_ship)
	world.registry.removed.connect(_remove_ship)
	for building in world.registry.all():
		_register_ship(building)
	if world.tasks != null:
		world.tasks.changed.connect(_orders_changed)
	if finale != null:
		finale.configure(world)
		finale.changed.connect(changed.emit)
		finale.queen_defeated.connect(_finish_campaign)

func _orders_changed() -> void:
	if timed:
		world.match_controller.countdown_suspended = world.tasks.campaign_done
	changed.emit()

func _finish_campaign() -> void:
	won = true
	world.match_controller.complete_campaign()

func _register_ship(building: Building) -> void:
	if building is CargoShip and building.colony_owned:
		ship = building
		if left_cargo != null:
			ship.accepting_cargo = false
		changed.emit()

func _remove_ship(building: Building) -> void:
	if building == ship:
		ship = null
		for other in world.registry.all():
			if other is CargoShip and other != building and other.colony_owned:
				ship = other
				break
		changed.emit()

func select_cargo(cargo: ResourceAmount) -> void:
	if ship == null or selected_cargo != null or cargo == null or cargo not in [left_cargo, right_cargo]:
		return
	selected_cargo = cargo
	ship.requirements = departure_requirements.duplicate()
	ship.requirements.append(cargo)
	ship.accepting_cargo = true
	changed.emit()

func departure_hint(vessel: CargoShip) -> String:
	if left_cargo != null and selected_cargo == null:
		return "ui.campaign.supply.objective"
	if timed and not world.tasks.campaign_done:
		return objective
	if can_build_ship and vessel.fill() == 0:
		return "ui.campaign.load_freely"
	return "ui.ship.loading"

func allows_departure(vessel: CargoShip) -> bool:
	if left_cargo != null:
		return vessel == ship and selected_cargo != null
	return can_build_ship and world.tasks.campaign_done and vessel.fill() > 0

func capture_state() -> Dictionary:
	var state := {"introduction_seen": introduction_seen, "won": won}
	if selected_cargo != null:
		state["cargo"] = str(selected_cargo.type.id)
	if finale != null:
		state["finale"] = finale.capture_state()
	return state

func restore_state(state: Dictionary) -> void:
	introduction_seen = state.get("introduction_seen", false)
	won = state.get("won", false)
	if can_build_ship:
		world.build_controller.unlock_option(world.voyage_rules.ship)
	for cargo in [left_cargo, right_cargo]:
		if cargo != null and str(cargo.type.id) == state.get("cargo", ""):
			select_cargo(cargo)
	_orders_changed()
	if finale != null:
		finale.restore_state(state.get("finale", {}))
