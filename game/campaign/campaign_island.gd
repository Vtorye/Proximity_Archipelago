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
## Overrides a character's conversation cue on this island. Keys are StoryCharacter IDs.
@export var conversation_cues: Dictionary[StringName, StringName] = {}
@export var timed := false
@export var royal_orders_enabled := false
@export var hostile := false
@export var initial_zoom_level := 1
@export var finale: CampaignFinale

var world: World
var introduction_seen := false
var won := false

func configure(colony: World) -> void:
	world = colony
	world.inventory.changed.connect(changed.emit)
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
	return state

func restore_state(state: Dictionary) -> void:
	introduction_seen = state.get("introduction_seen", false)
	won = state.get("won", false)
	if finale != null:
		finale.restore_state(state.get("finale", {}))
