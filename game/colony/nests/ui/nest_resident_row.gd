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

func _ready() -> void:
	buy_button.pressed.connect(AppSettings.play_click)
	buy_button.pressed.connect(func(): recruit_requested.emit(_role))
	kill_button.pressed.connect(AppSettings.play_click)
	kill_button.pressed.connect(func(): kill_requested.emit(_role))

func configure(role: AntAgent.Role) -> void:
	_role = role

func refresh(count: int, can_recruit: bool, has_space: bool, warrior_hint: String) -> void:
	var title: String = tr("ui.nest." + AntAgent.Role.keys()[_role].to_lower())
	count_label.text = "%s · %d" % [title, count]
	count_label.tooltip_text = warrior_hint
	kill_button.disabled = count == 0
	buy_button.disabled = not can_recruit
	buy_button.tooltip_text = "ui.nest.full" if not has_space else ("ui.nest.unaffordable" if not can_recruit else "ui.nest.from_main")

func set_price(costs: Array[ResourceAmount]) -> void:
	BuildCostText.show_price(price_label, costs)

func clear_price() -> void:
	price_label.text = "—"
