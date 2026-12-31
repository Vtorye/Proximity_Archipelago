extends RefCounted
## Most combat fixtures skip construction time to isolate agent behavior.
func _world(test: Node, width := 14, physical_construction := false, endless := false) -> World:
	var tiles: Array = []
	for x in range(width):
		for y in range(7): tiles.append([x, y, 3, 2 if y == 3 else 0, 0, 0])
	var world: World = LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [[0, 3, "build/base_nest"], [0, 2, "Food"], [6, 2, "Workplace"], [8, 4, "AppleTree"]]})
	world.auto_start = false
	world.endless = endless
	world.match_controller.countdown_enabled = not endless
	world.build_controller.physical_construction = physical_construction
	world.task_deck = null
	world.waves.enabled = true
	world.waves.rules = load("res://game/combat/waves/default_waves.tres").duplicate(true)
	world.waves.rules.first_wave_seconds = 1000
	test.add_child(world)
	world.match_controller.task_mode = true
	world.match_controller.start(world.inventory)
	return world

func _advance(test: Node, world: World, seconds: float) -> void:
	for frame in range(roundi(seconds * 30)):
		for ant in world.population.agents(): ant._physics_process(1.0 / 30.0)
		world.combat._physics_process(1.0 / 30.0)
		for spider in world.combat.spiders.duplicate(): spider._physics_process(1.0 / 30.0)
		if frame % 30 == 0: await test.get_tree().process_frame

func run(test: Node) -> void:
	var queen: QueenActor = preload("res://game/campaign/queen_actor.tscn").instantiate()
	queen.maximum_health = 20
	test.add_child(queen)
	var bar: ProgressBar = queen.get_node("Visual/Health")
	test.expect(queen.health == 20 and bar.max_value == 20, "queen and health bar use designer maximum")
	queen.health = 5
	test.expect(bar.value == 5, "restoring the queen's health refreshes her bar")
	queen.free()
	_deferred_hiring(test)
	await _roles_and_fleeing(test)
	_panic_and_cover(test)
	await _towers_and_meals(test)
	await _tower_before_chase(test)
	await _warrior_radius(test)
	await _traps_and_destruction(test)
	await _statue_countdown_penalty(test)
	await _commission_destruction(test)
	_spider_ignores_construction(test)
	await _waves_and_walls(test)
	_calendar_waves(test)
	await _autonomous_battle(test)
	await _base_promotion(test)
	await _slow_terrain_replanning(test)

func _calendar_waves(test: Node) -> void:
	var world := _world(test, 14, true, true)
	var cycle := world.day_night_cycle
	var day := cycle.day_duration()
	var wave := world.combat.spawner
	world.combat._physics_process(day * 2)
	cycle.advance_time(day + cycle.night_start_time() - 1.0)
	test.expect(wave.number == 0 and wave.next_wave_day == 2, "elapsed physics time cannot start a calendar raid")
	var before := SessionSave.capture(world)
	test.expect(SessionSave.is_valid_snapshot(before), "a save just before the night marker passes preflight")
	cycle.advance_time(1.0)
	test.expect(wave.number == 1 and wave.next_wave_day == 5 and world.combat.spiders.size() == 1,
		"the first wave starts at nightfall on day two without tribute")
	var after := SessionSave.capture(world)
	var restored := _world(test, 14, true, true)
	test.expect(SessionSave.apply(restored, after) and restored.combat.spiders.size() == 1
		and restored.combat.spawner.next_wave_day == 5, "a night save restores the active raid only once")
	restored.day_night_cycle.advance_time(day * 3)
	test.expect(restored.combat.spawner.number == 2 and restored.combat.spiders.size() == 3,
		"night five adds two spiders even when the previous wave is alive")
	restored.day_night_cycle.advance_time(day * 6)
	test.expect(restored.combat.spiders.size() == 6 and restored.combat.spawner.next_wave_day == 14,
		"fast-forward visits every raid and respects the population cap")
	restored.free()
	after.combat.next_wave_day = 2
	test.expect(not SessionSave.is_valid_snapshot(after), "the current night cannot be pending after its marker")
	restored = _world(test, 14, true, true)
	test.expect(SessionSave.apply(restored, before), "an imminent raid can be restored")
	restored.day_night_cycle.advance_time(1.0)
	test.expect(restored.combat.spiders.size() == 1, "the restored night starts exactly one wave")
	restored.free()
	before.combat.erase("next_wave_day")
	before.combat.merge({"remaining": 12.0, "interval": 125.0})
	restored = _world(test, 14, true, true)
	test.expect(SessionSave.apply(restored, before), "old endless snapshots still load their second-based wave schedule")
	restored.day_night_cycle.advance_time(1.0)
	test.expect(restored.combat.spawner.number == 0, "legacy waves ignore nightfall")
	restored.combat._physics_process(12.0)
	test.expect(restored.combat.spawner.number == 1, "legacy waves retain the saved countdown")
	restored.free()
	world.free()

func _statue_countdown_penalty(test: Node) -> void:
	var world := _world(test)
	var controller := world.build_controller
	var statue: SceneBuildOption = load("res://game/building/options/queen_statue.tres")
	controller.unlock_option(statue)
	var cell := Vector2i(3, 2)
	test.expect(controller.try_build(statue, cell), "the combat fixture builds a statue")
	var monument := world.registry.at(cell)
	if monument != null:
		var rule := monument.demolition_rules as CountdownDemolitionRules
		world.match_controller.reset_countdown(90.0)
		world.combat.damage(monument, 1)
		test.expect(world.match_controller.time_remaining == 90.0, "damage alone leaves the countdown intact")
		world.combat.damage(monument, world.combat.maximum_health(monument))
		world.combat.damage(monument, 1)
		test.expect(world.registry.at(cell) == null and world.match_controller.time_remaining == 90.0 - rule.time_penalty,
			"enemy destruction deducts the resource's countdown penalty exactly once")
	world.free()
	await test.get_tree().process_frame

func _commission_destruction(test: Node) -> void:
	for can_pay in [true, false]:
		var world := LevelLayout.campaign_scene(3).instantiate() as World
		world.auto_start = false
		world.waves.enabled = true
		test.add_child(world)
		world.start()
		var commission := world.registry.all().filter(func(building: Building) -> bool: return building.royal_order)
		test.expect(commission.size() == 1, "the crown island starts with a protected obelisk")
		if commission.size() == 1:
			var obelisk: Building = commission[0]
			var tribute := obelisk.option as TributeBuildOption
			var regalia := world.inventory.type_by_id(&"royal")
			var available := tribute.lost_crowns if can_pay else tribute.lost_crowns - 1
			world.inventory.try_spend(test.entry(regalia, world.inventory.available(regalia) - available))
			var results: Array[MatchSummary] = []
			world.match_controller.completed.connect(func(summary: MatchSummary): results.append(summary))
			world.match_controller.countdown_enabled = can_pay
			world.match_controller.reset_countdown(tribute.lost_time + 10.0)
			world.combat.damage(obelisk, world.combat.maximum_health(obelisk))
			test.expect(world.registry.at(obelisk.cell) == null, "enemy damage destroys the royal obelisk")
			if can_pay:
				test.expect(world.inventory.available(regalia) == 0 and world.match_controller.is_active()
					and world.match_controller.time_remaining == 10.0,
					"destruction spends the full penalty and deducts time when regalia suffice")
			else:
				test.expect(results.size() == 1 and not results[0].won and results[0].reason == &"unpaid_commission"
					and world.inventory.available(regalia) == available,
					"partial payment is rejected and immediately ends the match even without a countdown")
		world.free()
		await test.get_tree().process_frame

func _deferred_hiring(test: Node) -> void:
	var world := _world(test)
	var home := world.logistics.main_nest
	var population := world.population
	var stock := world.inventory
	var food := stock.type_by_id(&"food")
	var wood := stock.type_by_id(&"wood")
	var stone := stock.type_by_id(&"stone")
	var carrier := AntAgent.Role.CARRIER
	var warrior := AntAgent.Role.WARRIOR
	var warrior_price := population.recruitment.price(warrior)
	var food_cost := BuildController.price_amount(warrior_price, food)
	var stone_cost := BuildController.price_amount(warrior_price, stone)
	var before := home.residents.size()
	stock.pay_at(null, [test.entry(food, stock.stock_of(null, food)), test.entry(wood, stock.stock_of(null, wood))])
	var initial_stone := stock.stock_of(null, stone)
	test.expect(population.order_recruit(home, warrior) and population.order_recruit(home, carrier), "book a warrior and carrier at an empty base")
	test.expect(home.waiting_residents() == 2 and home.residents.size() == before and stock.stock_of(null, stone) == initial_stone, "two beds reserved without claiming ingredients")
	stock.add(food, BuildController.price_amount(population.recruitment.price(carrier), food))
	test.expect(home.residents.size() == before + 1 and home.residents.back().role == carrier and home.pending_hires.has(warrior) and stock.stock_of(null, food) == 0, "affordable carrier bypasses an earlier warrior")
	stock.add(food, food_cost)
	test.expect(home.waiting_residents() == 1 and stock.stock_of(null, food) == food_cost, "food remains shared while wood is missing")
	stock.add(wood, BuildController.price_amount(warrior_price, wood))
	test.expect(home.residents.size() == before + 2 and home.pending_hires.is_empty() and stock.stock_of(null, food) == 0 and stock.stock_of(null, stone) == initial_stone - stone_cost, "last ingredient recruits the warrior exactly once")
	world.free()

func _roles_and_fleeing(test: Node) -> void:
	var world: World = _world(test)
	var home: House = world.logistics.main_nest
	var food: ResourceType = world.inventory.type_by_id(&"food")
	var wood: ResourceType = world.inventory.type_by_id(&"wood")
	var stock: int = world.inventory.quantity(wood)
	var price: Array[ResourceAmount] = world.population.recruitment.price(AntAgent.Role.WARRIOR)
	var food_cost: int = BuildController.price_amount(price, food)
	var missing_food: int = world.inventory.stock_of(null, food) - food_cost + 1
	if missing_food > 0:
		world.inventory.pay_at(null, [test.entry(food, missing_food)])
	test.expect(world.population.allow_warriors and not world.population.can_recruit(home, AntAgent.Role.WARRIOR), "warriors require their full expensive recruitment price")
	world.inventory.add(food, 100)
	test.expect(world.population.recruit(home, AntAgent.Role.WARRIOR), "a wave-mode nest recruits a warrior")
	var warrior: AntAgent = world.population.agents().back()
	test.expect(warrior.role == AntAgent.Role.WARRIOR and warrior.health == 4 and warrior.attack_damage == 1 and world.inventory.quantity(wood) == stock - BuildController.price_amount(price, wood), "warrior configuration and multi-resource price apply exactly once")
	var workplace: Workplace = world.registry.workplaces()[0]
	test.expect(not workplace.reserve_worker(warrior) and world.planner.plan_work(warrior, home, warrior.needs, warrior.speed, warrior.work_time, warrior._meal) == null, "warriors cannot reserve or receive production work")
	var worker: AntAgent = world.population.agents()[0]
	worker.global_position = world.route_service.cell_to_world(Vector2i(5, 2))
	worker.work.release()
	workplace.reserve_worker(worker)
	workplace.begin_work(worker)
	worker.work.workplace = workplace
	worker._set_status(AntAgent.Status.WORKING)
	var spider: SpiderAgent = world.combat.spawn_spider(Vector2i(6, 2))
	worker._physics_process(0.05)
	test.expect(worker._destination == &"flee" and worker.status == AntAgent.Status.WALKING and workplace.worker_count() == 0, "a civilian abandons work and runs away")
	worker._physics_process(0.05)
	test.expect(spider.health == spider.maximum_health() - worker.attack_damage and worker.global_position.distance_to(spider.global_position) > world.route_service.cell_size(), "a fleeing worker lands one defensive hit and keeps moving during cooldown")
	spider._physics_process(0.05)
	test.expect(worker.status == AntAgent.Status.DEAD, "a spider can kill a nearby worker")
	for hit in range(spider.health): world.combat.damage(spider, 1)
	test.expect(spider.health == 0 and world.combat.spiders.is_empty(), "six one-damage attacks kill a six-HP spider exactly once")
	await _advance(test, world, 2)
	test.expect(warrior.work.workplace == null, "idle warrior execution never falls through to gathering")
	world.free()
	await test.get_tree().process_frame

func _panic_and_cover(test: Node) -> void:
	var world := _world(test)
	var navigation := world.route_service
	var combat := world.combat
	var worker := world.population.residents()[0]
	worker.global_position = navigation.cell_to_world(Vector2i(7, 3))
	var spider := combat.spawn_spider(Vector2i(11, 3))
	worker._physics_process(0.0)
	spider._physics_process(0.0)
	test.expect(worker._destination != &"flee" and spider._target == world.logistics.main_nest, "four cells is outside detection range")
	combat.damage(spider, spider.health)
	spider = combat.spawn_spider(Vector2i(10, 3))
	spider._physics_process(0.0)
	test.expect(spider._target == worker, "a spider pursues an exposed worker at three cells")
	var wall: SceneBuildOption = load("res://game/combat/defenses/wall.tres")
	test.expect(world.build_controller.try_build(wall, Vector2i(8, 3)), "place a wall across the sight line")
	worker._physics_process(0.0)
	spider._physics_process(0.0)
	test.expect(worker._destination != &"flee" and spider._target is Building, "a new wall breaks pursuit and prevents panic even with a route around it")
	spider.global_position = navigation.cell_to_world(Vector2i(9, 4))
	worker._physics_process(0.0)
	test.expect(worker._destination != &"flee" and not combat.is_spider_target(worker, spider.global_position), "a wall across an oblique sight line blocks vision in both directions")
	spider.global_position = navigation.cell_to_world(Vector2i(9, 3))
	var visible := combat.spawn_spider(Vector2i(7, 6))
	worker._physics_process(0.05)
	test.expect(worker._destination == &"flee" and worker.global_position.y < navigation.cell_to_world(Vector2i(7, 3)).y, "a nearer hidden spider cannot mask a visible threat exactly three cells away")
	test.expect(visible.health == visible.maximum_health(), "civilians cannot strike at detection range")
	world.free()

	world = _world(test)
	navigation = world.route_service
	var gate_option: SceneBuildOption = load("res://game/combat/defenses/gate.tres")
	var gate_cell := Vector2i(8, 3)
	world.build_controller.try_build(gate_option, gate_cell)
	var gate := world.registry.at(gate_cell) as Gate
	test.expect(gate != null, "place a gate across the sight line")
	if gate != null:
		var carrier := world.population.restore_resident(world.logistics.main_nest, AntAgent.Role.CARRIER)
		carrier.global_position = navigation.cell_to_world(Vector2i(7, 3))
		spider = world.combat.spawn_spider(Vector2i(9, 3))
		carrier._physics_process(0.0)
		test.expect(carrier._destination != &"flee", "a closed gate shields a carrier")
		world.build_controller.toggle_gate(gate)
		carrier._physics_process(0.0)
		spider._physics_process(0.0)
		test.expect(carrier._destination == &"flee" and spider._target == carrier, "opening a gate exposes the carrier to pursuit and triggers flight")
		spider.global_position = navigation.cell_to_world(gate_cell)
		carrier._physics_process(0.0)
		test.expect(spider.health == spider.maximum_health() - carrier.attack_damage, "a carrier can defend itself during an escape step")
		spider._physics_process(0.0)
		test.expect(carrier.status == AntAgent.Status.DEAD, "a spider can catch a fleeing carrier")
	world.free()

func _towers_and_meals(test: Node) -> void:
	var world: World = _world(test)
	var home: House = world.logistics.main_nest
	world.inventory.add(world.inventory.type_by_id(&"food"), 100)
	world.population.recruit(home, AntAgent.Role.WARRIOR)
	var warrior: AntAgent = world.population.agents().back()
	var tower_option: SceneBuildOption = load("res://game/combat/defenses/tower.tres")
	test.expect(world.build_controller.try_build(tower_option, Vector2i(3, 3)), "tower construction uses the active wave defense catalog")
	var tower := world.registry.at(Vector2i(3, 3)) as DefenseBuilding
	var spider: SpiderAgent = world.combat.spawn_spider(Vector2i(5, 3))
	world.combat._physics_process(1)
	test.expect(spider.health == 6 and not tower.staffed(), "an empty tower cannot fire")
	warrior.global_position = tower.global_position
	warrior.combat.decide()
	warrior._arrive()
	test.expect(tower.staffed() and warrior.status == AntAgent.Status.GUARDING, "a warrior occupies one tower instead of patrolling")
	world.combat._physics_process(1)
	test.expect(spider.health == 5, "a staffed tower fires within its configured radius")
	warrior.needs.satiety = warrior.needs.capacity * warrior.meal_fraction()
	warrior._physics_process(0.05)
	test.expect(tower.gunner == null and not tower.staffed() and warrior._destination == &"combat_meal", "a hungry gunner leaves its station to eat at its own nest")
	world.combat._physics_process(1)
	test.expect(spider.health == 5, "tower remains disabled while its gunner is away")
	# No spider execution here: isolate the complete nest-food round trip.
	for frame in range(300):
		warrior._physics_process(1.0 / 30.0)
		if warrior.needs.satiety > 110: break
	test.expect(warrior.needs.satiety > 110 and warrior.global_position.distance_to(home.global_position) < 1, "warrior consumes a reserved meal at home and restores satiety")
	warrior.global_position = tower.global_position
	warrior.combat.decide()
	warrior._arrive()
	warrior.die(AntAgent.DeathCause.ENEMY)
	test.expect(not tower.staffed() and tower.gunner == null, "a killed gunner disables the tower immediately")
	world.free()
	await test.get_tree().process_frame

func _tower_before_chase(test: Node) -> void:
	var world: World = _world(test)
	world.inventory.add(world.inventory.type_by_id(&"food"), 100)
	world.population.recruit(world.logistics.main_nest, AntAgent.Role.WARRIOR)
	var warrior: AntAgent = world.population.agents().back()
	var tower_option: SceneBuildOption = load("res://game/combat/defenses/tower.tres")
	world.build_controller.try_build(tower_option, Vector2i(3, 3))
	var tower := world.registry.at(Vector2i(3, 3)) as DefenseBuilding
	world.combat.spawn_spider(Vector2i(5, 3))
	warrior.combat.physics(0.05)
	test.expect(tower.gunner == warrior and warrior._destination == &"combat_tower", "an idle warrior claims a free tower before chasing a spider that is already on the map")
	world.free()
	await test.get_tree().process_frame

func _warrior_radius(test: Node) -> void:
	var world := _world(test, 75)
	var home := world.logistics.main_nest
	var warrior := world.population.restore_resident(home, AntAgent.Role.WARRIOR)
	var origin := warrior.assignment_origin()
	var edge := origin + Vector2i(64, 0)
	var outside := edge + Vector2i.RIGHT
	var spider := world.combat.spawn_spider(edge)
	world.combat.spawn_spider(outside)
	warrior.combat.decide()
	test.expect(warrior.definition.assignment_radius == 64 and warrior._destination == &"combat_chase" and warrior.motion.route.cells.back() == edge, "a warrior can pursue to the boundary of its configured zone")
	warrior.global_position = world.route_service.cell_to_world(edge)
	spider.global_position = world.route_service.cell_to_world(outside)
	var health := spider.health
	warrior.combat.physics(0.01)
	test.expect(warrior._destination != &"combat_chase" and spider.health == health, "a warrior drops the chase when its target leaves the zone")
	for enemy in world.combat.spiders:
		enemy.global_position = world.route_service.cell_to_world(Vector2i(74, 6))
	var tower_option := preload("res://game/combat/defenses/tower.tres").duplicate() as SceneBuildOption
	tower_option.id = &"boundary_test_tower"
	tower_option.blocks_movement = true
	world.build_controller.unlock_option(tower_option)
	var distant := outside + Vector2i(3, 0)
	test.expect(world.build_controller.try_build(tower_option, outside) and world.build_controller.try_build(tower_option, distant), "the fixture can place towers with entrances at and beyond the zone boundary")
	var border_tower := world.registry.at(outside) as DefenseBuilding
	var distant_tower := world.registry.at(distant) as DefenseBuilding
	warrior.global_position = world.route_service.cell_to_world(origin)
	warrior.combat.decide()
	test.expect(warrior.combat.tower == border_tower and warrior.motion.route.cells.back() == edge and distant_tower.gunner == null, "tower assignments use an in-zone entrance and skip towers beyond reach")
	warrior.combat.leave_tower()
	warrior.combat.restore_state(0.0, distant_tower)
	test.expect(warrior.combat.tower == null and distant_tower.gunner == null, "restoring an obsolete tower assignment does not retain an out-of-zone gunner")
	world.free()
	await test.get_tree().process_frame

func _traps_and_destruction(test: Node) -> void:
	var world: World = _world(test)
	var combat: CombatDirector = world.combat
	var cell := Vector2i(2, 3)
	# Terrain designers can change movement costs independently of road membership.
	var road_data: TileData = world.map.get_cell_tile_data(cell)
	var land_data: TileData = world.map.get_cell_tile_data(Vector2i(2, 2))
	var road_cost: float = road_data.get_custom_data("move_cost")
	var land_cost: float = land_data.get_custom_data("move_cost")
	road_data.set_custom_data("move_cost", 1.5)
	land_data.set_custom_data("move_cost", 0.25)
	world.route_service.rebuild(world.registry.blocked_cells())
	var trap: SpiderTrap = combat.place_trap(cell)
	test.expect(trap != null and combat.place_trap(Vector2i(2, 2)) == null, "spiders place traps only on roads")
	var sprite := trap.get_node_or_null("Sprite") as Sprite2D if trap != null else null
	test.expect(trap != null and not trap.scene_file_path.is_empty() and sprite != null, "reusable traps come from an authored scene with an editable Sprite2D")
	if sprite != null:
		test.expect(sprite.texture != null and sprite.texture.get_size() * sprite.scale == Vector2.ONE * world.route_service.cell_size(), "the authored trap texture still fits one navigation cell")
	road_data.set_custom_data("move_cost", road_cost)
	land_data.set_custom_data("move_cost", land_cost)
	world.route_service.rebuild(world.registry.blocked_cells())
	var worker: AntAgent = world.population.agents()[0]
	worker.global_position = world.route_service.cell_to_world(Vector2i(1, 3))
	worker._walk(world.route_service.make_route([Vector2i(1, 3), cell]), &"wander")
	worker._physics_process(1.0)
	test.expect(worker.status == AntAgent.Status.DEAD and combat.traps.has(cell), "entering a trapped road kills the worker without resurrecting it on arrival")
	trap.trigger(world.population.agents()[0])
	test.expect(world.population.count() == 3 and combat.traps.has(cell), "the same trap kills another worker and stays on the map")
	var wood: ResourceType = world.inventory.type_by_id(&"wood")
	var stone: ResourceType = world.inventory.type_by_id(&"stone")
	var before: int = world.inventory.quantity(wood)
	test.expect(combat.clear_trap(cell) and world.inventory.quantity(wood) == before - 2 and not combat.traps.has(cell), "removing a trap pays its configured composite cost")
	test.expect(not combat.clear_trap(cell) and world.inventory.quantity(wood) == before - 2, "removed traps cannot charge twice")
	world.inventory.try_spend_all([test.entry(wood, world.inventory.available(wood))])
	combat.place_trap(cell)
	var stone_before: int = world.inventory.quantity(stone)
	test.expect(not combat.clear_trap(cell) and combat.traps.has(cell) and world.inventory.quantity(stone) == stone_before, "unaffordable trap removal leaves the trap and all resources intact")
	var berries: Workplace = world.registry.at(Vector2i(8, 4)) as Workplace
	var farm: WorkplaceUpgradeOption = load("res://game/colony/workplaces/farm.tres")
	test.expect(not combat.is_spider_target(berries) and berries.install_improvement(farm), "wild berries become an attack target only after a player improvement")
	var supply := berries.remaining_supply
	combat.damage(berries, combat.maximum_health(berries))
	test.expect(world.registry.at(berries.cell) == berries and berries.improvement == null and berries.remaining_supply == supply, "destroying a farm preserves its wild berry bush")
	var owned_cell := Vector2i(9, 4)
	var berry: BuildOption = load("res://game/colony/workplaces/berry_bush.tres")
	var food := world.inventory.type_by_id(&"food")
	world.inventory.add(food, BuildController.price_amount(world.build_controller.price(berry, owned_cell), food))
	test.expect(world.build_controller.try_build(berry, owned_cell), "the player can establish a berry bush")
	var spider := combat.spawn_spider(Vector2i(9, 3))
	for frame in range(30 * 10):
		spider._physics_process(1.0 / 30.0)
		if world.registry.at(owned_cell) == null:
			break
	test.expect(world.registry.at(owned_cell) == null, "an autonomous spider destroys the player-built bush")
	await test.get_tree().process_frame
	spider._physics_process(1.0 / 30.0)
	test.expect(combat.is_spider_target(spider._target), "a spider finds a new target after the destroyed building is freed")
	test.expect(world.registry.at(berries.cell) == berries, "neutral resources remain safe from direct attacks")
	test.expect(not combat.traps.has(Vector2i(9, 3)) and is_equal_approx(world.route_service.entry_cost(Vector2i(9, 3)), 0.35), "attacking spiders leave roads and traps alone")
	world.free()
	await test.get_tree().process_frame

func _spider_ignores_construction(test: Node) -> void:
	var world := _world(test, 14, true)
	var combat := world.combat
	var controller := world.build_controller
	var cell := Vector2i(3, 3)
	var option: SceneBuildOption = load("res://game/combat/defenses/wall.tres")
	controller.try_build(option, cell)
	var site := world.registry.at(cell) as ConstructionSite
	test.expect(site != null, "a wall order reserves its cell before construction")
	if site != null:
		var spider := combat.spawn_spider(cell + Vector2i.RIGHT)
		spider._physics_process(0.0)
		test.expect(spider._target == world.logistics.main_nest, "a spider ignores an adjacent wall site and pursues the nest")
		combat.damage(site, combat.rules.attack_damage)
		test.expect(combat.health(site) == 0 and combat.maximum_health(site) == 0 and site.active, "a construction site has no HP and ignores damage")
		test.expect(controller.finish_construction(site), "the wall can still be completed after attempted damage")
		var wall := world.registry.at(cell)
		test.expect(combat.health(wall) == combat.rules.wall_health, "the finished wall starts at full health")
		spider._physics_process(combat.rules.spider_retarget_seconds)
		test.expect(spider._target == wall and combat.health(wall) == combat.rules.wall_health - combat.rules.attack_damage, "the spider attacks the completed wall")
	world.free()

func _waves_and_walls(test: Node) -> void:
	var world: World = _world(test)
	var combat: CombatDirector = world.combat
	var spawn_cells: Array[Vector2i] = combat.spawner.spawn_cells()
	test.expect(not spawn_cells.is_empty() and spawn_cells.all(func(cell: Vector2i) -> bool: return world.route_service.walkable(cell) and cell.x >= 8), "wave entrances use distant reachable shore land, never water or the colony interior")
	combat.spawner.remaining = 0.05
	combat._physics_process(0.1)
	test.expect(combat.spawner.number == 1 and combat.spiders.size() == combat.rules.initial_spiders and is_equal_approx(combat.spawner.remaining, combat.rules.wave_interval_seconds), "the first wave spawns its configured count and schedules the next wave")
	combat.spawner.remaining = 0
	combat._physics_process(0.1)
	test.expect(combat.spawner.number == 2 and combat.spiders.size() == combat.rules.initial_spiders * 2 + combat.rules.spiders_per_wave, "later waves add the configured extra spider")
	var wall_option: SceneBuildOption = load("res://game/combat/defenses/wall.tres")
	test.expect(world.build_controller.try_build(wall_option, Vector2i(3, 3)) and not world.route_service.walkable(Vector2i(3, 3)), "finished walls block civilian and spider navigation")
	var wall: Building = world.registry.at(Vector2i(3, 3))
	combat.damage(wall, combat.rules.wall_health)
	test.expect(world.registry.at(Vector2i(3, 3)) == null and world.route_service.walkable(Vector2i(3, 3)), "destroying a wall opens its cell immediately")
	# Enclose the original nest in the current navigation graph only.
	world.route_service.rebuild([Vector2i(0, 2), Vector2i(1, 3), Vector2i(0, 4)])
	spawn_cells = combat.spawner.spawn_cells()
	test.expect(not spawn_cells.is_empty() and spawn_cells.all(func(cell: Vector2i) -> bool: return cell.x >= 8), "a disconnected defensive enclosure does not move spawns inside the walls")
	var before_pause: float = combat.spawner.remaining
	test.get_tree().paused = true
	combat._physics_process(5)
	test.expect(combat.spawner.remaining == before_pause, "pausing freezes the enemy wave clock")
	test.get_tree().paused = false
	var home: House = world.logistics.main_nest
	combat.damage(home, combat.rules.nest_health)
	test.expect(world.match_controller.is_finished() and world.population.count() == 0, "destruction of the last nest kills its residents and ends the match")
	test.expect(world.inventory.quantity(world.inventory.type_by_id(&"wood")) == 0 and world.inventory.available(world.inventory.type_by_id(&"food")) >= 0, "destroyed base inventory and meal claims cannot survive as phantom resources")
	world.free()
	await test.get_tree().process_frame

func _autonomous_battle(test: Node) -> void:
	var world: World = _world(test)
	var home: House = world.logistics.main_nest
	world.inventory.add(world.inventory.type_by_id(&"food"), 100)
	world.population.recruit(home, AntAgent.Role.WARRIOR)
	world.population.recruit(home, AntAgent.Role.WARRIOR)
	var map: TileMapLayer = world.get_node("Map")
	for x in range(14): map.set_cell(Vector2i(x, 5), 3, Vector2i(1, 0))
	world.route_service.rebuild()
	var fighters: Array[AntAgent] = []
	for ant in world.population.agents():
		if ant.role == AntAgent.Role.WARRIOR:
			fighters.append(ant)
			ant.global_position = world.route_service.cell_to_world(Vector2i(9, 5))
			ant._timer = 0
	var spider: SpiderAgent = world.combat.spawn_spider(Vector2i(11, 5))
	await _advance(test, world, 15)
	test.expect(not is_instance_valid(spider) or spider.health == 0, "autonomous warriors approach and kill a spider through real movement and melee")
	test.expect(fighters.any(func(ant: AntAgent) -> bool: return is_instance_valid(ant) and ant.status != AntAgent.Status.DEAD), "two warriors can win the configured six-HP spider encounter")
	world.free()
	await test.get_tree().process_frame

func _base_promotion(test: Node) -> void:
	var world: World = _world(test)
	world.inventory.add(world.inventory.type_by_id(&"royal"), 1)
	var option: SceneBuildOption = load("res://game/colony/nests/base_nest.tres")
	world.build_controller.try_build(option, Vector2i(11, 3))
	var secondary: House = world.registry.at(Vector2i(11, 3)) as House
	var wood: ResourceType = world.inventory.type_by_id(&"wood")
	world.inventory.deposit(secondary, [test.entry(wood, 7)])
	var primary: House = world.logistics.main_nest
	world.combat.damage(primary, world.waves.rules.nest_health)
	test.expect(world.logistics.main_nest == secondary and not world.match_controller.is_finished() and world.inventory.quantity(wood) == 7, "a surviving base becomes primary without inheriting destroyed stock")
	test.expect(world.inventory.add(wood, 1) and world.inventory.quantity(wood) == 8 and world.inventory.main_quantity(wood) == 8, "the promoted base retains a valid ledger for new resources")
	world.free()
	await test.get_tree().process_frame

func _slow_terrain_replanning(test: Node) -> void:
	var world: World = _world(test)
	var map: TileMapLayer = world.get_node("Map")
	for cell in map.get_used_cells(): map.set_cell(cell, 3, Vector2i(1, 0))
	world.route_service.rebuild()
	var spider: SpiderAgent = world.combat.spawn_spider(Vector2i(12, 5))
	var start: Vector2i = world.route_service.world_to_cell(spider.global_position)
	await _advance(test, world, 3.0)
	test.expect((world.route_service.world_to_cell(spider.global_position) - start).abs().x + (world.route_service.world_to_cell(spider.global_position) - start).abs().y >= 2, "a spider keeps moving across slow soil while retargeting each second")
	var invalid: WaveRules = world.waves.rules.duplicate(true)
	invalid.attack_seconds = 0
	test.expect(not invalid.validate().is_empty(), "combat configs reject zero attack intervals before gameplay")
	world.free()
	await test.get_tree().process_frame
