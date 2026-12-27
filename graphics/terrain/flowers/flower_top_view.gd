@tool
extends Node2D

## Set a different appearance resource to reuse the same flower artwork.
@export var appearance: FlowerAppearance:
	set(value):
		if appearance == value:
			return
		if appearance != null:
			appearance.changed.disconnect(_apply_appearance)
		appearance = value
		if appearance != null:
			appearance.changed.connect(_apply_appearance)
		_apply_appearance()

@onready var _sprite: Sprite2D = $Sprite2D

func _ready() -> void:
	_apply_appearance()

func _apply_appearance() -> void:
	if not is_instance_valid(_sprite):
		return
	_sprite.visible = appearance != null
	if appearance != null:
		_sprite.scale = Vector2.ONE * (appearance.size / _sprite.texture.get_width())
		_sprite.self_modulate = appearance.color
