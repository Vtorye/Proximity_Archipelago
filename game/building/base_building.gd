extends Node2D
class_name Building

signal demolished(building: Building)
signal lifetime_expired(building: Building)

signal stock_changed(resource: ResourceType, amount: int)
var cell: Vector2i
## May be null for buildings placed in the scene from the start.
@export var option: BuildOption
## Natural map objects can remain neutral. Buildings placed by the player belong to the colony.
@export var colony_owned := true
var _is_setup := false
var _is_demolished := false
@export var title := "ui.building.generic"
## Optional authored one-shot child Timer. Inherits pause and world processing.
@export var lifetime_timer: Timer

@export_group("Demolition")
## Optional courier requirements and a scripted response to enemy destruction.
@export var demolition_rules: DemolitionRules
## Authored royal relics and completed commissions carry the same protection.
@export var royal_order := false


func requires_courier_demolition() -> bool:
	return demolition_rules != null and demolition_rules.work_seconds > 0.0


func display_title() -> String:
	return option.display_name if option != null else title


## Called once. Fills the fields and then calls _on_setup().
func setup(origin: Vector2i, build_option: BuildOption) -> bool:
	if _is_setup:
		push_error("Building %s was already set up" % name)
		return false
	if not validate_definition().is_empty() or not validate_lifetime(build_option).is_empty():
		return false
	cell = origin
	option = build_option
	if not _on_setup():
		return false
	_is_setup = true
	return true


## Takes the building out of play immediately: calls _on_demolish(), emits demolished,
## leaves all groups and detaches from the tree. The caller must free() the node after this
## returns (a node cannot free itself while one of its methods is running).
func demolish() -> void:
	if _is_demolished:
		return
	_is_demolished = true
	_on_demolish()
	demolished.emit(self)
	for group in get_groups():
		remove_from_group(group)
	var parent := get_parent()
	if parent != null:
		parent.remove_child(self)


## Hook for subclasses. Runs once after setup() has filled the fields.
func _on_setup() -> bool:
	return true


## Hook for subclasses. Runs before the node is freed.
func _on_demolish() -> void:
	pass

func validate_definition() -> Array[String]:
	return []

## Temporary content requires a native timer owned by its scene.
func validate_lifetime(build_option: BuildOption = null) -> Array[String]:
	if build_option == null: build_option = option
	if not build_option is SceneBuildOption or build_option.lifetime_seconds <= 0.0:
		return []
	if not is_instance_valid(lifetime_timer) or not is_ancestor_of(lifetime_timer):
		return ["Temporary building requires an authored child lifetime Timer"]
	if not lifetime_timer.one_shot or lifetime_timer.process_mode != Node.PROCESS_MODE_INHERIT:
		return ["Lifetime Timer must be one-shot and inherit building processing"]
	return []

func start_lifetime(seconds: float) -> void:
	if not validate_lifetime().is_empty() or lifetime_timer == null:
		return
	if not lifetime_timer.timeout.is_connected(_on_lifetime_timeout):
		lifetime_timer.timeout.connect(_on_lifetime_timeout)
	if seconds <= 0.0:
		lifetime_timer.stop()
		_on_lifetime_timeout.call_deferred()
	else:
		lifetime_timer.start(seconds)

func remaining_lifetime() -> float:
	return lifetime_timer.time_left if is_instance_valid(lifetime_timer) else 0.0

func _on_lifetime_timeout() -> void:
	if not _is_demolished:
		lifetime_expired.emit(self)

func footprint() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if option is SceneBuildOption:
		for offset in option.occupied_cells:
			if not cells.has(cell + offset):
				cells.append(cell + offset)
	else:
		cells.append(cell)
	return cells

func entry_cells() -> Array[Vector2i]:
	if option is SceneBuildOption:
		return option.entries_at(cell)
	return [cell]

func blocks_movement() -> bool:
	return option is SceneBuildOption and option.blocks_movement
