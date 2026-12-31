extends "res://dev/tests/ui_runner.gd"
## Real pointer input checks manual pause, painting, undo, budgets, batch commit, and cancellation.

func _run() -> void:
	seed(20261025)
	AppSettings.reset_defaults()
	get_viewport().add_child(load("res://game/application/boot.tscn").instantiate())
	await frames(35)
	await _check_tutorial_and_backdrop()
	open_fixed_match()
	await frames(45)
	screen = Router._current
	use_immediate_construction_fixture(screen.world)
	for id in screen.hud.stock_chips:
		var icon: TextureRect = screen.hud.stock_chips[id].get_child(0)
		print("RESOURCE ICON ", id, " ", icon.get_global_rect(), " MIN ", icon.custom_minimum_size, " SCALE ", icon.scale)
	expect(screen.world.map_size == Vector2i(50, 50) and screen.camera.bounds.size == Vector2(800, 800), "gameplay and camera both use the fifty-cell map")
	screen.camera.set_level(0)
	screen.camera.pan(Vector2(100000, 100000))
	expect(screen.camera.position == Vector2(400, 360), "zoomed-out camera centers a narrower map and clamps its top edge")
	screen.camera.pan(Vector2(-100000, -100000))
	expect(screen.camera.position == Vector2(400, 440), "zoomed-out camera clamps its bottom edge")
	screen.camera.pan((screen.camera.position - screen.camera.bounds.get_center()) * screen.camera.zoom)
	await capture("00-smaller-map-overview")
	screen.camera.set_level(2)
	var image: Image = await capture("01-centered-menu-dots")
	_check_dots(image, screen.hud.controls[&"settings"])
	await click(screen.hud.controls[&"settings"])
	await capture("02-pause-restart-button")
	var retired: World = screen.world
	await click(Router.top_overlay().controls[&"restart"])
	await frames(45)
	screen = Router._current
	use_immediate_construction_fixture(screen.world)
	expect(not is_instance_valid(retired) and not get_tree().paused and not Router.has_overlay(), "pause restart removes the previous world and every pause reason")
	expect(screen.world.population.count() == 5 and screen.world.match_controller.time_remaining > 178.0, "pause restart begins a fresh three-minute colony")
	var world: World = screen.world
	var wood: ResourceType = world.inventory.type_by_id(&"wood")
	var stone: ResourceType = world.inventory.type_by_id(&"stone")
	var food: ResourceType = world.inventory.type_by_id(&"food")
	# Only this fixture changes a price and funds it; shipped definitions keep their balance.
	var nest: SceneBuildOption = load("res://game/colony/nests/barracks.tres").duplicate(true)
	nest.costs = [_entry(stone, 5), _entry(food, 20)]
	world.build_controller.unlock_option(nest, world.build_controller.options[2])
	world.inventory.add(food, 10)
	screen.camera.position = Vector2(400, 464)
	screen.camera.force_update_scroll()
	await frames(2)
	var revision: int = world.route_service.revision
	var stock: int = world.inventory.quantity(wood)
	var build: Button = screen.hud.controls[&"build"]
	_check_bottom_row()
	var build_bounds := build.get_global_rect()
	var zoom_bounds: Rect2 = screen.hud.controls[&"zoom_in"].get_global_rect()
	await _move_pointer(build.get_global_rect().get_center())
	var hover_menu := screen._construction as ConstructionMenu
	expect(hover_menu != null and hover_menu.picker.visible and not hover_menu.is_editing(), "hovering Build shows a transient picker without starting a plan")
	if hover_menu == null:
		_finish()
		return
	await capture("02b-restored-category-picker")
	await _move_pointer(Vector2(350, 150))
	expect(not hover_menu.picker.visible, "leaving the Build button and picker closes the quick choices")
	await key(KEY_B)
	var all := hover_menu.category_buttons[ConstructionMenu.ALL_CATEGORY]
	expect(all.button_pressed and hover_menu.controls[&"road"].visible and hover_menu.controls[&"house"].visible,
		"B opens All by default with cards from different categories")
	await _move_pointer(build.get_global_rect().get_center())
	await _move_pointer(hover_menu.picker.get_global_rect().get_center())
	await _move_pointer(build.get_global_rect().get_center())
	expect(not hover_menu.picker.visible, "returning to Build from the open picker closes it")
	await _move_pointer(Vector2(350, 150))
	await _move_pointer(build.get_global_rect().get_center())
	var colony := hover_menu.category_buttons["ui.construction.category.colony"]
	await click(colony)
	expect(not hover_menu.picker.visible and not hover_menu.panel.visible and hover_menu.buildings_panel.visible, "clicking a category replaces the picker with the building strip")
	await click(build)
	expect(screen._construction == null and screen.camera.enabled_input,
		"clicking Build hides both choices and returns the map to dragging")
	await key(KEY_B)
	hover_menu = screen._construction as ConstructionMenu
	colony = hover_menu.category_buttons["ui.construction.category.colony"]
	expect(colony.button_pressed and hover_menu.controls[&"house"].visible and not hover_menu.controls[&"road"].visible,
		"B restores the last chosen category")
	var menu: ConstructionMenu = screen._construction as ConstructionMenu
	expect(menu != null and not get_tree().paused, "construction mode leaves the simulation running")
	await key(KEY_SPACE)
	expect(get_tree().paused, "manual pause freezes an open construction draft")
	await _validate_palette(menu)
	await choose_building(menu, &"house")
	var house_card: ConstructionCard = menu.controls[&"house"]
	expect(menu.get_node("%Buildings").get_parent() == menu.buildings_panel, "the expanded item strip has no window header")
	expect(house_card._image.size.y > 24.0 and house_card._cost.get_theme_font_size(&"normal_font_size") < menu._cost.get_theme_font_size(&"normal_font_size"), "the building card gives more space to art and uses caption-sized prices")
	expect(house_card._info.get_theme_stylebox(&"hover") is StyleBoxEmpty, "the info glyph has no square hover frame")
	expect(house_card.get_theme_stylebox(&"normal") is StyleBoxEmpty and house_card.get_theme_stylebox(&"pressed") is StyleBoxEmpty, "the building sprite has no button background")
	expect(house_card._info.text == "i" and house_card._info.get_theme_font_size(&"font_size") > 10, "the info glyph is larger and lowercase")
	expect(house_card._cost.get_theme_font_size(&"normal_font_size") < AppSettings.minimum_text_size(), "card prices use a smaller font than the standard caption")
	house_card.release_focus()
	var hover := InputEventMouseMotion.new()
	hover.position = house_card._image.get_global_rect().get_center()
	hover.global_position = hover.position
	get_viewport().push_input(hover, true)
	await frames(3)
	expect(house_card._image.get_instance_shader_parameter(&"outline_strength") == 1.0, "hover highlights the building silhouette")
	var leave := InputEventMouseMotion.new()
	leave.position = menu.buildings_panel.get_global_rect().position - Vector2.ONE
	leave.global_position = leave.position
	get_viewport().push_input(leave, true)
	await frames(3)
	var selected_outline: float = house_card._image.get_instance_shader_parameter(&"outline_strength")
	expect(selected_outline > 0.0 and selected_outline < 1.0, "the selected sprite keeps a softer outline after hover")
	await click(house_card._info)
	expect(menu.description_panel.visible and house_card.button_pressed, "the info glyph opens details without changing the selected building")
	await click(house_card._info)
	expect(_price_amounts(menu.controls[&"house"].get_node("%Cost")) == PackedStringArray(["5", "20"]), "details show both components of an editable price")
	await capture("03-bottom-palette-and-composite-price")
	await choose_building(menu, &"road")
	var time: float = world.match_controller.time_remaining
	var satiety: float = world.population.agents()[0].needs.satiety
	await _stroke(Vector2i(23, 28), Vector2i(29, 28))
	expect(menu.draft.size() == 7 and _price_amounts(menu._cost) == PackedStringArray(["7", "14"]), "one fast drag fills every road cell and totals its price")
	expect(world.route_service.revision == revision and world.inventory.quantity(wood) == stock, "draft leaves navigation and inventory unchanged")
	expect(world.match_controller.time_remaining == time and world.population.agents()[0].needs.satiety == satiety, "manual pause holds both the timer and hunger during painting")
	await capture("04-road-stroke-preview")
	expect(build.get_global_rect() == build_bounds and screen.hud.controls[&"zoom_in"].get_global_rect() == zoom_bounds, "opening construction keeps the tabs and zoom fixed")
	await click(build)
	expect(not menu.is_editing() and not menu.buildings_panel.visible and not menu.picker.visible and menu.draft.size() == 7,
		"clicking Build suspends an unfinished draft without discarding it")
	await key(KEY_B)
	expect(menu.is_editing() and menu.buildings_panel.visible and menu.draft.size() == 7, "B reopens the draft and its building strip")
	await click(menu.controls[&"undo"])
	expect(menu.draft.size() == 0 and menu.controls[&"undo"].disabled, "undo removes the whole drag")
	await click_at(cell_point(Vector2i(23, 28)))
	await key(KEY_ESCAPE)
	expect(not menu.is_editing() and screen.camera.enabled_input and menu.draft.size() == 1, "Esc restores inspection and keeps one tile in the draft")
	expect(screen.hud.get_node("%SavedPlanLabel").text == "План сохранён · 1 клетка", "the HUD shows the saved one-tile draft")
	await capture("04b-saved-plan")
	await key(KEY_ENTER)
	expect(menu.draft.size() == 1 and world.route_service.revision == revision, "Enter cannot commit a suspended draft")
	await click_at(cell_point(world.logistics.main_nest.cell))
	expect(is_instance_valid(screen.nest_popup) and menu.draft.size() == 1, "left click inspects the nest without painting after Esc")
	await key(KEY_ESCAPE)
	var inspection_camera: Vector2 = screen.camera.position
	await _pan()
	expect(screen.camera.position != inspection_camera, "the camera pans while the draft is suspended")
	screen.camera.position = inspection_camera
	screen.camera.force_update_scroll()
	await key(KEY_B)
	await click(menu.controls[&"undo"])
	await _stroke(Vector2i(23, 28), Vector2i(29, 28))
	await click(menu.controls[&"cancel"])
	await key(KEY_SPACE)
	expect(not get_tree().paused and not Router.has_overlay() and world.route_service.revision == revision and world.inventory.quantity(wood) == stock, "cancel discards the complete plan for free")
	await key(KEY_B)
	menu = screen._construction as ConstructionMenu
	await key(KEY_SPACE)
	expect(menu != null and get_tree().paused, "B opens the same editor during manual pause")
	await choose_building(menu, &"road")
	await _stroke(Vector2i(23, 28), Vector2i(29, 28))
	await choose_building(menu, &"house")
	await click_at(cell_point(Vector2i(29, 27)))
	expect(menu.draft.size() == 8 and not menu.controls[&"apply"].disabled, "road and nest share an affordable plan")
	expect(_price_amounts(menu._cost) == PackedStringArray(["8", "14", "5", "20"]), "plan total includes every resource across all placements")
	expect(world.population.count() == 5 and world.registry.at(Vector2i(29, 27)) == null, "draft nest has no residents or world occupancy before commit")
	await capture("05-composite-plan-total")
	var food_before: int = world.inventory.quantity(food)
	var stone_before: int = world.inventory.quantity(stone)
	await click(screen.hud.controls[&"settings"])
	await click(Router.top_overlay().controls[&"settings"])
	expect(Router.top_overlay() != menu and not menu.visible and get_tree().paused, "settings open above the paused draft")
	await key(KEY_ESCAPE)
	await click(Router.top_overlay().controls[&"resume"])
	expect(screen._construction == menu and menu.visible and menu.draft.size() == 8 and not get_tree().paused, "resuming settings restores the draft and clears manual pause")
	await key(KEY_ENTER)
	expect(not Router.has_overlay() and not get_tree().paused and world.route_service.revision == revision + 1, "Enter applies the entire draft with one navigation revision")
	expect(world.population.count() == 10 and world.registry.at(Vector2i(29, 27)) is House, "committed nest creates its residents")
	expect(world.inventory.quantity(wood) == stock - 14 and world.inventory.quantity(stone) == stone_before - 5 and world.inventory.quantity(food) == food_before - 20, "commit charges the composite total exactly once")
	for x in range(23, 30):
		expect(world.build_controller.map.get_cell_atlas_coords(Vector2i(x, 28)) == Vector2i(2, 0), "every previewed road cell is committed")
	await capture("06-applied-road-and-nest")
	var expensive: TileBuildOption = world.build_controller.options[0].duplicate(true)
	expensive.costs = [_entry(wood, 10000)]
	world.build_controller.unlock_option(expensive, world.build_controller.options[0])
	await key(KEY_B)
	menu = screen._construction as ConstructionMenu
	await choose_building(menu, &"road")
	await click_at(cell_point(Vector2i(30, 28)))
	expect(menu.draft.size() == 1 and menu.controls[&"apply"].disabled and menu._status.text == (TranslationServer.translate("ui.placement.resources")), "unaffordable draft explains its budget and blocks continuation")
	await capture("07-unaffordable-plan")
	await key(KEY_ESCAPE)
	expect(screen._construction == menu and not get_tree().paused and menu.draft.size() == 1, "Esc folds an unaffordable draft without committing")
	await key(KEY_B)
	await click(menu.controls[&"cancel"])
	await key(KEY_B)
	menu = screen._construction as ConstructionMenu
	await choose_building(menu, &"apple_tree")
	await click_at(cell_point(Vector2i(29, 27)))
	expect(menu.draft.size() == 0 and menu._status.text == (TranslationServer.translate("ui.placement.occupied")), "occupied cells explain why the brush cannot paint")
	await capture("08-occupied-cell-feedback")
	var camera_before: Vector2 = screen.camera.position
	await _pan()
	expect(screen.camera.position != camera_before and menu.draft.size() == 0, "middle drag pans without painting")
	await key(KEY_ESCAPE)
	expect(not get_tree().paused and screen._construction == null, "Escape folds planning while the simulation runs")
	await key(KEY_B)
	await click(screen.hud.controls[&"build"])
	await _check_requested_features()
	await _check_text_sizes()
	Router.goto(&"main_menu")
	await frames(45)
	AppSettings.reset_defaults()
	print("SCENARIO FRAMES ", Engine.get_process_frames())
	_finish()

func _check_text_sizes() -> void:
	var original: Vector2i = get_window().size
	AppSettings.text_size = AppSettings.TYPOGRAPHY.minimum_sizes.size() - 1
	AppSettings.apply()
	await click(screen.hud.controls[&"settings"])
	await click(Router.top_overlay().controls[&"settings"])
	var settings: Control = Router.top_overlay()
	expect(get_window().size == original, "changing text size preserves the window")
	await capture("09-settings-text-18")
	await click(settings.controls[&"done"])
	await click(Router.top_overlay().controls[&"resume"])
	var level: int = screen.camera.level
	screen.camera.set_level(screen.camera.settings.minimum_level)
	await frames(4)
	_check_bottom_row()
	screen.camera.set_level(level)
	await key(KEY_B)
	await _validate_palette(screen._construction as ConstructionMenu)
	await capture("10-construction-text-18")
	await click(screen.hud.controls[&"build"])
	AppSettings.text_size = 0
	AppSettings.save()
	await key(KEY_B)
	await _validate_palette(screen._construction as ConstructionMenu)
	await capture("12-construction-text-14")
	await click(screen.hud.controls[&"build"])

func _check_bottom_row() -> void:
	var hud: MatchHud = screen.hud
	var row_center := hud.controls[&"build"].get_global_rect().get_center().y
	var viewport_bounds := get_viewport().get_visible_rect()
	for control: Control in [hud.get_node("%ColonyTab"), hud.get_node("%TasksTab"), hud.controls[&"talk"],
			hud.controls[&"zoom_out"], hud.get_node("%Zoom"), hud.controls[&"zoom_in"]]:
		var bounds := control.get_global_rect()
		expect(viewport_bounds.encloses(bounds) and absf(bounds.get_center().y - row_center) <= 1.0,
			"%s fits on screen in the same row as Build" % control.name)

func _entry(type: ResourceType, amount: int) -> ResourceAmount:
	var result := ResourceAmount.new()
	result.type = type
	result.amount = amount
	return result

func _stroke(first: Vector2i, last: Vector2i) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	press.position = cell_point(first)
	get_viewport().push_input(press, true)
	await frames(2)
	var move := InputEventMouseMotion.new()
	move.position = cell_point(last)
	move.relative = move.position - press.position
	move.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(move, true)
	await frames(3)
	press.pressed = false
	press.button_mask = 0
	press.position = move.position
	get_viewport().push_input(press, true)
	await frames(3)

func _pan() -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_MIDDLE
	press.pressed = true
	press.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	press.position = Vector2(320, 180)
	get_viewport().push_input(press, true)
	var move := InputEventMouseMotion.new()
	move.position = Vector2(340, 180)
	move.relative = Vector2(20, 0)
	move.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	get_viewport().push_input(move, true)
	press.pressed = false
	press.position = move.position
	get_viewport().push_input(press, true)
	await frames(3)

func _validate_palette(menu: ConstructionMenu) -> void:
	var viewport: Rect2 = get_viewport().get_visible_rect()
	expect(menu.buildings_panel.visible and viewport.encloses(menu.buildings_panel.get_global_rect()), "the building strip fits")
	for id in [&"move", &"demolish", &"undo", &"cancel", &"apply"]:
		var action: Button = menu.controls[id]
		if action.is_visible_in_tree():
			expect(viewport.encloses(action.get_global_rect()), "visible construction actions fit the viewport")
	expect(menu.category_buttons.size() >= 3, "construction uses a categorized quick picker")

func _move_pointer(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	get_viewport().push_input(motion, true)
	await frames(3)

func _check_dots(image: Image, button: Button) -> void:
	var canvas := get_viewport().get_visible_rect().size
	var factor: float = minf(float(image.get_width()) / canvas.x, float(image.get_height()) / canvas.y)
	var offset: Vector2 = (Vector2(image.get_size()) - canvas * factor) / 2.0
	var center: Vector2 = button.get_global_rect().get_center() * factor + offset
	var total := Vector2.ZERO
	var count := 0
	for y in range(int(center.y - 6 * factor), int(center.y + 6 * factor)):
		for x in range(int(center.x - 8 * factor), int(center.x + 8 * factor)):
			var color: Color = image.get_pixel(x, y)
			if color.r > 0.75 and color.g > 0.7 and color.b > 0.55:
				total += Vector2(x + 0.5, y + 0.5)
				count += 1
	expect(count >= 3 and count <= int(18 * factor * factor), "scaled menu icon renders its three pixel dots")
	print("DOT CENTERS ", center, " ", total / maxf(1, count), " PIXELS ", count)
	expect(count > 0 and (total / maxf(1, count)).distance_to(center) <= factor * 0.75, "menu dots stay centered at the chosen interface scale")

func _check_tutorial_and_backdrop() -> void:
	var backdrop := Router._current.get_node_or_null("%Backdrop/World") as World
	expect(backdrop != null and backdrop.ready_for_play, "the main menu runs a real world")
	if backdrop != null:
		var camera: Camera2D = Router._current.get_node("%BackdropCamera")
		var viewport := backdrop.get_viewport()
		expect(viewport == get_viewport() and viewport.get_camera_2d() == camera,
			"the colony and its camera render on the main viewport")
		expect(viewport.snap_2d_transforms_to_pixel and viewport.snap_2d_vertices_to_pixel,
			"the menu uses the match pixel snap settings")
		var view := get_viewport().get_visible_rect().size / camera.zoom
		expect(view.is_equal_approx(Vector2(320, 180)), "the menu keeps the original 2x colony framing")
		var portrait := Router._current.get_node_or_null("Interface/MenuContent/Queen") as TextureRect
		expect(portrait != null and portrait.texture != null and not portrait.visible,
			"the menu retains the Queen portrait as a hidden node")
		var positions: Dictionary[AntAgent, Vector2] = {}
		for ant in backdrop.population.agents():
			positions[ant] = ant.position
		await frames(45)
		expect(positions.keys().any(func(ant: AntAgent) -> bool:
			return is_instance_valid(ant) and ant.position.distance_to(positions[ant]) > 0.1),
			"real ants move on their own in the menu")
		expect(camera.position == backdrop.map_bounds().get_center() and get_viewport().get_visible_rect().size / camera.zoom == view,
			"the menu camera keeps a fixed, enlarged view of the center of the island")
	await capture("13-main-menu-colony")
	await click(Router._current.controls[&"play"])
	await click(Router._current.get_node("%Add"))
	await click(Router._current.get_node("%Start"))
	await frames(45)
	expect(Router.current_screen_key() == &"match" and Router._current._chapter_active, "the new campaign opens the first chapter")
	expect(not is_instance_valid(backdrop), "entering a match frees the menu simulation")
	var match_world: World = Router._current.world
	var chapter_rules := match_world.chapter_rules
	var tiles := match_world.map.tile_map_data
	var save_path: String = Router._current._save_path
	var saved_bytes := FileAccess.get_file_as_bytes(save_path)
	match_world.day_night_cycle.restore_time(100.25)
	var evening := match_world.day_night_cycle.night_amount
	Router.goto(&"main_menu")
	await frames(35)
	backdrop = Router._current.get_node_or_null("%Backdrop/World") as World
	expect(backdrop != null and backdrop.chapter_rules == chapter_rules and backdrop.map.tile_map_data == tiles,
		"returning to the menu shows the map just played")
	var grade: ColorRect = Router._current.get_node("%Backdrop/DayNightLighting/GradeLayer/ColorGrade")
	expect(backdrop != null and is_equal_approx(backdrop.day_night_cycle.capture_time(), 100.25)
		and evening > 0.0 and is_equal_approx(grade.self_modulate.a, evening),
		"the animated menu backdrop keeps the evening lighting of the last played island")
	expect(FileAccess.get_file_as_bytes(save_path) == saved_bytes, "the background keeps the player's save untouched")


func _check_requested_features() -> void:
	var world: World = screen.world
	var road: TileBuildOption = load("res://game/terrain/options/road.tres")
	world.build_controller.unlock_option(road, world.build_controller.options[0])
	await key(KEY_B)
	var menu: ConstructionMenu = screen._construction as ConstructionMenu
	expect(menu != null and not get_tree().paused, "B opens construction independently of manual pause")
	var cell := Vector2i(30, 28)
	await choose_building(menu, &"road")
	await click_at(cell_point(cell))
	await choose_building(menu, &"house")
	await click_at(cell_point(cell))
	expect(menu.draft.size() == 2, "real clicks stack a road and nest on one cell")
	await capture("15-layered-road-and-nest")
	await click_at(cell_point(cell), MOUSE_BUTTON_RIGHT)
	expect(menu.draft.size() == 1 and menu.draft.commands()[0].option is TileBuildOption, "right click removes the most recent building and retains its road")
	await click_at(cell_point(cell), MOUSE_BUTTON_RIGHT)
	expect(menu.draft.size() == 0 and screen._construction == menu, "second right click removes the remaining layer without closing construction")
	await click(menu.controls[&"undo"])
	expect(menu.draft.size() == 1, "toolbar undo restores a right-click removal")
	await click(menu.controls[&"move"])
	var before: Vector2 = screen.camera.position
	await _stroke(Vector2i(23, 28), Vector2i(25, 28))
	expect(screen.camera.position != before and menu.draft.size() == 1, "move tool pans with held left mouse without painting")
	var level: int = screen.camera.level
	await click_at(Vector2(330, 180), MOUSE_BUTTON_WHEEL_UP)
	expect(screen.camera.level == level + 1 and menu.draft.size() == 1, "wheel zoom works during construction without changing the draft")
	await click_at(Vector2(330, 180), MOUSE_BUTTON_WHEEL_DOWN)
	await capture("16-move-tool-and-zoom")
	await click(menu.controls[&"cancel"])
	# New residents were created at 29:27 by the earlier composite-price fixture.
	screen.camera.position = Vector2(400, 464)
	screen.camera.force_update_scroll()
	await key(KEY_B)
	menu = screen._construction as ConstructionMenu
	await choose_demolition(menu)
	var nest_cell := Vector2i(29, 27)
	var house: House = world.registry.at(nest_cell) as House
	var count: int = world.population.count()
	await click_at(cell_point(nest_cell))
	expect(menu.draft.size() == 1 and world.registry.at(nest_cell) == house, "demolition button marks a nest without deleting it")
	await capture("17-planned-demolition")
	await click_at(cell_point(nest_cell), MOUSE_BUTTON_RIGHT)
	expect(menu.draft.size() == 0 and world.population.count() == count, "right click cancels a demolition mark without killing residents")
	await click_at(cell_point(nest_cell))
	await key(KEY_ENTER)
	expect(menu._confirmation.visible and screen._construction == menu and world.population.count() == count, "applying demolition requests confirmation before destroying residents")
	await capture("18-demolition-confirmation")
	await click(menu.controls[&"keep_residents"])
	expect(not menu._confirmation.visible and world.registry.at(nest_cell) == house, "declining demolition keeps residents and the editable draft")
	await key(KEY_ENTER)
	await click(menu.controls[&"confirm_demolish"])
	expect(not Router.has_overlay() and not get_tree().paused and not is_instance_valid(house) and world.population.count() == count - 5, "confirmed demolition removes the nest and resumes the simulation")
	await key(KEY_B)
	menu = screen._construction as ConstructionMenu
	await choose_demolition(menu)
	await click_at(cell_point(Vector2i(29, 28)))
	expect(menu.draft.size() == 1, "demolition tool stages a committed road as soil")
	await key(KEY_ENTER)
	expect(world.build_controller.map.get_cell_atlas_coords(Vector2i(29, 28)) == Vector2i(1, 0), "road demolition commits when construction resumes")
	await capture("19-demolition-applied")

func _price_amounts(label: RichTextLabel) -> PackedStringArray:
	var numbers := PackedStringArray()
	var pattern := RegEx.create_from_string("[0-9]+")
	for result in pattern.search_all(label.get_parsed_text()):
		numbers.append(result.get_string())
	return numbers
