@tool
extends Node2D

## The fitted rectangle and its matching body sheet define the layer coordinates.
@export var image: TextureRect
@export var body: Texture2D

func _ready() -> void:
	fit_to_image()

func fit_to_image() -> void:
	if image == null or body == null:
		return
	var use_layers := image.texture == body
	image.self_modulate.a = 0.0 if use_layers else 1.0
	visible = use_layers and image.size.x > 0.0 and image.size.y > 0.0
	if visible:
		scale = image.size / Vector2(body.get_size())
