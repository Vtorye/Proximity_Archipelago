class_name DayNightCycle
extends Node
## Tracks the world's time within the authored, looping day cycle.

signal night_amount_changed(amount: float)

## Current night intensity driven by the AnimationPlayer.
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var night_amount := 0.0:
	set(value):
		if value == night_amount:
			return
		night_amount = value
		night_amount_changed.emit(night_amount)

@onready var _timeline: AnimationPlayer = $Timeline

func capture_time() -> float:
	return _timeline.current_animation_position

func restore_time(seconds: float) -> void:
	_timeline.seek(fposmod(seconds, _timeline.current_animation_length), true)
