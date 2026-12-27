extends "res://dev/tests/ui_runner.gd"
## Real editor and construction input; a compact fixture makes all five ground types readable together.
const ROUNDED_ROCK := Vector2i(9, 8)

func _run() -> void:
	seed(20261108)
	AppSettings.reset_defaults()
	if "--grass-reel" in OS.get_cmdline_user_args():
		AppSettings.menu_music_path = ""
		AppSettings.background_music_paths.clear()
	get_viewport().add_child(load("res://game/application/boot.tscn").instantiate())
	await frames(35)
	if "--grass-bench" in OS.get_cmdline_user_args() or "--grass-reel" in OS.get_cmdline_user_args():
		await _grass_walkthrough()
		return
	await preload("res://dev/tests/terrain_regressions.gd").new().check_grass_mask(self)
	if get_viewport() is Window:
		await RenderingServer.frame_post_draw
		var window := Vector2(get_window().size)
		var base := Vector2(get_window().content_scale_size)
		var fit := minf(window.x / base.x, window.y / base.y)
		var rendered := Vector2(get_viewport().get_texture().get_image().get_size())
		expect(rendered.distance_to(base * fit) < 2.0, "the main canvas renders at the fitted window resolution")
	await click(Router._current.controls[&"maps"])
	await frames(15)
	var editor: Control = Router._current
	var found := false
	for index in range(editor._saved.item_count):
		if editor._saved.get_item_metadata(index) == "builtin/five_soils":
			editor._saved.select(index)
			found = true
	expect(found, "the bundled soil map appears in the ordinary map picker")
	await click(_button(editor, "ui.map.load"))
	editor._camera.set_level(editor._camera.settings.minimum_level)
	expect(editor._title.text == "Пять земель", "the five-soil archipelago loads as an editable painted map")
	for source in range(5, 10):
		expect(editor._brushes.has(Vector4i(source, 0, 0, 0)), "the editor exposes each soil as a normal tile brush")
	await capture("01-five-soil-archipelago", 25)
	await click(_button(editor, "ui.terrain.generate"))
	expect(editor._dirty and editor._status.text.contains("Почвы распределены"), "the soil generator explicitly edits the map instead of replacing it during play")
	await capture("02-editor-soil-distribution", 20)
	await click(_button(editor, "ui.map.save"))
	await click(_button(editor, "ui.menu.play"))
	await frames(35)
	screen = Router._current
	expect(Router.current_screen_key() == &"match", "the styled map launches from the editor")
	screen.camera.set_level(screen.camera.settings.minimum_level)
	screen.hud.hide()
	await capture("02a-five-soils-in-play", 60)
	screen.hud.show()
	screen.camera.set_level(1)
	_focus(Vector2i(68, 43))
	await capture("02b-starter-bay", 45)
	screen.hud.hide()
	await capture("02c-generated-bay", 2)
	await _check_turf()
	Router.goto(&"match", _fixture())
	await frames(35)
	screen = Router._current
	var world: World = screen.world
	world.units.process_mode = Node.PROCESS_MODE_DISABLED
	await capture("03-readable-soil-fixture", 20)
	await _check_rounded_soil()
	var dry := Vector2i(8, 3)
	var rocky := Vector2i(5, 3)
	var sand := Vector2i(14, 3)
	var menu := await _open_construction()
	_focus(dry)
	await choose_building(menu, &"house")
	await hover(dry)
	expect(_price_numbers(menu.controls[&"house"].get_node("%Cost")) == PackedStringArray(["6", "12"]), "the live palette shows six wood and twelve stone at the hovered dry tile")
	await click_at(cell_point(dry))
	expect(_price_numbers(menu._cost) == PackedStringArray(["1", "6", "12"]), "the one-building plan totals six wood and twelve stone")
	await capture("04-dry-soil-discount", 20)
	await click(menu.controls[&"cancel"])
	menu = await _open_construction()
	_focus(rocky)
	await choose_building(menu, &"house")
	await click_at(cell_point(rocky))
	expect(menu.draft.size() == 0 and menu._status.text == tr("ui.placement.soil_restricted"), "rocky ground rejects nests with visible soil-specific feedback")
	await capture("05-rocky-soil-restriction", 20)
	await click(menu.controls[&"cancel"])
	menu = await _open_construction()
	_focus(sand)
	await choose_building(menu, &"road")
	await hover(sand)
	expect(_price_numbers(menu.controls[&"road"].get_node("%Cost")) == PackedStringArray(["3"]), "sand road pricing shows three wood before painting")
	await click_at(cell_point(sand))
	await capture("06-sand-road-price", 20)
	await click(menu.controls[&"cancel"])
	# Keep both sources in view and move the pointer between them. A stale
	# building hover takes priority over the inspected tile in the panel.
	_focus(Vector2i(6, 2))
	await hover(Vector2i(3, 2))
	await click_at(cell_point(Vector2i(3, 2)), MOUSE_BUTTON_RIGHT)
	expect(screen.hud.navigation_panel._detail.get_parsed_text().contains("150%"), "a fertile berry source explains its production modifier")
	await capture("07-fertile-berry-inspector", 20)
	await hover(Vector2i(9, 2))
	await click_at(cell_point(Vector2i(9, 2)), MOUSE_BUTTON_RIGHT)
	expect(screen.hud.navigation_panel._detail.get_parsed_text().contains("75%"), "a dry berry source explains its lower production")
	await capture("08-dry-berry-inspector", 20)
	_focus(world.logistics.main_nest.cell)
	await click_at(cell_point(world.logistics.main_nest.cell))
	var nest := screen.nest_popup as NestMenu
	await click(nest.controls[&"residents"])
	expect(nest._population.text.contains("5 / 25") and nest._population.tooltip_text.contains("25%"), "the nest window explains extra capacity from adjacent wet ground")
	await capture("09-wet-ground-nest-capacity", 25)
	await key(KEY_ESCAPE)
	world.units.process_mode = Node.PROCESS_MODE_INHERIT
	var building_cell := Vector2i(10, 4)
	menu = await _open_construction()
	_focus(building_cell)
	await choose_building(menu, &"house")
	await click_at(cell_point(building_cell))
	await click(menu.controls[&"apply"])
	var site: ConstructionSite = world.build_controller.construction.at(building_cell)
	expect(site != null and world.inventory.quantity(world.inventory.type_by_id(&"wood")) == 54 and world.inventory.quantity(world.inventory.type_by_id(&"stone")) == 28, "applying the dry-soil plan earmarks exactly six wood and twelve stone")
	await capture("10-discounted-material-delivery", 20)
	for second in range(55):
		if world.registry.at(building_cell) is House: break
		await frames(30)
	var barracks := world.registry.at(building_cell) as House
	expect(barracks != null and barracks.resident_limit() == 6 and world.population.count() == 10, "real delivery and assembly open a discounted barracks with the adjacent wet-soil capacity bonus")
	await capture("11-completed-soil-aware-barracks", 30)
	await frames(300)
	await click_at(cell_point(Vector2i(9, 2)), MOUSE_BUTTON_RIGHT)
	await capture("12-working-colony-on-soils", 30)
	_focus(Vector2i(17, 9))
	await click_at(cell_point(Vector2i(17, 9)), MOUSE_BUTTON_RIGHT)
	await frames(8)
	expect(screen.hud.navigation_panel._detail.get_parsed_text().contains(tr("ui.terrain.impassable")), "water still displays impassability rather than an infinite movement time")
	await capture("13-water-is-impassable", 20)
	await _check_built_road(world, sand)
	Router.goto(&"main_menu")
	await frames(25)
	_finish()

func _check_rounded_soil() -> void:
	var cell := ROUNDED_ROCK
	screen.camera.set_level(3)
	_focus(cell)
	screen.hud.hide()
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var scale := Vector2(image.get_size()) / get_viewport().get_visible_rect().size
	var center := cell_point(cell) * scale
	var tile_span := (cell_point(cell + Vector2i.ONE) - cell_point(cell)) * scale
	var corners_in_ground := 0
	for direction in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		var point := Vector2i(center + Vector2(direction) * tile_span * 0.45)
		var corner := image.get_pixelv(point)
		if corner.r > corner.b:
			corners_in_ground += 1
	var rock := image.get_pixelv(Vector2i(center))
	expect(rock.b > rock.r and corners_in_ground >= 3, "the rocky cell has a stone center and rounded corners at high zoom")
	await capture("03a-rounded-soil-closeup", 20)
	screen.hud.show()
	screen.camera.set_level(2)

func _check_built_road(world: World, cell: Vector2i) -> void:
	var menu := await _open_construction()
	_focus(cell)
	await choose_building(menu, &"road")
	await click_at(cell_point(cell))
	await click(menu.controls[&"apply"])
	var map := world.map as TerrainMap
	expect(world.build_controller.construction.at(cell, true) != null, "the road begins as a physical construction site")
	for second in range(45):
		if map.surface_at(cell).kind == TerrainType.Kind.ROAD:
			break
		await frames(30)
	expect(map.surface_at(cell).kind == TerrainType.Kind.ROAD, "the carriers complete the road")
	_focus(cell)
	screen.hud.hide()
	world.units.hide()
	var rendered := await _surface_pixel(cell)
	# Roads now use an authored pebble overlay above the terrain shader.
	# Hiding that overlay should reveal the unchanged soil beneath the road.
	var roads := map.get_node("TerrainSurface/Roads") as Node2D
	roads.hide()
	var ground := await _surface_pixel(cell)
	roads.show()
	world.units.show()
	screen.hud.show()
	expect(not rendered.is_equal_approx(ground), "completed road pebbles remain visible above the terrain shader")
	await capture("14-built-road-visible", 25)

func _surface_pixel(cell: Vector2i) -> Color:
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var scale := Vector2(image.get_size()) / get_viewport().get_visible_rect().size
	return image.get_pixelv(Vector2i(cell_point(cell) * scale))

func _focus(cell: Vector2i) -> void:
	screen.camera.position = screen.world.route_service.cell_to_world(cell)
	if is_instance_valid(screen._construction):
		# Keep the target above the bottom-docked construction palette.
		screen.camera.position.y += 35.0 / screen.camera.zoom.y
	screen.camera.force_update_scroll()

func _grass_walkthrough() -> void:
	var benchmark := "--grass-bench" in OS.get_cmdline_user_args()
	while Router.is_navigating(): await frames(1)
	await Router.goto(&"match", LevelStore.load_level("builtin/five_soils"))
	await frames(40)
	screen = Router._current
	screen.hud.hide()
	screen.world.process_mode = Node.PROCESS_MODE_DISABLED
	if "--no-blades" in OS.get_cmdline_user_args():
		for patch in screen.world.map.get_node("TerrainSurface")._patches.values():
			patch.material.set_shader_parameter(&"draw_grass_blades", false)
	screen.camera.set_level(1)
	_focus(Vector2i(68, 43))
	await frames(30)
	await capture("bay-authored", 2)
	if benchmark:
		await _measure("bay", Vector2.ZERO)
	else:
		for level in [1, 2]:
			screen.camera.set_level(level)
			_focus(Vector2i(68, 43))
			await frames(90)
	_paint_seam(screen.world.map)
	screen.camera.set_level(2)
	_focus(Vector2i(123, 38))
	await frames(30)
	await capture("grass-seam", 2)
	if benchmark:
		await _measure("seam", Vector2(144, 0))
	else:
		for i in range(120):
			screen.camera.position.x += 1.2
			screen.camera.force_update_scroll()
			await frames(1)
		for level in range(screen.camera.settings.minimum_level, screen.camera.settings.maximum_level() + 1):
			screen.camera.set_level(level)
			_focus(Vector2i(128, 38))
			await capture("grass-zoom-%d" % level, 26)
	AppSettings.quit_game(0)

func _measure(label: String, travel: Vector2) -> void:
	var origin: Vector2 = screen.camera.position
	const SAMPLES := 240
	for trial in range(3):
		var times := PackedFloat64Array()
		screen.camera.position = origin
		await frames(30)
		var last := Time.get_ticks_usec()
		for i in range(SAMPLES):
			screen.camera.position = origin + travel * float(i) / SAMPLES
			screen.camera.force_update_scroll()
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			times.append((now - last) / 1000.0)
			last = now
		times.sort()
		print("GRASS ", label, " ", trial, " median_ms=", times[SAMPLES / 2], " p95_ms=", times[ceili(SAMPLES * 0.95) - 1])

func _paint_seam(map: TerrainMap) -> void:
	for x in range(110, 147):
		for y in range(27, 49):
			var id := &"soil"
			if y >= 42: id = &"dry"
			elif y < 35: id = &"fertile"
			map.paint_tile(Vector2i(x, y), map.catalog.by_id(id).tile, true)
		map.paint_tile(Vector2i(x, 38), map.catalog.by_id(&"road").tile, true)

func _check_turf() -> void:
	var map := screen.world.map as TerrainMap
	_paint_seam(map)
	screen.camera.set_level(3)
	_focus(Vector2i(128, 40))
	await frames(4)
	var surface := map.get_node("TerrainSurface")
	for patch in surface._patches.values():
		for key in [&"wind_amplitude", &"tooth_height", &"turf_side_width", &"turf_shadow_width"]:
			patch.material.set_shader_parameter(key, 0.0)
		patch.material.set_shader_parameter(&"draw_grass_blades", false)
	var image := await capture("02d-smooth-boundary", 1)
	var scale := Vector2(image.get_size()) / get_viewport().get_visible_rect().size
	for x in [127, 128]:
		var center := cell_point(Vector2i(x, 41)) * scale
		var span := cell_point(Vector2i(x, 42)).y * scale.y - center.y
		var cutoff: float = surface._patches[Vector2i.RIGHT].material.get_shader_parameter(&"land_types_cutoff")
		var crossing := roundi(center.y + span * cutoff)
		var upper := image.get_pixel(int(center.x), crossing - 1)
		var lower := image.get_pixel(int(center.x), crossing + 1)
		expect(upper.g > upper.r and lower.r > lower.g, "smooth turf ends at the material cutoff on column %d" % x)
	for patch in surface._patches.values():
		for key in [&"tooth_height", &"turf_side_width", &"turf_shadow_width"]:
			patch.material.set_shader_parameter(key, load("res://graphics/terrain/terrain_surface_material.tres").get_shader_parameter(key))
		patch.material.set_shader_parameter(&"draw_grass_blades", true)
	# Two diagonals, convex and concave corners, a one-cell land bridge and a three-way junction.
	var pattern := ["sdsffsss", "dssffdds", "sssdssds", "sddsssss", "sdsdsdds"]
	var kinds := {"s": &"soil", "d": &"dry", "f": &"fertile"}
	for y in range(pattern.size()):
		for x in range(pattern[y].length()):
			map.paint_tile(Vector2i(124 + x, 38 + y), map.catalog.by_id(kinds[pattern[y][x]]).tile, true)
	await frames(3)
	var still := await capture("02e-turf-corners", 3)
	for origin in [Vector2i(124, 38), Vector2i(126, 41)]:
		var mid := Vector2i((cell_point(origin) + cell_point(origin + Vector2i.ONE)) * scale * 0.5)
		var sample := still.get_pixelv(mid)
		expect(sample.r > sample.g and sample.b > 0.5, "diagonally touching turf leaves the center open")
	var road := Vector2i(128, 40)
	var bounds := Rect2i(Vector2i(cell_point(road) * scale) - Vector2i(40, 40), Vector2i(80, 80))
	var original := still.get_region(bounds)
	var roads := surface.get_node("Roads") as Node2D
	roads.hide()
	for id in [&"road", &"road_plus", &"soil"]:
		map.paint_tile(road, map.catalog.by_id(id).tile)
		await frames(2)
		await RenderingServer.frame_post_draw
		var ground := get_viewport().get_texture().get_image().get_region(bounds)
		expect(ground.get_data() == original.get_data(), "stationary turf beneath %s is unchanged" % id)
	roads.show()

func _open_construction() -> ConstructionMenu:
	await key(KEY_B)
	return screen._construction

func _button(editor: Control, text: String) -> Button:
	for button in editor.find_children("*", "Button", true, false):
		if button.text == text: return button
	return null

func _fixture() -> Dictionary:
	var tiles: Array = []
	for x in range(18):
		for y in range(10):
			var source: int = 5 + clampi((x - 2) / 3, 0, 4) if x >= 2 and x <= 16 else 3
			if Vector2i(x, y) == ROUNDED_ROCK:
				source = 6
			tiles.append([x, y, source, 0, 0, 0])
	tiles[tiles.size() - 1] = [17, 9, 3, 3, 0, 0]
	return {"version": 1, "tiles": tiles, "objects": [[10, 6, "build/base_nest"], [10, 8, "Food"], [3, 2, "AppleTree"], [9, 2, "AppleTree"]]}

func hover(cell: Vector2i) -> void:
	var event := InputEventMouseMotion.new()
	event.position = cell_point(cell)
	event.global_position = event.position
	get_viewport().push_input(event, true)
	await frames(6)

func _price_numbers(label: RichTextLabel) -> PackedStringArray:
	var values := PackedStringArray()
	for match in RegEx.create_from_string("\\d+").search_all(label.get_parsed_text()):
		values.append(match.get_string())
	return values
