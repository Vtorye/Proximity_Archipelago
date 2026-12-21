extends RefCounted
func run(test: Node) -> void:
	var template := LevelLayout.DEFAULT_WORLD.instantiate() as World
	var first := LevelLayout.encode(IslandGenerator.generate_data(template, 8123, 0, 0, 50))
	var starter := Vector2i(int(first.objects[0][0]), int(first.objects[0][1]))
	for seed_value in [1, 52, 991]:
		var sample := LevelLayout.instantiate_world(IslandGenerator.generate_data(template, seed_value, 2, seed_value % 3, 50))
		test.expect(sample != null and LevelValidator.validate_world(sample, "seed " + str(seed_value)).is_empty(), "multiple seed and biome combinations produce playable maps")
		var grid := TileGrid.new()
		grid.setup(sample.get_node("Map"), [])
		test.expect(grid.component_count() == 1, "generated land forms one connected island")
		sample.free()
	for row in first.objects:
		if row.size() > 3:
			test.expect(row[3].finite_supply and row[3].remaining_supply > 0, "generated resource nodes have finite, positive stock")
			if row[2] != "Food":
				var offset := Vector2i(int(row[0]), int(row[1])) - starter
				test.expect(absi(offset.x) + absi(offset.y) >= 6, "generated deposits stay away from the starter nest")
	var again := LevelLayout.encode(IslandGenerator.generate_data(template, 8123, 0, 0, 50))
	test.expect(first == again and first.tiles.size() == 2500, "island generation is deterministic and respects the chosen extent")
	test.expect(first != LevelLayout.encode(IslandGenerator.generate_data(template, 8124, 0, 0, 50)), "different seeds create different maps")
	_test_generation_rules(test, template)
	_test_mainland_generation(test, template)
	_test_endless_starting_map(test)
	template.free()
	var world: World = LevelLayout.create_world(first)
	test.expect(LevelValidator.validate_world(world, "generated").is_empty(), "generated starter colony has valid terrain, entrances and resources")
	var built_berry := load("res://game/colony/workplaces/berry_bush.tscn").instantiate() as Workplace
	test.expect(built_berry.finite_supply and built_berry.remaining_supply == 100, "built berry bushes have finite stock")
	built_berry.free()
	world.auto_start = false
	world.waves.enabled = true
	world.waves.rules = load("res://game/combat/waves/default_waves.tres")
	test.add_child(world)
	world.match_controller.start(world.inventory)
	for type in world.inventory.registered_types(): world.inventory.add(type, 10000)
	var home: House = world.logistics.main_nest
	var warrior: AntAgent = world.population._create_resident(home, AntAgent.Role.WARRIOR)
	warrior.profile = warrior.profile.duplicate()
	warrior.profile.satiety_capacity = 60
	warrior.profile.meal_fraction = 0.5
	warrior.apply_profile()
	world.population._add_resident(home, warrior)
	test.expect(warrior.needs.capacity == 60 and warrior.max_health == 4, "warrior profile sets an individual energy capacity and combat stats")
	test.expect(not warrior.combat._meal_due(), "a full 60-energy warrior does not immediately seek a meal")
	warrior.combat.decide()
	test.expect(warrior._destination == &"combat_patrol", "idle warrior patrols points of interest instead of staying home")
	warrior.needs.satiety = 29
	test.expect(warrior.combat._meal_due(), "warrior meal threshold follows its own capacity percentage")
	var custom: AntAgent = world.population._create_resident(home, AntAgent.Role.WORKER)
	var sprite := Sprite2D.new()
	sprite.name = "Sprite"
	custom.add_child(sprite)
	world.population._add_resident(home, custom)
	test.expect(custom.get_node_or_null("Sprite") == sprite and not sprite.is_queued_for_deletion(), "authored ant scene keeps its custom sprite instead of discarding it")
	custom.free()
	warrior.needs.eat()
	test.expect(warrior.needs.satiety == 60, "eating refills the individual capacity, not a global constant")
	var tower_option: BuildOption = load("res://game/combat/defenses/tower.tres")
	var tower_cell: Vector2i = home.cell + Vector2i(2, 2)
	world.build_controller.construction = null
	test.expect(world.build_controller.try_build(tower_option, tower_cell), "tower fixture can be placed beside the nest")
	world.build_controller.construction = world.population.construction
	warrior.combat.decide()
	test.expect(warrior.combat.tower == world.registry.at(tower_cell) and warrior._destination == &"combat_tower", "warrior reserves and approaches a free tower before patrolling")
	for level in range(4):
		for step in range(5):
			var index := 0
			while world.tasks.slots[index] == null: index += 1
			var task := world.tasks.slots[index]
			var order := world.tasks.start_order(task.id, task.request_variants()[0].id)
			world.build_controller.order_completed.emit(order)
		test.expect(not world.tasks.pending_reward and world.tasks.level == level + 2, "a completed stage advances without a mandatory purchase")
	test.expect(world.tasks.level == 5 and not world.build_controller.options.has(world.voyage_rules.ship), "reaching level five does not unlock the ship")
	var upgrades := world.voyage_rules.upgrades
	var ship_unlock := upgrades.back() as ProgressionUnlock
	test.expect(world.progression.try_buy(upgrades[0]) and world.progression.try_buy(upgrades[1])
		and world.progression.try_buy(upgrades[2]), "both production branches can be purchased before departure")
	test.expect(world.progression.try_buy(ship_unlock) and world.build_controller.options.has(world.voyage_rules.ship), "a purchase unlocks ship construction")
	test.expect(world.progression.try_buy(upgrades[3]), "the fast trail can be bought before departure")
	var berry_option: BuildOption = load("res://game/colony/workplaces/berry_bush.tres")
	var site_cell := home.cell
	var best_distance := INF
	var grid := world.route_service.snapshot()
	for cell in grid.walkable_cells():
		var distance := Vector2(cell - home.cell).length_squared()
		if distance < best_distance and grid.connected(home.cell, cell) and world.build_controller.can_build(berry_option, cell):
			site_cell = cell
			best_distance = distance
	test.expect(world.build_controller.try_build(berry_option, site_cell), "a paid unfinished building exists in the save fixture")
	var site: ConstructionSite = world.build_controller.construction.at(site_cell)
	test.expect(site != null, "saved building is a real construction site")
	var carrier: AntAgent = world.population.agents().filter(func(ant: AntAgent): return ant.role == AntAgent.Role.CARRIER)[0]
	carrier.construction.decide()
	if carrier.construction.job != null: carrier.construction.job.picked_up = true
	world.combat.spawn_spider(home.cell + Vector2i(5, 2)).take_damage(1)
	world.combat.spawner.number = 3
	world.combat.spawner.remaining = 17.5
	warrior.combat._attack = 0.6
	(world.registry.at(tower_cell) as DefenseBuilding).shot_timer = 0.4
	var canteen := world.registry.canteens()[0]
	canteen.set_food_order("max", 8)
	canteen.set_food_order("min", 3)
	canteen.request_food(9)
	var snapshot: Dictionary = SessionSave.capture(world)
	var path := "user://voyage-regression.save"
	test.expect(SessionSave.write(world, path) == OK and not SessionSave.read(path).is_empty(), "save file writes and reads an object-free snapshot")
	var restored: World = LevelLayout.create_world(snapshot.layout)
	restored.auto_start = false
	restored.waves.enabled = true
	restored.waves.rules = load("res://game/combat/waves/default_waves.tres")
	test.add_child(restored)
	# Simulate an older snapshot without per-nest storage settings.
	for index in range(snapshot.layout.objects.size()):
		var row: Array = snapshot.layout.objects[index]
		if restored.registry.at(Vector2i(row[0], row[1])) is House:
			for key in ["funds_construction", "storage_capacity", "orders", "requests"]:
				snapshot.buildings[index].erase(key)
	SessionSave.apply(restored, snapshot)
	var restored_canteen := restored.registry.canteens()[0]
	test.expect(restored_canteen.food_minimum == 3 and restored_canteen.food_maximum == 8 and restored_canteen.requested_food == 9, "save restores the canteen thresholds and remaining food request")
	test.expect(restored.logistics.main_nest.funds_construction, "legacy snapshot keeps the authored construction funding default")
	test.expect(restored.population.count() == world.population.count() and restored.tasks.level == 5 and restored.tasks.buffs == world.tasks.buffs, "save restores residents, progression and chosen rewards")
	for type in world.inventory.registered_types():
		test.expect(restored.inventory.quantity(type) == world.inventory.quantity(type), "save preserves each colony resource total")
	test.expect(restored.build_controller.construction.sites.size() == 1 and restored.match_controller.time_remaining == world.match_controller.time_remaining, "save retains unfinished construction and remaining time")
	var restored_carrier: AntAgent = restored.population.agents().filter(func(ant: AntAgent): return ant.role == AntAgent.Role.CARRIER)[0]
	test.expect(restored_carrier.construction.has_cargo() and restored_carrier.construction.job.materials[0].amount == carrier.construction.job.materials[0].amount, "construction cargo in transit is restored exactly once")
	test.expect(restored.combat.spiders.size() == 1 and restored.combat.spiders[0].health == 5 and restored.combat.spawner.number == 3 and restored.combat.spawner.remaining == 17.5, "save restores enemy health and wave schedule")
	var restored_warrior: AntAgent = restored.population.agents().filter(func(ant: AntAgent): return ant.role == AntAgent.Role.WARRIOR)[0]
	test.expect(is_equal_approx(restored_warrior.combat._attack, 0.6) and is_equal_approx((restored.registry.at(tower_cell) as DefenseBuilding).shot_timer, 0.4), "loading does not reset warrior or tower attack cooldowns")
	test.expect(restored.voyage.seed_value == world.voyage.seed_value, "saving retains the campaign destination seed")
	test.expect(restored_warrior.needs.capacity == warrior.needs.capacity and restored_warrior.needs.satiety == warrior.needs.satiety, "save preserves personal hunger values")
	test.expect(SessionSave.write(world, path) == OK, "second save creates the previous-save backup")
	var corrupt := FileAccess.open(path, FileAccess.WRITE)
	corrupt.store_string("bad save")
	corrupt.close()
	test.expect(not SessionSave.read(path).is_empty(), "damaged newest save falls back to the previous valid snapshot")
	for suffix in ["", ".bak", ".tmp"]: DirAccess.remove_absolute(path + suffix)
	# Complete the ship through the same registered-building event as physical construction.
	world.build_controller.construction = null
	var map: TerrainMap = world.get_node("Map")
	var land_cell: Vector2i = home.cell
	test.expect(world.build_controller.placement_check(world.voyage_rules.ship, land_cell).code == PlacementCheck.Code.WATER_REQUIRED, "the ship requires water")
	var ship_cell := Vector2i(-1, -1)
	var deep_water := Vector2i(-1, -1)
	for cell in map.get_used_cells():
		if map.surface_at(cell).kind != TerrainType.Kind.WATER:
			continue
		var check: PlacementCheck = world.build_controller.placement_check(world.voyage_rules.ship, cell)
		if check.code == PlacementCheck.Code.SHORE_REQUIRED:
			deep_water = cell
		elif check.allowed() and world.logistics.construction_sources(world.voyage_rules.ship.entries_at(cell)).has(home):
			ship_cell = cell
	test.expect(world.build_controller.placement_check(world.voyage_rules.ship, deep_water).code == PlacementCheck.Code.SHORE_REQUIRED, "water without a walkable shore is rejected")
	test.expect(world.build_controller.try_build(world.voyage_rules.ship, ship_cell), "unlocked ship can finish on water at the shore")
	test.expect(world.voyage.departed and world.match_controller.is_finished() and world.voyage.offers.size() == 3, "finished ship commits one victory and three destinations")
	var preview_layout: Dictionary = world.voyage.destination(1)
	var destination: Dictionary = world.voyage.travel(1)
	test.expect(preview_layout.tiles == destination.tiles and preview_layout.objects == destination.objects, "destination preview and traveled layout share the exact cells and landmarks")
	var next: World = LevelLayout.create_world(destination)
	next.auto_start = false
	test.add_child(next)
	next.voyage.apply(destination.journey)
	test.expect(next.voyage.island == 2 and next.tasks.buffs == world.tasks.buffs and next.match_controller.starting_duration() < next.match_controller.match_duration, "travel keeps buffs and increases island difficulty")
	test.expect(next.progression.capture_state() == world.progression.capture_state(true) and not next.progression.has_purchase(ship_unlock),
		"travel keeps production upgrades and requires a new ship blueprint")
	test.expect(next.build_controller.options.has(upgrades[3].option) and not next.build_controller.options.has(upgrades[3].replaces),
		"travel retains the fast trail in place of the ordinary road")
	for type in world.inventory.registered_types():
		test.expect(next.inventory.quantity(type) == world.inventory.quantity(type), "travel transfers accumulated colony stock without a starter-stock bonus")
	world.free()
	restored.free()
	next.free()
	await test.get_tree().process_frame

func _test_endless_starting_map(test: Node) -> void:
	var screen := preload("res://game/match/match.tscn").instantiate()
	screen.payload = LevelStore.load_level("builtin/tidal_shards")
	screen.payload["endless"] = true
	screen.payload["save_on_start"] = true
	test.add_child(screen)
	var world: World = screen.world
	var grid := TileGrid.new()
	grid.setup(world.map, [])
	test.expect(grid.component_count() == 1, "an authored Endless starting map keeps only the starting island")
	test.expect(world.logistics.main_nest != null and world.logistics.main_nest.cell == Vector2i(68, 44),
		"the Endless start keeps the authored main nest")
	test.expect(LevelValidator.validate_world(world, "Endless start").is_empty(), "the remaining Endless terrain and buildings are playable")
	_test_endless_cargo(test, screen)
	screen.free()

func _test_endless_cargo(test: Node, screen: Node) -> void:
	var world: World = screen.world
	var option := world.voyage_rules.ship
	world.build_controller.unlock_option(option)
	world.match_controller.start(world.inventory)
	var home := world.logistics.main_nest
	var wood := world.inventory.type_by_id(&"wood")
	var stone := world.inventory.type_by_id(&"stone")
	var food := world.inventory.type_by_id(&"food")
	world.inventory.add(wood, 300)
	world.inventory.add(stone, 300)
	var site := TileGrid.NO_CELL
	for cell in world.map.get_used_cells():
		if world.build_controller.placement_check(option, cell).allowed():
			site = cell
			break
	var costs := {}
	for item in world.build_controller.price(option, site):
		costs[item.type.id] = item.amount
	test.expect(costs == {&"wood": 32, &"stone": 20, &"planks": 50, &"polished_stone": 50, &"food": 8},
		"the Endless ship quotes all five construction materials at the mode's prices")
	test.expect(not world.build_controller.can_build(option, site),
		"a colony with only raw materials cannot fund the ship")
	world.inventory.add(world.inventory.type_by_id(&"planks"), 50)
	test.expect(not world.build_controller.can_build(option, site),
		"planks do not substitute for the ship's polished stone")
	world.inventory.add(world.inventory.type_by_id(&"polished_stone"), 50)
	var construction := world.build_controller.construction
	world.build_controller.construction = null
	var built := world.build_controller.try_build(option, site)
	world.build_controller.construction = construction
	test.expect(built, "an Endless ship finishes on the coast")
	var ship := world.registry.at(site) as CargoShip
	if ship == null:
		return
	test.expect(world.match_controller.is_active() and not world.voyage.departed, "construction leaves Endless open for loading")
	screen._inspect_building(site)
	var popup: NestMenu = screen.nest_popup
	test.expect(popup != null and popup.ship == ship and ship.storage_capacity == 150, "a completed ship opens its 150-unit inventory")
	if popup == null:
		return
	popup.controls[&"orders"].pressed.emit()
	var wood_row := popup.order_row(&"wood")
	wood_row.minimum_input.value = 60
	wood_row.maximum_input.value = 100
	test.expect(ship.order_of("wood") == {"min": 60, "max": 100}, "the ship uses the same range controls as a nest")
	test.expect(world.logistics.order_need(ship, wood) == 100, "stock below the minimum requests a refill up to the maximum")
	popup.order_row(&"stone").owed_input.value = 75
	test.expect(not world.voyage.can_depart(ship), "Endless departure waits for cargo")
	test.expect(world.logistics.transfer_amount(home, ship, wood) == 100 and world.logistics.order_need(ship, food) == 0,
		"carriers see the requested product and skip products with no target")
	ship.incoming["wood"] = 25
	test.expect(world.logistics.order_need(ship, wood) == 75, "en-route cargo reserves part of its request")
	ship.incoming.clear()
	test.expect(ship.receive(world.inventory.take_for_order(null, wood, 100), world.inventory), "physical delivery adds wood to the manifest")
	test.expect(world.logistics.order_need(ship, stone) == 50, "one-time orders are limited by the shared space on board")
	var snapshot := SessionSave.capture(world)
	var restored := preload("res://game/match/match.tscn").instantiate()
	restored.payload = {"snapshot": snapshot}
	test.add_child(restored)
	var resumed: World = restored.world
	var restored_ship := resumed.registry.at(site) as CargoShip
	test.expect(restored._snapshot_applied and restored_ship != null and restored_ship.fill() == 100
		and restored_ship.order_of("wood") == {"min": 60, "max": 100} and restored_ship.requests.get("stone") == 75
		and resumed.logistics.owns(restored_ship),
		"an Endless save restores the manifest, loading orders and destination registration")
	if restored_ship != null:
		test.expect(restored_ship.receive(resumed.inventory.take_for_order(null, stone, 50), resumed.inventory)
			and restored_ship.fill() == 150 and restored_ship.requests.get("stone") == 25
			and not resumed.voyage.can_depart(restored_ship), "the same one-time order counts down and stops at the 150-unit limit")
		restored_ship.request("stone", 0)
		_test_ship_export(test, resumed, restored_ship, wood)
		test.expect(resumed.voyage.can_depart(restored_ship), "departure requires the minimums and completed one-time orders")
		restored._inspect_building(site)
		restored.nest_popup.controls[&"depart"].pressed.emit()
		var destination := resumed.voyage.travel(0)
		test.expect(resumed.voyage.departed and not destination.is_empty() and destination.journey.wealth.wood == 96
			and destination.journey.wealth.stone == 50 and destination.journey.wealth.food == 0, "Endless travel carries the loaded goods")
	restored.free()

func _test_ship_export(test: Node, world: World, ship: CargoShip, wood: ResourceType) -> void:
	var home := world.logistics.main_nest
	ship.request("wood", -4)
	test.expect(world.logistics.transfer_amount(ship, home, wood) == 4, "a negative one-time order dispatches goods to a land warehouse")
	var carriers := world.population.agents().filter(func(ant: AntAgent): return ant.role == AntAgent.Role.CARRIER)
	test.expect(not carriers.is_empty(), "the fixture has a carrier for the ship export")
	if carriers.is_empty():
		return
	var transport: AntTransport = carriers.front().transport
	var before := world.inventory.main_quantity(wood)
	transport.pickup_source = ship
	transport.order_target = home
	transport._order_type = wood
	transport.load_pickup()
	test.expect(ship.manifest.get("wood") == 96 and not ship.requests.has("wood")
		and transport.shipment, "pickup removes the exported goods from the ship and clears the order")
	test.expect(SessionSave.is_valid_snapshot(SessionSave.capture(world), world), "a shipment from a ship can be saved in transit")
	transport.unload()
	test.expect(world.inventory.main_quantity(wood) == before + 4, "the exported goods enter the land warehouse on delivery")

func _test_mainland_generation(test: Node, template: World) -> void:
	var original := template.island_generation
	var rules := original.duplicate() as IslandGenerationRules
	rules.mainland_extents = PackedInt32Array([50, 1000])
	template.island_generation = rules
	var world := LevelLayout.instantiate_world(IslandGenerator.generate_data(template, 8123, 0, 0, 50))
	template.island_generation = original
	test.expect(world != null, "a mainland preset can be instantiated in the map editor")
	if world != null:
		var grid := TileGrid.new()
		grid.setup(world.map, [])
		var bounds := Rect2i(Vector2i(25, 25), Vector2i.ONE)
		for cell in grid.walkable_cells(): bounds = bounds.expand(cell).expand(cell + Vector2i.ONE)
		test.expect(grid.component_count() == 1 and bounds.size == Vector2i(50, 50), "mainland presets generate the exact requested connected land extent")
		test.expect(world.map.get_used_rect() == Rect2i(-1, -1, 52, 52), "explicit water surrounds the mainland for shore placement")
		world.free()
	var records := PackedInt32Array([-1, 0, 3, 0, 0, 0, 0, 1, 3, 1, 0, 0])
	var encoded := {"count": 2, "deflate_s32": Marshalls.raw_to_base64(records.to_byte_array().compress(FileAccess.COMPRESSION_DEFLATE))}
	var layout := {"version": LevelLayout.VERSION, "tiles": encoded, "objects": []}
	var data := LevelLayout.decode(layout)
	test.expect(data != null and data.tiles == {Vector2i(-1, 0): Vector4i(3, 0, 0, 0), Vector2i(0, 1): Vector4i(3, 1, 0, 0)}, "packed tiles decode to the same coordinates and atlas records")
	encoded.count = LevelLayout.TILE_LIMIT + 1
	test.expect(LevelLayout.decode(layout) == null, "packed layouts enforce the tile budget before decompression")

func _test_generation_rules(test: Node, template: World) -> void:
	var original := template.island_generation
	var custom := original.duplicate() as IslandGenerationRules
	custom.default_extent = 44
	custom.canteen_distance = 4
	custom.starter_deposits_per_resource = 1
	custom.extra_deposit_chance = 0.0
	custom.deposit_budgets = Vector3i(21, 22, 23)
	template.island_generation = custom
	var generated := IslandGenerator.generate_data(template, 8123)
	test.expect(generated != null and generated.tiles.size() == 44 * 44, "the world resource sets the default generated extent")
	if generated != null:
		var displacement := generated.objects[1].cell - generated.objects[0].cell
		test.expect(absi(displacement.x) + absi(displacement.y) == 4, "the canteen uses the authored distance from the nest")
		test.expect(generated.objects.size() == 5 and generated.objects[2].remaining_supply == 21 and generated.objects[3].remaining_supply == 22 and generated.objects[4].remaining_supply == 23, "configured deposit counts and budgets are used in the generated layout")
	test.expect(original.default_extent == 80 and original.deposit_budgets == Vector3i(900, 900, 900), "custom generation leaves the shared resource unchanged")
