extends "res://dev/tests/ui_runner.gd"
## A real input walkthrough. The colony uses the shipped budget and normal simulation speed.

func _run() -> void:
	seed(20261107)
	AppSettings.reset_defaults()
	get_viewport().add_child(load("res://game/application/boot.tscn").instantiate())
	await frames(35)
	await click(Router._current.controls[&"maps"])
	await frames(25)
	var editor: Control = Router._current
	var found := false
	for index in range(editor._saved.item_count):
		if editor._saved.get_item_metadata(index) == "builtin/tidal_shards":
			editor._saved.select(index)
			found = true
			break
	expect(found, "the authored archipelago is available without importing a file")
	await click(_editor_button(editor, "ui.map.load"))
	editor._camera.set_level(editor._camera.settings.minimum_level)
	expect(editor._title.text == "Осколки прилива" and not editor._dirty, "the bundled map opens ready to play or edit")
	await capture("01-authored-map-editor", 30)
	await click(_editor_button(editor, "ui.menu.play"))
	await frames(30)
	expect(Router.current_screen_key() == &"match", "the authored map launches directly from the map menu")
	screen = Router._current
	var world: World = screen.world
	# This map/logistics walkthrough uses normal movement and authored stock without a deadline.
	world.match_controller.countdown_enabled = false
	expect(world.map_size == Vector2i(136, 84) and world.population.count() == 5, "the full-size authored map starts with its intended colony")
	screen.camera.set_level(0)
	await click(screen.hud.controls[&"zoom_out"])
	expect(screen.camera.level == screen.camera.settings.minimum_level and screen.camera.zoom == Vector2(0.25, 0.25) * screen.camera.settings.base_zoom and screen.hud.controls[&"zoom_out"].disabled, "the overview zoom button reaches its quarter-scale limit")
	await capture("02-archipelago-overview", 45)
	screen.hud.hide()
	await capture("02a-unobstructed-archipelago", 30)
	screen.hud.show()
	screen.camera.set_level(2)
	screen.camera.position = world.logistics.main_nest.global_position
	screen.camera.force_update_scroll()
	await frames(5)
	await capture("03-starter-bay", 30)
	await key(KEY_B)
	var menu := screen._construction as ConstructionMenu
	await choose_building(menu, &"house")
	await click_at(cell_point(Vector2i(64, 42)))
	await choose_building(menu, &"road")
	for x in range(64, 76):
		await click_at(cell_point(Vector2i(x, 44)))
	for y in range(39, 44):
		await click_at(cell_point(Vector2i(75, y)))
	for y in range(41, 44):
		await click_at(cell_point(Vector2i(65, y)))
	await click_at(cell_point(Vector2i(68, 45)))
	await click_at(cell_point(Vector2i(68, 46)))
	expect(menu.draft.budget_check().allowed(), "the real starter budget pays for the first camp and connecting paths")
	await capture("04-camps-and-roads-plan", 30)
	await key(KEY_ENTER)
	expect(world.build_controller.construction.sites.size() > 0 and world.population.count() == 5, "committing the camp queues physical construction")
	for second in range(180):
		if world.population.count() >= 10: break
		await frames(30)
	expect(world.population.count() == 10, "delivered materials and assembly open the first camp")
	var house_option: BuildOption = load("res://game/colony/nests/barracks.tres")
	for second in range(180):
		if world.build_controller.check(house_option, Vector2i(74, 40)).allowed(): break
		await frames(30)
	await key(KEY_B)
	menu = screen._construction
	await choose_building(menu, &"house")
	await click_at(cell_point(Vector2i(74, 40)))
	expect(menu.draft.size() == 1 and menu.draft.budget_check().allowed(), "real production funds the second camp after the first expansion")
	await key(KEY_ENTER)
	for second in range(180):
		if world.population.count() >= 15: break
		await frames(30)
	expect(world.population.count() == 15, "delivered and assembled camps expand the colony to fifteen ants")
	# Current royal orders reward completed construction rather than an instant stock claim.
	await key(KEY_T)
	await click(screen.hud.task_panel._category)
	var offer: TaskOffer
	for request: TaskRequest in screen.hud.task_panel._requests.get_children():
		for candidate: TaskOffer in request._offers:
			if candidate.order.variant.id == &"build":
				offer = candidate
				break
		if offer != null: break
	expect(offer != null, "the task strip offers an authored construction reward")
	await click(offer.placement)
	menu = screen._construction
	var feast_cell := Vector2i(70, 43)
	for second in range(180):
		if world.build_controller.check(offer.order.variant.building, feast_cell).allowed(): break
		await frames(30)
	await click_at(cell_point(feast_cell))
	expect(menu.draft.size() == 1 and menu.draft.budget_check().allowed(), "working camps fund a real royal-order placement")
	await key(KEY_ENTER)
	for second in range(180):
		if world.tasks.completed_count >= 1: break
		await frames(30)
	expect(world.tasks.completed_count >= 1 and world.inventory.quantity(world.inventory.type_by_id(&"royal")) >= 1, "normal-speed workers complete the order and earn an expansion crown")
	await capture("05-earned-expansion-crown", 30)
	await key(KEY_B)
	menu = screen._construction as ConstructionMenu
	var base_cell := Vector2i(67, 21)
	var base_option: BuildOption = load("res://game/colony/nests/base_nest.tres")
	# Bases now occupy four cells; keep the outpost near the authored northern deposits.
	for candidate in [Vector2i(67, 21), Vector2i(67, 20), Vector2i(66, 21), Vector2i(66, 20)]:
		if world.build_controller.check(base_option, candidate).allowed():
			base_cell = candidate
			break
	screen.camera.position = world.route_service.cell_to_world(base_cell)
	screen.camera.force_update_scroll()
	await choose_building(menu, &"base_nest")
	await click_at(cell_point(base_cell))
	await capture("06-northern-base-plan", 30)
	await key(KEY_ENTER)
	var base := world.registry.at(base_cell) as House
	expect(base != null and base.is_main_nest and world.population.count() == 20, "an earned crown establishes a base on the northern stone island")
	await frames(300)
	await click_at(cell_point(Vector2i(65, 19)))
	await capture("07-northern-stone-colony", 30)
	await key(KEY_N)
	await key(KEY_N)
	await click_at(cell_point(base_cell), MOUSE_BUTTON_RIGHT)
	# A house click opens its window; close it before inspecting the world field.
	if Router.has_overlay(): await key(KEY_ESCAPE)
	await capture("08-island-navigation", 30)
	await key(KEY_N)
	await key(KEY_N)
	screen.camera.set_level(screen.camera.settings.minimum_level)
	await capture("09-developed-archipelago", 45)
	Router.goto(&"main_menu")
	await frames(35)
	print("SCENARIO FRAMES ", Engine.get_process_frames())
	_finish()

func _editor_button(editor: Control, label: String) -> Button:
	for button in editor.find_children("*", "Button", true, false):
		if button.text == label:
			return button
	return null
