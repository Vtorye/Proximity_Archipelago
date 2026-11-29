class_name HudResourceGoal
extends HBoxContainer
## Resource identity, target and runtime amount belong to this authored view.
@export var icon: TextureRect
@export var gauge: ProgressBar

func configure(type: ResourceType, target: int) -> void:
	icon.texture = type.icon
	tooltip_text = type.display_name
	gauge.max_value = target

func set_amount(amount: int) -> void:
	gauge.value = amount
