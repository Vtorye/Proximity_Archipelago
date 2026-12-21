extends Node
## Publishes the night intensity authored in the day cycle animation.

signal night_amount_changed(amount: float)

## Current night intensity driven by the AnimationPlayer.
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var night_amount := 0.0:
	set(value):
		if value == night_amount:
			return
		night_amount = value
		night_amount_changed.emit(night_amount)
