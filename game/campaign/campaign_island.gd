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
@export var dialogue: DialogueResource
@export var timed := false
@export var hostile := false

var world: World
var introduction_seen := false
var won := false

func configure(colony: World) -> void:
	world = colony
	world.inventory.changed.connect(changed.emit)
	if world.tasks != null:
		world.tasks.changed.connect(changed.emit)

func can_depart(cargo: ResourceAmount = null) -> bool:
	if not world.match_controller.is_active() or world.voyage.departed:
		return false
	if number == 1:
		if cargo == null:
			return false
		var manifest := departure_requirements.duplicate()
		manifest.append(cargo)
		return world.inventory.can_afford_all(manifest)
	return false

func depart(cargo: ResourceAmount = null) -> void:
	if not can_depart(cargo):
		return
	var requirements := departure_requirements.duplicate()
	requirements.append(cargo)
	if world.inventory.try_spend_all(requirements):
		world.voyage.departure_manifest = {str(cargo.type.id): cargo.amount}
		world.voyage.complete_departure()

func capture_state() -> Dictionary:
	return {"introduction_seen": introduction_seen, "won": won}

func restore_state(state: Dictionary) -> void:
	introduction_seen = state.get("introduction_seen", false)
	won = state.get("won", false)
