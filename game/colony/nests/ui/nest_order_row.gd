class_name NestOrderRow
extends HBoxContainer
## Authored order fields expose user intentions, not storage implementation details.
signal minimum_changed(amount: int)
signal maximum_changed(amount: int)
signal owed_changed(amount: int)

@export var resource_label: NestStockLabel
@export var minimum_input: SpinBox
@export var maximum_input: SpinBox
@export var owed_input: SpinBox
var _resource_type: ResourceType
var resource_type: ResourceType:
	get: return _resource_type
var _configuring := false

func _ready() -> void:
	minimum_input.value_changed.connect(_on_minimum_changed)
	maximum_input.value_changed.connect(_on_maximum_changed)
	owed_input.value_changed.connect(_on_owed_changed)

func configure(type: ResourceType, order_limit: int, request_limit: int, signed_owed: bool) -> void:
	_configuring = true
	_resource_type = type
	resource_label.configure(type)
	minimum_input.max_value = order_limit
	maximum_input.max_value = order_limit
	owed_input.max_value = request_limit
	owed_input.min_value = -request_limit if signed_owed else 0
	minimum_input.tooltip_text = "ui.order.min_hint" if signed_owed else "ui.canteen.min_hint"
	maximum_input.tooltip_text = "ui.order.max_hint" if signed_owed else "ui.canteen.max_hint"
	owed_input.tooltip_text = "ui.storage.signed_request" if signed_owed else "ui.canteen.once_hint"
	_configuring = false

func refresh(display_amount: String, minimum: int, maximum: int, owed: int, shortage := 0) -> void:
	resource_label.set_amount(display_amount, shortage)
	minimum_input.set_value_no_signal(minimum)
	maximum_input.set_value_no_signal(maximum)
	owed_input.set_value_no_signal(owed)

func _on_minimum_changed(value: float) -> void:
	if not _configuring: minimum_changed.emit(roundi(value))

func _on_maximum_changed(value: float) -> void:
	if not _configuring: maximum_changed.emit(roundi(value))

func _on_owed_changed(value: float) -> void:
	if not _configuring: owed_changed.emit(roundi(value))
