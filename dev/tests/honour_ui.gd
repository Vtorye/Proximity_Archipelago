extends "res://dev/tests/ui_runner.gd"
## Plays the prologue on the authored map using its normal economy and command paths.

var _raw_stone := "--raw-stone" in OS.get_cmdline_user_args()

func _run() -> void:
	seed(8123)
	get_viewport().add_child(BOOT.instantiate())
	if not await _until(func(): return Router.current_screen_key() == &"main_menu" and not Router.is_navigating()):
		return
	# Existing Honour saves still use the authored prologue and its own rules.
	Router.goto(&"match", {"tutorial": true, "honour_prologue": true})
	if not await _until(func(): return Router.current_screen_key() == &"match" and not Router.is_navigating()):
		return
	var snapshot := SessionSave.capture(Router._current.world)
	Router.goto(&"match", {"snapshot": snapshot, "save_path": _output.path_join("honour-playtest.save")})
	if not await _until(func(): return Router.current_screen_key() == &"match" and not Router.is_navigating()):
		return
	screen = Router._current
	var world: World = screen.world
	var chapter := world.chapter as HonourPrologue
	if not _require(chapter != null, "Match still supports the Honour prologue"):
		return
	expect(chapter.ship() != null and not chapter.ship().accepting_cargo, "the empty barge is already on the authored map")
	expect(not world.inventory.quantities_known, "material totals are hidden in the opening")
	for line in range(10):
		if screen.story.get_node("%NameInput").is_visible_in_tree():
			break
		await key(KEY_ENTER)
	if await _until(func(): return screen.story.get_node("%NameInput").is_visible_in_tree(), 60, false):
		await _capture_milestone("01-name")
		var letter := InputEventKey.new()
		letter.pressed = true
		letter.physical_keycode = KEY_M
		letter.keycode = KEY_M
		letter.unicode = 77
		get_viewport().push_input(letter, true)
		await _until(func(): return not screen.story.get_node("%NameInput").is_visible_in_tree(), 180, false)
		expect(not screen.story.get_node("%NameInput").is_visible_in_tree(), "the Queen interrupts the name field")
	else:
		expect(false, "the opening presents the Queen's name prompt")
	await _skip_story()
	Engine.time_scale = 1.0
	if not _require(chapter.phase == HonourPrologue.Phase.CAMERA, "the opening gives control to the player"):
		return
	await _capture_milestone("01b-camera")
	if _raw_stone:
		await click(screen.story.get_node("%PracticeDone"))
		await click(screen.story.get_node("%PracticeDone"))
	else:
		await click(screen.hud.get_node("%ZoomIn"))
		Input.action_press(&"camera_right")
		await frames(32)
		Input.action_release(&"camera_right")
		if not await _phase(chapter, HonourPrologue.Phase.RECRUIT, 60):
			return
		await frames(6)
		await _capture_milestone("01c-home")
		var home := world.logistics.main_nest
		var residents := home.residents.size()
		await click_at(cell_point(home.cell))
		var nest := screen.nest_popup as NestMenu
		if not _require(nest != null, "the marked nest opens its own menu"):
			return
		await click(nest.controls[&"residents"])
		await _capture_milestone("01d-hire")
		await click(nest.controls[&"buy_carrier"])
		expect(home.residents.size() == residents + 1, "a real recruit completes the lesson")
		await click(screen.hud.get_node("%ZoomOut"))
	Engine.time_scale = 8.0
	await _capture_milestone("01e-statue")
	if not _require(chapter.phase == HonourPrologue.Phase.STATUE, "opening reaches free construction"):
		return
	var controller := world.build_controller
	var road := _option(world, &"road")
	var gate := chapter.rules.order_cell
	var crossing := world.route_service.request_route(gate + Vector2i.LEFT, gate + Vector2i.RIGHT)
	var initial_cost := crossing.cost
	await key(KEY_N)
	expect(screen.navigation_overlay.mode != NavigationOverlay.Mode.HIDDEN, "N opens the shared navigation overlay")
	for mode in range(4):
		await key(KEY_N)
	await click(screen.hud.get_node("%TasksTab"))
	var panel: TaskPanel = screen.hud.task_panel
	await click(panel.get_node("%Category"))
	var request: Node = panel.get_node("%Requests").get_child(0)
	var offer := request.get_node("%Offers").get_child(0) as TaskOffer
	await click(offer.placement)
	if not _require(screen._construction != null, "the effigy card opens placement"):
		return
	var menu: ConstructionMenu = screen._construction
	await click_at(cell_point(gate))
	await click(menu.controls[&"apply"])
	if not _require(world.construction_service.at(gate) != null, "the normal construction UI commits the effigy"):
		return
	await _capture_milestone("02-effigy")
	if not await _phase(chapter, HonourPrologue.Phase.STOCK):
		return
	expect(world.inventory.quantities_known, "the stocktake reveals the actual reserves")
	expect(world.route_service.request_route(gate + Vector2i.LEFT, gate + Vector2i.RIGHT).cost > initial_cost, "the statue cuts the short path")
	await _skip_story()
	await key(KEY_B)
	await open_build_picker()
	menu = screen._construction
	var partition_cell := Vector2i(14, 16)
	await click(menu.controls[&"demolish"])
	screen._focus_chapter_cell(partition_cell)
	await frames(5)
	await click_at(cell_point(partition_cell))
	expect(menu.draft.size() == 1, "an ordinary partition is markable for demolition")
	var crown := world.inventory.type_by_id(&"royal")
	var crowns_before := world.inventory.quantity(crown)
	screen._focus_chapter_cell(gate)
	await frames(5)
	await click_at(cell_point(gate))
	if not await _phase(chapter, HonourPrologue.Phase.MIRACLE):
		return
	expect(world.registry.at(gate).royal_order, "attempted demolition leaves the commissioned statue standing")
	expect(world.inventory.quantity(crown) == crowns_before, "attempted demolition does not charge a crown")
	await _skip_story()
	if not _require(chapter.phase == HonourPrologue.Phase.ORDERS, "miracle opens the second set of orders"):
		return
	if not _require(is_instance_valid(menu) and menu.draft.size() == 1, "the miracle preserves the valid demolition draft"):
		return
	await click(menu.controls[&"apply"])
	expect(world.registry.at(partition_cell) == null, "applying demolition frees the ordinary partition's cell")
	var target: Vector2i = (chapter.rules as HonourPrologueRules).deposit_destination
	var source := world.registry.at(target) as Workplace
	if not _require(source != null, "the original finite deposit is at the new location"):
		return
	var rebuilt := LevelLayout.create_world(SessionSave.capture(world).layout)
	expect(rebuilt != null, "the changed authored layout can be reconstructed from a save")
	if rebuilt != null:
		rebuilt.free()
	expect(SessionSave.is_valid_snapshot(SessionSave.capture(world)), "the relocated deposit and progression have a valid save")
	var east := world.registry.at(Vector2i(26, 12)) as House
	var west := world.logistics.main_nest
	expect(not AntProfile.in_assignment_radius(world.planner.accessible_entry(west), target, 16)
		and AntProfile.in_assignment_radius(world.planner.accessible_entry(east), target, 16), "the relocated stone is outside the western range and inside the eastern range")
	var overlay: NavigationOverlay = screen.navigation_overlay
	for mode in range(3):
		await key(KEY_N)
	screen._focus_chapter_cell(east.cell)
	await frames(5)
	await click_at(cell_point(east.cell), MOUSE_BUTTON_RIGHT)
	var reach: Dictionary = overlay.sample_reach(target)
	print("HONOUR REACH origin=", overlay.reach_origin, " deposit=", reach)
	expect(overlay.mode == NavigationOverlay.Mode.REACH and overlay.reach_home == east
		and overlay.workplace_reach_issue(source, reach.spendable) == "ui.nav.reach_short", "N exposes that the eastern workers cannot finish the round trip before the canteen")
	await _capture_milestone("03-satiety")
	await key(KEY_N)
	await key(KEY_N)
	expect(controller.try_build(_option(world, &"canteen"), Vector2i(28, 10)), "a canteen is commissioned on the eastern bank")
	var quarry: ProgressionUnlock
	for upgrade in world.progression.available_upgrades():
		if upgrade.id == &"quarry":
			quarry = upgrade
	if not _raw_stone:
		if not _require(world.progression.try_buy(quarry), "a crown buys the quarry upgrade"):
			return
		expect(controller.try_build(quarry.option, target), "the quarry is ordered on the finite deposit")
		if not await _until(func(): return is_instance_valid(source.improvement), 1200):
			return
		expect(source.remaining_supply > 150, "a completed quarry increases the remaining deposit")
		await _capture_milestone("04-quarry")
	var stone := world.inventory.type_by_id(&"stone")
	if not await _until(func(): return world.inventory.quantity(stone) >= 70, 3600):
		print("HONOUR ECONOMY ", world.inventory.capture_stock(), " EAST ", east.residents.size(), " STONE ", source.remaining_supply)
		return
	for entry in [[&"gilded_plinth", Vector2i(12, 14)], [&"parade_square", Vector2i(20, 15)]]:
		var order := world.tasks.start_order(entry[0], &"build")
		if not _require(order != null and controller.try_build(order.variant.building, entry[1], order), "commission accepted: %s (%s)" % [entry[0], controller.last_result.code]):
			return
	if not await _phase(chapter, HonourPrologue.Phase.FEAST, 2200):
		return
	if not _raw_stone:
		Engine.time_scale = 1.0
		await frames(6)
		for press in range(30):
			if screen.story.get_node("%Dialogue").text == tr("ui.honour.story.last_words"):
				break
			await key(KEY_ENTER)
		expect(screen.story.get_node("%Dialogue").text == tr("ui.honour.story.last_words"), "the Planner speaks on screen after the sentence")
		await frames(40)
		await _capture_milestone("04a-last-words")
		await frames(65)
		await _capture_milestone("04b-paper-hat")
	await _skip_story()
	await _skip_story()
	if not _require(chapter.phase == HonourPrologue.Phase.LOADING and chapter.ship().accepting_cargo, "the story opens cargo loading"):
		return
	await frames(5)
	expect(chapter.guide_cells().has(Vector2i(14, 17)), "departure highlights the blocking wall")
	await _capture_milestone("04c-quay")
	east.request("wood", 15)
	var first_dispatch := world.logistics.nearest_order(world.planner.accessible_entry(west), 6,
		func(_pickup: float, _delivery: float, _start: Vector2i, _finish: Vector2i) -> bool: return true)
	expect(first_dispatch != null and first_dispatch.target == chapter.ship(), "required boat cargo outranks an ordinary warehouse request")
	expect(controller.demolish_at(Vector2i(14, 17)), "the old wall can be cleared from the queen's route")
	for cell in [Vector2i(33, 17), Vector2i(33, 18), Vector2i(34, 18), Vector2i(34, 19)]:
		if not _require(controller.try_build(road, cell), "road plan can reach the landing at %s" % cell):
			return
	if not await _until(chapter.can_evacuate, 3600):
		print("HONOUR CARGO ", chapter.ship().manifest, " STOCK ", world.inventory.capture_stock())
		return
	expect(chapter.guide_cells() == [chapter.ship().cell], "a connected quay highlights only the barge")
	expect(chapter.ship().supplied(), "normal carriers physically load the barge")
	expect(SessionSave.is_valid_snapshot(SessionSave.capture(world)), "the loaded barge can be saved")
	await _capture_milestone("05-loading")
	Engine.time_scale = 1.0
	screen.camera.position = chapter.ship().global_position
	screen.camera.force_update_scroll()
	await click_at(cell_point(chapter.ship().cell))
	await click(screen.nest_popup.controls[&"depart"])
	Engine.time_scale = 8.0
	if not await _phase(chapter, HonourPrologue.Phase.AT_SEA, 1800):
		return
	await _skip_story()
	await frames(20)
	expect(world.voyage.departed, "the queen's arrival and farewell finish the prologue")
	await click(screen.campaign_panel.controls[0])
	if not await _until(func(): return Router._current != screen and not Router.is_navigating()):
		return
	screen = Router._current
	expect(screen.world.campaign_island != null and screen.world.campaign_island.number == 1, "the voyage opens Sheltered Bay")
	expect(screen.world.progression.has_purchase(quarry) != _raw_stone, "upgrade purchases carry to the bay")
	await _capture_milestone("06-sheltered-bay")
	await _skip_story()
	Router.goto(&"main_menu")
	if not await _until(func(): return Router.current_screen_key() == &"main_menu" and not Router.is_navigating()):
		return
	print("HONOUR PLAYTEST ", assertions, " checks, failures: ", failures)
	AppSettings.quit_game(0 if failures.is_empty() else 1)

func _option(world: World, id: StringName) -> BuildOption:
	for option in world.build_controller.options:
		if option.id == id:
			return option
	return null

func _phase(chapter: HonourPrologue, value: HonourPrologue.Phase, limit := 1400) -> bool:
	var passed := await _until(func(): return chapter.phase == value, limit, false)
	return _require(passed, "reached phase %s (current %s)" % [value, chapter.phase])

func _until(condition: Callable, limit := 420, fatal := true) -> bool:
	for index in range(limit):
		if condition.call():
			return true
		await get_tree().process_frame
	if fatal:
		_require(false, "condition timed out on %s" % Router.current_screen_key())
	return false

func _skip_story() -> void:
	await frames(10)
	if screen.story.is_modal:
		await click(screen.story.get_node("%SkipDialogue"))
		await frames(10)
	Engine.time_scale = 8.0

func _capture_milestone(label: String) -> void:
	if DisplayServer.get_name() != "headless":
		await capture(label, 1)

func _require(value: bool, message: String) -> bool:
	expect(value, message)
	if not value:
		print("HONOUR PLAYTEST ", assertions, " checks, failures: ", failures)
		get_tree().quit(1)
	return value
