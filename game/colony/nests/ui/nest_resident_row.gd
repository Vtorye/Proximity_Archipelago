class_name NestResidentRow
extends HBoxContainer
## One resident role: labels and button behavior remain inside the reusable scene.
signal recruit_requested(role: AntAgent.Role)
signal kill_requested(role: AntAgent.Role)

@export var count_label: Label
@export var price_label: RichTextLabel
@export var buy_button: Button
@export var kill_button: Button
var _role: AntAgent.Role
var _in_port := false

func _ready() -> void:
	buy_button.pressed.connect(AppSettings.play_click)
	buy_button.pressed.connect(func(): recruit_requested.emit(_role))
	kill_button.pressed.connect(AppSettings.play_click)
	kill_button.pressed.connect(func(): kill_requested.emit(_role))

func configure(role: AntAgent.Role, in_port := false) -> void:
	_in_port = in_port
	_role = role

func refresh(count: int, can_recruit: bool, has_space: bool, warrior_hint: String) -> void:
	var title: String = tr("ui.nest." + AntAgent.Role.keys()[_role].to_lower())
	count_label.text = "%s · %d" % [title, count]
	count_label.tooltip_text = warrior_hint
	kill_button.disabled = count == 0
	buy_button.disabled = not can_recruit
	if not has_space:
		buy_button.tooltip_text = "ui.nest.full"
	elif _in_port:
		buy_button.tooltip_text = "ui.port.recruit" if can_recruit else "ui.port.no_food"
	else:
		buy_button.tooltip_text = "ui.nest.from_main" if can_recruit else "ui.nest.unaffordable"

func set_price(costs: Array[ResourceAmount]) -> void:
	BuildCostText.show_price(price_label, costs)

func clear_price() -> void:
	price_label.text = "—"
