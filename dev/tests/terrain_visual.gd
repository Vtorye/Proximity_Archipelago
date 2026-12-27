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
	if "--rock-preview" in OS.get_cmdline_user_args() or "--rock-bench" in OS.get_cmdline_user_args():
		await _rock_preview()
		return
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
	var material := preload("res://graphics/terrain/terrain_surface_material.tres") as ShaderMaterial
	var shadow: Color = material.get_shader_parameter(&"coast_shadow_color")
	screen.hud.hide()
	await RenderingServer.frame_post_draw
	var overview := get_viewport().get_texture().get_image()
	var fit := Vector2(overview.get_size()) / get_viewport().get_visible_rect().size
	var left := Vector2i(cell_point(Vector2i(0, 5)) * fit)
	var right := Vector2i(cell_point(Vector2i(17, 5)) * fit)
	expect(_has_outline(overview, right, Vector2i(overview.get_width() - right.x, 0), shadow), "the right shore casts a shadow")
	expect(not _has_outline(overview, left, Vector2i(-left.x, 0), shadow), "the left shore has no shadow")
	screen.camera.set_level(3)
	_focus(cell)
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
	# Row 9 crosses uninterrupted strips of rock, dry soil, wet soil and sand.
	var soil_ink: Color = material.get_shader_parameter(&"soil_outline_color")
	var row := Vector2i(center + Vector2(0, tile_span.y))
	var dx := Vector2i(roundi(tile_span.x), 0)
	var dy := Vector2i(0, roundi(tile_span.y))
	expect(_has_outline(image, row - dx * 2, dx, material.get_shader_parameter(&"rock_outline_color")), "rock has an outline against dry soil")
	expect(not _has_outline(image, row, dx, soil_ink), "adjacent dry cells have no internal outline")
	expect(_has_outline(image, row + dx, dx, soil_ink), "dry and wet soil have a shared outline")
	expect(_has_outline(image, row + dx * 4, dx, soil_ink), "wet soil and sand have a shared outline")
	expect(_has_outline(image, row, dy, material.get_shader_parameter(&"coast_color")), "the shore has an outline against the water")
	expect(_has_outline(image, row, dy, shadow), "the lower shore retains a separate shadow below the outline")
	await capture("03a-rounded-soil-closeup", 20)
	screen.hud.show()
	screen.camera.set_level(2)

func _has_outline(image: Image, start: Vector2i, span: Vector2i, ink: Color) -> bool:
	var bounds := Rect2i(Vector2i.ZERO, image.get_size())
	var step := span.sign()
	for i in range(absi(span.x) + absi(span.y)):
		var point := start + step * i
		if not bounds.has_point(point):
			break
		var color := image.get_pixelv(point)
		if absi(color.r8 - ink.r8) <= 1 and absi(color.g8 - ink.g8) <= 1 and absi(color.b8 - ink.b8) <= 1:
			return true
	return false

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

func _rock_preview() -> void:
	while Router.is_navigating(): await frames(1)
	await Router.goto(&"match", LevelStore.load_level("builtin/five_soils"))
	await frames(40)
	screen = Router._current
	screen.hud.hide()
	var world: World = screen.world
	world.process_mode = Node.PROCESS_MODE_DISABLED
	var map: TerrainMap = world.map
	var args := OS.get_cmdline_user_args()
	var benchmark := "--rock-bench" in args
	var surface := map.get_node("TerrainSurface")
	if "--flat-rock" in args:
		for patch in surface._patches.values():
			patch.material.set_shader_parameter(&"draw_rock_slabs", false)
	for level in [1, 2]:
		screen.camera.set_level(level)
		_focus(Vector2i(75, 39))
		await capture("rock-authored-%d" % level, 3)
	if benchmark:
		await _measure("rock-quarry", Vector2.ZERO)
	else:
		_focus(Vector2i(65, 19))
		await capture("rock-second-quarry", 3)
		_focus(Vector2i(79, 47))
		await capture("rock-wet-quarry", 3)
		_focus(Vector2i(75, 39))
		for step: float in [1.6, 2.6]:
			for patch in surface._patches.values():
				patch.material.set_shader_parameter(&"rock_step", step)
			await capture("rock-step-%.1f" % step, 3)
		var material := preload("res://graphics/terrain/terrain_surface_material.tres") as ShaderMaterial
		for patch in surface._patches.values():
			patch.material.set_shader_parameter(&"rock_step", material.get_shader_parameter(&"rock_step"))
		var rules: IslandGenerationRules = world.island_generation
		var objects: Array[Node] = []
		objects.assign(world.placed_buildings())
		TerrainPainter.populate(map, objects, rules, rules.soil_seed)
		await frames(3)
		for cell: Vector2i in [Vector2i(75, 39), Vector2i(65, 19), Vector2i(79, 47), Vector2i(68, 43)]:
			_focus(cell)
			await capture("rock-generated-%d-%d" % [cell.x, cell.y], 3)
	for x in range(110, 147):
		for y in range(27, 49):
			map.paint_tile(Vector2i(x, y), map.catalog.by_id(&"rocky").tile, true)
	await frames(3)
	if "--flat-rock" in args:
		for patch in surface._patches.values():
			patch.material.set_shader_parameter(&"draw_rock_slabs", false)
	_focus(Vector2i(128, 40))
	if benchmark:
		await _measure("rock-seam", Vector2(144, 0))
	else:
		for level in range(screen.camera.settings.minimum_level, screen.camera.settings.maximum_level() + 1):
			screen.camera.set_level(level)
			_focus(Vector2i(128, 40))
			await capture("rock-seam-%d" % level, 3)
		await _check_rock_stability(map)
	_finish()

func _check_rock_stability(map: TerrainMap) -> void:
	var rocky := map.catalog.by_id(&"rocky").tile
	for y in range(-20, -4):
		for x in range(-12, 12):
			map.paint_tile(Vector2i(x, y), rocky, true)
	var surface := map.get_node("TerrainSurface")
	var roads := surface.get_node("Roads") as Node2D
	var target := Vector2i(-1, -12)
	screen.camera.set_level(2)
	_focus(Vector2i(0, -12))
	await frames(3)
	var overview: Image = await capture("rock-negative-seam", 1)
	var fit := Vector2(overview.get_size()) / get_viewport().get_visible_rect().size
	var center := Vector2i(cell_point(target) * fit)
	var radius := roundi(cell_point(target + Vector2i.RIGHT).distance_to(cell_point(target)) * fit.x * 0.8)
	var bounds := Rect2i(center - Vector2i.ONE * radius, Vector2i.ONE * radius * 2)
	var original := overview.get_region(bounds)
	await frames(24)
	expect(original.get_data() == (await _rock_region(bounds)).get_data(), "rock stays still with the camera fixed")

	var patch := surface._patches[Vector2i(-1, -1)] as Sprite2D
	var origin: Vector2 = patch.get_instance_shader_parameter(&"patch_origin")
	map.paint_tile(Vector2i(-12, -24), rocky, true)
	var moved := await _rock_region(bounds)
	expect(patch.get_instance_shader_parameter(&"patch_origin") != origin, "the fixture moves the negative patch origin")
	var max_error := 0.0
	for y in range(original.get_height()):
		for x in range(original.get_width()):
			var diff := original.get_pixel(x, y) - moved.get_pixel(x, y)
			max_error = maxf(max_error, maxf(absf(diff.r), maxf(absf(diff.g), absf(diff.b))))
	expect(max_error <= 1.01 / 255.0, "rock-colored pixels survive a patch origin shift (max error %.3f)" % (max_error * 255.0))

	map.paint_tile(target, map.catalog.by_id(&"soil").tile, true)
	expect((await _rock_region(bounds)).get_data() != moved.get_data(), "soil covers the rock pattern")
	map.paint_tile(target, rocky, true)
	expect((await _rock_region(bounds)).get_data() == moved.get_data(), "repainting rock recovers the original pattern")

	for id in [&"road", &"road_plus"]:
		map.paint_tile(target, map.catalog.by_id(id).tile)
		roads.show()
		expect((await _rock_region(bounds)).get_data() != moved.get_data(), "%s draws over rock" % id)
		roads.hide()
		expect(map.ground_at(target).id == &"rocky" and (await _rock_region(bounds)).get_data() == moved.get_data(),
			"%s reveals the original rock with its overlay hidden" % id)
	map.paint_tile(target, map.catalog.by_id(&"soil").tile)
	roads.show()
	expect(map.surface_at(target).id == &"rocky" and (await _rock_region(bounds)).get_data() == moved.get_data(),
		"restoring the ground in play removes the road and recovers rock")

func _rock_region(bounds: Rect2i) -> Image:
	await frames(3)
	await RenderingServer.frame_post_draw
	return PixelCapture.from_viewport(get_viewport(), get_window().size).get_region(bounds)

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
		var rules: IslandGenerationRules = screen.world.island_generation
		var objects: Array[Node] = []
		objects.assign(screen.world.placed_buildings())
		TerrainPainter.populate(screen.world.map, objects, rules, rules.soil_seed)
		await frames(3)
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
	var first := get_viewport().get_texture().get_image()
	await frames(24)
	await RenderingServer.frame_post_draw
	var moved := get_viewport().get_texture().get_image()
	var size := first.get_size()
	var field := Rect2i(0, size.y / 3, size.x, size.y / 3)
	var edge := Rect2i(0, roundi(size.y * 0.75), size.x, size.y / 10)
	var blades_enabled: bool = surface._patches[Vector2i.RIGHT].material.get_shader_parameter(&"draw_grass_blades")
	var field_changed := first.get_region(field).get_data() != moved.get_region(field).get_data()
	if blades_enabled:
		expect(field_changed, "wind animates the turf while the camera is stationary")
		_check_blade_paint(moved.get_region(field), map, surface._patches[Vector2i.RIGHT].material)
	else:
		expect(not field_changed, "turf stays still with blades disabled")
		var plain := Image.create_empty(field.size.x, field.size.y, false, moved.get_format())
		plain.fill(map.catalog.by_id(&"soil").surface_tint)
		expect(moved.get_region(field).get_data() == plain.get_data(), "no blade outlines remain on the plain soil strip")
	expect(first.get_region(edge).get_data() == moved.get_region(edge).get_data(), "wind does not displace the outline or the exposed ground")
	_check_outline_width(moved, map, surface._patches[Vector2i.RIGHT].material)
	for patch in surface._patches.values():
		for key in [&"wind_amplitude", &"edge_wave_height", &"outline_width"]:
			patch.material.set_shader_parameter(key, 0.0)
		patch.material.set_shader_parameter(&"draw_grass_blades", false)
	await capture("02d-smooth-boundary", 1)
	# Read the fitted canvas directly. Saved screenshots may include window bars.
	var image := get_viewport().get_texture().get_image()
	var scale := Vector2(image.get_size()) / get_viewport().get_visible_rect().size
	for x in [127, 128]:
		var center := cell_point(Vector2i(x, 41)) * scale
		var span := cell_point(Vector2i(x, 42)).y * scale.y - center.y
		var cutoff: float = surface._patches[Vector2i.RIGHT].material.get_shader_parameter(&"land_types_cutoff")
		# Pixel centers lie half a pixel below integer canvas coordinates.
		var crossing := floori(center.y + span * cutoff)
		var upper := image.get_pixel(int(center.x), crossing - 1)
		var lower := image.get_pixel(int(center.x), crossing + 1)
		# Compare the blue channel halfway between the two painted colors.
		# An antialiased pixel may already have more red than green on turf.
		var midpoint := (map.catalog.by_id(&"soil").surface_tint.b + map.catalog.by_id(&"dry").surface_tint.b) * 0.5
		expect(upper.b < midpoint and lower.b > midpoint, "smooth turf ends at the material cutoff on column %d" % x)
	for patch in surface._patches.values():
		for key in [&"edge_wave_height", &"outline_width"]:
			patch.material.set_shader_parameter(key, load("res://graphics/terrain/terrain_surface_material.tres").get_shader_parameter(key))
		patch.material.set_shader_parameter(&"draw_grass_blades", blades_enabled)
	# Two diagonals, convex and concave corners, a one-cell land bridge and a three-way junction.
	var pattern := ["sdsffsss", "dssffdds", "sssdssds", "sddsssss", "sdsdsdds"]
	var kinds := {"s": &"soil", "d": &"dry", "f": &"fertile"}
	for y in range(pattern.size()):
		for x in range(pattern[y].length()):
			map.paint_tile(Vector2i(124 + x, 38 + y), map.catalog.by_id(kinds[pattern[y][x]]).tile, true)
	await frames(3)
	await capture("02e-turf-corners", 3)
	var still := get_viewport().get_texture().get_image()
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

func _check_blade_paint(field: Image, map: TerrainMap, material: ShaderMaterial) -> void:
	# The middle band is plain soil. Look for an opaque rim on both sides
	# of a soil-colored interior, ignoring antialiased boundary pixels.
	var fill := map.catalog.by_id(&"soil").surface_tint
	var darkening: float = material.get_shader_parameter(&"blade_outline_darkening")
	var rim := fill * (1.0 - darkening)
	var pixels_per_cell := (cell_point(Vector2i.RIGHT) - cell_point(Vector2i.ZERO)).length() * field.get_width() / get_viewport().get_visible_rect().size.x
	var blade_width: float = material.get_shader_parameter(&"blade_width")
	for y in range(field.get_height()):
		var left := -1
		var filled := false
		for x in range(field.get_width()):
			var sample := field.get_pixel(x, y)
			if absi(sample.g8 - rim.g8) <= 1 and absi(sample.r8 - rim.r8) <= 1:
				if filled and x - left <= blade_width * pixels_per_cell:
					expect(true, "blades have a solid rim and the local soil fill")
					return
				left = x
				filled = false
			elif left >= 0 and sample.to_rgba32() == fill.to_rgba32():
				filled = true
	expect(false, "blades have a solid rim and the local soil fill")

func _check_outline_width(image: Image, map: TerrainMap, material: ShaderMaterial) -> void:
	# Measure perpendicular to the wave at crests, troughs and slopes across the patch seam.
	var scale := Vector2(image.get_size()) / get_viewport().get_visible_rect().size
	var center := cell_point(Vector2i(128, 41)) * scale
	var span := cell_point(Vector2i(128, 42)).y * scale.y - center.y
	var width: float = material.get_shader_parameter(&"outline_width")
	var amplitude: float = material.get_shader_parameter(&"edge_wave_height")
	var wavelength: float = material.get_shader_parameter(&"edge_wave_step")
	var cutoff: float = material.get_shader_parameter(&"land_types_cutoff")
	var ink: Color = material.get_shader_parameter(&"outline_color")
	var soil := map.catalog.by_id(&"soil").surface_tint
	var dry := map.catalog.by_id(&"dry").surface_tint
	var max_error := 0.0
	for x in range(int(center.x - span), int(center.x + span)):
		var phase := TAU * (128.5 + (x + 0.5 - center.x) / span) / wavelength
		var y := center.y + (cutoff - amplitude * sin(phase)) * span
		var slope := amplitude * TAU / wavelength * cos(phase)
		var run := 0
		for row in range(floori(y - width * span), ceili(y + width * span)):
			var background := soil if row + 0.5 < y else dry
			if image.get_pixel(x, row).g < (ink.g + background.g) * 0.5:
				run += 1
		max_error = maxf(max_error, absf(run / sqrt(1.0 + slope * slope) - width * span))
	expect(max_error <= 1.0, "wave outline keeps its normal width within one raster pixel (error %.2f)" % max_error)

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
