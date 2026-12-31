extends Node
## Run with --fixed-fps 60 and an isolated Godot user data directory.
## Orders, combat, gathering, construction and cargo run in the actual game loop.
const TOWER := preload("res://game/combat/defenses/tower.tres")
const ROAD := preload("res://game/terrain/options/road.tres")

var failures: Array[String] = []
var elapsed := 0.0
var scenario := ""

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	add_child(preload("res://game/application/boot.tscn").instantiate())
	var selected := OS.get_cmdline_user_args()
	for waves in [false, true]:
		for tribute in [false, true]:
			var mode := "%d%d" % [int(waves), int(tribute)]
			if selected.is_empty() or mode in selected:
				await _play_mode(waves, tribute)
	if selected.is_empty() or "orders" in selected:
		await _play_advanced_orders()
	print("ENDLESS PLAYTEST ", JSON.stringify({"failures": failures}))
	AppSettings.quit_game(0 if failures.is_empty() else 1)

func _play_mode(waves: bool, tribute: bool) -> void:
	scenario = "spiders=%s tribute=%s" % [waves, tribute]
	var screen := await _start_mode(waves, tribute, 2071 + int(waves) * 29 + int(tribute) * 37)
	if screen == null:
		return
	var world: World = screen.world
	_expect(world.endless and world.ready_for_play and world.match_controller.tribute_enabled == tribute and not world.match_controller.countdown_enabled
		and (world.combat != null) == waves and world.tasks.presents_orders() and not world.tasks.slots.is_empty(),
		"the menu applies both toggles and always offers commissions")
	_check_boards(world)
	for upgrade in world.progression.available_upgrades():
		_expect(not upgrade.cost.is_empty() and upgrade.cost.all(func(item: ResourceAmount):
			return item.type.id in [&"royal", &"star"]), "every Endless blueprint has a currency-only price")
	var ship_blueprint := _blueprint(world, &"ship")
	var first_price: int = world.progression.purchase_price(ship_blueprint).front().amount
	Engine.time_scale = 4.0
	if not _expect(await _sail(screen, tribute, waves), "sailed from the starting island"):
		return
	_expect(world.voyage.departure_manifest.get("wood", 0) >= 4, "real carriers put goods on board")
	var arrival_wood := int(world.voyage.departure_manifest.get("wood", 0))
	await _until(func(): return screen.campaign_panel.controls.size() == 4, 10.0)
	if not _expect(screen.campaign_panel.controls.size() == 4, "the route selection offers three islands"):
		return
	_expect(screen.campaign_panel.controls.slice(0, 3).all(func(button: Button): return not button.disabled),
		"all three destinations generate playable maps")
	var previous_screen := screen.get_instance_id()
	screen.campaign_panel.controls[int(waves) + int(tribute)].pressed.emit()
	if not await _until(func(): return not Router.is_navigating() and Router._current.get_instance_id() != previous_screen, 10.0):
		_expect(false, "the selected destination opens")
		return
	screen = Router._current
	world = screen.world
	_expect(world.voyage.island == 2 and world.progression.capture_state().is_empty()
		and not world.build_controller.options.has(world.voyage_rules.ship)
		and world.tasks.level == 1 and world.tasks.presents_orders() and not world.tasks.feast_permit,
		"arrival starts a fresh tree and first-tier commissions")
	_expect(world.match_controller.tribute_enabled == tribute and not world.match_controller.countdown_enabled and (world.combat != null) == waves,
		"both toggles carry across islands")
	_check_boards(world)
	var wood := world.inventory.type_by_id(&"wood")
	var starting_wood := world.voyage_rules.starting_stock.entries.filter(func(item: ResourceAmount): return item.type == wood)
	_expect(world.inventory.quantity(wood) >= arrival_wood + starting_wood[0].amount, "arrival adds cargo to the starter supplies")
	ship_blueprint = _blueprint(world, &"ship")
	var island_two_price := world.progression.purchase_price(ship_blueprint)
	_expect(island_two_price.front().amount > first_price, "island two quotes a higher blueprint price")
	var snapshot := SessionSave.capture(world)
	_expect(SessionSave.is_valid_snapshot(snapshot), "island two can be saved")
	var restored := preload("res://game/match/match.tscn").instantiate()
	restored.payload = {"snapshot": snapshot}
	add_child(restored)
	_expect(restored.world.voyage.island == 2 and restored.world.progression.capture_state().is_empty()
		and ResourceAmount.pack(restored.world.progression.purchase_price(_blueprint(restored.world, &"ship")))
			== ResourceAmount.pack(island_two_price), "reloading the island retains its blank tree and higher prices")
	_expect(restored.world.tasks.capture_state().slots == snapshot.tasks.slots, "reloading preserves both boards' offers")
	restored.free()
	Engine.time_scale = 4.0
	_expect(await _sail(screen, not tribute, waves), "sailed from island two")

func _start_mode(waves: bool, tribute: bool, map_seed: int) -> Screen:
	print("ENDLESS START ", scenario, " seed=", map_seed)
	seed(map_seed)
	var template := LevelLayout.DEFAULT_WORLD.instantiate() as World
	template.endless = true
	var layout := LevelLayout.encode(IslandGenerator.generate_data(template, map_seed))
	template.free()
	layout["title"] = "Endless playtest %s" % map_seed
	var file := String(layout.title).sha256_text() + ".json"
	if not _expect(LevelStore.save_level(layout.title, layout) == OK and LevelStore.set_starting_level(file, waves) == OK,
			"the deterministic starting island is available in the new game menu"):
		return null
	if Router.current_screen_key() != &"main_menu":
		Router.goto(&"main_menu")
	if not await _until(func(): return Router.current_screen_key() == &"main_menu" and not Router.is_navigating(), 10.0):
		_expect(false, "menu opened")
		return null
	var menu := Router._current
	menu.controls[&"play"].pressed.emit()
	menu.get_node("%Add").pressed.emit()
	var mode: OptionButton = menu.get_node("%Mode")
	mode.select(1)
	mode.item_selected.emit(1)
	menu.get_node("%WavesOption").button_pressed = waves
	var islands: OptionButton = menu.get_node("%IslandLayout")
	_expect(islands.get_selected_id() == menu.IslandLayout.SCATTERED, "Endless defaults to scattered islands even with a configured map")
	islands.select(islands.get_item_index(menu.IslandLayout.CUSTOM))
	menu.get_node("%TributeOption").button_pressed = tribute
	menu.get_node("%Start").pressed.emit()
	if not await _until(func(): return Router.current_screen_key() == &"match" and not Router.is_navigating(), 10.0):
		_expect(false, "starting the selected mode opens the match")
		return null
	var screen := Router._current
	screen.world.voyage.seed_value = map_seed
	return screen

func _play_advanced_orders() -> void:
	scenario = "parallel commissions and production"
	var screen := await _start_mode(false, false, 2149)
	if screen == null:
		return
	var world: World = screen.world
	Engine.time_scale = 4.0
	elapsed = 0.0
	var home := world.logistics.main_nest
	home.set_order("food", "min", 0)
	_expect(world.population.recruit(home, AntAgent.Role.WORKER), "the industrial route can start with one more worker")
	var tasks := world.tasks
	var advanced := tasks.slots.filter(tasks.is_advanced_order)
	var basic := tasks.slots.filter(func(task: TaskSpec): return not tasks.is_advanced_order(task))
	_expect(tasks.start_order(advanced[0].id, advanced[0].request_variants()[0].id) == null,
		"an advanced commission cannot start before tier two")
	for task in basic:
		var order := tasks.start_order(task.id, task.request_variants()[0].id)
		if not await _until(func(): return _queue(world, order.variant.building, order), 140.0):
			_failure_details(world, "two different basic commissions can be ordered first")
			return
	if not await _until(func(): return tasks.completed_count == 2, 170.0):
		_failure_details(world, "both basic commissions finish with no processed supplies")
		return
	_expect(tasks.slots.filter(tasks.is_advanced_order) == advanced, "advancing the commission ladder keeps the advanced offers")
	var advanced_order := tasks.start_order(advanced[0].id, advanced[0].request_variants()[0].id)
	if not _expect(tasks.level == 2 and advanced_order != null, "two basic commissions unlock advanced orders"):
		return
	var refined := advanced_order.variant.building.costs.filter(func(cost: ResourceAmount):
		return cost.type.id in [&"planks", &"polished_stone"])
	_expect(refined.size() == 1 and world.inventory.quantity(refined[0].type) == 0,
		"an advanced commission can unlock before its processing technology")
	_check_boards(world)
	var workshop := _blueprint(world, &"plank_sawmill" if refined[0].type.id == &"planks" else &"stonecutter")
	for prerequisite in workshop.required_upgrades():
		_expect(world.progression.try_buy(prerequisite), "basic rewards can fund the production prerequisite")
	if not _expect(world.progression.try_buy(workshop), "basic rewards can fund processing"):
		return
	home.set_order("wood", "min", 5)
	home.set_order("stone", "min", 5)
	world.population.recruit(home, AntAgent.Role.CARRIER)
	var source := workshop.required_upgrades().front() as ProgressionUnlock
	if _expect(_queue(world, source.option), "the colony improves the raw material source"):
		var raw_site: ConstructionSite = world.construction_service.sites.filter(
			func(site: ConstructionSite): return site.option == source.option).front()
		if is_instance_valid(raw_site):
			var route := world.route_service.distances_from(world.planner.accessible_entry(home)).path(raw_site.entry_cells().front())
			var paths: Dictionary[Vector2i, BuildOption] = {}
			for cell in route:
				if world.build_controller.placement_check(ROAD, cell).allowed():
					paths[cell] = ROAD
			_expect(world.build_controller.try_build_batch(paths), "the colony lays a route to the raw material source")
	var stars := tasks.deck.feast_reward.type
	var figurine := _blueprint(world, &"satiety_figurine")
	_expect(not world.progression.can_buy(figurine), "materials and crowns cannot buy a star blueprint")
	if not await _until(func(): return _queue(world, tasks.deck.feast), 60.0) \
			or not await _until(func(): return world.inventory.quantity(stars) > 0, 100.0):
		_failure_details(world, "a completed feast awards a blue star")
		return
	_expect(world.progression.try_buy(figurine) and world.inventory.quantity(stars) == 0,
		"the tree spends the blue star on the figurine blueprint")
	if not await _until(func(): return _queue(world, workshop.option), 180.0):
		_failure_details(world, "the processing workshop can be built")
		return
	for index in 3:
		if not await _until(func(): return world.population.recruit(home, AntAgent.Role.WORKER), 40.0):
			_failure_details(world, "the industrial route can expand the workforce")
			return
	var production_wait := 100.0 if "probe" in OS.get_cmdline_user_args() else 540.0
	if not await _until(func(): return _queue(world, advanced_order.variant.building, advanced_order), production_wait):
		for building in world.registry.workplaces():
			if building.recipe != null:
				print("ENDLESS WORKSHOP ", building.cell, " staff=", building.worker_count(), " ready=", building.can_run_recipe(),
					" entries=", building.entry_cells(), " ", building.capture_production())
				var home_entry := world.planner.accessible_entry(home)
				for entry in building.entry_cells():
					print("ENDLESS WORKSHOP ROUTE ", home_entry, " to ", entry, " distance=", world.route_service.distances_from(home_entry).cost(entry))
		for ant in world.population.agents():
			print("ENDLESS RESIDENT ", ant.role, " ", ant.status, " ", ant._destination,
				" satiety=", ant.needs.satiety, " assignment=", ant.work.workplace, " speed=", ant.unloaded_speed)
		print("ENDLESS PROCESSING refined produced=",
			world.prices.event_count(GameEvents.Kind.RESOURCE_PRODUCED, refined[0].type.id))
		_failure_details(world, "the colony manufactures enough material to order the advanced commission")
		return
	var basic_before := tasks.slots.filter(func(task: TaskSpec): return not tasks.is_advanced_order(task))
	var crowns := world.inventory.type_by_id(&"royal")
	var balance := world.inventory.quantity(crowns)
	if not await _until(func(): return tasks.completed_count == 3, 240.0):
		_failure_details(world, "the advanced commission finishes through normal construction")
		return
	_expect(world.inventory.quantity(crowns) == balance + 5, "advanced completion awards the five crowns displayed on the card")
	_expect(tasks.slots.filter(func(task: TaskSpec): return not tasks.is_advanced_order(task)) == basic_before,
		"replacing a finished advanced commission keeps the basic offers")
	_check_boards(world)
	print("ENDLESS ORDERS ", JSON.stringify({"seconds": snappedf(elapsed, 0.1), "processed": refined[0].type.id,
		"basic_completed": 2, "advanced_completed": 1, "advanced_reward": 5}))

func _sail(screen: Screen, commissions_first: bool, waves: bool) -> bool:
	var world: World = screen.world
	elapsed = 0.0
	var home := world.logistics.main_nest
	if waves:
		if not _expect(world.population.recruit(home, AntAgent.Role.WARRIOR) and _queue(world, TOWER),
				"a staffed tower fits the starting budget"):
			return false
	elif not commissions_first:
		_expect(world.population.recruit(home, AntAgent.Role.CARRIER), "the logistics route can afford another carrier")
	var ship_blueprint := _blueprint(world, &"ship")
	var trail := _blueprint(world, &"road_plus")
	var ship_price := world.progression.purchase_price(ship_blueprint).front() as ResourceAmount
	var total := ship_price.amount
	if not commissions_first:
		var trail_price := world.progression.purchase_price(trail).front() as ResourceAmount
		total += trail_price.amount
		_expect(_queue(world, ROAD), "the logistics route starts with paths and carrying capacity")
	var tasks := world.tasks
	while world.inventory.quantity(ship_price.type) < total:
		var buy_order := tasks.slots.filter(func(task: TaskSpec): return task in tasks.deck.stages.front().tasks).front() as TaskSpec
		var order := tasks.start_order(buy_order.id, buy_order.request_variants()[0].id)
		var advanced_before := world.tasks.slots.filter(world.tasks.is_advanced_order)
		var completed_before := tasks.completed_count
		var crowns_before := world.inventory.quantity(ship_price.type)
		if not await _until(func(): return _queue(world, order.variant.building, order), 140.0):
			return _failure_details(world, "commission can be ordered")
		if not await _until(func(): return tasks.completed_count > completed_before, 150.0):
			return _failure_details(world, "commission completed by builders")
		_expect(not world.tasks.slots.has(buy_order) and world.tasks.slots.filter(world.tasks.is_advanced_order) == advanced_before,
			"finishing a basic order immediately replaces it without rotating the advanced board")
		_check_boards(world)
		if not _expect(world.inventory.quantity(ship_price.type) == crowns_before + 2, "commission pays crowns"):
			return false
	if not commissions_first:
		_expect(world.progression.try_buy(trail), "commissions fund a faster trail before departure")
	_open_tree(screen)
	var panel: ProgressionPanel = screen.hud.task_panel.get_node("%ProgressionPanel")
	panel.skill_tree.get_skill_icon(&"ship").pressed.emit()
	if not _expect(world.progression.has_purchase(ship_blueprint), "tree button buys the ship blueprint"):
		return false
	if waves and not await _until(func(): return world.combat.spawner.number > 0 and world.combat.spiders.is_empty(),
			world.day_night_cycle.day_duration() * (world.combat.spawner.next_wave_day - 1) + world.day_night_cycle.night_start_time() + 200.0):
		return _failure_details(world, "the colony repels a spider wave before building the ship")
	world.population.recruit(home, AntAgent.Role.CARRIER)
	var hull := world.voyage_rules.ship
	# Stage a funded hull to exercise physical delivery, construction and travel
	# independently of the colony's workshop placement and production schedule.
	for item in world.prices.quote(hull):
		var shortfall := item.amount - world.inventory.available(item.type)
		if shortfall > 0:
			world.inventory.add(item.type, shortfall)
	if not await _until(func(): return _queue(world, hull), 150.0):
		return _failure_details(world, "ship construction can be ordered")
	# The hull now needs large batches of both processed materials.
	if not await _until(func(): return _ship(world) != null, 440.0):
		return _failure_details(world, "carriers and builders finish the ship")
	var ship := _ship(world)
	home.set_order("wood", "min", 0)
	var wood := world.inventory.type_by_id(&"wood")
	var cargo_shortfall := 4 - world.inventory.available(wood)
	if cargo_shortfall > 0:
		world.inventory.add(wood, cargo_shortfall)
	ship.request("wood", 4)
	if not await _until(func(): return world.voyage.can_depart(_ship(world)), 180.0):
		return _failure_details(world, "carriers fulfill the ship's cargo order")
	print("ENDLESS SAIL ", JSON.stringify({
		"mode": scenario, "island": world.voyage.island, "seconds": snappedf(elapsed, 0.1),
		"commissions": world.tasks.completed_count, "waves": world.combat.spawner.number if waves else 0,
		"day": world.day_night_cycle.day_number, "ants": world.population.count(),
		"wood_loaded": ship.manifest.get("wood", 0),
	}))
	screen._inspect_building(ship.cell)
	screen.nest_popup.controls[&"depart"].pressed.emit()
	return _expect(world.voyage.departed, "the ship's departure button completes the island")

func _open_tree(screen: Screen) -> void:
	if not screen.hud.task_panel.visible:
		screen.hud.controls[&"tasks"].pressed.emit()
	screen.hud.task_panel.get_node("%Upgrades").button_pressed = true

func _check_boards(world: World) -> void:
	var tasks := world.tasks
	var advanced := tasks.slots.filter(tasks.is_advanced_order)
	var basic := tasks.slots.filter(func(task: TaskSpec): return not tasks.is_advanced_order(task))
	_expect(basic.size() == 2 and advanced.size() == 2, "Requests I and II each offer two concurrent commissions")
	_expect(basic.any(func(task: TaskSpec): return task in tasks.deck.stages.front().tasks),
		"Requests I always includes at least one starter commission")
	for task in basic + advanced:
		var order := tasks.make_order(task, task.request_variants()[0])
		var requires_processing := order.variant.building.costs.any(func(cost: ResourceAmount):
			return cost.type.id in [&"planks", &"polished_stone"])
		_expect(requires_processing == tasks.is_advanced_order(task), "only Requests II uses processed goods")
		var payout := order.resources().front() as ResourceAmount
		_expect(payout.amount == (5 if requires_processing else 2), "advanced commissions pay five crowns and basic ones pay two")

func _blueprint(world: World, id: StringName) -> ProgressionUnlock:
	for upgrade in world.progression.available_upgrades():
		if upgrade.id == id:
			return upgrade
	return null

func _ship(world: World) -> CargoShip:
	for building in world.registry.all():
		if building is CargoShip:
			return building
	return null

func _queue(world: World, option: BuildOption, order: TaskBuildOrder = null) -> bool:
	if not world.inventory.can_afford_all(world.prices.quote(option), false, true):
		return false
	var home := world.logistics.main_nest.cell
	var candidates: Array[Vector2i] = []
	for cell in world.map.get_used_cells():
		if world.build_controller.placement_check(option, cell, [], order).allowed():
			candidates.append(cell)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i): return a.distance_squared_to(home) < b.distance_squared_to(home))
	for cell in candidates:
		if world.build_controller.try_build(option, cell, order):
			return true
	return false

func _until(condition: Callable, seconds: float) -> bool:
	var end := elapsed + seconds
	var next_check := elapsed
	while elapsed < end:
		if elapsed >= next_check:
			if condition.call():
				return true
			next_check = elapsed + 0.25
		await get_tree().process_frame
		elapsed += get_process_delta_time()
	return false

func _failure_details(world: World, message: String) -> bool:
	var stock := {}
	for type in world.inventory.registered_types():
		stock[type.id] = world.inventory.quantity(type)
	for site in world.construction_service.sites:
		print(site.option.id, " delivered ", site.delivered, " in transit ", site.transit)
	return _expect(false, "%s at %.1fs, stock %s, ants %s, day %d" % [
		message, elapsed, stock, world.population.count(), world.day_night_cycle.day_number])

func _expect(condition: bool, message: String) -> bool:
	if not condition:
		failures.append(scenario + " " + message)
		print("FAIL ", failures.back())
	return condition
