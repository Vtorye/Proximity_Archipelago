class_name NestResidentRow
extends HBoxContainer
## One resident role: labels and button behavior remain inside the reusable scene.
signal recruit_requested(role: AntAgent.Role)
signal cancel_requested(role: AntAgent.Role)
signal kill_requested(role: AntAgent.Role)

@export var count_label: Label
@export var price_label: RichTextLabel
@export var buy_button: Button
@export var cancel_button: Button
@export var kill_button: Button
var _role: AntAgent.Role
var _in_port := false

func _ready() -> void:
	buy_button.pressed.connect(AppSettings.play_click)
	buy_button.pressed.connect(func(): recruit_requested.emit(_role))
	cancel_button.pressed.connect(AppSettings.play_click)
	cancel_button.pressed.connect(func(): cancel_requested.emit(_role))
	kill_button.pressed.connect(AppSettings.play_click)
	kill_button.pressed.connect(func(): kill_requested.emit(_role))

func configure(role: AntAgent.Role, in_port := false) -> void:
	_in_port = in_port
	_role = role

func refresh(count: int, can_order: bool, has_space: bool, warrior_hint: String, pending := 0, affordable := true) -> void:
	var title: String = tr("ui.nest." + AntAgent.Role.keys()[_role].to_lower())
	count_label.text = "%s · %d" % [title, count]
	if pending > 0: count_label.text += "  (+%d)" % pending
	cancel_button.visible = pending > 0
	count_label.tooltip_text = warrior_hint
	kill_button.disabled = count == 0 and pending == 0
	kill_button.tooltip_text = "ui.unit.cancel_hint" if pending > 0 else "ui.nest.kill_hint"
	buy_button.disabled = not can_order
	buy_button.text = "ui.nest.buy" if affordable else "ui.unit.order"
	if not has_space:
		buy_button.tooltip_text = "ui.nest.full"
	elif not affordable:
		buy_button.tooltip_text = "ui.unit.auto"
	elif _in_port:
		buy_button.tooltip_text = "ui.port.recruit"
	else:
		buy_button.tooltip_text = "ui.nest.from_main"

func set_price(costs: Array[ResourceAmount]) -> void:
	BuildCostText.show_price(price_label, costs)

func clear_price() -> void:
	price_label.text = "—"
