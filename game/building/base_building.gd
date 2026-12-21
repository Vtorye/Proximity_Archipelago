extends Node2D
class_name Building

signal demolished(building: Building)
signal lifetime_expired(building: Building)

const StockTransferFeedback := preload("res://game/economy/stock/feedback/stock_transfer_feedback.gd")

var cell: Vector2i
## May be null for buildings placed in the scene from the start.
@export var option: BuildOption
## Natural map objects can remain neutral. Buildings placed by the player belong to the colony.
@export var colony_owned := true
var _is_setup := false
var _is_demolished := false
var _appearance_texture: Texture2D
var _appearance_tile_size := 0.0
@export var title := "ui.building.generic"
@export var stock_transfer_feedback: StockTransferFeedback
## Optional owned visual, assigned by the authored scene rather than its node name.
@export var appearance_sprite: Sprite2D
## Optional authored one-shot child Timer. Inherits pause and world processing.
@export var lifetime_timer: Timer

@export_group("Demolition")
## Optional courier requirements and a scripted response to enemy destruction.
@export var demolition_rules: DemolitionRules
## Authored royal relics and completed commissions carry the same protection.
@export var royal_order := false


func requires_courier_demolition() -> bool:
	return demolition_rules != null and demolition_rules.work_seconds > 0.0


func show_stock_change(resource: ResourceType, amount: int) -> void:
	if stock_transfer_feedback != null:
		stock_transfer_feedback.show_change(resource, amount)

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

func configure_appearance(art: ArtCatalog, tile_size: float) -> void:
	_appearance_tile_size = tile_size
	var sprite: Sprite2D = appearance_sprite
	if sprite == null:
		return
	if option is SceneBuildOption and option.appearance_variants != null and not option.appearance_variants.textures.is_empty():
		if _appearance_texture == null:
			_appearance_texture = option.appearance_variants.textures.pick_random()
		sprite.texture = _appearance_texture
	elif option != null and option.icon != null:
		sprite.texture = option.icon
	else:
		_apply_default_appearance(sprite, art)
	if sprite.texture != null:
		_finalize_appearance(sprite)
	_fit_appearance(sprite)

## Current configured appearance, including the selected visual variant.
## Nonvisual buildings return null so presentation consumers can use their fallback.
func preview_texture() -> Texture2D:
	return appearance_sprite.texture if is_instance_valid(appearance_sprite) else null

## Refit after texture swaps as source art and improvement icons can differ in resolution.
func _fit_appearance(sprite: Sprite2D) -> void:
	if sprite.texture == null or _appearance_tile_size <= 0.0:
		return
	var bounds := _appearance_cell_bounds()
	var center := Vector2(bounds.position - cell) + Vector2(bounds.size - Vector2i.ONE) * 0.5
	sprite.position = center * _appearance_tile_size
	sprite.scale = Vector2(bounds.size) * _appearance_tile_size / sprite.texture.get_size()

func _appearance_cell_bounds() -> Rect2i:
	var min_cell := cell
	var max_cell := cell
	for occupied_cell in footprint():
		min_cell.x = mini(min_cell.x, occupied_cell.x)
		min_cell.y = mini(min_cell.y, occupied_cell.y)
		max_cell.x = maxi(max_cell.x, occupied_cell.x)
		max_cell.y = maxi(max_cell.y, occupied_cell.y)
	return Rect2i(min_cell, max_cell - min_cell + Vector2i.ONE)

func _apply_default_appearance(_sprite: Sprite2D, _art: ArtCatalog) -> void:
	pass

func _finalize_appearance(_sprite: Sprite2D) -> void:
	pass
