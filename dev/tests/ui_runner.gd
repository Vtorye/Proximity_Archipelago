extends Node
## Runs the real GUI input pipeline, captures rendered frames, and checks visible behavior.
# Load the authored application graph before the runner's gameplay type dependencies.
# Mixing a late boot load with those dependencies retains scripts at Godot 4.7 shutdown.
const BOOT: PackedScene = preload("res://game/application/boot.tscn")
var failures: Array[String] = []
var assertions := 0
var captures: Array[String] = []
var screen: Node
var _output: String
var nested_viewport := false
var display_size := Vector2i.ZERO
var _trace_file: FileAccess
var _trace_stage := "startup"
var _observed_quit := false
var _capture_pending := false
var _last_drawable_mode: Window.Mode = Window.MODE_WINDOWED

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not nested_viewport:
		for argument in OS.get_cmdline_user_args():
			if argument.begins_with("--virtual-resolution="):
				var dimensions: PackedStringArray = argument.get_slice("=", 1).split("x")
				var viewport := SubViewport.new()
				viewport.size = get_window().content_scale_size
				viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
				viewport.handle_input_locally = true
				add_child(viewport)
				var child: Node = get_script().new()
				child.nested_viewport = true
				child.display_size = Vector2i(int(dimensions[0]), int(dimensions[1]))
				viewport.add_child(child)
				return
	TranslationServer.set_locale("ru")
	_output = OS.get_environment("COLONY_CAPTURE_DIR")
	DirAccess.make_dir_recursive_absolute(_output)
	if OS.has_environment("COLONY_RUN_TRACE"):
		_trace_file = FileAccess.open(OS.get_environment("COLONY_RUN_TRACE"), FileAccess.WRITE)
		get_window().close_requested.connect(_trace_window_close)
		_trace("start", scene_file_path)
	_run.call_deferred()

func _process(_delta: float) -> void:
	var window := get_window()
	var mode := window.mode
	if mode != Window.MODE_MINIMIZED and DisplayServer.window_can_draw(window.get_window_id()):
		_last_drawable_mode = mode
	elif mode == Window.MODE_MINIMIZED and _capture_pending:
		# A minimized native window may produce no frame_post_draw at all. Recover
		# only while a test capture needs a rendered frame, including mid-wait races.
		window.mode = _last_drawable_mode
		window.grab_focus()
		_trace("capture_window_restore_requested", str(_last_drawable_mode))
	if _trace_file == null: return
	if AppSettings.quitting and not _observed_quit:
		_observed_quit = true
		_trace("quit_observed")
	if Engine.get_process_frames() % 120 == 0:
		_trace("heartbeat")

func _exit_tree() -> void:
	_trace("tree_exit")
	if _trace_file != null: _trace_file.close()

func _trace_window_close() -> void:
	_trace("window_close")

func _trace(event: String, detail := "") -> void:
	if _trace_file == null: return
	_trace_file.store_line(JSON.stringify({"event": event, "detail": detail,
		"stage": _trace_stage, "frame": Engine.get_process_frames(),
		"window_mode": get_window().mode, "visible": get_window().visible,
		"can_draw": DisplayServer.window_can_draw(get_window().get_window_id()),
		"physics_frame": Engine.get_physics_frames(), "ticks_usec": Time.get_ticks_usec(),
		"quitting": is_instance_valid(AppSettings) and AppSettings.quitting,
		"stack": get_stack().slice(0, 4)}))
	_trace_file.flush()

func expect(value: bool, message: String) -> void:
	assertions += 1
	if not value:
		failures.append(message)
		print("UI FAIL ", message)

func frames(count: int = 12) -> void:
	_trace("wait_frames", str(count))
	for index in range(count):
		await get_tree().process_frame

func capture(label: String, linger: int = 12) -> Image:
	_capture_pending = true
	_trace_stage = label
	_trace("capture_begin", label)
	await RenderingServer.frame_post_draw
	var path: String = _output.path_join(label + ".png")
	var target: Vector2i = display_size if display_size != Vector2i.ZERO else get_window().size
	var image: Image = PixelCapture.from_viewport(get_viewport(), target)
	image.save_png(path)
	captures.append(label)
	print("CAPTURE ", label)
	_trace("capture_saved", label)
	await frames(linger)
	# A window-manager minimize request can land during the image readback after
	# post_draw. Keep recovery active until that in-flight request has settled.
	while get_window().mode == Window.MODE_MINIMIZED:
		await get_tree().process_frame
	_capture_pending = false
	return image

func click_at(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	get_viewport().push_input(motion, true)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.pressed = pressed
		event.position = point
		event.global_position = point
		get_viewport().push_input(event, true)
	await frames(4)

func click(control: Control) -> void:
	expect(is_instance_valid(control) and control.is_visible_in_tree(), "clicked control is visible")
	if is_instance_valid(control):
		var ancestor: Node = control.get_parent()
		while ancestor != null:
			if ancestor is ScrollContainer:
				ancestor.ensure_control_visible(control)
				await frames(2)
			ancestor = ancestor.get_parent()
		await click_at(control.get_global_rect().get_center())

func key(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		get_viewport().push_input(event, true)
		await frames(2)

func cell_point(cell: Vector2i) -> Vector2:
	var map: TileMapLayer = screen.world.get_node("Map") as TileMapLayer
	return map.get_global_transform_with_canvas() * map.map_to_local(cell)

## Legacy palette/assignment scenarios isolate immediate transaction feedback.
## build_delivery_visual exercises the shipping delivery/assembly pipeline through actual input.
func open_fixed_match(waves := false, endless := false) -> void:
	var template: World = LevelLayout.DEFAULT_WORLD.instantiate()
	var map: TerrainMap = template.map as TerrainMap
	map.prepare_terrain()
	var buildings: Array[Node] = []
	buildings.assign(template.placed_buildings())
	for building in buildings:
		building.set_meta(&"layout_kind", str(template.get_path_to(building)))
	var layout: Dictionary = LevelLayout.capture(map, buildings)
	template.free()
	layout["wave_mode"] = waves
	if endless:
		layout["endless"] = true
		layout["queen_tribute"] = true
	Router.goto(&"match", layout)

func choose_building(menu: ConstructionMenu, id: StringName) -> void:
	menu.show_category_for(id)
	await frames(2)
	await click(menu.controls[id])

func open_build_picker() -> void:
	var build: Button = screen.hud.controls[&"build"]
	var point := build.get_global_rect().get_center()
	for target: Vector2 in [point - Vector2(0, build.size.y), point]:
		var motion := InputEventMouseMotion.new()
		motion.position = target
		motion.global_position = target
		get_viewport().push_input(motion, true)
		await frames(3)

func choose_demolition(menu: ConstructionMenu) -> void:
	if not menu.is_picker_open():
		await open_build_picker()
	await click(menu.controls[&"demolish"])

func use_immediate_construction_fixture(world: World) -> void:
	world.build_controller.construction = null
	world.population.construction = null
	for ant in world.population.agents(): ant.construction = null

func _run() -> void:
	seed(20261025)
	AppSettings.reset_defaults()
	var boot: Node = BOOT.instantiate()
	get_viewport().add_child(boot)
	await frames(35)
	expect(Router.current_screen_key() == &"main_menu", "main menu starts")
	if "--speed-only" in OS.get_cmdline_user_args():
		await _check_match_speed()
		print("SPEED CHECKS ", assertions - failures.size(), "/", assertions)
		AppSettings.quit_game(0 if failures.is_empty() else 1)
		return
	if "--layout-only" in OS.get_cmdline_user_args():
		await _layout_only()
		_finish()
		return
	var menu: Screen = Router._current
	Router.goto(&"match", {"snapshot": {}})
	await frames(8)
	expect(Router._current == menu and menu.is_inside_tree(), "invalid snapshots are rejected before leaving the active screen")
	await click(menu.get_node("%Play"))
	expect(menu.get_node("%Actions").is_visible_in_tree(), "opening saves keeps the front menu visible")
	await click(menu.get_node("%Add"))
	expect(menu.get_node("%Saves").is_visible_in_tree(), "new game opens above the save list")
	await click_at(menu.get_node("%Maps").get_global_rect().get_center())
	expect(Router._current == menu and menu.get_node("%NewGame").is_visible_in_tree(), "modal backdrop blocks background actions")
	await key(KEY_ESCAPE)
	expect(get_viewport().gui_get_focus_owner() == menu.get_node("%Add"), "closing new game restores save-list focus")
	await key(KEY_ESCAPE)
	expect(get_viewport().gui_get_focus_owner() == menu.get_node("%Play"), "closing saves restores menu focus")
	await capture("01-main-menu")
	await key(KEY_TAB)
	expect(get_viewport().gui_get_focus_owner() != null, "keyboard focus is visible")
	await capture("02-keyboard-focus")
	await click(Router._current.controls[&"settings"])
	await frames()
	var settings: MenuBase = Router.top_overlay()
	expect(settings != null and not get_tree().paused, "main-menu settings open without pausing a session")
	await capture("03-main-settings")
	preload("res://dev/tests/pixel_font_checks.gd").verify(self, settings)
	var theme_notifications := [0]
	settings.controls[&"done"].theme_changed.connect(func(): theme_notifications[0] += 1)
	await click(settings.controls[&"volume"])
	await click(settings.controls[&"show_grid"])
	var story_scene: PackedScene = preload("res://visual_novel/ui/story_overlay.tscn")
	var story := story_scene.instantiate() as StoryOverlay
	add_child(story)
	var dialogue: Label = story.get_node("%Dialogue")
	var dialogue_material := dialogue.material
	var shake_toggle: Button = settings.controls[&"dialogue_text_shake"]
	expect(shake_toggle.button_pressed and dialogue_material is ShaderMaterial, "dialogue text shake is enabled by default")
	await click(shake_toggle)
	expect(not AppSettings.dialogue_text_shake and dialogue.material == null, "disabling dialogue text shake removes the shader from the current dialogue")
	var next_story := story_scene.instantiate() as StoryOverlay
	add_child(next_story)
	expect(next_story.get_node("%Dialogue").material == null, "new dialogues respect the disabled shader")
	next_story.queue_free()
	AppSettings.apply()
	expect(theme_notifications[0] == 0, "volume, grid, and dialogue text shake do not notify the theme")
	expect(AppSettings.master_volume < 65 and AppSettings.show_grid, "settings controls apply real values")
	await capture("04-settings-modified")
	var config := ConfigFile.new()
	expect(config.load(AppSettings.PATH) == OK and config.get_value("interface", "grid", false)
		and not config.get_value("interface", "dialogue_text_shake", true), "settings persist to disk")
	await click(settings.controls[&"reset"])
	expect(AppSettings.master_volume == 70 and not AppSettings.show_grid, "reset restores defaults")
	expect(shake_toggle.button_pressed and dialogue.material == dialogue_material, "reset restores dialogue text shake and its original material")
	story.queue_free()
	await capture("05-settings-reset")
	await key(KEY_ESCAPE)
	expect(not Router.has_overlay(), "escape returns from main settings")
	open_fixed_match()
	await frames(60)
	screen = Router._current
	# Legacy UI regression retains the fixed-goal fixture; task behavior has its own runner.
	if screen.world != null: screen.world.match_controller.task_mode = false
	expect(Router.current_screen_key() == &"match" and screen.world.population.count() == 5, "play enters a live colony")
	expect((screen.world.registry.at(Vector2i(24, 25)) as House).residents.size() == 5, "starter nest owns five residents")
	expect(screen.world.population.agents().any(func(ant: AntAgent): return ant.status == AntAgent.Status.WALKING), "starter ants visibly leave home")
	await capture("06-colony")
	await _check_order_scrolling()
	await _check_canteen_popup()
	await click_at(Vector2(320, 200))
	expect(not Router.has_overlay(), "left click never opens construction")
	await click_at(cell_point(Vector2i(26, 25)), MOUSE_BUTTON_RIGHT)
	expect(not Router.has_overlay(), "right click no longer opens the retired construction popup")
	await key(KEY_B)
	expect(screen._construction != null and screen.hud.controls[&"build"].button_pressed, "B opens the construction planner")
	await capture("07-construction-planner")
	await click(screen._construction.controls[&"cancel"])
	expect(screen._construction == null and not get_tree().paused, "cancel closes the palette and returns to the map")
	await click(screen.hud.controls[&"zoom_in"])
	expect(screen.camera.level == 3, "zoom in button")
	await click(screen.hud.controls[&"zoom_out"])
	expect(screen.camera.level == 2, "zoom out button")
	await click_at(Vector2(320, 200), MOUSE_BUTTON_WHEEL_DOWN)
	expect(screen.camera.level == 1, "mouse wheel changes zoom")
	screen.camera.set_level(2)
	await click(screen.hud.controls[&"settings"])
	expect(not screen.selection.selected and not Router.top_overlay() is ConstructionMenu, "pause closes construction with a single click")
	await frames(8)
	var paused_time: float = screen.world.match_controller.time_remaining
	var satiety: float = screen.world.population.agents()[0].needs.satiety
	await capture("18-pause")
	await frames(20)
	expect(is_equal_approx(screen.world.match_controller.time_remaining, paused_time) and is_equal_approx(screen.world.population.agents()[0].needs.satiety, satiety), "pause freezes timer and hunger")
	await click(Router.top_overlay().controls[&"settings"])
	await frames(8)
	await capture("19-nested-settings")
	settings = Router.top_overlay()
	await click(settings.controls[&"show_grid"])
	await capture("20-grid-setting")
	await key(KEY_ESCAPE)
	expect(get_tree().paused and Router.top_overlay() != null, "closing nested settings keeps pause ownership")
	await click(Router.top_overlay().controls[&"resume"])
	await frames(8)
	expect(not get_tree().paused, "resume unpauses the session")
	await click(screen.hud.controls[&"settings"])
	var old_world: World = screen.world
	await click(Router.top_overlay().controls[&"restart"])
	await frames(50)
	screen = Router._current
	# Legacy UI regression retains the fixed-goal fixture; task behavior has its own runner.
	if screen.world != null: screen.world.match_controller.task_mode = false
	expect(not is_instance_valid(old_world) and not get_tree().paused and not Router.has_overlay(), "pause restart retires the old world and clears pause ownership")
	expect(screen.world.population.count() == 5 and screen.world.match_controller.time_remaining > 178.0, "pause restart resets the population and match timer")
	expect(AppSettings.show_grid, "pause restart preserves player settings")
	await capture("20a-pause-restart")
	# A real camera drag must move the map, not activate a cell.
	var old_position: Vector2 = screen.camera.position
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(320, 200)
	get_viewport().push_input(press, true)
	var drag := InputEventMouseMotion.new()
	drag.position = Vector2(360, 220)
	drag.relative = Vector2(40, 20)
	get_viewport().push_input(drag, true)
	press.pressed = false
	get_viewport().push_input(press, true)
	await frames(5)
	expect(screen.camera.position != old_position, "held left mouse pans without opening construction")
	await capture("22-camera-pan")
	var stock: WorldInventory = screen.world.inventory
	stock.begin_update()
	for type in stock.registered_types():
		stock.add(type, maxi(0, screen.world.match_controller.target_amount - stock.quantity(type)))
	stock.end_update()
	await frames(8)
	expect(get_tree().paused and Router.top_overlay() != null and not Router.top_overlay().dismissable, "victory presents a final paused result")
	await capture("24-victory")
	await key(KEY_ESCAPE)
	expect(Router.has_overlay() and get_tree().paused, "escape cannot dismiss the final result")
	await click(Router.top_overlay().controls[&"again"])
	await frames(50)
	screen = Router._current
	# Legacy UI regression retains the fixed-goal fixture; task behavior has its own runner.
	if screen.world != null: screen.world.match_controller.task_mode = false
	expect(Router.current_screen_key() == &"match" and not get_tree().paused and screen.world.population.count() == 5, "restart creates a clean session")
	screen.world.match_controller._process(500.0)
	await frames(8)
	await capture("25-defeat")
	await click(Router.top_overlay().controls[&"main"])
	await frames(50)
	expect(Router.current_screen_key() == &"main_menu" and not Router.has_overlay() and not get_tree().paused, "result returns to an unpaused clean main menu")
	await capture("26-return-to-menu")
	# A result arriving during an exit must never survive that session.
	await click(Router._current.controls[&"play"])
	await click(Router._current.get_node("%Add"))
	var mode: OptionButton = Router._current.get_node("%Mode")
	mode.select(1)
	mode.item_selected.emit(1)
	await click(Router._current.get_node("%Start"))
	await frames(50)
	screen = Router._current
	# Legacy UI regression retains the fixed-goal fixture; task behavior has its own runner.
	if screen.world != null: screen.world.match_controller.task_mode = false
	Router.goto(&"main_menu")
	screen.world.match_controller._finish(MatchController.Result.LOSS, MatchController.Reason.TIME_UP)
	await frames(45)
	expect(Router.current_screen_key() == &"main_menu" and not Router.has_overlay() and not get_tree().paused, "completion during navigation cannot reopen a result")
	await _check_snapshot_context()
	AppSettings.reset_defaults()
	_finish()

func _check_snapshot_context() -> void:
	open_fixed_match()
	await frames(60)
	screen = Router._current
	var snapshot: Dictionary = SessionSave.capture(screen.world)
	var residents: int = screen.world.population.count()
	var saved_cell: Vector2i = screen.world.map.get_used_cells()[0]
	Router.goto(&"match", {"snapshot": snapshot, "journey": "invalid outer journey", "tiles": [], "endless": true, "wave_mode": true})
	await frames(60)
	screen = Router._current
	expect(screen._snapshot_applied and screen.world.population.count() == residents, "the validated snapshot restores its residents despite conflicting outer fields")
	expect(not screen.world.endless and screen.world.combat == null and screen.world.map.get_used_cells().has(saved_cell), "saved map and mode take precedence over outer map, mode and journey")
	# Keep subsequent fixed-goal UI checks independent of the task fixture.
	screen.world.match_controller.task_mode = false
	Router.goto(&"main_menu")
	await frames(45)

func _check_order_scrolling() -> void:
	await click_at(cell_point(screen.world.logistics.main_nest.cell))
	var popup := screen.nest_popup as NestMenu
	expect(popup != null, "clicking the main nest opens its menu")
	if popup == null:
		return
	await click(popup.controls[&"orders"])
	var rows: VBoxContainer = popup.get_node("%OrderRows")
	var scroll := rows.get_parent() as ScrollContainer
	var first_row := rows.get_child(0) as NestOrderRow
	var point := first_row.resource_label.get_global_rect().get_center()
	var level: int = screen.camera.level
	await click_at(point, MOUSE_BUTTON_WHEEL_DOWN)
	expect(scroll.scroll_vertical > 0 and screen.camera.level == level, "the wheel scrolls orders without zooming the map")
	await click_at(point, MOUSE_BUTTON_WHEEL_UP)
	expect(scroll.scroll_vertical == 0 and screen.camera.level == level, "the wheel scrolls back to the first order")
	await click_at(point, MOUSE_BUTTON_WHEEL_UP)
	expect(screen.camera.level == level, "scrolling past the first order leaves the map zoom unchanged")
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await click_at(point, MOUSE_BUTTON_WHEEL_DOWN)
	expect(screen.camera.level == level, "scrolling past the last order leaves the map zoom unchanged")
	await key(KEY_ESCAPE)

func _check_canteen_popup() -> void:
	var canteen: Canteen = screen.world.registry.canteens()[0]
	await click_at(cell_point(canteen.cell))
	var menu: NestMenu = screen.nest_popup
	expect(menu != null and menu.canteen == canteen and menu._inventory_tab.visible, "clicking the canteen opens its food inventory")
	if menu == null or menu.canteen != canteen:
		return
	expect(menu._stock_labels.keys() == [WorldInventory.FOOD_ID] and not menu.controls.has(&"residents"), "canteen inventory contains food and has no residents tab")
	await click(menu.controls[&"orders"])
	expect(menu._orders_tab.visible and not menu._funds.visible and menu._order_rows.size() == 1, "canteen orders show only the food delivery settings")
	var row: NestOrderRow = menu.order_row(WorldInventory.FOOD_ID)
	row.maximum_input.value = 5
	row.minimum_input.value = 2
	var once: SpinBox = row.owed_input
	await click(once.get_line_edit())
	once.get_line_edit().text = "4"
	await key(KEY_ENTER)
	expect(canteen.food_minimum == 2 and canteen.food_maximum == 5 and canteen.requested_food == 4, "editing the canteen order changes the actual delivery settings")
	await capture("06a-canteen-orders")
	await key(KEY_ESCAPE)
	expect(screen.nest_popup == null and not get_tree().paused, "escape closes the canteen menu without pausing the match")
	canteen.restore_delivery_settings({})

func _check_match_speed() -> void:
	open_fixed_match()
	await frames(50)
	screen = Router._current
	var normal: Button = screen.hud.get_node_or_null("%SpeedNormal")
	var fast: Button = screen.hud.get_node_or_null("%SpeedFast")
	var fastest: Button = screen.hud.get_node_or_null("%SpeedFastest")
	expect(normal != null and fast != null and fastest != null, "match HUD offers all three speeds")
	if normal == null or fast == null or fastest == null:
		return
	expect(normal.button_pressed and Engine.time_scale == 1.0, "match starts at normal speed")
	var physics_rate := Engine.physics_ticks_per_second
	var controller: MatchController = screen.world.match_controller
	# A real-time timer lets us compare game time at each speed.
	var start: float = controller.time_remaining
	await get_tree().create_timer(0.5, false, false, true).timeout
	var normal_elapsed := start - controller.time_remaining
	await click(fast)
	expect(fast.button_pressed and not normal.button_pressed and Engine.time_scale == 2.0, "2x selects double speed")
	start = controller.time_remaining
	await get_tree().create_timer(0.5, false, false, true).timeout
	expect(absf(start - controller.time_remaining - normal_elapsed * 2.0) < 0.12, "2x doubles the countdown rate")
	await click(screen.hud.controls[&"pause"])
	var paused_time: float = screen.world.match_controller.time_remaining
	await click(fastest)
	expect(get_tree().paused and screen.world.match_controller.time_remaining == paused_time, "selecting speed keeps the match paused")
	expect(fastest.button_pressed and not fast.button_pressed and Engine.time_scale == 4.0, "4x selects quadruple speed")
	expect(Engine.physics_ticks_per_second == physics_rate, "speed leaves the physics tick rate fixed")
	await click(screen.hud.controls[&"pause"])
	expect(not get_tree().paused and Engine.time_scale == 4.0, "resume keeps the selected speed")
	start = controller.time_remaining
	await get_tree().create_timer(0.5, false, false, true).timeout
	expect(absf(start - controller.time_remaining - normal_elapsed * 4.0) < 0.24, "4x quadruples the countdown rate")
	await click(normal)
	expect(normal.button_pressed and Engine.time_scale == 1.0, "1x restores normal speed")
	await click(fastest)
	Router.restart_current()
	await frames(50)
	screen = Router._current
	normal = screen.hud.get_node("%SpeedNormal")
	expect(normal.button_pressed and Engine.time_scale == 1.0, "restart restores normal speed and selection")
	fast = screen.hud.get_node("%SpeedFast")
	await click(fast)
	Router.goto(&"main_menu")
	await frames(50)
	expect(Router.current_screen_key() == &"main_menu" and Engine.time_scale == 1.0, "leaving a fast match restores normal engine speed")

func _layout_only() -> void:
	var dimensions: Vector2i = display_size if display_size != Vector2i.ZERO else get_window().size
	var tag: String = "layout-%dx%d-" % [dimensions.x, dimensions.y]
	var area: Rect2 = get_viewport().get_visible_rect()
	await capture(tag + "main")
	await click(Router._current.controls[&"settings"])
	var settings: MenuBase = Router.top_overlay()
	for factor: float in [0.5, 0.75, 1.0]:
		AppSettings.text_size = clampi(roundi((factor - 0.5) / 0.25), 0, 2)
		AppSettings.apply()
		await frames(5)
		expect(area.encloses(settings.get_node("%Dialog").get_global_rect()), "settings stays in bounds at %d%%" % roundi(factor * 100))
		expect(area.encloses(settings.controls[&"done"].get_global_rect()), "settings close stays reachable")
		await capture(tag + "settings-%d" % roundi(factor * 100), 1)
	await key(KEY_ESCAPE)
	open_fixed_match()
	await frames(50)
	screen = Router._current
	await key(KEY_B)
	var menu := screen._construction as ConstructionMenu
	expect(menu != null, "layout opens construction")
	await choose_building(menu, &"house")
	for factor: float in [0.5, 0.75, 1.0]:
		AppSettings.text_size = clampi(roundi((factor - 0.5) / 0.25), 0, 2)
		AppSettings.apply()
		await frames(5)
		expect(area.encloses(menu.panel.get_global_rect()), "palette fits at %d%%" % roundi(factor * 100))
		expect(area.encloses(menu.buildings_panel.get_global_rect()), "inspector fits at %d%%" % roundi(factor * 100))
		expect(area.encloses(screen.hud.controls[&"settings"].get_global_rect()), "HUD settings stays reachable")
		for id in [&"routes", &"pause", &"settings"]:
			var action: Button = screen.hud.controls[id]
			expect(not menu.panel.get_global_rect().intersects(action.get_global_rect()), "construction palette leaves %s reachable" % id)
		for button: Button in screen.hud.get_node("%Bottom").find_children("*", "Button", true, false):
			if button.is_visible_in_tree():
				expect(area.encloses(button.get_global_rect()), "%s stays in bounds at %d%%" % [button.name, roundi(factor * 100)])
		await capture(tag + "build-%d" % roundi(factor * 100), 1)
	screen.hud.toast(tr("ui.storage.protected"))
	await frames(4)
	var toast: Label = screen.hud.get_node("%Toast")
	var bottom: Control = screen.hud.get_node("%Bottom")
	expect(toast.get_global_rect().end.y <= bottom.get_global_rect().position.y, "notifications stay above the wrapped toolbar")
	# No draft has been placed, so the cancel-all panel is hidden.
	await key(KEY_ESCAPE)
	expect(screen._construction == null, "Esc closes the empty construction palette")
	# Royal-order placement docks its palette on the opposite side of the HUD.
	await click(screen.hud.get_node("%TasksTab"))
	await click(screen.hud.task_panel.get_node("%Category"))
	var request: TaskRequest = screen.hud.task_panel.get_node("%Requests").get_child(0)
	await click(request._offers.front().placement)
	await frames(5)
	menu = screen._construction
	expect(menu != null and menu.order != null, "layout opens task-order construction")
	if menu == null:
		return
	for id in [&"routes", &"pause", &"settings"]:
		var action: Button = screen.hud.controls[id]
		expect(not menu.panel.get_global_rect().intersects(action.get_global_rect()), "task palette leaves %s reachable" % id)
	screen.hud.toast(tr("ui.storage.protected"))
	await frames(4)
	expect(toast.get_global_rect().position.y >= screen.hud.get_node("%MatchStatus").get_global_rect().end.y, "notifications clear the clock")
	for bounds in screen.hud.task_panel.visible_bounds():
		expect(not toast.get_global_rect().intersects(bounds), "task panel leaves notifications readable")
	await capture(tag + "task-order")
	await click(menu.controls[&"cancel"])
	await click(screen.hud.controls[&"settings"])
	await frames(8)
	await capture(tag + "pause")
	await click(Router.top_overlay().controls[&"main"])
	await frames(45)
	expect(not get_tree().paused and Router.current_screen_key() == &"main_menu", "layout navigation remains usable")

func _finish() -> void:
	_trace_stage = "finish"
	_trace("finish_requested")
	# Preserve completion evidence before the real quit button starts shutdown.
	# Only the second, finalized report and pass marker count as a successful run.
	_write_report(false)
	if failures.is_empty() and Router.current_screen_key() == &"main_menu":
		# Exercise the real quit button; application shutdown also retires audio playback.
		var point: Vector2 = Router._current.controls[&"quit"].get_global_rect().get_center()
		var motion := InputEventMouseMotion.new()
		motion.position = point
		motion.global_position = point
		get_viewport().push_input(motion, true)
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = point
			event.global_position = point
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			get_viewport().push_input(event, true)
		expect(AppSettings.quitting, "quit button requests application shutdown")
	var report := _write_report(true)
	_trace("report_finalized")
	print("UI REPORT ", JSON.stringify(report))
	print("UI TESTS PASS" if failures.is_empty() else "UI TESTS FAIL")
	if not failures.is_empty():
		AppSettings.quit_game(1)

func _write_report(completed: bool) -> Dictionary:
	var report := {"completed": completed, "source_revision": OS.get_environment("COLONY_SOURCE_REVISION"), "assertions": assertions, "failures": failures, "captures": captures, "render_size": str(get_viewport().get_texture().get_image().get_size()), "window_size": str(get_window().size), "display_size": str(display_size)}
	var path := _output.path_join("ui-report.json")
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		push_error("Cannot write UI report: " + error_string(FileAccess.get_open_error()))
		return {}
	file.store_string(JSON.stringify(report, "  "))
	file.flush()
	file.close()
	var error := DirAccess.rename_absolute(path + ".tmp", path)
	if error != OK: push_error("Cannot finalize UI report: " + error_string(error))
	return report
