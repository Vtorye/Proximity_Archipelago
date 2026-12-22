extends "res://dev/tests/ui_runner.gd"
## Exercises the authored campaign through the normal Match and its controls.

var _slot: String
var _natural := "--natural-economy" in OS.get_cmdline_user_args()

func _run() -> void:
	seed(8123)
	if _output.is_empty():
		_output = "user://campaign-validation"
		DirAccess.make_dir_recursive_absolute(_output)
	_slot = _output.path_join(SessionSave.new_path().get_file())
	get_viewport().add_child(BOOT.instantiate())
	await _navigation(&"main_menu")
	if "--from-prologue" in OS.get_cmdline_user_args():
		var landing := SessionSave.read(_output.path_join("zero-playtest.save"))
		if landing.is_empty():
			push_error("Run zero_chapter_ui with the same COLONY_CAPTURE_DIR first.")
			get_tree().quit(1)
			return
		Router.goto(&"match", {"snapshot": landing, "save_path": _slot})
	else:
		await click(Router._current.controls[&"play"])
		await click(Router._current.get_node("%Add"))
		await click(Router._current.get_node("%SkipLessons"))
		await click(Router._current.get_node("%Start"))
	await _navigation(&"match")
	screen = Router._current
	screen._save_path = _slot
	var world: World = screen.world
	expect(world.voyage.island == 2, "the voyage targets Tribute after the Bay")
	expect(world.campaign_island.number == 1 and not world.match_controller.countdown_enabled and world.combat == null, "supply island is peaceful")
	await _close_story()
	var bay_tasks_tab: Button = screen.hud.get_node("%TasksTab")
	await click(bay_tasks_tab)
	await click(screen.hud.task_panel.get_node("%Category"))
	var bay_requests: HBoxContainer = screen.hud.task_panel.get_node("%Requests")
	expect(bay_requests.get_child_count() == 1, "the Queen offers an opening request in Sheltered Bay")
	var bay_order := world.tasks.start_order(&"wayside_effigy", &"build")
	expect(bay_order != null and world.tasks.time_reward(bay_order) == 0.0, "the Bay request can be taken without a time reward")
	var old_bay_save := SessionSave.capture(world)
	# Original Bay snapshots predate the ship. Keep the saved building rows
	# aligned while removing the one new, empty hold.
	var berth := world.campaign_island.ship.cell
	for index in range(old_bay_save.layout.objects.size()):
		var row: Array = old_bay_save.layout.objects[index]
		if Vector2i(row[0], row[1]) == berth:
			old_bay_save.layout.objects.remove_at(index)
			old_bay_save.buildings.remove_at(index)
			break
	old_bay_save.tasks.slots = []
	old_bay_save.tasks.pool = []
	await _load(old_bay_save)
	world = screen.world
	expect(world.tasks.start_order(&"wayside_effigy", &"build") != null, "older Bay saves receive the opening request")
	var stone_run := "--stone-cargo" in OS.get_cmdline_user_args()
	var cargo := world.campaign_island.right_cargo if stone_run else world.campaign_island.left_cargo
	expect(screen.hud.task_panel._progression_panel._skill_state(&"assault") == SkillManager.SkillState.UNKNOWN, "the final paths are masked on the first island")
	expect(not world.voyage.can_depart(world.campaign_island.ship), "the colony must fund the selected cargo")
	await _capture_campaign("01-sheltered-bay")
	var objectives: IslandObjectives = screen.island_objectives
	var header: WindowHeader = objectives.get_node("%Header")
	var cargo_button: Button = objectives.get_node("%Second" if stone_run else "%First")
	var expanded_height := objectives.size.y
	await click(header.toggle)
	expect(not cargo_button.is_visible_in_tree() and objectives.size.y < expanded_height, "folding the island objectives frees map space")
	objectives.refresh()
	expect(not cargo_button.is_visible_in_tree(), "refreshing the island objectives keeps them folded")
	await click(header.toggle)
	expect(cargo_button.is_visible_in_tree(), "the island objectives reopen with the cargo actions")
	var bay_ship := world.campaign_island.ship
	expect(bay_ship != null and not bay_ship.accepting_cargo, "the moored ship waits for a cargo choice")
	expect(not world.build_controller.demolition_check(bay_ship.cell).allowed(), "the only Bay ship cannot be demolished")
	await click(cargo_button)
	expect(screen.nest_popup.ship == bay_ship and not world.voyage.departed, "a cargo choice opens the hold without sailing")
	await _capture_campaign("01-hold")
	await _load(SessionSave.capture(world))
	world = screen.world
	bay_ship = world.campaign_island.ship
	expect(bay_ship.required_amount(str(cargo.type.id)) == cargo.amount, "loading targets survive a save")
	if not _natural:
		world.inventory.add(cargo.type, cargo.amount)
	Engine.time_scale = 8.0
	for frame in range(4800):
		if world.voyage.can_depart(bay_ship):
			break
		await frames(1)
	Engine.time_scale = 1.0
	if not world.voyage.can_depart(bay_ship):
		print("BAY STOCK ", world.inventory.capture_stock().amounts, " SHIP ", bay_ship.manifest, " CELL ", bay_ship.cell)
		expect(false, "carriers can supply the ship in the Bay")
		get_tree().quit(1)
		return
	await click(screen.island_objectives.get_node("%First"))
	await click(screen.nest_popup.controls[&"depart"])
	await frames()
	expect(world.voyage.departure_manifest.get(str(cargo.type.id)) == cargo.amount, "only the selected shipment is packed")
	await click(screen.campaign_panel.controls[0])
	await _navigation(&"match")
	screen = Router._current
	world = screen.world
	await _close_story()
	expect(world.campaign_island.number == 2 and world.match_controller.countdown_enabled, "the second authored island starts the timer")
	expect(world.inventory.quantity(cargo.type) >= (104 if stone_run else 138) + cargo.amount, "bonus cargo adds to the authored stock")
	expect(not SessionSave.read(SessionSave.island_checkpoint_path(_slot, 2)).is_empty(), "chapter checkpoint restores an authored island")
	await _capture_campaign("02-island-of-tributes")
	world.match_controller.reset_countdown(2.0)
	expect(screen.save_game() == OK, "a nearly expired second island saves")
	await _load(SessionSave.read(_slot))
	world = screen.world
	expect(world.match_controller.time_remaining < 2.0, "the running clock is restored from the manual save")
	world.match_controller.reduce_time(world.match_controller.time_remaining + 1.0)
	await frames()
	expect(world.match_controller.is_finished(), "time expiry ends the current attempt")
	await _capture_campaign("02-timeout")
	var result := Router.top_overlay()
	expect(get_viewport().get_visible_rect().encloses(result.get_node("%Dialog").get_global_rect()), "the result and both actions fit inside the viewport")
	await click(result.get_node("%Again"))
	await _navigation(&"match")
	screen = Router._current
	world = screen.world
	await _close_story()
	expect(world.campaign_island.number == 2 and is_equal_approx(world.match_controller.starting_duration(), 225.0)
		and world.match_controller.time_remaining > 220.0, "retry restores the second island with its original deadline")
	var tasks_tab: Button = screen.hud.get_node("%TasksTab")
	expect(tasks_tab.get_global_rect().position.y >= screen.get_viewport_rect().size.y - screen.hud.bottom_bar_height(), "the Tasks tab is in the bottom HUD")
	await click(tasks_tab)
	expect(screen.hud.task_panel.is_visible_in_tree(), "the bottom Tasks tab opens the task panel")
	await click(tasks_tab)
	expect(not screen.hud.task_panel.is_visible_in_tree(), "clicking Tasks again hides the task panel")
	await key(KEY_T)
	expect(screen.hud.task_panel.is_visible_in_tree(), "the Tasks shortcut reopens the task panel")
	await click(screen.hud.task_panel.get_node("%Category"))
	await _capture_campaign("03-royal-demand")
	var first := world.tasks.slots[0] as TaskSpec
	var request: TaskRequest = screen.hud.task_panel.get_node("%Requests").get_child(0)
	expect(request.get_node("%Offers").get_child_count() == 1 and not request.has_node("%Refusal"), "the first request only offers its commission")
	await key(KEY_B)
	var menu: ConstructionMenu = screen._construction
	expect(menu.category_buttons[ConstructionMenu.FEAST_CATEGORY].disabled and world.tasks.start_order(first.id, &"refuse") == null, "feast is locked in the catalog and build rules before the first commission")
	var scale := Engine.time_scale
	var feast_cell := world.logistics.main_nest.cell + Vector2i(3, 0)
	var completed_options: Array[BuildOption] = []
	for index in range(2):
		var task := world.tasks.slots[0] as TaskSpec
		var built := world.tasks.start_order(task.id, &"build")
		expect(world.tasks.time_reward(built) == 25.0 and built.time_reward() == 60.0,
			"the tribute island caps the time bonus without altering the shared deck")
		var cell := _place(world, built, feast_cell)
		expect(cell != TileGrid.NO_CELL, "the new commission begins physical construction")
		if cell == TileGrid.NO_CELL:
			get_tree().quit(1)
			return
		Engine.time_scale = 8.0
		for frame in range(600):
			if world.tasks.completed_count > index or not world.match_controller.is_active():
				break
			await frames(1)
		Engine.time_scale = scale
		expect(world.tasks.completed_count == index + 1, "the commission is delivered and built")
		expect(world.build_controller.demolition_check(cell).code == PlacementCheck.Code.ROYAL_PROTECTED, "commissions are protected from player demolition")
		completed_options.append(built.variant.building)
		if index == 0:
			expect(world.tasks.level == 1 and world.tasks.closed == 1 and world.tasks.slots[0] != first
				and not world.tasks.can_build_feast(), "the first completion unlocks the second commission within tier one")
	expect(world.tasks.level == 2 and world.tasks.slots.size() == 2, "completing both commissions opens the next authored tier")
	for option in completed_options:
		expect(world.build_controller.options.has(option), "completed tributes become available for free placement after promotion")
	var refused_task := world.tasks.slots[0] as TaskSpec
	var treasury_type := world.inventory.type_by_id(&"royal")
	var star := world.tasks.deck.feast_reward.type
	var before := world.inventory.quantity(treasury_type)
	if not menu.is_picker_open():
		menu.toggle_picker()
	await frames()
	var feast_category := menu.category_buttons[ConstructionMenu.FEAST_CATEGORY]
	expect(not feast_category.disabled, "promotion unlocks the feast category")
	await click(feast_category)
	await click(menu.controls[world.tasks.deck.feast.id])
	await click_at(cell_point(feast_cell))
	expect(menu.draft.size() == 1, "the feast is drawn as a construction plan")
	await _capture_campaign("04-feast-in-construction")
	await click(menu.controls[&"apply"])
	expect(world.inventory.quantity(star) == 0, "placing a physical feast has no reward until construction finishes")
	Engine.time_scale = 8.0
	for index in range(600):
		if world.inventory.quantity(star) > 0 or not world.match_controller.is_active():
			break
		await frames(1)
	Engine.time_scale = scale
	expect(world.inventory.quantity(star) == 1 and world.tasks.slots[0] == refused_task,
		"carriers finish the feast and earn one star while the original order stays")
	await key(KEY_T)
	var panel: TaskPanel = screen.hud.task_panel
	if not panel.get_node("%Category").button_pressed:
		await click(panel.get_node("%Category"))
	var replace: Button = panel.get_node("%Requests").get_child(0).get_node("%ReplaceOrder")
	await click(replace)
	expect(world.tasks.skipped_count == 1 and world.tasks.closed == 0 and world.tasks.completed_count == 2, "the replacement leaves tier progress unchanged")
	expect(world.inventory.quantity(star) == 0 and world.inventory.quantity(treasury_type) == before and world.tasks.slots[0] != refused_task,
		"replacing the order spends the star and keeps the regalia")
	await key(KEY_T)
	if not await _finish_tributes(world):
		get_tree().quit(1)
		return
	if not await _sail_from_tribute(world):
		get_tree().quit(1)
		return
	await click(screen.campaign_panel.controls[0])
	await _navigation(&"match")
	screen = Router._current
	world = screen.world
	if world.campaign_island == null or world.campaign_island.finale == null:
		expect(false, "the final destination opens")
		get_tree().quit(1)
		return
	await _close_story()
	await _capture_campaign("05-crown-reach")
	var obelisk: Building
	for building in world.registry.all():
		if building.royal_order:
			obelisk = building
			break
	var treasury := world.inventory.type_by_id(&"royal")
	var before_loss := world.inventory.quantity(treasury)
	if obelisk != null:
		world.combat.damage(obelisk, world.combat.health(obelisk))
	expect(obelisk != null and world.inventory.quantity(treasury) == before_loss - 2, "losing a commissioned obelisk costs crowns")
	expect(await _finish_plot(world), "completing the plot wins the campaign")
	await _close_story()
	await _capture_campaign("07-victory-plot")
	var saved := SessionSave.read(_slot)
	expect(not saved.is_empty() and saved.campaign.won, "campaign victory is recorded in its save slot")
	if not saved.is_empty():
		await _load(saved)
		expect(Router.has_overlay() and screen.world.campaign_island.won, "loading a finished campaign restores the victory screen")
	var start := SessionSave.read(SessionSave.island_checkpoint_path(_slot, 3))
	expect(not start.is_empty(), "the final island has a clean start checkpoint")
	if not start.is_empty():
		await _load(start)
		await _close_story()
		expect(await _finish_assault(screen.world), "warriors reach the Queen and win by assault")
		await _close_story()
		await _capture_campaign("09-victory-assault")
	Router.goto(&"main_menu")
	await _navigation(&"main_menu")
	print("CAMPAIGN CHECKS ", assertions, " FAILURES ", failures.size())
	AppSettings.quit_game(0 if failures.is_empty() else 1)

func _navigation(key: StringName) -> void:
	for index in range(240):
		if is_instance_valid(Router._current) and Router._current_key == key and not Router.is_navigating():
			await frames(2)
			return
		await frames(1)
	expect(false, "the screen finishes navigation to " + str(key))

func _capture_campaign(label: String) -> void:
	if DisplayServer.get_name() != "headless":
		await capture(label, 3)

func _place(world: World, order: TaskBuildOrder, reserved_cell := TileGrid.NO_CELL) -> Vector2i:
	if order == null:
		return TileGrid.NO_CELL
	var origin := world.logistics.main_nest.cell
	for radius in range(3, 8):
		for offset in [Vector2i(-radius, 0), Vector2i(radius, 0), Vector2i(0, -radius), Vector2i(0, radius), Vector2i(radius, radius)]:
			var cell: Vector2i = origin + offset
			if cell == reserved_cell:
				continue
			if world.build_controller.try_build(order.variant.building, cell, order):
				return cell
	return TileGrid.NO_CELL

func _close_story() -> void:
	await frames(5)
	for index in range(4):
		if not screen.story.is_modal:
			return
		await click(screen.story.get_node("%SkipDialogue"))
		await frames(3)

func _load(snapshot: Dictionary) -> void:
	Router.goto(&"match", {"snapshot": snapshot, "save_path": _slot})
	await _navigation(&"match")
	screen = Router._current

func _finish_tributes(world: World) -> bool:
	for index in range(4):
		var before := world.tasks.completed_count
		var offered := world.tasks.slots.filter(func(task: TaskSpec) -> bool: return task != null)
		if offered.is_empty():
			expect(false, "at least one commission remains until the final tier is complete")
			return false
		var task := offered[0] as TaskSpec
		if _natural and world.tasks.level == 3:
			if "--stone-cargo" not in OS.get_cmdline_user_args():
				# Use the arch, then the hall which replaces it in this slot.
				task = world.tasks.slots[1]
			elif world.tasks.closed == 0:
				task = world.tasks.slots[2]
		var order := world.tasks.start_order(task.id, &"build")
		# Fund the more expensive fixture orders. Delivery, assembly, timers,
		# progression and wave logic still run through the normal systems.
		if not _natural:
			for cost in order.variant.building.costs:
				world.inventory.add(cost.type, cost.amount)
		Engine.time_scale = 8.0
		var placed := false
		for attempt in range(60):
			if not world.match_controller.is_active():
				break
			placed = _place(world, order) != TileGrid.NO_CELL
			if placed:
				break
			await frames(22)
		if not placed:
			Engine.time_scale = 1.0
			print("TRIBUTE DEADLINE ", world.match_controller.time_remaining, " ORDER ", task.id, " STOCK ", world.inventory.capture_stock().amounts)
			expect(false, "late tribute can be placed")
			return false
		for frame in range(850):
			if world.tasks.completed_count > before or not world.match_controller.is_active():
				break
			await frames(1)
		Engine.time_scale = 1.0
		if world.tasks.completed_count <= before:
			expect(false, "late tribute finishes before the deadline")
			return false
	expect(world.tasks.campaign_done and not world.match_controller.is_finished(), "last tier unlocks departure rather than ending the campaign")
	await _capture_campaign("04-fulfilled")
	var earned := world.match_controller.time_remaining
	world.match_controller.reduce_time(earned + 1.0)
	expect(world.match_controller.is_active() and not screen.hud.get_node("%Timer").visible, "the last tribute lifts the sentence before sailing")
	return world.tasks.campaign_done

func _sail_from_tribute(world: World) -> bool:
	var island := world.campaign_island
	var option := world.voyage_rules.ship
	expect(world.build_controller.options.has(option) and island.ship == null and not world.voyage.departed,
		"the Queen lifts the sentence but the colony still needs its own ship")
	Engine.time_scale = 8.0
	var placed := false
	for attempt in range(60):
		for cell in world.map.get_used_cells():
			if world.build_controller.can_build(option, cell) and world.build_controller.try_build(option, cell):
				placed = true
				break
		if placed:
			break
		await frames(30)
	for frame in range(1400):
		if island.ship != null:
			break
		await frames(1)
	Engine.time_scale = 1.0
	expect(island.ship != null and not world.voyage.departed, "the shore construction completes without sailing")
	if island.ship == null:
		print("SHIP BUILD ", placed, " STOCK ", world.inventory.capture_stock().amounts)
		return false
	await click(screen.island_objectives.get_node("%First"))
	await click(screen.nest_popup.controls[&"orders"])
	screen.nest_popup.order_row(&"food").owed_input.value = 6
	expect(not world.voyage.can_depart(island.ship), "requested food must arrive before departure")
	await _capture_campaign("04-load")
	Engine.time_scale = 8.0
	for frame in range(1500):
		if world.voyage.can_depart(island.ship):
			break
		await frames(1)
	Engine.time_scale = 1.0
	expect(island.ship.manifest.get("food", 0) >= 6, "a one-time order reaches the hold")
	await frames(6)
	await click(screen.nest_popup.controls[&"depart"])
	await frames()
	expect(world.voyage.departed and world.voyage.departure_manifest.get("food", 0) == island.ship.manifest.get("food", 0),
		"the voyage retains the player-defined cargo")
	return world.voyage.departed

func _purchase_path(unlock: ProgressionUnlock) -> bool:
	await key(KEY_T)
	var panel := screen.hud.task_panel as TaskPanel
	if not panel.get_node("%Upgrades").button_pressed:
		await click(panel.get_node("%Upgrades"))
	expect(not screen.island_objectives.visible, "objectives leave the upgrade tree accessible")
	var tree := panel._progression_panel.skill_tree
	for slot in tree.get_children():
		if slot is SkillSlot and slot.skill_id == unlock.id:
			await click(slot.button)
			await _capture_campaign("06-" + str(unlock.id))
			break
	await key(KEY_T)
	return screen.world.progression.has_purchase(unlock)

func _hold_cape(world: World, clear_raid := false) -> bool:
	var finale := world.campaign_island.finale
	expect(not finale.can_plot() and not finale.can_assault(), "the guard still holds the palace")
	var captured := false
	var fought := false
	Engine.time_scale = 8.0
	for frame in range(1200):
		if not captured and not world.combat.spiders.is_empty():
			captured = true
			screen.camera.position = world.combat.spiders.front().global_position
			screen.camera.force_update_scroll()
			await _capture_campaign("06-raid")
		if captured and not fought:
			for ant in world.population.agents():
				if ant.role == AntAgent.Role.WARRIOR and ant.status == AntAgent.Status.FIGHTING:
					fought = true
					break
		if not world.match_controller.is_active():
			break
		if finale.waves_remaining() == 0 and (not clear_raid or world.combat.spiders.is_empty()):
			break
		await frames(1)
	Engine.time_scale = 1.0
	expect(captured and world.combat.spawner.number >= 2, "two real spider waves reach the cape")
	if not fought:
		print("NO ENGAGEMENT ", world.progression.capture_state(), " spiders ", world.combat.spiders.size(), " warriors ", finale.warrior_count())
	expect(fought, "a warrior engages the first raid before the palace opens")
	return world.match_controller.is_active() and finale.waves_remaining() == 0 \
		and (not clear_raid or world.combat.spiders.is_empty())

func _develop_route(world: World, route: ProgressionUnlock) -> bool:
	var workshop := route.required_upgrades().front() as ProgressionUnlock
	var source := workshop.required_upgrades().front() as ProgressionUnlock
	expect(not world.progression.can_buy(route), "wealth and the revelation alone cannot unlock an ending")
	if not world.progression.has_purchase(source):
		expect(await _purchase_path(source), "the base blueprint can be learned")
	var road := load("res://game/terrain/options/road.tres") as TileBuildOption
	var count := 0
	var home := world.logistics.main_nest.cell
	for y in range(-3, 4):
		for x in range(-3, 4):
			if world.build_controller.try_build(road, home + Vector2i(x, y)):
				count += 1
			if count == 4:
				break
		if count == 4:
			break
	Engine.time_scale = 8.0
	for frame in range(300):
		if route.construction_requirements.front().is_met(world.prices):
			break
		await frames(1)
	Engine.time_scale = 1.0
	if not world.progression.has_purchase(workshop):
		expect(not world.progression.can_buy(route), "roads alone cannot replace the production branch")
		expect(await _purchase_path(workshop), "the intermediate blueprint can be learned")
	expect(world.progression.can_buy(route), "development unlocks the selected route")
	return world.progression.can_buy(route)

func _finish_plot(world: World) -> bool:
	var finale := world.campaign_island.finale
	await click(screen.island_objectives.get_node("%First"))
	await frames(12)
	if screen.story.is_modal:
		await key(KEY_ENTER)
	await _capture_campaign("06-the-revelation")
	await _close_story()
	if not await _develop_route(world, finale.plot):
		return false
	expect(await _purchase_path(finale.plot) and not finale.can_plot(), "plot purchase reveals a route that still needs a connection")
	for recruit in range(3):
		expect(world.population.recruit(world.logistics.main_nest, AntAgent.Role.WARRIOR), "the colony can defend the meeting")
	if not await _hold_cape(world):
		return false
	await click(screen.island_objectives.get_node("%Rendezvous"))
	var meeting := world.route_service.world_to_cell(finale.rendezvous.global_position)
	expect(screen.get_viewport_rect().has_point(cell_point(meeting)) and not screen.island_objectives.get_global_rect().has_point(cell_point(meeting)), "the meeting place is visible beside the objectives")
	await _capture_campaign("06-meeting")
	expect(world.build_controller.try_build(load("res://game/terrain/options/road.tres"), meeting), "the meeting point accepts the missing piece of road")
	Engine.time_scale = 8.0
	for frame in range(650):
		if not world.queen.route_to(meeting).is_empty():
			break
		await frames(1)
	Engine.time_scale = 1.0
	if not finale.can_plot():
		return false
	await click(screen.island_objectives.get_node("%Second"))
	return await _wait_for_victory(world)

func _finish_assault(world: World) -> bool:
	var finale := world.campaign_island.finale
	await click(screen.island_objectives.get_node("%First"))
	await _close_story()
	if not await _develop_route(world, finale.assault):
		return false
	expect(await _purchase_path(finale.assault) and not finale.can_assault(), "the assault must recruit its own detachment")
	for recruit in range(5):
		expect(world.population.recruit(world.logistics.main_nest, AntAgent.Role.WARRIOR), "a warrior enlists using the normal colony action")
	# Finish the shore fight before committing the squad to the palace.
	if not await _hold_cape(world, true) or not finale.can_assault():
		return false
	await click(screen.island_objectives.get_node("%First"))
	await frames(3)
	var target := world.map.get_canvas_transform() * world.queen.global_position
	expect(screen.get_viewport_rect().has_point(target) and not screen.island_objectives.get_global_rect().has_point(target),
		"launching the assault brings the Queen into view")
	await _capture_campaign("08-assault-orders")
	return await _wait_for_victory(world)

func _wait_for_victory(world: World) -> bool:
	var finale := world.campaign_island.finale
	var assault := finale.route == CampaignFinale.RouteKind.ASSAULT
	var squad := finale.warrior_count()
	var reinforcements := 0
	Engine.time_scale = 8.0
	for frame in range(1550):
		if world.match_controller.is_finished():
			break
		if assault and finale.warrior_count() < finale.required_warriors and reinforcements < squad:
			if world.population.recruit(world.logistics.main_nest, AntAgent.Role.WARRIOR):
				reinforcements += 1
		await frames(1)
	Engine.time_scale = 1.0
	if assault:
		var casualties := squad + reinforcements - finale.warrior_count()
		print("ASSAULT casualties ", casualties, " reinforcements ", reinforcements, " queen ", world.queen.health)
		expect(casualties > 0 or world.population.agents().any(func(ant: AntAgent):
			return ant.role == AntAgent.Role.WARRIOR and ant.health < ant.max_health),
			"the palace defenders deal real damage to the attacking squad")
	return world.campaign_island.won and world.queen.health == 0
