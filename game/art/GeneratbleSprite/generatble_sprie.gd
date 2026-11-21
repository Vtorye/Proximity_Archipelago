extends Node2D

@export var sprite_2d: Sprite2D
#@onready var drawble_texture : DrawableTexture2D = sprite_2d.texture

@export var generatble : Generatble

func _ready() -> void:
	generate()

func generate() -> void:
	sprite_2d.texture = generatble.generate(sprite_2d.texture)
