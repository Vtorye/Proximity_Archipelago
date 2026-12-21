class_name Gate
extends DefenseBuilding

@export var open_texture: Texture2D
var _open := false
var _closed_texture: Texture2D

func _ready() -> void:
	if appearance_sprite == null:
		return
	_closed_texture = appearance_sprite.texture
	_refresh_gate_texture()

func validate_definition() -> Array[String]:
	if appearance_sprite == null or appearance_sprite.texture == null or open_texture == null:
		return ["Gate requires an authored sprite and textures for both states"]
	return []

func is_open() -> bool:
	return _open

func set_open(value: bool) -> void:
	_open = value
	if is_node_ready() and appearance_sprite != null:
		_refresh_gate_texture()

func blocks_movement() -> bool:
	return not _open and super.blocks_movement()

func _finalize_appearance(sprite: Sprite2D) -> void:
	_closed_texture = sprite.texture
	if _open:
		sprite.texture = open_texture

func _refresh_gate_texture() -> void:
	appearance_sprite.texture = open_texture if _open else _closed_texture
	_fit_appearance(appearance_sprite)
