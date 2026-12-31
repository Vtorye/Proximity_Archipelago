extends RefCounted
## Real orders exercise pickup, delivery, assembly, cancellation, loss, and crown exemptions.
func _world(test: Node) -> World:
	var tiles: Array = []
	for x in range(9):
		for y in range(5): tiles.append([x, y, 3, 0, 0, 0])
	var world: World = LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [[0, 2, "build/base_nest"], [0, 1, "Food"]]})
	world.auto_start = false
	world.task_deck = null
	test.add_child(world)
	return world

func _advance(test: Node, world: World, seconds: float) -> void:
	for frame in range(roundi(seconds * 30)):
		for ant in world.population.agents(): ant._physics_process(1.0 / 30.0)
		if frame % 30 == 0: await test.get_tree().process_frame

func _courier_demolition(test: Node) -> void:
	var world := _world(test)
	var controller := world.build_controller
	var statue: SceneBuildOption = load("res://game/building/options/queen_statue.tres")
	var cell := Vector2i(3, 2)
	var wood := world.inventory.type_by_id(&"wood")
	controller.unlock_option(statue)
	test.expect(controller.try_build(statue, cell), "the statue construction is funded")
	await _advance(test, world, 25.0)
	var monument := world.registry.at(cell)
	if monument == null or monument is ConstructionSite:
		test.expect(false, "couriers complete the test statue before demolition")
		world.free()
		return
	var cost := BuildController.price_amount(monument.demolition_rules.costs, wood)
	var before := world.inventory.quantity(wood)
	var draft := BuildDraft.new()
	draft.controller = controller
	test.expect(draft.demolish(cell) and BuildController.price_amount(draft.costs(), wood) == cost
		and draft.commit(), "the demolition brush quotes and orders courier work")
	var site := controller.construction.at(cell)
	test.expect(site != null and site.demolition_target == monument and world.registry.at(cell) == monument
		and world.inventory.quantity(wood) == before - cost and not world.route_service.walkable(cell),
		"ordering demolition reserves wood and leaves the statue blocking the tile")
	test.expect(controller.demolish_at(cell) and world.registry.at(cell) == monument
		and world.inventory.quantity(wood) == before, "cancelling an untouched demolition refunds its crates")
	test.expect(controller.demolish_at(cell), "direct demolition also schedules courier work")
	var snapshot := SessionSave.capture(world)
	test.expect(SessionSave.is_valid_snapshot(snapshot), "pending demolition can be saved")
	var restored := LevelLayout.create_world(snapshot.layout)
	restored.auto_start = false
	test.add_child(restored)
	test.expect(SessionSave.apply(restored, snapshot), "pending demolition can be restored")
	await _advance(test, restored, 25.0)
	test.expect(restored.registry.at(cell) == null and restored.build_controller.construction.at(cell) == null
		and restored.route_service.walkable(cell) and restored.inventory.quantity(wood) == before - cost,
		"restored couriers deliver and finish the demolition once")
	restored.free()
	world.free()
	await test.get_tree().process_frame

func _tribute_entrances(test: Node) -> void:
	var deck: TaskDeck = load("res://game/campaign/tributes/tribute_deck.tres")
	for request in deck.requests:
		for variant in request.variants:
			var option := variant.building as TributeBuildOption
			if option == null: continue
			var perimeter: Array[Vector2i] = []
			for cell in option.occupied_cells:
				for offset in TileGrid.OFFSETS:
					if not option.occupied_cells.has(cell + offset):
						perimeter.append(cell + offset)
			var entries := option.entries_at(Vector2i.ZERO)
			test.expect(not entries.is_empty() and entries.all(perimeter.has), "%s only accepts builders alongside its footprint" % option.id)

func _walk_leg(carrier: AntAgent) -> void:
	var route := carrier.motion.route
	for frame in 180:
		if carrier.status != AntAgent.Status.WALKING or carrier.motion.route != route: break
		carrier._physics_process(1.0 / 30.0)

func _physical_arrival(test: Node) -> void:
	var world := _world(test)
	var controller := world.build_controller
	var statue: SceneBuildOption = load("res://game/building/options/queen_statue.tres").duplicate(true)
	statue.costs = [test.entry(world.inventory.type_by_id(&"wood"), 1)]
	controller.unlock_option(statue)
	var cell := Vector2i(5, 2)
	var carrier: AntAgent = world.population.agents().back()
	carrier.global_position = world.route_service.cell_to_world(cell)
	if not controller.try_build(statue, cell) or not carrier.construction.decide():
		test.expect(false, "a distant carrier claims a single construction load")
		world.free()
		return
	var site := controller.construction.at(cell)
	# A stale arrival must not transfer materials or start assembly from the wrong cell.
	carrier.construction.arrive(&"site_pickup")
	test.expect(not carrier.construction.has_cargo(), "construction pickup requires the depot entrance")
	_walk_leg(carrier)
	test.expect(carrier.construction.has_cargo(), "the carrier collects the load at the depot")
	carrier.construction.arrive(&"site_delivery")
	test.expect(not site.supplied() and carrier.construction.has_cargo(), "a distant delivery leaves materials with the carrier")
	_walk_leg(carrier)
	test.expect(site.supplied() and site.entry_cells().has(world.route_service.world_to_cell(carrier.global_position)), "the carrier delivers at a statue entrance")
	carrier.step_clear_of_construction(carrier.assignment_origin())
	carrier.construction.arrive(&"site_assembly")
	test.expect(carrier.status == AntAgent.Status.WALKING, "assembly cannot start away from the site")
	_walk_leg(carrier)
	carrier._physics_process(1.0 / 30.0)
	var progress := site.progress
	test.expect(progress > 0.0, "assembly starts after the carrier reaches an entrance")
	carrier.step_clear_of_construction(carrier.assignment_origin())
	carrier._physics_process(1.0 / 30.0)
	test.expect(site.progress == progress and carrier.status == AntAgent.Status.WALKING, "a displaced builder pauses assembly and walks back")
	_walk_leg(carrier)
	test.expect(site.progress == progress, "walking back does not advance construction")
	carrier._physics_process(1.0 / 30.0)
	test.expect(site.progress > progress and site.entry_cells().has(world.route_service.world_to_cell(carrier.global_position)), "assembly resumes only after returning to the site")
	world.free()

func run(test: Node) -> void:
	_tribute_entrances(test)
	_physical_arrival(test)
	await _courier_demolition(test)
	var world: World = _world(test)
	var controller: BuildController = world.build_controller
	var service: ConstructionService = controller.construction
	var wood: ResourceType = world.inventory.type_by_id(&"wood")
	var stone: ResourceType = world.inventory.type_by_id(&"stone")
	var option: SceneBuildOption = load("res://game/colony/nests/barracks.tres").duplicate(true)
	option.costs = [test.entry(wood, 4), test.entry(stone, 2)]
	option.construction_seconds = 2.0
	controller.unlock_option(option)
	var cell := Vector2i(3, 2)
	var before: int = world.inventory.quantity(wood)
	test.expect(controller.try_build(option, cell), "ordinary construction accepts a funded order")
	var site := world.registry.at(cell) as ConstructionSite
	test.expect(site != null and world.population.count() == 5, "an ordered house is a site with no new residents")
	test.expect(world.inventory.quantity(wood) == before - 4 and site.material_count() == 0 and not site.supplied(), "materials are earmarked at the base, never teleported to the site")
	test.expect(not controller.try_build(option, cell), "a pending site reserves its footprint")
	var crown: SceneBuildOption = load("res://game/colony/nests/base_nest.tres")
	world.inventory.add(world.inventory.type_by_id(&"royal"), 1)
	test.expect(controller.try_build(crown, Vector2i(7, 2)) and world.registry.at(Vector2i(7, 2)) is House, "crown purchases remain operational immediately")
	await _advance(test, world, 0.2)
	test.expect(world.registry.at(cell) is ConstructionSite, "a house cannot finish before physical deliveries")
	await _advance(test, world, 25.0)
	test.expect(world.registry.at(cell) is House and service.sites.is_empty() and world.population.count() == 15, "couriers deliver every material then a carrier assembles and opens the house")
	test.expect(world.inventory.quantity(wood) == before - 4, "delivery and assembly never charge the order a second time")
	world.free()
	await test.get_tree().process_frame

	world = _world(test)
	controller = world.build_controller
	service = controller.construction
	option = option.duplicate(true)
	controller.unlock_option(option)
	before = world.inventory.quantity(wood)
	controller.try_build(option, cell)
	site = service.at(cell)
	var carrier: AntAgent = world.population.agents().back()
	var job: ConstructionJob = service.claim(carrier)
	test.expect(job != null and not job.assembly and WorldInventory.cargo_size(job.materials) == 6, "an unsupplied site gives a carrier only a pickup claim up to its capacity")
	service.release(job)
	test.expect(site.transit.values().all(func(count: int) -> bool: return count == 0), "abandoned pickup returns its exclusive claim to the base crate")
	test.expect(controller.demolish_at(cell) and service.sites.is_empty() and world.inventory.quantity(wood) == before, "cancelling untouched construction refunds materials still at the base")
	await test.get_tree().process_frame
	test.expect(world.registry.at(cell) == null, "cancelled sites release their footprint")
	controller.try_build(option, cell)
	site = service.at(cell)
	job = service.claim(carrier)
	job.picked_up = true
	var paid: int = world.inventory.quantity(wood)
	service.release(job)
	job = service.claim(carrier)
	test.expect(world.inventory.quantity(wood) == paid - 4 and job != null, "lost construction cargo requires paid replacement instead of duplicating resources")
	job.picked_up = true
	controller.demolish_at(cell)
	carrier.construction.job = job
	test.expect(carrier.construction.resume() and carrier.transport.cargo.size() == 2, "a courier carrying cancelled materials physically returns them to storage")
	await _advance(test, world, 20)
	test.expect(carrier.transport.cargo.is_empty(), "cancelled carried materials finish normal warehouse delivery")
	world.free()
	await test.get_tree().process_frame

	world = _world(test)
	controller = world.build_controller
	service = controller.construction
	controller.unlock_option(option)
	controller.try_build(option, cell)
	site = service.at(cell)
	for item in site.required: site.delivered[item.type.id] = item.amount
	carrier = world.population.agents().back()
	job = service.claim(carrier)
	test.expect(job != null and job.assembly and site.builder == carrier, "a carrier assembles a fully supplied site")
	service.release(job)
	world.free()
	await test.get_tree().process_frame

	world = _world(test)
	controller = world.build_controller
	var road: TileBuildOption = load("res://game/terrain/options/road.tres")
	before = world.inventory.quantity(wood)
	var map: TileMapLayer = world.get_node("Map")
	var old_atlas: Vector2i = map.get_cell_atlas_coords(cell)
	test.expect(controller.try_build(road, cell) and map.get_cell_atlas_coords(cell) == old_atlas, "roads use delivery and assembly before changing movement cost")
	var draft := BuildDraft.new()
	draft.controller = controller
	test.expect(draft.demolish(cell) and draft.commit() and controller.construction.sites.is_empty(), "the demolition brush cancels pending terrain construction")
	test.expect(world.inventory.quantity(wood) == before, "planned cancellation refunds only uncollected materials once")
	controller.try_build(road, cell)
	await _advance(test, world, 20)
	test.expect(map.get_cell_atlas_coords(cell) == road.atlas_coords and is_equal_approx(world.route_service.entry_cost(cell), 0.35), "finished roads update terrain and navigation")
	world.free()
	await test.get_tree().process_frame

	# A funded site on a separate island must draw crates from that island.
	var tiles: Array = []
	for origin in [0, 12]:
		for x in range(origin, origin + 7):
			for y in range(5):
				tiles.append([x, y, 3, 0, 0, 0])
	world = LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [
		[0, 2, "build/base_nest"], [0, 1, "Food"],
		[12, 2, "build/base_nest"], [12, 1, "Food"],
	]})
	world.auto_start = false
	test.add_child(world)
	controller = world.build_controller
	var remote := Vector2i(14, 2)
	var depot := world.registry.at(Vector2i(12, 2)) as House
	var primary: House = world.logistics.main_nest
	test.expect(controller.check(road, remote).code == PlacementCheck.Code.NO_BUILD_SUPPLY, "unreachable treasury stock cannot fund a physical order")
	var treasury_wood := world.inventory.main_quantity(wood)
	world.inventory.try_spend_all([test.entry(wood, treasury_wood)], true)
	before = world.inventory.nest_quantity(primary, primary, wood)
	world.inventory.deposit(depot, [test.entry(wood, 3)])
	depot.set_order(str(wood.id), "min", 20)
	test.expect(controller.try_build(road, remote) and world.inventory.nest_quantity(primary, primary, wood) == before, "physical construction uses the connected depot even when all its wood is below the logistics minimum")
	world.inventory.add(wood, treasury_wood)
	before = treasury_wood
	# Emulate a saved order that originally paid from the wrong island.
	site = controller.construction.at(remote, true)
	var legacy_crate: Array[ResourceAmount] = []
	legacy_crate.assign(site.crates[depot])
	var road_wood := BuildController.price_amount(legacy_crate, wood)
	site.crates.erase(depot)
	site.crates[primary] = legacy_crate
	world.inventory.deposit(depot, legacy_crate)
	world.inventory.try_spend_all(legacy_crate, true)
	var waiting: AntAgent = depot.residents.back()
	waiting._set_status(AntAgent.Status.WAITING_FOR_FOOD)
	waiting._timer = 0.0
	waiting._physics_process(1.0 / 30.0)
	test.expect(waiting._destination == &"site_pickup", "a carrier waiting for food rechecks funded construction")
	test.expect(world.inventory.nest_quantity(primary, primary, wood) == before
		and world.inventory.nest_quantity(depot, primary, wood) == 3 - road_wood,
		"a stuck saved order refunds unreachable crates and funds them from the connected base")
	await _advance(test, world, 15)
	test.expect(controller.construction.at(remote, true) == null, "the second island finishes its own construction")
	world.free()
	await test.get_tree().process_frame

	world = _world(test)
	controller = world.build_controller
	var stock: WorldInventory = world.inventory
	var food: ResourceType = stock.type_by_id(&"food")
	stock.try_spend_all([test.entry(food, stock.available(food))])
	var food_order: SceneBuildOption = load("res://game/colony/workplaces/berry_bush.tres").duplicate(true)
	food_order.costs = [test.entry(food, 1)]
	controller.unlock_option(food_order)
	test.expect(stock.available(food) == 0 and controller.try_build(food_order, Vector2i(2, 2)), "construction can pay with berries promised for meals")
	test.expect(stock.available(food) == -1, "committed meal balance may be negative after building")
	var missed := 0
	for ant in world.population.agents():
		if not stock.consume(ant._meal):
			missed += 1
	test.expect(stock.quantity(food) == 0 and missed == 1, "unfunded meals fail cleanly without taking physical berry stock below zero")
	world.free()
	await test.get_tree().process_frame

	await _test_bulk_claims(test)
	await _test_claim_cost_tie(test)
	await _test_weighted_claim_tie(test)
	await _test_courier_radius(test)

func _test_bulk_claims(test: Node) -> void:
	for supplied in [false, true]:
		for buildings in [false, true]:
			var tiles: Array = []
			var size := Vector2i(100, 100) if not supplied and not buildings else Vector2i(40, 12)
			for y in range(size.y):
				for x in range(size.x): tiles.append([x, y, 3, 0, 0, 0])
			var world := LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [[0, 6, "build/base_nest"], [0, 5, "Food"]]})
			world.auto_start = false
			world.task_deck = null
			test.add_child(world)
			var controller := world.build_controller
			var wood := world.inventory.type_by_id(&"wood")
			world.inventory.deposit(null, [test.entry(wood, 100)], true)
			var option: BuildOption = load("res://game/colony/nests/barracks.tres").duplicate(true) if buildings else load("res://game/terrain/options/road.tres")
			if buildings:
				option.costs = [test.entry(wood, 1)]
				(option as SceneBuildOption).blocks_movement = true
				(option as SceneBuildOption).entry_offsets = [Vector2i.DOWN, Vector2i.UP]
				controller.unlock_option(option)
			var plan: Dictionary[Vector2i, BuildOption] = {}
			for x in range(26, 1, -1): plan[Vector2i(x, 7)] = option
			test.expect(controller.try_build_batch(plan), "a reverse-painted bulk construction fixture reserves all 25 sites")
			if supplied:
				for site in controller.construction.sites:
					for item in site.required: site.delivered[item.type.id] = item.amount
			var carriers: Array[AntAgent] = []
			for ant in world.population.agents():
				if ant.role == AntAgent.Role.CARRIER:
					ant.global_position = world.route_service.cell_to_world(Vector2i(1, 7))
					carriers.append(ant)
			if carriers.size() < 2:
				carriers.append(world.population.restore_resident(world.logistics.main_nest, AntAgent.Role.CARRIER))
				carriers.back().global_position = world.route_service.cell_to_world(Vector2i(1, 7))
			var before := world.route_service.search_count
			var first := controller.construction.claim(carriers[0])
			var second := controller.construction.claim(carriers[1])
			test.expect(first != null and first.site.cell == Vector2i(2, 7), "bulk construction selects the closest eligible site regardless of brush order")
			test.expect(second != null and second.site.cell == Vector2i(3, 7), "a second carrier skips exclusive material or assembly claims")
			var searches := world.route_service.search_count - before
			test.metrics["construction_claims_supplied_%s_buildings_%s" % [supplied, buildings]] = {"land_cells": size.x * size.y, "sites": 25, "claims": 2, "new_searches": searches}
			test.expect(searches <= 4, "two bulk construction claims build at most four fields (supplied=%s buildings=%s searches=%d)" % [supplied, buildings, searches])
			if buildings and first != null:
				var origin := Vector2i(1, 7) if supplied else world.logistics.field_to(first.source).destination(Vector2i(1, 7))
				var expected_entry := Vector2i(2, 8) if supplied else Vector2i(2, 6)
				test.expect(first.site.flow_field().destination(origin) == expected_entry, "bulk pruning preserves the established reverse-field entrance tie")
			controller.construction.release(first)
			controller.construction.release(second)
			world.free()
			await test.get_tree().process_frame

func _test_claim_cost_tie(test: Node) -> void:
	var tiles: Array = []
	for y in range(12):
		for x in range(9): tiles.append([x, y, 3, 0, 0, 0])
	var world := LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [[0, 6, "build/base_nest"], [0, 5, "Food"]]})
	world.auto_start = false
	world.task_deck = null
	test.add_child(world)
	var controller := world.build_controller
	var road: TileBuildOption = load("res://game/terrain/options/road.tres")
	var plan: Dictionary[Vector2i, BuildOption] = {Vector2i(2, 7): road, Vector2i(4, 8): road}
	test.expect(controller.try_build_batch(plan), "equal-cost construction fixture reserves both sites in authored order")
	for site in controller.construction.sites:
		for item in site.required: site.delivered[item.type.id] = item.amount
	# The first site costs three immediately. The second has a bound of two,
	# but either approach pays two plus one, so its actual cost is also three.
	world.route_service.configure_grid(world.route_service.snapshot().with_costs({Vector2i(2, 7): 3.0, Vector2i(4, 7): 2.0, Vector2i(3, 8): 2.0}))
	var carrier: AntAgent = world.population.agents().back()
	carrier.global_position = world.route_service.cell_to_world(Vector2i(3, 7))
	var job := controller.construction.claim(carrier)
	test.expect(job != null and job.site.cell == Vector2i(2, 7), "bound ordering preserves the original first site when different bounds lead to equal route costs")
	controller.construction.release(job)
	var worker: AntAgent = world.population.agents().front()
	test.expect(controller.construction.claim(worker) == null, "bounded construction remains exclusive to carriers")
	world.free()
	await test.get_tree().process_frame

func _test_courier_radius(test: Node) -> void:
	var tiles: Array = []
	for x in range(145):
		for y in range(5): tiles.append([x, y, 3, 0, 0, 0])
	var world := LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [
		[0, 2, "build/base_nest"], [0, 1, "Food"], [20, 2, "Workplace"],
	]})
	world.auto_start = false
	world.task_deck = null
	test.add_child(world)
	var controller := world.build_controller
	var carrier: AntAgent = world.population.agents().back()
	var worker: AntAgent = world.population.agents().front()
	worker.needs.configure(500.0)
	var work := world.planner.plan_work(worker, worker.home, worker.needs, worker.speed, worker.work_time, worker._meal)
	test.expect(worker.definition.assignment_radius == 16 and (work == null or work.workplace == null), "a full worker still rejects work outside its home zone")
	worker.profile = worker.definition.duplicate()
	worker.profile.assignment_radius = 24
	work = world.planner.plan_work(worker, worker.home, worker.needs, worker.speed, worker.work_time, worker._meal)
	test.expect(work != null and work.workplace != null, "raising the worker radius makes the same reachable workplace eligible")
	var origin := carrier.assignment_origin()
	var edge := origin + Vector2i(64, 0)
	var outside := edge + Vector2i.RIGHT
	var road: TileBuildOption = load("res://game/terrain/options/road.tres")
	var wood := world.inventory.type_by_id(&"wood")
	var stock_before := world.inventory.quantity(wood)
	test.expect(carrier.definition.assignment_radius == 64 and controller.check(road, edge).allowed(), "the courier's radius includes a site on the boundary")
	test.expect(controller.check(road, outside).code == PlacementCheck.Code.NO_BUILD_COVERAGE and not controller.try_build(road, outside), "a site outside every home zone is refused before it reserves materials")
	test.expect(world.inventory.quantity(wood) == stock_before, "the refused site leaves warehouse stock untouched")
	var primary := world.logistics.main_nest
	var crown: SceneBuildOption = load("res://game/colony/nests/base_nest.tres")
	world.inventory.add(world.inventory.type_by_id(&"royal"), 1)
	var remote := Vector2i(100, 2)
	test.expect(controller.try_build(crown, remote), "the test can place a second home with its own courier zone")
	var depot := world.registry.at(remote) as House
	var remote_site := Vector2i(103, 2)
	test.expect(controller.check(road, remote_site).code == PlacementCheck.Code.NO_BUILD_SUPPLY, "a connected warehouse cannot fund a site when no one home covers both entrances")
	world.inventory.deposit(depot, [test.entry(wood, 10)], true)
	test.expect(controller.check(road, remote_site).allowed(), "stock at the second home can fund its local site")
	test.expect(world.logistics.closest_depot(remote_site, 1, origin, 64) == primary, "a depot outside the courier's zone is skipped even when it is closer")
	var key: String = str(wood.id)
	var remote_entry := world.planner.accessible_entry(depot)
	depot.request(key, 1)
	primary.set_order(key, "min", 0)
	var accept_remote := func(_pickup: float, _delivery: float, _start: Vector2i, target: Vector2i) -> bool:
		return target == remote_entry
	test.expect(world.logistics.nearest_order(origin, 1, accept_remote) != null and world.logistics.nearest_order(origin, 1, accept_remote, origin, 64) == null, "stock orders reject a delivery endpoint outside the courier's zone")
	var flexible := BuildCommand.create(edge, road)
	var exclusive := BuildCommand.create(Vector2i(3, 2), road)
	var quotes := {flexible: [test.entry(wood, 1)], exclusive: [test.entry(wood, 1)]}
	var reserve := {wood.id: world.inventory.stock_of(null, wood) - 1}
	for suppliers: Dictionary in [{flexible: [primary, depot], exclusive: [primary]}, {exclusive: [primary], flexible: [primary, depot]}]:
		var batch: Variant = world.inventory.allocate_build_batch(quotes, suppliers, primary, reserve)
		test.expect(batch != null and batch[flexible].has(depot) and batch[exclusive].has(primary), "a batch can reroute crates to a flexible site regardless of brush order")
	test.expect(controller.try_build(road, remote_site), "construction can start in a second courier zone")
	var remote_carrier: AntAgent = depot.residents.back()
	var job := controller.construction.claim(remote_carrier)
	if job != null:
		# A saved carrier can still be carrying material for a now out-of-range site.
		var site := job.site
		var units := WorldInventory.cargo_size(job.materials)
		job.picked_up = true
		carrier.construction.job = job
		test.expect(carrier.construction.resume() and site.transit[wood.id] == 0 and WorldInventory.cargo_size(carrier.transport.cargo) == units, "a legacy construction load returns to a depot without losing material or leaving a transit reservation")
	else:
		test.expect(false, "the second home's courier can claim its construction materials")
	world.free()
	await test.get_tree().process_frame

func _test_weighted_claim_tie(test: Node) -> void:
	var tiles: Array = []
	for y in range(5):
		for x in range(220): tiles.append([x, y, 3, 0, 0, 0])
	var world := LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [[0, 2, "build/base_nest"], [0, 1, "Food"]]})
	world.auto_start = false
	world.task_deck = null
	# This test isolates float rounding on a route much longer than the default courier radius.
	var prototype := world.population.carrier_scene.instantiate() as AntAgent
	prototype.profile = prototype.definition.duplicate()
	prototype.profile.assignment_radius = 220
	var long_range_scene := PackedScene.new()
	long_range_scene.pack(prototype)
	prototype.free()
	world.population.carrier_scene = long_range_scene
	test.add_child(world)
	var controller := world.build_controller
	var road: TileBuildOption = load("res://game/terrain/options/road.tres")
	var plan: Dictionary[Vector2i, BuildOption] = {Vector2i(218, 3): road, Vector2i(2, 3): road}
	test.expect(controller.try_build_batch(plan), "weighted tie fixture reserves both construction sites")
	for site in controller.construction.sites:
		for item in site.required: site.delivered[item.type.id] = item.amount
	var weights: Dictionary[Vector2i, float] = {}
	for cell in world.route_service.snapshot().walkable_cells(): weights[cell] = 0.35
	# At 108 steps these goals both accumulate to 37.79999923706055 in float32.
	# The first goal has a slightly higher geometric bound, above that rounded cost.
	weights[Vector2i(218, 3)] = 0.35000003
	world.route_service.configure_grid(world.route_service.snapshot().with_costs(weights))
	var carrier: AntAgent = world.population.agents().back()
	carrier.global_position = world.route_service.cell_to_world(Vector2i(110, 3))
	var job := controller.construction.claim(carrier)
	test.expect(job != null and job.site.cell == Vector2i(218, 3), "float32 road accumulation cannot prune the earlier equal-cost construction claim")
	controller.construction.release(job)
	world.free()
	await test.get_tree().process_frame
