class_name TaskPanel
extends Control
## Lists the current royal requests independently, with authored variant cards.
const REQUEST: PackedScene = preload("res://game/tasks/ui/task_request.tscn")
const PRESENTATION: UiPresentation = preload("res://game/ui/ui_presentation.tres")

signal order_requested(task_id: StringName, variant_id: StringName)
signal info_requested(option: BuildOption)
signal upgrade_info_requested(unlock: ProgressionUnlock)
signal upgrade_construction_requested(option: BuildOption)
signal tab_closed

var director: TaskDirector
var _order_filter: Callable
var _queued := false
var _selection: TaskBuildOrder
var _bottom_inset := 0.0
var _pan_mode := false
var _showing_advanced := false
var _pending_prices: Dictionary[String, int] = {}
@onready var _requests: HBoxContainer = %Requests
@onready var _waiting: Label = %Waiting
@onready var _categories: PanelContainer = %Categories
@onready var _category: Button = %Category
@onready var _advanced: Button = %AdvancedRequests
@onready var _strip: PanelContainer = %TaskStrip
@onready var _scroll: ScrollContainer = %Scroll
@onready var _upgrades: Button = %Upgrades
@onready var _progression_panel: ProgressionPanel = %ProgressionPanel

func _ready() -> void:
	%CategoryHeader.collapsed_changed.connect(func(_collapsed: bool): _layout_windows())
	%StripHeader.collapsed_changed.connect(func(_collapsed: bool): _layout_windows())
	for tab: Button in [_category, _advanced, _upgrades]:
		tab.pressed.connect(AppSettings.play_click)
		tab.toggled.connect(_toggle_tab.bind(tab))
	_category.visible = director.presents_orders()
	if director.has_parallel_orders():
		_category.text = "ui.window.requests_i"
		_advanced.show()
	var progression := director.world.progression
	if progression != null:
		_upgrades.show()
		_progression_panel.configure(progression, director.world.art)
		_progression_panel.buy_requested.connect(progression.try_buy)
		_progression_panel.construction_requested.connect(upgrade_construction_requested.emit)
		_progression_panel.info_requested.connect(upgrade_info_requested.emit)
		_progression_panel.minimum_size_changed.connect(_layout_windows.call_deferred)
		progression.changed.connect(_refresh_upgrades)
	_categories.minimum_size_changed.connect(_layout_windows.call_deferred)
	_strip.minimum_size_changed.connect(_layout_windows.call_deferred)
	_requests.minimum_size_changed.connect(_layout_windows.call_deferred)
	AppSettings.language_changed.connect(_queue_refresh)
	AppSettings.text_size_changed.connect(_queue_refresh)
	director.changed.connect(_queue_refresh)
	%DeliverPlanks.pressed.connect(AppSettings.play_click)
	%DeliverPlanks.pressed.connect(func(): director.deliver_planks())
	director.world.inventory.changed.connect(_refresh_prices)
	director.world.prices.changed.connect(_refresh_prices)
	director.world.match_controller.time_changed.connect(_on_time_changed)
	director.world.match_controller.completed.connect(func(_summary: MatchSummary): _refresh_upgrades())
	_refresh()

func dock_above(bottom_bar_height: float) -> void:
	_bottom_inset = bottom_bar_height
	_layout_windows()

func visible_bounds() -> Array[Rect2]:
	var bounds: Array[Rect2] = []
	for window in [_categories, _strip, _progression_panel]:
		if window.is_visible_in_tree():
			bounds.append(window.get_global_rect())
	return bounds

func set_pan_mode(enabled: bool) -> void:
	_pan_mode = enabled
	_update_strip_visibility()

func show_basic_orders() -> void:
	_category.button_pressed = true

func _toggle_tab(pressed: bool, tab: Button) -> void:
	if pressed:
		for other: Button in [_category, _advanced, _upgrades]:
			if other != tab:
				other.set_pressed_no_signal(false)
	var advanced := _advanced.button_pressed and director.advanced_orders_unlocked()
	if advanced != _showing_advanced:
		_showing_advanced = advanced
		_refresh()
		tab_closed.emit()
	_update_strip_visibility()

func _update_strip_visibility() -> void:
	var was_open := _strip.visible
	var upgrades_were_open := _progression_panel.visible
	_strip.visible = (_category.button_pressed or _showing_advanced) and not _pan_mode
	_progression_panel.visible = _upgrades.button_pressed and not _pan_mode
	_refresh_upgrades()
	if (was_open and not _strip.visible) or (upgrades_were_open and not _progression_panel.visible):
		tab_closed.emit()
	_layout_windows()

func _layout_windows() -> void:
	var viewport := get_viewport_rect().size
	var margin := PRESENTATION.dock_clearance
	var bottom := viewport.y - _bottom_inset - margin
	_categories.reset_size()
	%CategoryHeader.place(Vector2(margin, bottom - _categories.size.y))
	var left := _categories.position.x + _categories.size.x + margin
	var available_width := maxf(0.0, viewport.x - left - margin)
	var frame := _strip.get_theme_stylebox(&"panel").get_minimum_size()
	var header_height: float = %StripHeader.get_combined_minimum_size().y
	var content := _requests.get_combined_minimum_size() + frame
	if %StripHeader.collapsed:
		content.y = header_height + frame.y
	else:
		content.y += header_height + %StripHeader.get_parent().get_theme_constant(&"separation")
		if content.x > available_width:
			content.y += _scroll.get_h_scroll_bar().get_combined_minimum_size().y
	_strip.size = Vector2(minf(content.x, available_width), content.y)
	%StripHeader.place(Vector2(left, bottom - _strip.size.y))
	if _progression_panel.visible:
		_progression_panel.reset_size()
		_progression_panel.position = Vector2(
			maxf(margin, minf(left, viewport.x - margin - _progression_panel.size.x)),
			maxf(margin, bottom - _progression_panel.size.y))

func _queue_refresh() -> void:
	if _queued:
		return
	_queued = true
	_refresh.call_deferred()

func set_selection(order: TaskBuildOrder) -> void:
	_selection = order
	for request: TaskRequest in _requests.get_children():
		request.set_selection(order)

func set_order_filter(filter: Callable) -> void:
	_order_filter = filter
	_queue_refresh()

func _refresh() -> void:
	_queued = false
	if _selection != null and not director.slots.has(_selection.task):
		_selection = null
	var scroll_position := _scroll.scroll_horizontal
	for child in _requests.get_children():
		_requests.remove_child(child)
		child.queue_free()
	%Heading.text = tr("ui.task.level_progress") % [director.level, director.closed, director.required_completions()]
	if director.has_parallel_orders():
		_advanced.disabled = not director.advanced_orders_unlocked()
		_advanced.tooltip_text = tr("ui.task.advanced_unlock") % director.required_completions() if _advanced.disabled else ""
		%Heading.visible = _advanced.disabled
	var next_blueprints := PackedStringArray()
	if director.world.endless and director.level < director.deck.stages.size():
		for option in director.deck.stages[director.level].endless_blueprints:
			next_blueprints.append(tr(option.display_name))
	%Heading.tooltip_text = tr("ui.task.unlocks") % ", ".join(next_blueprints) if not next_blueprints.is_empty() else ""
	for index in director.slots.size():
		var task := director.slots[index]
		if task == null or director.is_advanced_order(task) != _showing_advanced:
			continue
		if _order_filter.is_valid() and not task.request_variants().any(
				func(variant: TaskVariant): return variant != null and _order_filter.call(task.id, variant.id)):
			continue
		var request: TaskRequest = REQUEST.instantiate()
		_requests.add_child(request)
		request.configure(director, task, index + 1, _order_filter)
		request.refresh_prices(_pending_prices)
		request.set_selection(_selection)
		request.order_requested.connect(order_requested.emit)
		request.info_requested.connect(info_requested.emit)
	_scroll.set_deferred("scroll_horizontal", scroll_position)
	%Message.text = director.display_message()
	%Message.visible = not %Message.text.is_empty()
	_update_waiting()
	_refresh_plank_order()
	_refresh_upgrades()
	_layout_windows()

func _refresh_plank_order() -> void:
	%DeliverPlanks.visible = director.plank_order_offered and not director.plank_order_completed
	if %DeliverPlanks.visible:
		%DeliverPlanks.text = tr("ui.task.deliver_planks") % director.world.progression.rules.plank_delivery.amount
		%DeliverPlanks.disabled = not director.can_deliver_planks()

func _refresh_upgrades() -> void:
	if _progression_panel.visible:
		_progression_panel.refresh(_pending_prices)

func _refresh_prices() -> void:
	_refresh_upgrades()
	_refresh_plank_order()
	for request: TaskRequest in _requests.get_children():
		request.refresh_prices(_pending_prices)
	_update_waiting()

func set_pending_prices(pending: Dictionary[String, int]) -> void:
	_pending_prices = pending
	_refresh_prices()

func _on_time_changed(_seconds: int) -> void:
	_refresh_upgrades()
	_refresh_plank_order()
	for request: TaskRequest in _requests.get_children():
		request.refresh_availability(director)
	_update_waiting()

func _update_waiting() -> void:
	var missing := 0
	var occupied := 0
	for ant in director.world.population.residents():
		if ant.status != AntAgent.Status.HOME: continue
		if ant.waiting_reason == WorkPlan.WaitReason.MISSING_INPUTS: missing += 1
		elif ant.waiting_reason == WorkPlan.WaitReason.SLOTS_FULL: occupied += 1
	if is_instance_valid(_waiting):
		_waiting.text = tr("ui.task.waiting") % [occupied, missing]
		_waiting.visible = occupied > 0 or missing > 0
