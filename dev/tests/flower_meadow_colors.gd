extends Node2D
## Pick distinct tints once per preview without changing the shared FlowerAppearance.

@export var palette: Array[Color] = []

func _ready() -> void:
	if palette.is_empty():
		return
	var colors := palette.duplicate()
	colors.shuffle()
	for i in get_child_count():
		var flower := get_child(i) as Node2D
		flower.modulate = colors[i % colors.size()]
