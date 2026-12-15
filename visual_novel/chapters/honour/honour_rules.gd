class_name HonourPrologueRules
extends FirstChapterRules

@export var deposit_origin: Vector2i
@export var deposit_destination: Vector2i
## Obstacles and missing paving along the original route to the quay.
@export var quay_repairs: Array[Vector2i] = []
@export var landing: Vector2i
@export_range(-1, 4) var initial_zoom_level := 1
