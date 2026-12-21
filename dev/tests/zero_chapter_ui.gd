extends "res://dev/tests/tutorial_ui.gd"
## Covers the new campaign entry point and the physical shipments and builds it teaches.

var _zero_chapter: ZeroChapter
var _rules: ZeroChapterRules

func _run() -> void:
	Engine.time_scale = 6.0
	if _output.is_empty():
		_output = "user://campaign-validation"
		DirAccess.make_dir_recursive_absolute(_output)
	seed(20261118)
	get_viewport().add_child(BOOT.instantiate())
	await _navigation()
	AppSettings.language = "ru"
	AppSettings.apply()
	await click(Router._current.controls[&"play"])
	await click(Router._current.get_node("%Add"))
	var skip := "--skip" in OS.get_cmdline_user_args()
	if skip:
		await click(Router._current.get_node("%SkipLessons"))
	await click(Router._current.get_node("%Start"))
	await _navigation()
	screen = Router._current
	if skip:
		expect(screen.world.campaign_island != null and screen.world.campaign_island.number == 1, "skipping starts in the Bay")
		_finish_zero()
		return
	screen._save_path = _output.path_join(SessionSave.new_path().get_file())
	_chapter = screen.chapter
	_zero_chapter = _chapter as ZeroChapter
	if _zero_chapter == null:
		print("ZERO UI FAIL new campaign does not open the zero chapter")
		get_tree().quit(1)
		return
	_rules = _chapter.rules as ZeroChapterRules
	if "--skip-dialogue" in OS.get_cmdline_user_args():
		await click(screen.story.get_node("%SkipDialogue"))
		expect(not screen.story.is_modal and _chapter.stage == FirstChapter.Stage.PAUSE_LESSON
			and _zero_chapter.phase == ZeroChapter.Phase.INTRO, "skipping lines stops at the next exercise")
		_finish_zero()
		return
	if "--restore-old-quarry" in OS.get_cmdline_user_args():
		await _reload("user://zero-statues.save")
		_zero_chapter = screen.chapter
		expect(_zero_chapter._quarry_cell == ZeroChapter.ORIGINAL_QUARRY_CELL
			and _zero_chapter._quarry_roads == ZeroChapter.ORIGINAL_QUARRY_ROADS,
			"older saves keep the quarry and road lesson from their map")
		expect(screen.world.registry.workplaces().all(func(site: Workplace): return site.output.id != &"wood" or not site.finite_supply),
			"timber in an older zero-island save also becomes inexhaustible")
		_finish_zero()
		return
	var quarry := screen.world.registry.at(_rules.finite_stone_cell) as Workplace
	expect(quarry != null and quarry.finite_supply and not _rules.protected_walls.has_point(quarry.cell),
		"the finite source starts outside the wall")
	if quarry == null:
		_finish_zero()
		return
	expect(quarry.remaining_supply == 1000, "the distant outcrop starts with 1000 stone")
	var inner_stone := screen.world.registry.at(_rules.stone_cell) as Workplace
	expect(inner_stone != null and not inner_stone.finite_supply and _rules.protected_walls.has_point(inner_stone.cell),
		"the infinite source starts inside the wall")
	var main_entry: Vector2i = screen.world.planner.accessible_entry(screen.world.logistics.main_nest)
	expect(screen.world.route_service.request_route(main_entry, quarry.cell).is_valid(), "the distant quarry is walkable from the start")
	var timber: Array[Workplace] = screen.world.registry.workplaces().filter(func(site: Workplace): return site.output.id == &"wood")
	expect(not timber.is_empty() and timber.all(func(site: Workplace): return not site.finite_supply),
		"all authored timber on the zero island is inexhaustible")
	await _run_lessons()
	if "--demolition-tools" in OS.get_cmdline_user_args():
		_finish_zero()
		return
	if not failures.is_empty():
		_finish_zero()
		return
	expect(_zero_chapter.phase == ZeroChapter.Phase.PREPARATION, "campaign reaches free preparation")
	expect(not screen.hud.get_node("%Timer").visible and not screen.world.match_controller.countdown_enabled,
		"the prologue has no execution clock")
	expect(screen.world.registry.at(_rules.stone_cell) == null, "the old outcrop is gone")
	expect(screen.world.registry.at(_rules.finite_stone_cell) is Workplace, "the quarry still has finite reserves")
	expect(not _zero_chapter.can_evacuate(), "the colony must prepare the barge before evacuating")
	for option: BuildOption in screen.world.build_controller.options:
		if option is NestBuildOption:
			expect(_zero_chapter.allows_tool(option), "free preparation allows " + str(option.id))
	await _capture("zero-preparation")
	if "--housing" in OS.get_cmdline_user_args():
		await _paint_plan(&"base_nest", [Vector2i(21, 28)])
		expect(screen.world.registry.at(Vector2i(21, 28)) is House, "the base nest can be built during preparation")
		await _paint_plan(&"house", [Vector2i(31, 29)])
		expect(screen.world.construction_service.at(Vector2i(31, 29)) != null, "a barracks can be commissioned during preparation")
		_finish_zero()
		return
	if "--preparation-only" in OS.get_cmdline_user_args():
		_finish_zero()
		return
	if "--retry-preparation" in OS.get_cmdline_user_args():
		screen.world.match_controller.reset_countdown(1)
		await frames(60)
		expect(not screen.world.match_controller.is_finished(), "free preparation cannot time out")
		screen.retry_game()
		await _navigation()
		expect(Router._current.chapter.phase == ZeroChapter.Phase.PREPARATION, "retry restores free preparation")
		expect(not Router._current.hud.get_node("%Timer").visible, "retry keeps the countdown hidden")
		_finish_zero()
		return
	await _play_preparation()
	_finish_zero()

func _run_lessons() -> void:
	var initial_supply: int = screen.world.registry.at(_rules.finite_stone_cell).remaining_supply
	await _dialogue()
	expect(_saw_line("ui.story.tutorial.wake") and _saw_line("ui.story.tutorial.given_name"), "the original eyes and name scenes are played")
	await _practice_controls()
	await _capture("01-road")
	expect(not screen.world.inventory.quantities_known, "the original courier lesson still shows infinite resources")
	expect(not screen.hud.get_node("%TasksTab").visible, "the path lesson hides Requests")
	var completed_before: int = screen.world.tasks.completed_count
	await _paint_plan(&"road", [_rules.road_cell])
	await _until_stage(FirstChapter.Stage.ROYAL_ORDER)
	expect(screen.world.tasks.completed_count == completed_before + 1, "building the path completes the Queen's request")
	var grand := "--grand-statue" in OS.get_cmdline_user_args()
	var offers := _rules.opening_order.request_variants()
	expect(offers.size() == 2 and offers.all(func(variant: TaskVariant): return variant.building is TributeBuildOption),
		"the Queen offers two commissioned statues")
	var controller: BuildController = screen.world.build_controller
	for offer in offers:
		var order: TaskBuildOrder = screen.world.tasks.start_order(_rules.opening_order.id, offer.id)
		for cell in _zero_chapter.guide_cells():
			expect(controller.placement_check(offer.building, cell, [], order).allowed(),
				"each statue fits on either marked site")
	var variant := _rules.opening_order.variant_by_id(&"grand" if grand else &"compact")
	var statue := variant.building as TributeBuildOption
	var origin := _rules.followup_cell if grand else _rules.order_cell
	var crowns: ResourceType = screen.world.inventory.type_by_id(&"royal")
	var crowns_before: int = screen.world.inventory.available(crowns)
	await _capture("02-choice")
	expect(_zero_chapter.guide_cells() == [_rules.order_cell, _rules.followup_cell], "both statue sites are available")
	await _order(_rules.opening_order, statue.id, origin)
	expect(_zero_chapter.guide_cells() == [origin], "only the commissioned site stays marked")
	await _until_stage(FirstChapter.Stage.WORKER_ADVICE)
	var commission: Building = screen.world.registry.at(origin)
	expect(commission != null and commission.option == statue and commission.royal_order
		and commission.footprint().size() == (2 if grand else 1), "the chosen statue occupies its authored footprint")
	expect(screen.world.inventory.available(crowns) == crowns_before + (2 if grand else 1),
		"the larger commission earns the greater crown reward")
	expect(not _saw_line("ui.story.tutorial.feast"), "the statue has no feast dialogue")
	_check_statue_effects(grand)
	await _talk_to(&"Worker")
	await _dialogue()
	expect(_saw_line("ui.chapter.worker_info"), "the original explanation of building improvements is played")
	expect(_zero_chapter.guide_cells() == [_rules.timber_cell, _rules.stone_cell], "both upgrades have gold markers")
	await click(screen.hud.controls[&"build"])
	var menu: ConstructionMenu = screen._construction
	if menu == null:
		expect(false, "the upgrade palette opens")
		return
	expect(menu.controls[&"demolish"].visible and menu.controls[&"demolish"].disabled,
		"the upgrade palette shows demolition with no eligible target yet")
	await _capture("02-upgrades")
	await choose_building(menu, &"quarry")
	await screen._focus_chapter_cell(_rules.stone_cell)
	await frames(2)
	await click_at(cell_point(_rules.stone_cell))
	await choose_building(menu, &"sawmill")
	await screen._focus_chapter_cell(_rules.timber_cell)
	await frames(2)
	await click_at(cell_point(_rules.timber_cell))
	expect(menu.draft.size() == 2 and not menu.controls[&"apply"].disabled, "sawmill and northern quarry share a funded plan")
	await click(menu.controls[&"apply"])
	expect(_zero_chapter.guide_cells().is_empty(), "accepted improvements no longer ask for placement")
	if not await _until_phase(ZeroChapter.Phase.STATUES): return
	await _dialogue()
	expect(not screen.world.inventory.quantities_known, "the statue requests still show infinite stock")
	expect(screen.hud.controls[&"build"].visible, "Build stays visible during the statue requests")
	var old_source := screen.world.registry.at(_rules.stone_cell) as Workplace
	expect(old_source.improvement == _rules.wishes[2], "the northern stone can be upgraded before its demolition lesson")
	var north := old_source.cell + Vector2i.UP
	expect(screen.world.registry.at(north) is DefenseBuilding and not screen.world.route_service.walkable(north),
		"the wall closes the north side of the old stone")
	expect(old_source.entry_cells().all(func(cell: Vector2i): return screen.world.route_service.request_route(
		screen.world.planner.accessible_entry(screen.world.logistics.main_nest), cell).is_valid()),
		"all approaches to the old stone are reachable before the commission")
	expect(screen.world.tasks.completed_count == 2 and screen.world.tasks.level == 1,
		"the path and first statue precede the three requests")
	var quotes: Array[Array] = []
	for task in _rules.statue_orders:
		var option := task.variants[0].building
		var quote := ResourceAmount.pack(screen.world.build_controller.price(option))
		expect(not quotes.has(quote), "each statue request has a different price")
		quotes.append(quote)
	var first_statue_order := _rules.statue_orders[0]
	await _order(first_statue_order, first_statue_order.variants[0].building.id, _rules.statue_cells[0], false)
	expect(screen.save_game("user://zero-statues.save") == OK, "one statue order can be saved with the other requests still open")
	await _reload("user://zero-statues.save")
	_zero_chapter = screen.chapter
	expect(screen.hud.controls[&"build"].visible, "loading the statue lesson keeps Build visible")
	old_source = screen.world.registry.at(_rules.stone_cell) as Workplace
	for index in range(1, _rules.statue_orders.size()):
		var task := _rules.statue_orders[index]
		var option := task.variants[0].building
		expect(ResourceAmount.pack(screen.world.build_controller.price(option)) == quotes[index],
			"committing another order and reloading do not raise this price")
		var camera_before: Vector2 = screen.camera.position
		await _order(task, option.id, _rules.statue_cells[index], false)
		if index == 1:
			expect(not screen.camera.position.is_equal_approx(camera_before), "after loading the first order selection reveals the covered statue sites")
		else:
			expect(screen.camera.position.is_equal_approx(camera_before), "selecting the last statue keeps the visible sites in place")
	if not await _until_phase(ZeroChapter.Phase.REMOVE_WALL): return
	expect(screen.world.tasks.completed_count == 5 and screen.world.tasks.level == 2,
		"each statue completes its own order and the three requests finish the stage")
	await _dialogue()
	expect(_saw_line("ui.chapter.infinite_question") and _saw_line("ui.zero.real_stock") and screen.world.inventory.quantities_known,
		"the planner explains the queen's infinity sign and reveals the real stock")
	expect(screen.hud.controls[&"tasks"].visible, "Requests stays visible during demolition")
	expect(old_source.entry_cells().all(func(cell: Vector2i): return not screen.world.route_service.walkable(cell)),
		"completed statues close all approaches to the old stone")
	for task in _rules.statue_orders:
		expect(screen.world.prices.event_count(GameEvents.Kind.TASK_COMPLETED, task.id) == 1,
			"the director completes each statue request once")
	var restored: Building = screen.world.registry.at(origin)
	expect(restored != null and restored.option == statue and restored.royal_order,
		"reloading preserves the chosen commission")
	_check_statue_effects(grand)
	expect(not _zero_chapter.allows_placement(null, _rules.statue_cells[0]), "the wall must come down first")
	if "--demolition-tools" in OS.get_cmdline_user_args():
		var road_cell := _rules.quarry_roads[0]
		await _paint_plan(_rules.road.id, [road_cell])
		await _paint_plan(_rules.wishes[2].id, [_rules.finite_stone_cell])
		if not failures.is_empty(): return
		var quarry := screen.world.registry.at(_rules.finite_stone_cell) as Workplace
		for frame in range(2200):
			if _zero_chapter._is_road(road_cell) and quarry.improvement == _rules.wishes[2]:
				break
			await frames(1)
		expect(_zero_chapter._is_road(road_cell), "a road is completed during demolition")
		expect(quarry.improvement == _rules.wishes[2], "a quarry upgrade is completed during demolition")
		expect(_zero_chapter.phase == ZeroChapter.Phase.REMOVE_WALL, "building does not complete the demolition objective")
		return
	await _capture("03-wall")
	await _paint_plan(&"demolish", _rules.demolition_wall_cells)
	if not await _until_phase(ZeroChapter.Phase.REMOVE_STATUE): return
	await _dialogue()
	await _paint_plan(&"demolish", [_rules.statue_cells[0]])
	if not await _until_phase(ZeroChapter.Phase.REMOVE_SOURCE): return
	await _dialogue()
	expect(screen.world.route_service.walkable(_rules.statue_cells[0]), "demolition reopened one approach")
	expect(screen.world.registry.at(_rules.statue_cells[1]) != null and screen.world.registry.at(_rules.statue_cells[2]) != null,
		"the statue lesson leaves the other two statues standing")
	await _paint_plan(&"demolish", [_rules.stone_cell])
	if not await _until_phase(ZeroChapter.Phase.QUARRY): return
	await _dialogue()
	expect(screen.world.registry.at(_rules.stone_cell) == null, "one demolition plan removes the improved northern source")
	var quarry := screen.world.registry.at(_rules.finite_stone_cell) as Workplace
	expect(quarry.remaining_supply == initial_supply,
		"workers prefer nearby jobs and leave the distant stone untouched before the road")
	expect(_zero_chapter.status_text() == tr("ui.zero.quarry_goal") % [0, _rules.quarry_target], "the quarry objective starts with its production counter")
	await _capture("04-quarry")
	await key(KEY_N)
	expect(screen.navigation_overlay.mode == 1, "N exposes the time to enter a tile")
	await key(KEY_N)
	expect(screen.navigation_overlay.mode == 2, "N exposes work priorities")
	await key(KEY_ESCAPE)
	expect(screen.navigation_overlay.mode == NavigationOverlay.Mode.HIDDEN and not Router.has_overlay(), "Esc closes priorities before pause")
	for mode in [NavigationOverlay.Mode.ENTRY, NavigationOverlay.Mode.PRIORITY, NavigationOverlay.Mode.REACH, NavigationOverlay.Mode.ZONES, NavigationOverlay.Mode.HIDDEN]:
		await key(KEY_N)
		expect(screen.navigation_overlay.mode == mode, "navigation returns to the map after every layer")
	var roads := _rules.quarry_roads.duplicate()
	roads.erase(_rules.finite_stone_cell)
	expect(_zero_chapter.guide_cells() == roads, "the route includes every path tile up to the deposit")
	await _paint_plan(&"road", roads)
	expect(_zero_chapter.phase == ZeroChapter.Phase.QUARRY, "roads alone do not finish the quarry objective")
	if not await _until_phase(ZeroChapter.Phase.ORDERS, 12000): return
	await _dialogue()
	var totals: RichTextLabel = screen.hud.colony_summary.get_node("%Totals")
	expect(not totals.get_parsed_text().contains("∞"), "real stocks remain visible during the courier lesson after meeting the planner")
	expect(screen.save_game("user://zero-orders.save") == OK, "the courier order lesson saves")
	await _reload("user://zero-orders.save")
	_zero_chapter = screen.chapter
	quarry = screen.world.registry.at(_rules.finite_stone_cell) as Workplace
	totals = screen.hud.colony_summary.get_node("%Totals")
	expect(_zero_chapter.phase == ZeroChapter.Phase.ORDERS and screen.world.inventory.quantities_known and not totals.get_parsed_text().contains("∞"), "loading the courier order lesson preserves the stock reveal")
	expect(quarry.remaining_supply <= initial_supply - _rules.quarry_target and not _zero_chapter._is_road(_rules.finite_stone_cell),
		"mining enough stone finishes the lesson before the marked route is fully paved")
	expect(_saw_line("ui.chapter.carry_command") and _saw_line("ui.zero.order_example") and not _saw_line("ui.chapter.coffee"),
		"the quarrel leads directly into the order example")
	await _capture("05-delivery")
	await screen._focus_chapter_cell(_rules.delivery_cell)
	await click_at(cell_point(_rules.delivery_cell))
	if screen.nest_popup == null:
		expect(false, "the western barracks can be opened")
		return
	await click(screen.nest_popup.controls[&"orders"])
	var row: NestOrderRow = screen.nest_popup.order_row(&"stone")
	expect(screen.nest_popup.get_node("%LessonHint").text == _zero_chapter.status_text(), "order targets remain visible in the nest")
	row.maximum_input.value = _rules.depot_maximum
	row.minimum_input.value = _rules.depot_minimum
	if await _until_phase(ZeroChapter.Phase.BRIEFING):
		expect(not is_instance_valid(screen.nest_popup), "the first shipment brings the map back into view")
		expect(_zero_chapter._transport_delivered > 0, "a carrier delivered the west barracks stone order")
		expect(screen.hud.controls[&"routes"].visible, "Routes stays visible after the delivery lesson")
		await _dialogue()

func _check_statue_effects(grand: bool) -> void:
	var planner: TripPlanner = screen.world.planner
	var residents: Array[AntAgent] = screen.world.population.agents()
	expect(not residents.is_empty() and residents.all(func(ant: AntAgent): return is_equal_approx(ant.unloaded_speed, ant.speed * 0.95)),
		"the commissioned statue slows the colony's ants by five percent")
	var energy_multiplier := 0.8 if grand else 0.9
	expect(is_equal_approx(planner.walk_energy_rate, screen.world.satiety_rules.walk_rate * energy_multiplier),
		"the chosen statue reduces satiety consumption while walking")

func _play_preparation() -> void:
	var route: Array[Vector2i] = [Vector2i(31, 26), Vector2i(35, 28)]
	if "--long-route" in OS.get_cmdline_user_args():
		route.assign([Vector2i(26, 27), Vector2i(26, 28), Vector2i(27, 28), Vector2i(28, 28), Vector2i(35, 28)])
	else:
		var barriers: Array[Vector2i] = [Vector2i(28, 26), Vector2i(31, 26)]
		await _paint_plan(&"demolish", barriers.filter(func(cell: Vector2i): return screen.world.registry.at(cell) != null))
	await screen._focus_chapter_cell(_rules.quarry_depot_cell)
	await click_at(cell_point(_rules.quarry_depot_cell))
	if screen.nest_popup == null:
		expect(false, "the east barracks can be opened")
		return
	await click(screen.nest_popup.controls[&"orders"])
	screen.nest_popup.order_row(&"stone").minimum_input.value = 0
	await key(KEY_ESCAPE)
	await _paint_plan(&"road", route)
	await _paint_plan(&"ship", [_rules.ship_cell])
	var time_before: float = screen.world.match_controller.time_remaining
	var preparation_save := _output.path_join("zero-preparation.save")
	expect(screen.save_game(preparation_save) == OK, "free preparation can be saved")
	await _reload(preparation_save)
	_zero_chapter = screen.chapter
	expect(is_equal_approx(screen.world.match_controller.time_remaining, time_before)
		and not screen.hud.get_node("%Timer").visible, "loading keeps preparation untimed")
	expect(_zero_chapter._held_depot != _zero_chapter._quarry_depot(), "the east store with no minimum is not flagged")
	var ready: Button = screen.story.get_node("%PracticeDone")
	for frame in range(8400):
		if ready.is_visible_in_tree() or screen.world.match_controller.is_finished():
			break
		await frames(1)
	var ship := _zero_chapter.ship()
	expect(ship != null and ship.supplied(), "all cargo was physically delivered")
	expect(ship.fill() == 150 and ship.storage_capacity == 150, "the tutorial ship has a shared 150-unit cargo hold")
	expect(ready.is_visible_in_tree(), "the loaded ship and its road let the player call the Planner")
	if not ready.is_visible_in_tree():
		print("PREPARATION STALL ", _zero_chapter.status_text(),
			" · route ready: ", _zero_chapter._queen_route_ready(),
			" · hint visible: ", screen.story.visible,
			" · button visible: ", ready.visible)
		return
	await frames(90)
	expect(_zero_chapter.phase == ZeroChapter.Phase.PREPARATION and not screen.story.is_modal,
		"the player can keep building with a ready ship")
	await screen._focus_chapter_cell(_rules.ship_cell)
	await click_at(cell_point(_rules.ship_cell))
	expect(is_instance_valid(screen.nest_popup) and screen.nest_popup.ship == ship, "the tutorial ship opens the warehouse window")
	if is_instance_valid(screen.nest_popup):
		var popup: NestMenu = screen.nest_popup
		await click(popup.controls[&"orders"])
		var food_order := popup.order_row(&"food")
		food_order.minimum_input.value = 25
		food_order.maximum_input.value = 60
		food_order.owed_input.value = -5
		expect(ship.order_of("food") == {"min": 25, "max": 60} and ship.requests.get("food") == -5
			and ship.order_of("stone") == {"min": 50, "max": 50}, "the tutorial ship has all three warehouse order controls")
		food_order.minimum_input.value = 50
		food_order.maximum_input.value = 50
		food_order.owed_input.value = 0
		await _capture("07-ship-orders")
		await click(popup.controls[&"close"])
	await _capture("07-loaded")
	await click(ready)
	if not await _until_phase(ZeroChapter.Phase.EXECUTION): return
	await _dialogue()
	if not await _until_phase(ZeroChapter.Phase.MIRACLE): return
	await frames(3)
	expect(_zero_chapter.miracle.is_visible_in_tree(), "Shuti sees the crack before the courier reacts")
	await click_at(cell_point(_rules.road_cell))
	if not await _until_phase(ZeroChapter.Phase.MILITARY): return
	expect(_saw_line("ui.honour.story.last_words") and _saw_line("ui.honour.story.feast_21"),
		"the sentence is pronounced and carried out before departure")
	if not await _until_phase(ZeroChapter.Phase.EVACUATION): return
	expect(screen.world.registry.at(_rules.breach_cell) == null, "the spider breached the outer wall")
	expect(screen.world.combat.spiders.size() == 1, "one spider appears")
	await _capture("08-spider")
	await screen._focus_chapter_cell(_rules.ship_cell)
	await click_at(cell_point(_rules.ship_cell))
	await click(screen.nest_popup.controls[&"depart"])
	if not await _until_phase(ZeroChapter.Phase.FAREWELL): return
	await _dialogue()
	await frames(60)
	expect(screen.world.voyage.departed and screen.world.voyage.travelling_characters.has("Military"), "the scout and loaded ship depart")
	if screen.world.voyage.departed:
		await click(screen.campaign_panel.controls[0])
		await _navigation()
		screen = Router._current
		expect(screen.world.campaign_island != null and screen.world.campaign_island.number == 1, "the real evacuation reaches the authored supply island")
		expect(not screen.hud.get_node("%Timer").visible, "the bay lets the colony recover without a timer")
		await _dialogue()
		expect(screen.save_game(_output.path_join("zero-playtest.save")) == OK, "the arrival can continue into the campaign")
		await _capture("09-bay")
		await frames(6)
		await click(screen.island_objectives.get_node("%First"))
		var bay_ship: CargoShip = screen.world.campaign_island.ship
		expect(bay_ship.accepting_cargo, "the selected hold starts loading")
		for frame in range(4800):
			if screen.world.voyage.can_depart(bay_ship):
				break
			await frames(1)
		if not screen.world.voyage.can_depart(bay_ship):
			print("BAY STOCK ", screen.world.inventory.capture_stock().amounts, " SHIP ", bay_ship.manifest, " active ", screen.world.match_controller.is_active(), " accepting ", bay_ship.accepting_cargo)
			expect(false, "the colony can gather the remaining cargo in the Bay")
			return
		await frames(6)
		await click(screen.nest_popup.controls[&"depart"])
		await click(screen.campaign_panel.controls[0])
		await _navigation()
		screen = Router._current
		await _dialogue()
		expect(screen.world.campaign_island.number == 2 and screen.hud.get_node("%Timer").visible,
			"the Queen starts the countdown on the island of tributes after the execution")

func _paint_plan(id: StringName, cells: Array[Vector2i]) -> void:
	await key(KEY_B)
	var menu: ConstructionMenu = screen._construction
	if menu == null:
		expect(false, "the build palette opens for " + str(id))
		return
	if _chapter.stage == FirstChapter.Stage.ROAD:
		expect(menu.order == null and not menu.controls[id].button_pressed, "the player chooses the path from the build catalog")
	if _zero_chapter.phase == ZeroChapter.Phase.QUARRY:
		var demolition := menu.controls[&"demolish"]
		expect(demolition.visible and demolition.disabled, "the learned demolition tool stays visible in the quarry lesson")
	if id == &"demolish":
		expect(menu.controls[&"demolish"].visible and not menu.controls[&"demolish"].disabled, "the active demolition tool is usable")
		if _zero_chapter.phase != ZeroChapter.Phase.PREPARATION:
			expect(menu.controls[&"demolish"].button_pressed, "B selects demolition during its lesson")
			expect(not menu.category_buttons.is_empty(), "demolition keeps the construction categories in the catalog")
			for option in [_rules.road, _rules.wishes[1], _rules.wishes[2]]:
				var card := menu.controls.get(option.id) as ConstructionCard
				expect(card != null and not card.disabled, "the learned tool remains usable during demolition: " + str(option.id))
			if _zero_chapter.phase == ZeroChapter.Phase.REMOVE_WALL:
				await _capture("03-demolition")
		if not menu.controls[&"demolish"].button_pressed:
			await choose_demolition(menu)
	else:
		await choose_building(menu, id)
	# The demolition catalog must expose all three targets without moving the
	# camera for each click, including when the player zoomed out earlier.
	for cell in cells:
		if _zero_chapter.phase != ZeroChapter.Phase.REMOVE_WALL or id != &"demolish":
			await screen._focus_chapter_cell(cell)
		await frames(2)
		await click_at(cell_point(cell))
		if not menu.draft.last_result.allowed():
			print("ZERO DRAFT ", id, " ", cell, " reason ", menu.draft.last_result.code)
	expect(menu.draft.size() == cells.size(), "one plan contains all %d %s actions" % [cells.size(), id])
	if menu.draft.size() != cells.size():
		return
	for frame in range(900):
		if not menu.controls[&"apply"].disabled:
			break
		await frames(1)
	if menu.controls[&"apply"].disabled:
		print("ZERO APPLY ", id, " budget ", menu.draft.budget_check().code)
		for cost in menu.draft.costs():
			print(cost.type.id, " ", cost.amount, " have ", screen.world.inventory.available(cost.type))
		expect(false, "can fund the " + str(id) + " plan")
		return
	await click(menu.controls[&"apply"])
	if is_instance_valid(menu) and menu.draft.size() != 0:
		await _capture("zero-uncommitted")
		print("ZERO COMMIT ", id, " reason ", screen.world.build_controller.last_result.code)
		expect(false, "committed the " + str(id) + " plan")

func _until_phase(target: ZeroChapter.Phase, limit := 2200) -> bool:
	for frame in range(limit):
		if _zero_chapter.phase == target:
			return true
		if screen.story.is_modal:
			await _dialogue()
		if screen.world.match_controller.is_finished():
			break
		await frames(1)
	var stock := {}
	for type: ResourceType in screen.world.inventory.registered_types():
		stock[type.id] = screen.world.inventory.available(type)
	print("ZERO STALL expected ", ZeroChapter.Phase.find_key(target), ", actual ",
		ZeroChapter.Phase.find_key(_zero_chapter.phase), ", status ", _zero_chapter.status_text(), ", stock ", stock)
	for site: ConstructionSite in screen.world.construction_service.sites:
		print("ZERO SITE ", site.option.id, " ", site.cell, " delivered ", site.delivered, " transit ", site.transit,
			" progress ", site.progress, " crates ", site.crates.keys())
	for ant: AntAgent in screen.world.population.agents():
		if ant.role == AntAgent.Role.CARRIER:
			print("ZERO CARRIER ", ant.global_position, " ", AntAgent.Status.keys()[ant.status], " satiety ", ant.needs.satiety)
	expect(false, "reached " + str(ZeroChapter.Phase.find_key(target)))
	return false

func _finish_zero() -> void:
	print("ZERO CHAPTER UI ", assertions, " assertions, ", failures.size(), " failures")
	AppSettings.quit_game(0 if failures.is_empty() else 1)
