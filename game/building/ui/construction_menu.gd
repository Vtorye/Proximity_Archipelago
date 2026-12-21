class_name ConstructionMenu
extends MenuBase

const PRESENTATION: UiPresentation = preload("res://game/ui/ui_presentation.tres")
const CARD: PackedScene = preload("res://game/building/ui/construction_card.tscn")
const ALL_CATEGORY := "ui.construction.category.all"
const FEAST_CATEGORY := "ui.construction.category.feast"

## Construction editor. The draft owns edits; the controller commits the final plan.
signal map_inspection_requested(cell: Vector2i)
signal pan_mode_changed(enabled: bool)
signal restricted_action(reason: StringName)
signal placement_drafted
signal demolition_rejected(cell: Vector2i, code: PlacementCheck.Code)
signal draft_pricing_changed(pending: Dictionary[String, int])
signal suspend_requested
signal catalog_chosen
signal category_chosen(category: String)
var order: TaskBuildOrder
@export var preview_scene: PackedScene

var context: ConstructionContext
var draft := BuildDraft.new()
var controls: Dictionary[StringName, Button] = {}
@onready var panel: PanelContainer = %Panel
@onready var picker: PanelContainer = %Picker
@onready var buildings_panel: PanelContainer = %BuildingsPanel
@onready var description_panel: BuildDetailsPanel = %DescriptionPanel
@onready var _building_scroll: ScrollContainer = %Buildings
@onready var _choices: HBoxContainer = %Choices
@onready var _feast_order: OptionButton = %FeastOrder
@onready var _category_scroll: ScrollContainer = %CategoryScroll
@onready var _category_list: VBoxContainer = %CategoryList
@onready var _cost: RichTextLabel = %Cost
@onready var _reward: RichTextLabel = %PlanReward
@onready var _status: Label = %Status
var _preview: BuildPreview
var _selected: BuildOption
var _task_mode := false
var _map_drag := false
var _tool: StringName = &"build"
var _pan_mask := MOUSE_BUTTON_MASK_MIDDLE
@onready var _confirmation: HBoxContainer = %Confirmation
@onready var _confirm_label: Label = %ConfirmLabel
var _painting := false
var _panning := false
var _pan_moved := false
var _last_cell := Vector2i.ZERO
var _has_last := false
var _refresh_queued := false
var _pointer := Vector2.ZERO
var category_buttons: Dictionary[String, Button] = {}
var _palette_options: Array[BuildOption] = []
var _feast_orders: Array[TaskBuildOrder] = []
var _category_for: Dictionary[StringName, String] = {}
var _active_category := ALL_CATEGORY
var _editing := false
var _palette_open := false

var _pricing_cell := TileGrid.NO_CELL
var _bottom_inset := 8.0
var _top_edge := 0.0

func is_palette_open() -> bool:
	return _palette_open

func is_showing_details() -> bool:
	return description_panel.is_visible_in_tree()

func is_picker_open() -> bool:
	return picker.visible

func is_editing() -> bool:
	return _editing

func toggle_picker() -> void:
	picker.visible = not picker.visible
	_update_windows()

func suspend_editing() -> void:
	_panning = false
	_cancel_confirmation()
	_editing = false
	if _map_drag:
		_set_map_drag(false)
	set_palette_visible(false)

func set_palette_visible(shown: bool) -> void:
	_end_stroke()
	_palette_open = shown
	if shown:
		_editing = true
	picker.hide()
	if is_instance_valid(_preview):
		_preview.visible = _editing and visible
	if not shown:
		description_panel.hide()
	_update_windows()

func _update_windows() -> void:
	buildings_panel.visible = _palette_open and not _map_drag and not _task_mode and not category_buttons.is_empty()
	panel.visible = _palette_open and (_task_mode or draft.size() > 0 or _status.visible or _confirmation.visible)
	_layout_windows.call_deferred()

func show_catalog(category: String, selected_id: StringName = &"", select_explicitly := false) -> void:
	if _task_mode:
		_task_mode = false
		_select(null)
		_update_mode()
	set_palette_visible(true)
	_show_category(category if category_buttons.has(category) else ALL_CATEGORY)
	if selected_id == &"demolish":
		if _tool != &"demolish":
			select_demolition()
		return
	var card := controls.get(selected_id) as ConstructionCard
	if card != null and (_selected == null or select_explicitly):
		if not card.visible:
			show_category_for(selected_id)
		_select(card.option)

func select_order(task_order: TaskBuildOrder = null) -> void:
	_task_mode = true
	_select(task_order.variant.building if task_order != null else null, task_order)
	_update_mode()
	set_palette_visible(true)

func _update_mode() -> void:
	_update_category_cards()
	description_panel.hide()
	_update_windows()
	_refresh()

func detach_toolbar() -> void:
	controls[&"apply"].pressed.disconnect(apply_plan)
	controls[&"apply"].pressed.disconnect(AppSettings.play_click)
	controls[&"apply"].disabled = true
	controls[&"undo"].pressed.disconnect(_undo)
	controls[&"undo"].pressed.disconnect(AppSettings.play_click)
	controls[&"undo"].disabled = true
	context.pan_button.pressed.disconnect(AppSettings.play_click)
	context.pan_button.toggled.disconnect(_set_map_drag)
	context.pan_button.set_pressed_no_signal(false)
	context.pan_button.disabled = true

func dock_between(bar_height: float, top_edge: float) -> void:
	_bottom_inset = bar_height + PRESENTATION.dock_clearance
	_top_edge = top_edge + PRESENTATION.dock_clearance
	_layout_windows()

func _layout_windows() -> void:
	if not is_node_ready() or context == null: return
	var viewport: Vector2 = get_viewport_rect().size
	var margin: float = PRESENTATION.dock_clearance
	var bottom: float = viewport.y - _bottom_inset
	if _task_mode:
		if context.task_bounds.is_valid():
			for bounds: Rect2 in context.task_bounds.call():
				bottom = minf(bottom, bounds.position.y - margin)
	var anchor := context.catalog_button.get_global_rect() if is_instance_valid(context.catalog_button) else Rect2(margin, bottom, 0, 0)
	var picker_bottom := anchor.position.y if anchor.has_area() else bottom
	var fixed_height: float = picker.get_combined_minimum_size().y - _category_scroll.get_combined_minimum_size().y
	var available_height: float = maxf(0.0, picker_bottom - _top_edge - fixed_height)
	_category_scroll.custom_minimum_size.y = minf(available_height, _category_list.get_combined_minimum_size().y)
	picker.reset_size()
	picker.position = Vector2(clampf(anchor.position.x, 0.0, maxf(0.0, viewport.x - picker.size.x)), picker_bottom - picker.size.y).round()
	panel.reset_size()
	var frame: Vector2 = buildings_panel.get_theme_stylebox(&"panel").get_minimum_size()
	var content: Vector2 = _choices.get_combined_minimum_size() + frame
	panel.position = Vector2(maxf(margin, viewport.x - panel.size.x - margin), maxf(margin, bottom - panel.size.y)).round()
	var strip_left := maxf(margin, anchor.position.x)
	var strip_right := panel.position.x if panel.visible else viewport.x
	var available_width := maxf(0.0, strip_right - strip_left - margin)
	if content.x > available_width:
		content.y += _building_scroll.get_h_scroll_bar().get_combined_minimum_size().y
	buildings_panel.size = Vector2(minf(content.x, available_width), minf(content.y, maxf(0.0, bottom - _top_edge)))
	var strip_position := Vector2(strip_left, bottom - buildings_panel.size.y)
	buildings_panel.position = strip_position.clamp(Vector2.ZERO, (viewport - buildings_panel.size).max(Vector2.ZERO)).round()
	description_panel.size = Vector2(minf(PRESENTATION.construction_details_width, viewport.x - 2.0 * margin), 0.0)
	description_panel.header.place(Vector2(viewport.x - description_panel.size.x - margin,
		maxf(margin, buildings_panel.position.y - description_panel.size.y - margin)))

func _ready() -> void:
	%PreviewCategory.hide()
	%PreviewCard.hide()
	_pointer = get_viewport().get_mouse_position()
	dismissable = false
	visibility_changed.connect(_on_visibility_changed)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	context = payload as ConstructionContext
	if context == null or not is_instance_valid(context.controller) or not is_instance_valid(context.preview_mount) or preview_scene == null:
		context = null
		close_requested.emit.call_deferred(self)
		return
	draft.controller = context.controller
	var instance: Node = preview_scene.instantiate()
	if not instance is BuildPreview:
		instance.free()
		context = null
		close_requested.emit.call_deferred(self)
		return
	_preview = instance as BuildPreview
	_preview.draft = draft
	_preview.art = context.art
	context.preview_mount.add_child(_preview)
	_preview.hide()
	controls[&"undo"] = context.undo_button
	controls[&"demolish"] = %Demolish
	controls[&"apply"] = context.apply_button
	controls[&"cancel"] = %Cancel
	controls[&"move"] = context.pan_button
	context.pan_button.disabled = false
	for action in [&"undo", &"apply", &"cancel", &"demolish", &"move"]:
		controls[action].pressed.connect(AppSettings.play_click)
	controls[&"undo"].pressed.connect(_undo)
	controls[&"demolish"].pressed.connect(select_demolition)
	controls[&"cancel"].pressed.connect(_cancel)
	controls[&"apply"].pressed.connect(apply_plan)
	context.pan_button.toggled.connect(_set_map_drag)
	controls[&"confirm_demolish"] = %Confirm
	%Confirm.pressed.connect(AppSettings.play_click)
	%Confirm.pressed.connect(_commit)
	controls[&"keep_residents"] = %KeepResidents
	%KeepResidents.pressed.connect(AppSettings.play_click)
	%KeepResidents.pressed.connect(_cancel_confirmation)
	_populate_categories()
	_feast_order.item_selected.connect(_select_feast_order)
	if context.tasks != null:
		context.tasks.changed.connect(_queue_refresh)
	_category_list.move_child(%Demolish, -1)
	buildings_panel.hide()
	_layout_windows()
	get_viewport().size_changed.connect(_layout_windows)
	panel.minimum_size_changed.connect(_layout_windows.call_deferred)
	_category_list.minimum_size_changed.connect(_layout_windows.call_deferred)
	_choices.minimum_size_changed.connect(_layout_windows.call_deferred)
	description_panel.minimum_size_changed.connect(_layout_windows.call_deferred)
	draft.changed.connect(_cancel_confirmation)
	if context.controller.prices != null: context.controller.prices.changed.connect(func():
		draft.last_result = PlacementCheck.new()
		_queue_refresh())
	context.controller.inventory.changed.connect(_queue_refresh)
	if not context.controller.registry.removed.is_connected(draft.forget_removal):
		context.controller.registry.removed.connect(draft.forget_removal)
	context.controller.registry.changed.connect(_queue_refresh)
	context.controller.changed.connect(_queue_refresh)
	context.controller.options_changed.connect(_refresh_catalog_options)
	AppSettings.language_changed.connect(_queue_refresh)
	draft.changed.connect(_queue_refresh)
	_refresh()
	default_focus = controls.get(_selected.id) if _selected != null else null

func _available_palette_options() -> Array[BuildOption]:
	return context.controller.options.filter(func(option: BuildOption) -> bool:
		return option != null and option.show_in_palette)

func _refresh_catalog_options() -> void:
	if _palette_options == _available_palette_options():
		return
	if _selected != null and not _task_mode and not context.controller.options.has(_selected):
		_select(null)
	for card_id in _category_for:
		var card := controls[card_id]
		_choices.remove_child(card)
		card.queue_free()
		controls.erase(card_id)
	for category in category_buttons.values():
		_category_list.remove_child(category)
		category.queue_free()
	_category_for.clear()
	category_buttons.clear()
	_populate_categories()
	_category_list.move_child(%Demolish, -1)
	if not category_buttons.has(_active_category):
		_active_category = ALL_CATEGORY
	if category_buttons.has(_active_category):
		category_buttons[_active_category].set_pressed_no_signal(true)
	if _selected != null and order == null and _tool == &"build" and controls.has(_selected.id):
		controls[_selected.id].set_pressed_no_signal(true)
	description_panel.hide()
	_update_category_cards()
	_queue_refresh()

func _populate_categories() -> void:
	_palette_options = _available_palette_options()
	var remaining := _palette_options.duplicate()
	if not remaining.is_empty():
		_add_category(ALL_CATEGORY)
	var catalog: BuildCatalog = context.controller.catalog
	if catalog != null:
		for category in catalog.categories:
			if category == null:
				continue
			var available: Array[BuildOption] = []
			for definition in category.options:
				if definition == null:
					continue
				for option in remaining:
					if option != null and option.id == definition.id:
						available.append(option)
						remaining.erase(option)
						break
			_add_category_options(category.title, available)
	_add_category_options("ui.construction.category.other", remaining)
	if context.tasks != null:
		_add_category(FEAST_CATEGORY)

func _add_category_options(title: String, options: Array[BuildOption]) -> void:
	if options.is_empty():
		return
	_add_category(title)
	for option in options:
		_add_card(option).hide()
		_category_for[option.id] = title

func _add_category(title: String) -> void:
	var category: Button = preload("res://game/ui/components/palette_entry.tscn").instantiate()
	category.text = tr(title)
	category.tooltip_text = tr(title)
	category.toggle_mode = true
	category.pressed.connect(AppSettings.play_click)
	category.pressed.connect(_choose_category.bind(title))
	%CategoryList.add_child(category)
	category_buttons[title] = category

func _add_card(option: BuildOption) -> ConstructionCard:
	var entry: ConstructionCard = CARD.instantiate()
	entry.button_group = %PreviewCard.button_group
	entry.pressed.connect(AppSettings.play_click)
	entry.pressed.connect(_select.bind(option))
	entry.info_requested.connect(_toggle_description)
	_choices.add_child(entry)
	entry.configure(option, context.art)
	if not context.prices_visible:
		entry.get_node("%Cost").hide()
		entry.get_node("%Info").hide()
	controls[option.id] = entry
	return entry

func show_category_for(option_id: StringName) -> void:
	if _category_for.has(option_id):
		_show_category(_category_for[option_id])

func _choose_category(category: String) -> void:
	_activate_catalog()
	_show_category(category)
	category_chosen.emit(category)

func _activate_catalog() -> void:
	if _task_mode:
		_task_mode = false
		_select(null)
		_update_mode()
	set_palette_visible(true)
	catalog_chosen.emit()

func _show_category(category: String) -> void:
	picker.hide()
	_active_category = category
	if category != FEAST_CATEGORY and order != null and order.is_refusal():
		_select(null)
	_building_scroll.scroll_horizontal = 0
	if _map_drag:
		_set_map_drag(false)
	_update_windows()
	description_panel.hide()
	for title in category_buttons:
		category_buttons[title].set_pressed_no_signal(title == category)
	_update_category_cards()
	_layout_windows.call_deferred()

func _update_category_cards() -> void:
	for id in _category_for:
		controls[id].visible = not _task_mode and (_active_category == ALL_CATEGORY or _category_for[id] == _active_category)
	_feast_order.visible = not _task_mode and _active_category == FEAST_CATEGORY
	_refresh_feast_orders()

func _refresh_feast_orders() -> void:
	if context.tasks != null and category_buttons.has(FEAST_CATEGORY):
		var category := category_buttons[FEAST_CATEGORY]
		category.disabled = not context.tasks.can_build_feast()
		category.tooltip_text = tr("ui.construction.feast_unlock") % context.tasks.deck.feast_unlock_tier if not context.tasks.feast_permit and context.tasks.level < context.tasks.deck.feast_unlock_tier else tr("ui.campaign.refusal_detail")
	if not _feast_order.visible:
		return
	_feast_orders = context.tasks.refusal_orders()
	_feast_order.clear()
	_feast_order.add_item(tr("ui.construction.feast_no_orders") if _feast_orders.is_empty() else tr("ui.construction.feast_select"))
	_feast_order.set_item_disabled(0, true)
	_feast_order.disabled = _feast_orders.is_empty()
	_feast_order.tooltip_text = "ui.campaign.refusal_detail"
	_feast_order.select(0)
	for index in _feast_orders.size():
		var refusal := _feast_orders[index]
		var costs := context.controller.price(refusal.variant.building)
		var price := PackedStringArray()
		for cost in costs:
			price.append("%d %s" % [cost.amount, tr(cost.type.display_name)])
		_feast_order.add_item("%s · %s" % [tr(refusal.task.title), " + ".join(price)])
		_feast_order.set_item_disabled(index + 1, not context.controller.inventory.can_afford_all(costs))
		if order != null and order.is_refusal() and order.task == refusal.task:
			_feast_order.select(index + 1)

func _select_feast_order(index: int) -> void:
	if index < 1 or index > _feast_orders.size():
		return
	var refusal := _feast_orders[index - 1]
	if context.tasks.can_place(refusal):
		AppSettings.play_click()
		_select(refusal.variant.building, refusal)

func _toggle_description(option: BuildOption) -> void:
	if not context.prices_visible:
		return
	description_panel.toggle(option, context.controller, _pricing_cell)
	_layout_windows.call_deferred()

func _on_visibility_changed() -> void:
	if is_instance_valid(_preview):
		_preview.visible = visible and _editing
	if not visible and context != null:
		picker.hide()
		_end_stroke()
		_panning = false
		_preview.hovering = false
		_preview.queue_redraw()

func _exit_tree() -> void:
	if is_instance_valid(_preview): _preview.queue_free()

func _select(option: BuildOption, task_order: TaskBuildOrder = null) -> void:
	if option != null and not _tool_allowed(option, task_order):
		var card: Button = controls.get(option.id)
		if card != null:
			card.set_pressed_no_signal(false)
		if _selected != null and controls.has(_selected.id):
			controls[_selected.id].set_pressed_no_signal(true)
		return
	if _map_drag: _set_map_drag(false)
	_end_stroke()
	if order == null and _selected != null and controls.has(_selected.id):
		controls[_selected.id].set_pressed_no_signal(false)
	draft.last_result = PlacementCheck.new()
	_tool = &"build"
	_selected = option
	order = task_order
	_preview.demolishing = false
	if option != null and order == null and controls.has(option.id):
		controls[option.id].set_pressed_no_signal(true)
	_preview.option = option
	_preview.order = order
	_preview.queue_redraw()
	_refresh()

func _set_map_drag(enabled: bool) -> void:
	_end_stroke()
	_panning = false
	context.camera.dragging = false
	_map_drag = enabled
	pan_mode_changed.emit(enabled)
	context.pan_button.set_pressed_no_signal(enabled)
	_update_windows()
	if enabled:
		description_panel.hide()
	_preview.option = _selected if not enabled and _tool == &"build" else null
	_preview.demolishing = not enabled and _tool == &"demolish"
	_refresh()

func select_demolition() -> void:
	if not _tool_allowed(null, null):
		controls[&"demolish"].set_pressed_no_signal(false)
		return
	_activate_catalog()
	if _map_drag: _set_map_drag(false)
	if _tool == &"demolish":
		if _selected != null:
			_select(_selected)
		else:
			_tool = &"build"
			_preview.demolishing = false
			_refresh()
		return
	_end_stroke()
	_tool = &"demolish"
	var selected_card: Button = controls.get(_selected.id) if _selected != null else null
	if selected_card != null: selected_card.set_pressed_no_signal(false)
	_preview.option = null
	_preview.demolishing = true
	_preview.queue_redraw()
	_refresh()

func _tool_allowed(option: BuildOption, task_order: TaskBuildOrder) -> bool:
	if not _tool_available(option, task_order):
		restricted_action.emit(&"action")
		return false
	return true

func _tool_available(option: BuildOption, task_order: TaskBuildOrder = null) -> bool:
	return not context.allow_tool.is_valid() or context.allow_tool.call(option, task_order)

func _cancel_confirmation() -> void:
	if _confirmation != null:
		_confirmation.hide()
		_update_windows()

func _refresh() -> void:
	_refresh_queued = false
	_refresh_feast_orders()
	var pending: Dictionary[String, int] = {}
	if context.controller.prices != null:
		pending = context.controller.prices.pending_after(draft.commands())
	for control in controls.values():
		var card := control as ConstructionCard
		if card != null and card.option != null:
			card.disabled = not _tool_available(card.option)
			card.set_price(context.controller.price(card.option, _pricing_cell, pending))
	draft_pricing_changed.emit(pending)
	var budget: PlacementCheck = draft.budget_check()
	BuildCostText.show_price(_cost, draft.costs(), tr("ui.construction.cost") % [draft.size(), "%s"])
	var orders := draft.task_orders().filter(func(task_order: TaskBuildOrder) -> bool: return not task_order.is_refusal())
	_reward.visible = not orders.is_empty()
	if _reward.visible:
		var rewards: Array[ResourceAmount] = []
		var seconds := 0.0
		for task_order in orders:
			rewards.append_array(task_order.resources())
			seconds += context.tasks.time_reward(task_order) if context.tasks != null else task_order.time_reward()
		BuildCostText.show_reward(_reward, rewards, seconds, tr("ui.construction.plan_reward"))
	_cost.add_theme_color_override("default_color", ColonyStyle.color(&"text") if budget.allowed() else ColonyStyle.color(&"danger"))
	var demolition_available := _tool_available(null)
	%Demolish.visible = context.demolition_unlocked or demolition_available
	%Demolish.disabled = not demolition_available
	controls[&"demolish"].set_pressed_no_signal(_tool == &"demolish")
	controls[&"undo"].disabled = not draft.can_undo()
	controls[&"apply"].disabled = draft.size() == 0 or not budget.allowed()
	var reason: PlacementCheck = budget if not budget.allowed() else draft.last_result
	_status.text = PlacementMessages.text(reason.code)
	_status.visible = not _status.text.is_empty()
	_status.add_theme_color_override("font_color", ColonyStyle.color(&"danger") if not reason.allowed() else ColonyStyle.color(&"muted"))
	if not context.prices_visible:
		_cost.hide()
		_reward.hide()
		_status.hide()
	description_panel.refresh_at(_pricing_cell, pending)
	_preview.queue_redraw()
	_update_windows()

func _queue_refresh() -> void:
	if _refresh_queued: return
	_refresh_queued = true
	_refresh.call_deferred()

func _undo() -> void:
	_end_stroke()
	draft.undo()

func _cancel() -> void:
	_end_stroke()
	draft.clear()
	close_requested.emit(self)

func apply_plan() -> void:
	if not _editing or controls[&"apply"].disabled or _confirmation.visible: return
	_end_stroke()
	var residents: int = draft.residents_to_demolish()
	if residents > 0:
		set_palette_visible(true)
		_confirm_label.text = tr("ui.build.confirm_residents") % residents
		_confirmation.show()
		_update_windows()
		return
	_commit()

func _commit() -> void:
	if draft.commit():
		close_requested.emit(self)
	else:
		set_palette_visible(true)
		_refresh()

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or context == null: return
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		_pointer = event.position
		if picker.visible and not _over_picker(_pointer):
			picker.hide()
			_update_windows()
	if not is_editing():
		if picker.visible and event.is_action_pressed(&"ui_cancel"):
			picker.hide()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.physical_keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed(&"undo_construction"):
		_undo()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"commit_construction") and not _confirmation.visible and not controls[&"apply"].disabled:
		AppSettings.play_click()
		apply_plan()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"ui_cancel"):
		suspend_requested.emit()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and not event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_end_stroke()
			if _panning and _pan_mask == MOUSE_BUTTON_MASK_LEFT and not _pan_moved and _point_allowed(event.position):
				_panning = false
				map_inspection_requested.emit(_cell(event.position))
				get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = false
		if (event.button_mask & _pan_mask) == 0: _panning = false
	elif event is InputEventMouseMotion:
		if _panning:
			if event.button_mask & _pan_mask:
				_pan_moved = _pan_moved or not event.relative.is_zero_approx()
				context.camera.pan(event.relative)
			else:
				_panning = false
			get_viewport().set_input_as_handled()
		elif _painting:
			if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
				_paint_to(event.position)
			else:
				_end_stroke()
			get_viewport().set_input_as_handled()
		_update_hover(event.position)

func _unhandled_input(event: InputEvent) -> void:
	if not visible or not _editing: return
	if event is InputEventMouseButton and event.pressed and _point_allowed(event.position):
		if event.button_index == MOUSE_BUTTON_LEFT and _map_drag:
			_end_stroke()
			_panning = true
			_pan_mask = MOUSE_BUTTON_MASK_LEFT
			_pan_moved = false
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			draft.begin_stroke()
			_painting = true
			_has_last = false
			_paint_to(event.position)
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_MIDDLE:
			_end_stroke()
			_panning = true
			_pan_mask = MOUSE_BUTTON_MASK_MIDDLE
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_end_stroke()
			draft.begin_stroke()
			var cell: Vector2i = _cell(event.position)
			var removed: bool = draft.remove_last(cell)
			draft.end_stroke()
			if not removed:
				map_inspection_requested.emit(cell)
			_refresh()
			get_viewport().set_input_as_handled()
		elif event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_end_stroke()
			context.camera.set_level(context.camera.level + (1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1))
			get_viewport().set_input_as_handled()

func _point_allowed(point: Vector2) -> bool:
	if not get_viewport_rect().has_point(point):
		return false
	for window: Control in [picker, panel, buildings_panel, description_panel]:
		if window.is_visible_in_tree() and window.get_global_rect().has_point(point):
			return false
	for obstacle: Rect2 in context.obstacles.call():
		if obstacle.has_point(point): return false
	return true

func visible_bounds() -> Array[Rect2]:
	var bounds: Array[Rect2] = []
	for window: Control in [picker, panel, buildings_panel, description_panel]:
		if window.is_visible_in_tree():
			bounds.append(window.get_global_rect())
	return bounds

func _over_picker(point: Vector2) -> bool:
	var area := picker.get_global_rect()
	if is_instance_valid(context.catalog_button):
		area = area.merge(context.catalog_button.get_global_rect())
	return area.has_point(point)

func _cell(point: Vector2) -> Vector2i:
	var map: TileMapLayer = context.controller.map
	return map.local_to_map(map.get_global_transform_with_canvas().affine_inverse() * point)

func _paint_to(point: Vector2) -> void:
	if not _point_allowed(point):
		_has_last = false
		return
	var target: Vector2i = _cell(point)
	if _has_last:
		var distance: Vector2i = (target - _last_cell).abs()
		var steps: int = maxi(distance.x, distance.y)
		var previous: Vector2i = _last_cell
		for index in range(1, steps + 1):
			var cell: Vector2i = Vector2i(Vector2(_last_cell).lerp(Vector2(target), float(index) / steps).round())
			if cell.x != previous.x and cell.y != previous.y:
				_paint_cell(Vector2i(cell.x, previous.y))
			_paint_cell(cell)
			previous = cell
	else:
		_paint_cell(target)
	_last_cell = target
	_has_last = true
	_refresh()

func _paint_cell(cell: Vector2i) -> void:
	if _tool == &"demolish":
		if not draft.demolish(cell):
			demolition_rejected.emit(cell, draft.last_result.code)
	elif _tool == &"build" and _selected != null:
		if draft.paint(_selected, cell, order):
			placement_drafted.emit()
		elif draft.last_result.code == PlacementCheck.Code.TUTORIAL_RESTRICTED:
			restricted_action.emit(&"cell")

func _end_stroke() -> void:
	_painting = false
	_has_last = false
	draft.end_stroke()
	if _cost != null: _refresh()

func _update_hover(point: Vector2) -> void:
	var hovering: bool = _point_allowed(point)
	var cell: Vector2i = _cell(point)
	if _preview.hovering != hovering or _preview.hover != cell:
		_preview.hovering = hovering
		_preview.hover = cell
		if hovering:
			_pricing_cell = cell
		_queue_refresh()
		_preview.queue_redraw()

func _process(delta: float) -> void:
	if not is_visible_in_tree() or context == null or not _editing: return
	if not _painting:
		context.camera.pan_from_input(delta)
	_update_hover(_pointer)

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if is_instance_valid(picker):
			picker.hide()
		_end_stroke()
		_panning = false
