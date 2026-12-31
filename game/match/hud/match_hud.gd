class_name MatchHud
extends Control

@export_group("Tutorial Hints")
@export var control_highlight := Color(1.5, 1.25, 0.55)
@export_range(0.1, 2.0, 0.05) var highlight_seconds := 0.45

const PRESENTATION: UiPresentation = preload("res://game/ui/ui_presentation.tres")
const ResourceChip = preload("res://game/match/hud/hud_resource_chip.gd")
signal nest_selected(nest: StockDepot)
signal settings_requested
signal pause_requested
signal speed_requested(multiplier: float)
signal navigation_requested
signal construction_requested
signal construction_hovered
signal order_requested(task_id: StringName, variant_id: StringName)
signal tribute_orders_requested
signal upgrade_construction_requested(option: BuildOption)
signal section_requested(section: StringName)
signal construction_bounds_changed
signal zoom_in_requested
signal zoom_out_requested
var world: World
var controls: Dictionary[StringName, Button] = {}
var stock_chips: Dictionary[StringName, ResourceChip] = {}
var progress: Dictionary[StringName, HudResourceGoal] = {}
@onready var _timer: Label = %Timer
@onready var colony_summary: ColonySummary = %ColonySummary
@onready var _zoom: Label = %Zoom
@onready var _toast: Label = %Toast
var _toast_time := 0.0
var _economy_visible := true
var _colony_preview := false
var _highlighted_control: StringName
var _highlight_tween: Tween
@onready var _warning: Label = %Warning
@onready var _waiting: Label = %Waiting
var _camera_settings: CameraSettings = preload("res://game/ui/map/default_camera.tres")
var _zoom_level := _camera_settings.clamp_level(_camera_settings.initial_level)
var _active_section: StringName
var _navigation_mode := 0
var _saved_plan_size := 0
var _navigation_theme: Theme
@onready var _objectives: PanelContainer = %Objectives
var navigation: NavigationOverlay
@onready var navigation_panel: NavigationPanel = %NavigationPanel
var task_panel: TaskPanel
@onready var _bottom: PanelContainer = %Bottom
@onready var _task_details: BuildDetailsPanel = %TaskDetails

func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_instance_valid(_toast) and theme != _navigation_theme:
		_refresh_navigation_theme.call_deferred()

func configure(session: World, routes: NavigationOverlay, camera: WorldCamera) -> void:
	_camera_settings = camera.settings
	_zoom_level = camera.level
	world = session
	navigation = routes
	if is_node_ready():
		_build_hud()

func _ready() -> void:
	_task_details.minimum_size_changed.connect(_fit_task_details.call_deferred)
	for control: Control in [colony_summary, %Routes, %Pause, %Build, %ColonyTab, %TasksTab,
			%TalkTab, %ZoomOut, %Zoom, %ZoomIn]:
		_update_reserved_slot(control)
		control.minimum_size_changed.connect(_update_reserved_slot.bind(control))
	if world != null:
		_build_hud()

func _update_reserved_slot(control: Control) -> void:
	var slot := control.get_parent() as MarginContainer
	slot.custom_minimum_size = control.get_combined_minimum_size()

func _build_hud() -> void:
	colony_summary.configure(world)
	colony_summary.nest_selected.connect(nest_selected.emit)
	colony_summary.expanded_changed.connect(_on_colony_expanded)
	for currency in world.inventory.registered_types():
		if not currency.is_currency:
			continue
		var chip: ResourceChip = preload("res://game/match/hud/hud_resource_chip.tscn").instantiate()
		chip.configure(currency)
		stock_chips[currency.id] = chip
		colony_summary.add_currency_chip(chip)
	var goals: VBoxContainer = %Goals
	%GoalTitle.text = tr("ui.hud.goal") % world.match_controller.target_amount
	for type in world.match_controller.tracked_types:
		var line: HudResourceGoal = preload("res://game/match/hud/hud_resource_goal.tscn").instantiate()
		line.configure(type, world.match_controller.target_amount)
		progress[type.id] = line
		goals.add_child(line)
		goals.move_child(line, progress.size())
	_toast.add_theme_stylebox_override("normal", theme.get_stylebox("panel", "PanelContainer"))
	controls[&"routes"] = %Routes
	%Routes.pressed.connect(AppSettings.play_click)
	%Routes.pressed.connect(func(): navigation_requested.emit())
	controls[&"pause"] = %Pause
	%Pause.pressed.connect(AppSettings.play_click)
	%Pause.pressed.connect(func(): pause_requested.emit())
	%SpeedNormal.pressed.connect(speed_requested.emit.bind(1.0))
	%SpeedFast.pressed.connect(speed_requested.emit.bind(2.0))
	%SpeedFastest.pressed.connect(speed_requested.emit.bind(4.0))
	for button: Button in [%SpeedNormal, %SpeedFast, %SpeedFastest]:
		button.pressed.connect(AppSettings.play_click)
	PauseController.pause_changed.connect(_refresh_pause_indicator)
	_refresh_pause_indicator(get_tree().paused)
	controls[&"settings"] = %Settings
	%Settings.pressed.connect(AppSettings.play_click)
	%Settings.pressed.connect(func(): settings_requested.emit())
	controls[&"build"] = %Build
	%Build.pressed.connect(AppSettings.play_click)
	%Build.pressed.connect(func(): construction_requested.emit())
	%Build.mouse_entered.connect(construction_hovered.emit)
	%ColonyTab.pressed.connect(AppSettings.play_click)
	%ColonyTab.pressed.connect(func(): section_requested.emit(&"colony"))
	%TasksTab.pressed.connect(AppSettings.play_click)
	controls[&"tasks"] = %TasksTab
	%TasksTab.pressed.connect(func(): section_requested.emit(&"tasks"))
	controls[&"talk"] = %TalkTab
	%TalkTab.pressed.connect(AppSettings.play_click)
	%TalkTab.pressed.connect(func(): section_requested.emit(&"talk"))
	_bottom.resized.connect(construction_bounds_changed.emit)
	_bottom.visibility_changed.connect(construction_bounds_changed.emit.call_deferred)
	colony_summary.resized.connect(construction_bounds_changed.emit)
	controls[&"zoom_out"] = %ZoomOut
	%ZoomOut.pressed.connect(AppSettings.play_click)
	%ZoomOut.pressed.connect(func(): zoom_out_requested.emit())
	controls[&"zoom_in"] = %ZoomIn
	%ZoomIn.pressed.connect(AppSettings.play_click)
	%ZoomIn.pressed.connect(func(): zoom_in_requested.emit())
	world.inventory.changed.connect(refresh)
	world.population.changed.connect(refresh)
	world.match_controller.time_changed.connect(_on_time_changed)
	%DayDial.configure(world.day_night_cycle)
	world.day_night_cycle.calendar_changed.connect(_refresh_calendar)
	if world.match_controller.tribute_enabled:
		%Tribute.show()
		%Tribute.pressed.connect(AppSettings.play_click)
		%Tribute.pressed.connect(tribute_orders_requested.emit)
		world.match_controller.tribute_paid.connect(_on_tribute_paid)
		world.inventory.changed.connect(_refresh_tribute)
	_refresh_calendar()
	if world.campaign_island != null and world.campaign_island.timed:
		world.tasks.changed.connect(func(): set_countdown_visible(not world.tasks.campaign_done))
	if world.tasks != null:
		_objectives.hide()
		task_panel = preload("res://game/tasks/ui/task_panel.tscn").instantiate()
		task_panel.director = world.tasks
		add_child(task_panel)
		task_panel.order_requested.connect(_request_task_order)
		task_panel.upgrade_construction_requested.connect(upgrade_construction_requested.emit)
		task_panel.info_requested.connect(_show_task_details)
		task_panel.upgrade_info_requested.connect(func(unlock: ProgressionUnlock): _show_task_details(unlock.option, unlock))
		task_panel.tab_closed.connect(_task_details.hide)
		construction_bounds_changed.connect(_layout_task_panel)
		get_viewport().size_changed.connect(_layout_task_panel)
		_layout_task_panel.call_deferred()
	if navigation != null:
		navigation_panel.configure(navigation)
	if world.combat != null:
		%WaveTimer.show()
		world.combat.changed.connect(_refresh_wave_timer)
		if world.combat.spawner.uses_calendar():
			world.combat.spawner.wave_started.connect(_on_wave_started)
	AppSettings.language_changed.connect(_refresh_localized_labels)
	set_section(&"")
	refresh()
	_on_time_changed(ceili(world.match_controller.starting_duration()))
	set_zoom(_zoom_level)
	set_navigation_mode(0)

func refresh() -> void:
	for type in world.inventory.registered_types():
		if stock_chips.has(type.id):
			stock_chips[type.id].set_display_amount(world.inventory.display_amount(type, world.inventory.quantity(type)))
		if progress.has(type.id):
			progress[type.id].set_amount(world.inventory.quantity(type))
	var agents: Array[AntAgent] = world.population.residents()
	var busy := 0
	var unsafe_work := 0
	var missing_inputs := 0
	var storage_full := 0
	for ant in agents:
		if ant.status != AntAgent.Status.HOME and not ant.is_wandering_for_work(): continue
		if ant.waiting_reason == WorkPlan.WaitReason.SLOTS_FULL: busy += 1
		elif ant.waiting_reason == WorkPlan.WaitReason.NO_SAFE_WORK: unsafe_work += 1
		elif ant.waiting_reason == WorkPlan.WaitReason.MISSING_INPUTS: missing_inputs += 1
		elif ant.waiting_reason == WorkPlan.WaitReason.STORAGE_FULL: storage_full += 1
	_waiting.text = tr("ui.hud.waiting") % busy if busy > 0 else ""
	if unsafe_work > 0:
		_waiting.text += ("\n" if busy > 0 else "") + tr("ui.hud.no_safe_work") % unsafe_work
	if missing_inputs > 0:
		_waiting.text += ("\n" if not _waiting.text.is_empty() else "") + tr("ui.hud.missing_inputs") % missing_inputs
	if storage_full > 0:
		_waiting.text += ("\n" if not _waiting.text.is_empty() else "") + tr("ui.hud.storage_full") % storage_full
	_waiting.visible = _economy_visible and (busy > 0 or unsafe_work > 0 or missing_inputs > 0 or storage_full > 0)
	var food: ResourceType = world.inventory.type_by_id(&"food")
	_warning.text = "ui.hud.need_food" if world.inventory.available(food) < PRESENTATION.low_food_threshold else ""

func _refresh_localized_labels() -> void:
	_refresh_saved_plan()
	_refresh_calendar()
	%GoalTitle.text = tr("ui.hud.goal") % world.match_controller.target_amount
	_on_time_changed(ceili(world.match_controller.time_remaining))
	refresh()

func _refresh_calendar() -> void:
	var cycle := world.day_night_cycle
	var phases := ["ui.hud.morning", "ui.hud.noon", "ui.hud.evening", "ui.hud.night", "ui.hud.predawn"]
	%Calendar.text = tr("ui.hud.calendar") % [cycle.day_number, tr(phases[cycle.phase])]
	_refresh_tribute()
	if world.combat != null:
		_refresh_wave_timer()

func _refresh_tribute() -> void:
	var controller := world.match_controller
	if not controller.tribute_enabled:
		return
	var day := controller.tribute_due_day
	var balance := controller.tribute_balance()
	var amount := controller.tribute_amount
	var days_left := maxi(0, day - world.day_night_cycle.day_number)
	var deadline := tr("ui.tribute.days") % days_left
	if days_left == 1:
		deadline = tr("ui.tribute.one_day")
	elif days_left == 0:
		deadline = tr("ui.tribute.today")
	%Tribute.text = tr("ui.tribute.due") % [balance, amount, deadline]
	var details := tr("ui.tribute.bill") % [day, amount, balance]
	if balance < amount:
		details += "\n" + tr("ui.tribute.short") % (amount - balance)
	details += "\n" + tr("ui.tribute.next") % [controller.following_tribute_day(), controller.following_tribute_amount()]
	%Tribute.tooltip_text = details + "\n" + tr("ui.tribute.requests")
	%Tribute.add_theme_color_override("font_color", ColonyStyle.color(&"danger" if days_left <= 1 and balance < amount else &"accent"))

func _on_tribute_paid(amount: int) -> void:
	var controller := world.match_controller
	toast(tr("ui.tribute.paid") % [amount, controller.tribute_due_day, controller.tribute_amount])

func _refresh_wave_timer() -> void:
	var spawner := world.combat.spawner
	if spawner.uses_calendar():
		var tonight := spawner.next_wave_day == world.day_night_cycle.day_number
		%WaveTimer.text = tr("ui.hud.wave_tonight") if tonight else tr("ui.hud.wave_night") % spawner.next_wave_day
		%WaveTimer.add_theme_color_override("font_color", ColonyStyle.color(&"danger" if tonight else &"text"))
		return
	if %WaveRefresh.is_stopped():
		%WaveRefresh.start()
	%WaveTimer.remove_theme_color_override("font_color")
	var seconds: int = ceili(maxf(0, spawner.remaining))
	%WaveTimer.text = tr("ui.hud.wave_timer") % [seconds / 60, seconds % 60]

func _on_wave_started() -> void:
	var spawner := world.combat.spawner
	if spawner.uses_calendar():
		toast(tr("ui.hud.wave_started") % spawner.number, true)

func _on_wave_refresh_timeout() -> void:
	if is_instance_valid(world) and world.combat != null and world.combat.running():
		_refresh_wave_timer()

func _on_time_changed(seconds: int) -> void:
	_refresh_tribute()
	_timer.text = tr("ui.hud.match_timer") % [seconds / 60, seconds % 60]
	_timer.add_theme_color_override("font_color", ColonyStyle.color(&"danger") if seconds <= PRESENTATION.timer_warning_seconds else ColonyStyle.color(&"accent"))

func set_tutorial_controls(chapter: FirstChapter) -> void:
	%Pause.visible = chapter.shows_control(&"pause")
	%SpeedControls.visible = %Pause.visible
	%Routes.visible = chapter.shows_control(&"routes")
	%TasksTab.visible = chapter.shows_control(&"tasks")
	%MatchControls.self_modulate.a = 1.0 if %Routes.visible or %Pause.visible else 0.0
	%Zoom.visible = chapter.shows_control(&"zoom")
	%ZoomIn.visible = %Zoom.visible
	%ZoomOut.visible = %Zoom.visible
	%ColonyTab.visible = chapter.shows_control(&"colony")
	_refresh_colony_panel()
	%TalkTab.visible = chapter.shows_control(&"talk")
	%Build.visible = chapter.shows_control(&"build")
	_refresh_bottom_visibility()

func set_construction_controls_visible(enabled: bool) -> void:
	if %DraftToolbar.visible != enabled:
		%DraftToolbar.visible = enabled
		_refresh_bottom_visibility()

func _refresh_bottom_visibility() -> void:
	_bottom.visible = %Build.visible or %DraftToolbar.visible or %ColonyTab.visible or %TasksTab.visible or %TalkTab.visible or %Zoom.visible

func set_saved_plan_size(count: int) -> void:
	if _saved_plan_size == count:
		return
	_saved_plan_size = count
	_refresh_saved_plan()

func _refresh_saved_plan() -> void:
	%SavedPlan.visible = _saved_plan_size > 0
	if _saved_plan_size > 0:
		%SavedPlanLabel.text = tr("ui.hud.saved_plan_one") if _saved_plan_size == 1 else tr("ui.hud.saved_plan_many") % _saved_plan_size

func set_countdown_visible(enabled: bool) -> void:
	_timer.visible = enabled

func highlight_control(id: StringName) -> void:
	if _highlighted_control == id:
		return
	if _highlight_tween != null and _highlight_tween.is_valid():
		_highlight_tween.kill()
	if controls.has(_highlighted_control):
		controls[_highlighted_control].self_modulate = Color.WHITE
	_highlighted_control = id
	if controls.has(id):
		var button := controls[id]
		_highlight_tween = create_tween().set_loops()
		_highlight_tween.tween_property(button, "self_modulate", control_highlight, highlight_seconds)
		_highlight_tween.tween_property(button, "self_modulate", Color.WHITE, highlight_seconds)

func set_economy_visible(enabled: bool) -> void:
	_economy_visible = enabled
	colony_summary.set_totals_visible(enabled)
	_refresh_colony_panel()
	_warning.visible = enabled
	_waiting.visible = enabled

func set_colony_preview(enabled: bool) -> void:
	if _colony_preview != enabled:
		_colony_preview = enabled
		_refresh_colony_panel()

func _refresh_colony_panel() -> void:
	colony_summary.visible = %ColonyTab.visible or _colony_preview
	colony_summary.set_expanded(_active_section == &"colony" or _colony_preview)
	%MatchStatus.visible = _economy_visible and %ColonyTab.visible

func set_zoom(value: int) -> void:
	_zoom_level = value
	_zoom.text = "%sx" % str(_camera_settings.zoom_at(value))
	controls[&"zoom_in"].disabled = value >= _camera_settings.maximum_level()
	controls[&"zoom_out"].disabled = value <= _camera_settings.minimum_level

func _refresh_pause_indicator(paused: bool) -> void:
	var manual: bool = PauseController.is_manually_paused()
	%Pause.icon = preload("res://graphics/ui/icons/resume.svg") if manual else preload("res://graphics/ui/icons/pause.svg")
	%Pause.tooltip_text = "ui.hud.unpause" if manual else "ui.hud.pause"
	%Pause.disabled = paused and not manual
	for button: Button in [%SpeedNormal, %SpeedFast, %SpeedFastest]:
		button.disabled = %Pause.disabled

func build_obstacles() -> Array[Rect2]:
	var result: Array[Rect2] = []
	if %MatchStatus.visible:
		result.append(%MatchStatus.get_global_rect())
	result.append(%MatchControls.get_global_rect())
	if _bottom.visible:
		result.append(_bottom.get_global_rect())
	if task_panel != null:
		result.append_array(task_panel.visible_bounds())
	elif _objectives.is_visible_in_tree():
		result.append(_objectives.get_global_rect())
	if _task_details.is_visible_in_tree():
		result.append(_task_details.get_global_rect())
	if colony_summary.is_visible_in_tree():
		result.append(colony_summary.get_global_rect())
	if navigation_panel != null and navigation_panel.is_visible_in_tree() and navigation_panel.mouse_filter == Control.MOUSE_FILTER_STOP:
		result.append(navigation_panel.get_global_rect())
	return result

func lock_zoom(locked: bool) -> void:
	_toast.visible = _toast_time > 0.0 and not locked
	controls[&"zoom_in"].disabled = locked or _zoom_level >= _camera_settings.maximum_level()
	controls[&"zoom_out"].disabled = locked or _zoom_level <= _camera_settings.minimum_level

func toast(message: String, danger: bool = false) -> void:
	_toast.text = message
	_toast.add_theme_color_override("font_color", ColonyStyle.color(&"danger") if danger else ColonyStyle.color(&"text"))
	_toast_time = PRESENTATION.toast_duration
	_toast.show()

func construction_undo_button() -> Button:
	return %Undo

func construction_apply_button() -> Button:
	return %Apply

func construction_pan_button() -> Button:
	return %Move

func bottom_bar_height() -> float:
	return _bottom.size.y if _bottom.visible else 0.0

func colony_panel_bottom() -> float:
	return colony_summary.get_global_rect().end.y

func set_section(section: StringName) -> void:
	_active_section = section
	%Build.set_pressed_no_signal(section == &"build")
	%ColonyTab.set_pressed_no_signal(section == &"colony")
	%TasksTab.set_pressed_no_signal(section == &"tasks")
	%TalkTab.set_pressed_no_signal(section == &"talk")
	_refresh_colony_panel()
	var goals_panel: Control = task_panel if task_panel != null else _objectives
	goals_panel.visible = section == &"tasks"
	if section != &"tasks":
		_task_details.hide()
		set_task_selection(null)
	_toast.hide()

func set_task_selection(order: TaskBuildOrder) -> void:
	if task_panel != null:
		task_panel.set_selection(order)

func set_draft_prices(pending: Dictionary[String, int]) -> void:
	if task_panel != null:
		task_panel.set_pending_prices(pending)
	_task_details.refresh_at(TileGrid.NO_CELL, pending)

func set_task_pan_mode(enabled: bool) -> void:
	if task_panel != null:
		task_panel.set_pan_mode(enabled)

func _layout_task_panel() -> void:
	task_panel.dock_above(bottom_bar_height())

func _show_task_details(option: BuildOption, unlock: ProgressionUnlock = null) -> void:
	_task_details.toggle(option, world.build_controller, TileGrid.NO_CELL, unlock, world.match_controller.countdown_enabled)
	if _task_details.visible:
		_task_details.move_to_front()
		_fit_task_details.call_deferred()

func _fit_task_details() -> void:
	if _task_details.visible:
		_task_details.reset_size()

func _request_task_order(task_id: StringName, variant_id: StringName) -> void:
	_task_details.hide()
	order_requested.emit(task_id, variant_id)

func _on_colony_expanded(expanded: bool) -> void:
	if expanded != (_active_section == &"colony"):
		section_requested.emit(&"colony")

func _process(delta: float) -> void:
	if _toast_time > 0.0:
		_toast_time -= delta
		if _toast_time <= 0.0:
			_toast.hide()

func set_navigation_mode(mode: int) -> void:
	_navigation_mode = mode
	var routes: Button = controls[&"routes"]
	routes.set_pressed_no_signal(mode > 0)
	routes.text = ["ui.hud.routes", "ui.hud.routes_cells", "ui.hud.routes_priority", "ui.hud.routes_reach", "ui.hud.routes_zones"][mode]
	if navigation_panel != null:
		navigation_panel.refresh()
	_refresh_navigation_theme()

func _refresh_navigation_theme() -> void:
	if theme == null or not is_instance_valid(_toast):
		return
	if theme != _navigation_theme:
		# Typography themes share authored styles. Own only the styles changed by
		# this HUD; fonts and textures remain shared with the selected text size.
		var local_theme := theme.duplicate() as Theme
		for type in [&"PanelContainer", &"TooltipPanel"]:
			local_theme.set_stylebox(&"panel", type, theme.get_stylebox(&"panel", type).duplicate())
		_navigation_theme = local_theme
		theme = _navigation_theme
	_toast.add_theme_stylebox_override(&"normal", _navigation_theme.get_stylebox(&"panel", &"PanelContainer"))
	var texture: Texture2D = preload("res://graphics/ui/theme/textures/paper_opaque_panel.png") if _navigation_mode > 0 else preload("res://graphics/ui/theme/textures/paper_panel.png")
	# Keep world labels behind readable HUD surfaces without clipping the map layer.
	for style in [_navigation_theme.get_stylebox("panel", "PanelContainer"), _navigation_theme.get_stylebox("panel", "TooltipPanel")]:
		(style as StyleBoxTexture).texture = texture
