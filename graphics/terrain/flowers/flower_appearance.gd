@tool
class_name FlowerAppearance
extends Resource
## Editable size and tint for a top-down flower.

## Width in local 2D pixels. The sprite preserves its aspect ratio.
@export_range(1.0, 128.0, 0.1, "or_greater", "suffix:px") var size := 16.0:
	set(value):
		size = maxf(1.0, value)
		emit_changed()

## Tint and opacity of the flower.
@export var color := Color.WHITE:
	set(value):
		color = value
		emit_changed()
