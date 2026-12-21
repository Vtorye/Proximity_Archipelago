@tool
extends Control

## The portrait is drawn separately. Reserve only its horizontal space.
@export var portrait_frame: Control

func _ready() -> void:
	portrait_frame.item_rect_changed.connect(_update_width)
	_update_width()

func _update_width() -> void:
	custom_minimum_size.x = maxf(0.0, portrait_frame.get_rect().end.x)
