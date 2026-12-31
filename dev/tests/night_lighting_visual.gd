extends "res://dev/tests/ui_runner.gd"
## Render the shipped bay at a fixed point on the night timeline.
const ISLAND: AuthoredLevel = preload("res://game/worlds/maps/tidal_shards.tres")
const CANTEEN: SceneBuildOption = preload("res://game/colony/food/canteen.tres")
const BARRACKS: SceneBuildOption = preload("res://game/colony/nests/barracks.tres")
const TOWER: SceneBuildOption = preload("res://game/combat/defenses/tower.tres")
const NightLanterns := preload("res://graphics/evening/night_lanterns.gd")

var lanterns: NightLanterns
var world: World

func _run() -> void:
	get_viewport().add_child(BOOT.instantiate())
	await frames(40)
	var layout := ISLAND.data()
	layout["wave_mode"] = true
	Router.goto(&"match", layout)
	await frames(45)
	screen = Router._current
	world = screen.world
	screen.camera.position = world.logistics.main_nest.global_position
	screen.camera.force_update_scroll()
	world.day_night_cycle.restore_time(160.0)
	await frames(90)
	await capture("match", 2)
	screen.hud.hide()
	# Keep particles and simulation motion out of pixel comparisons.
	screen.get_node("DayNightLighting/EveningAtmosphere").hide()
	lanterns = screen.get_node("DayNightLighting/NightLanterns")
	world.process_mode = Node.PROCESS_MODE_DISABLED
	for resident in world.population.agents():
		resident.hide()
	world.day_night_cycle.restore_time(160.0)
	screen.camera.set_level(3)
	await frames(3)
	var lit := await capture("bay", 2)
	AppSettings.show_grid = true
	AppSettings.apply()
	await capture("grid", 2)
	AppSettings.show_grid = false
	AppSettings.apply()
	lanterns.enabled = false
	var unlit := await capture("no-lights", 2)
	var outside := _pixel(Vector2(66.5, 44.5))
	var inside := _pixel(Vector2(69.85, 44.2))
	expect(lit.get_pixelv(outside) == unlit.get_pixelv(outside), "night palette outside the union is unchanged")
	expect(lit.get_pixelv(inside) != unlit.get_pixelv(inside), "the overlap lights the ground")
	for y: float in [46.35, 46.65]:
		var bush := _pixel(Vector2(68.5, y))
		expect((lit.get_pixelv(bush) != unlit.get_pixelv(bush)) == (y < 46.5), "the bush is lit only inside the circle")
	lanterns.enabled = true
	var food := world.registry.at(Vector2i(70, 44))
	food.hide()
	var single := await capture("single", 2)
	expect(lit.get_pixelv(inside) == single.get_pixelv(inside), "two lights give exactly the same color as one")
	food.show()
	world.day_night_cycle.restore_time(0.0)
	var daylight := await capture("day", 2)
	lanterns.enabled = false
	var day_off := await capture("day-off", 2)
	expect(daylight.get_pixelv(inside) == day_off.get_pixelv(inside), "local lights disappear in daylight")
	lanterns.enabled = true
	world.day_night_cycle.restore_time(160.0)
	await _check_ants()
	screen.camera.set_level(screen.camera.settings.maximum_level())
	await capture("close", 2)
	screen.camera.set_level(2)
	screen.camera.pan(Vector2(32, -16))
	await frames(3)
	var wide := await capture("wide", 2)
	var unlit_color := wide.get_pixelv(_pixel(Vector2(64.5, 45.3)))
	var extra := _place(CANTEEN, Vector2i(64, 45))
	var separate := await capture("separate", 2)
	expect(separate.get_pixelv(_pixel(Vector2(64.5, 45.3))) != unlit_color, "a newly built canteen lights a separate patch")
	extra.demolish()
	extra.free()
	await frames(2)
	var cleared := await capture("removed", 2)
	expect(cleared.get_pixelv(_pixel(Vector2(64.5, 45.3))) == unlit_color, "removing a building clears its disc")
	await _check_tower()
	for y in range(41, 50, 2):
		for x in range(63, 75, 2):
			var cell := Vector2i(x, y)
			if world.registry.at(cell) == null and world.route_service.walkable(cell):
				_place(BARRACKS if (x + y) % 4 == 0 else CANTEEN, cell)
	await frames(3)
	await capture("dense", 2)
	# Check the whole interior, including junctions between single buildings and the main nest.
	var coverage: Texture2D = lanterns.ant_light.get_shader_parameter(&"light_mask")
	var mask := coverage.get_image()
	var start := _pixel(Vector2(66.5, 42.5))
	var end := _pixel(Vector2(72.5, 48.5))
	var interior := mask.get_region(Rect2i(start, end - start))
	expect(interior.detect_alpha() == Image.ALPHA_NONE, "dense blocks have no dark pinholes or diamonds")
	screen.camera.set_level(screen.camera.settings.minimum_level)
	await capture("overview", 2)
	Router.goto(&"main_menu")
	await frames(45)
	_finish()

func _pixel(tiles: Vector2) -> Vector2i:
	var transform := get_viewport().get_stretch_transform() * get_viewport().canvas_transform
	return Vector2i(transform * (tiles * world.route_service.cell_size()))

func _check_tower() -> void:
	screen.camera.set_level(1)
	var tower := _place(TOWER, Vector2i(64, 45))
	await frames(3)
	var frame := await capture("tower", 2)
	var coverage: Texture2D = lanterns.ant_light.get_shader_parameter(&"light_mask")
	var mask := coverage.get_image()
	var center := tower.global_position / world.route_service.cell_size()
	var edge := center + Vector2.LEFT * world.combat.rules.tower_range_cells
	expect(mask.get_pixelv(_pixel(edge + Vector2.RIGHT * 0.25)).a == 1.0, "tower light reaches the firing radius")
	expect(mask.get_pixelv(_pixel(edge + Vector2.LEFT * 0.25)).a == 0.0, "tower light stops at the firing radius")
	# Cross the 2×2 nest's left light boundary on bare ground below the road.
	var outside := _pixel(Vector2(67.0, 45.5))
	var inside := _pixel(Vector2(67.75, 45.5))
	var tower_light := frame.get_pixelv(outside)
	var building_light := frame.get_pixelv(inside)
	expect(tower_light.b > tower_light.r, "tower light is blue")
	expect(building_light.r > building_light.b, "ordinary light covers the tower light")
	expect(tower_light.get_luminance() < building_light.get_luminance(), "tower light is dimmer than ordinary light")
	var darkest := tower_light.get_luminance()
	for x in range(outside.x, inside.x):
		darkest = minf(darkest, frame.get_pixel(x, inside.y).get_luminance())
	expect(darkest < tower_light.get_luminance(), "ordinary light keeps its dark outline over tower light")
	tower.demolish()
	tower.free()
	await frames(3)
	var removed := await capture("tower-removed", 2)
	expect(removed.get_pixelv(inside) == building_light, "removing the tower leaves ordinary light unchanged")
	screen.camera.set_level(2)

func _check_ants() -> void:
	var ant := world.population.agents()[0]
	ant.show()
	var visual := AntVisual.find_for(ant)
	var center := Vector2(69, 45) * world.route_service.cell_size()
	ant.status = AntAgent.Status.WALKING
	ant.status_changed.emit(ant.status)
	var colors: Array[Color] = []
	var abdomens: Array[Color] = []
	for offset: float in [-2.0, -lanterns.nest_radius, -1.2, 1.0, 3.2]:
		ant.global_position = center + Vector2.RIGHT * offset * world.route_service.cell_size() - visual.position
		await frames(2)
		var frame := await capture("ant-%d" % colors.size(), 1)
		var thorax := _pixel(Vector2(69 + offset, 45))
		var abdomen := _pixel(visual._body._abdomen_shape.global_position / world.route_service.cell_size())
		colors.append(frame.get_pixelv(thorax))
		abdomens.append(frame.get_pixelv(abdomen))
		if offset == -1.2:
			world.day_night_cycle.restore_time(0.0)
			var day := await capture("ant-day", 1)
			expect(day.get_pixelv(thorax) == frame.get_pixelv(thorax), "lit ant body matches daylight")
			expect(day.get_pixelv(abdomen) == frame.get_pixelv(abdomen), "lit abdomen matches its daytime role color")
			world.day_night_cycle.restore_time(160.0)
	expect(colors[0] != colors[2] and colors[0] == colors[4], "the ant changes color in light and recovers outside")
	expect(colors[2] == colors[3], "overlapping sources leave the ant at the same brightness")
	expect(abdomens[0] != abdomens[2] and abdomens[0] == abdomens[4], "the abdomen glows only outside the light")
	expect(abdomens[2] == abdomens[3], "the daytime role color holds through the overlap")

func _place(option: SceneBuildOption, cell: Vector2i) -> Building:
	var building: Building = option.scene.instantiate()
	expect(building.setup(cell, option), "fixture building is valid")
	world.buildings.add_child(building)
	building.global_position = world.route_service.cell_to_world(cell)
	world.registry.register(building)
	return building
