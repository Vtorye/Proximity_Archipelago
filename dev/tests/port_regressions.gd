extends RefCounted

func run(runner: Node) -> void:
	var path := "res://game/colony/logistics/port.tres"
	runner.expect(ResourceLoader.exists(path), "port has an authored building option")
	if not ResourceLoader.exists(path): return
	var option: SceneBuildOption = load(path)
	var port: Building = option.scene.instantiate()
	runner.expect(port is Warehouse and not port is House, "port_is_not_a_house")
	var world: World = runner.WORLD.instantiate()
	runner.add_child(world)
	var before := world.population.count()
	var homes := world.logistics.nests().size()
	port.setup(Vector2i(-200, -200), option)
	world.buildings.add_child(port)
	world.registry.register(port)
	runner.expect(world.population.count() == before and world.logistics.nests().size() == homes and world.logistics.owns(port), "port registered without residents")
	var wood := world.inventory.type_by_id(&"wood")
	(port as Warehouse).request("wood", 4)
	runner.expect(world.logistics.transfer_amount(world.logistics.main_nest, port, wood) == 4, "carrier can supply port")
	world.free()
	var map_path := "res://game/worlds/maps/strait.tres"
	runner.expect(ResourceLoader.exists(map_path), "strait has separate water routes")
	if not ResourceLoader.exists(map_path): return
	var level: AuthoredLevel = load(map_path)
	_test_endless_port(runner, level, option)
	_test_generated_ports(runner, option, false)
	_test_generated_ports(runner, option, true)
	world = LevelLayout.create_world(level.data())
	runner.add_child(world)
	var sea: RouteService = world.get("sea_routes")
	runner.expect(sea != null and sea.walkable(Vector2i(16, 12)) and not world.route_service.walkable(Vector2i(16, 12)), "sea is impassable on land")
	runner.expect(sea != null and not sea.walkable(Vector2i(10,12)) and not is_finite(sea.get_path_cost(Vector2i(16,12), Vector2i(6,9))), "isolated_lake")
	runner.expect(sea != null and sea.get_path_cost(Vector2i(16,12), Vector2i(29,12)) > 13 and is_finite(sea.get_path_cost(Vector2i(16,12), Vector2i(29,12))), "sea_route_around_cape")
	runner.expect(world.build_controller.check(option, Vector2i(16,12)).allowed(), "port on home shore can be funded")
	var harbor: Building = option.scene.instantiate()
	harbor.setup(Vector2i(16, 12), option)
	harbor.position = world.route_service.cell_to_world(harbor.cell)
	world.buildings.add_child(harbor)
	world.registry.register(harbor)
	runner.expect(harbor.has_method("order_ship") and "SHIP" in AntAgent.Role, "one_purchase_one_ship")
	var dock := harbor as Port
	before = world.population.count()
	wood = world.inventory.type_by_id(&"wood")
	runner.expect(not dock.order_ship(), "cannot spend inland timber")
	world.inventory.deposit(dock, [runner.entry(wood, 24)])
	var menu: NestMenu = load("res://game/colony/nests/ui/nest_menu.tscn").instantiate()
	menu.payload = {"world": world, "building": dock}
	runner.add_child(menu)
	runner.expect(menu.controls.has(&"fleet") and menu.controls.has(&"residents") and menu.controls.has(&"buy_carrier") and not menu.controls.has(&"buy_worker"), "port has fleet and carrier-only housing")
	var order := menu.controls[&"ship_order"]
	runner.expect(menu.controls[&"buy_carrier"].is_visible_in_tree() and order.is_visible_in_tree(), "port opens with carrier and ship actions together")
	menu.controls[&"inventory"].pressed.emit()
	runner.expect(not order.is_visible_in_tree(), "ship order is outside stock")
	menu.controls[&"residents"].pressed.emit()
	runner.expect(order.is_visible_in_tree() and not order.disabled, "ship is available from recruitment")
	order.pressed.emit()
	runner.expect(order.disabled, "shipyard disables order while building")
	runner.expect(not dock.order_ship() and world.inventory.depot_quantity(dock, wood) == 12, "single paid order")
	world.process_mode = Node.PROCESS_MODE_INHERIT
	dock.shipyard.start(0.01)
	await runner.get_tree().create_timer(0.1).timeout
	world.process_mode = Node.PROCESS_MODE_DISABLED
	var ship: AntAgent = world.population.agents().back()
	runner.expect(not order.disabled, "shipyard reopens after completion")
	if menu.controls.has(&"fleet"): menu.controls[&"fleet"].pressed.emit()
	menu.free()
	runner.expect(ship.role == AntAgent.Role.SHIP and ship.home == null and ship.berth == dock and ship.combat == null, "one_purchase_one_ship")
	runner.expect(world.population.count() == before and not world.population.roles().has(AntAgent.Role.SHIP), "ship does not occupy housing")
	var food := world.inventory.type_by_id(&"food")
	var satiety := ship.needs.satiety
	ship._physics_process(0.01)
	runner.expect(ship.needs.satiety == satiety, "ship_idle_satiety")
	ship.needs.satiety = 12.0
	ship._decide()
	runner.expect(ship.status == AntAgent.Status.WAITING_FOR_FOOD, "ship_eats_local_only")
	world.inventory.deposit(dock, [runner.entry(food, 1)])
	var other := world.population.spawn_ship(dock)
	other.needs.satiety = 12.0
	ship._decide()
	other._decide()
	ship._physics_process(10.0)
	runner.expect(ship.needs.satiety == ship.needs.capacity and other.status == AntAgent.Status.WAITING_FOR_FOOD and world.inventory.depot_quantity(dock, food) == 0, "last_port_meal")
	other.free()
	var remote := option.scene.instantiate() as Port
	remote.setup(Vector2i(29,12), option)
	remote.position = world.route_service.cell_to_world(remote.cell)
	world.buildings.add_child(remote)
	world.registry.register(remote)
	var stone := world.inventory.type_by_id(&"stone")
	world.inventory.deposit(dock, [runner.entry(food, 16)])
	world.inventory.deposit(remote, [runner.entry(stone, 16)])
	remote.set_order("stone", "min", 4)
	remote.request("food", 8)
	dock.request("stone", 12)
	ship._decide()
	var row := preload("res://game/colony/ants/ui/ship_info.tscn").instantiate()
	runner.add_child(row)
	row.configure(ship, 1)
	var duplicate := world.population.spawn_ship(dock)
	duplicate._decide()
	runner.expect(ship.status == AntAgent.Status.WALKING and duplicate.transport.order_target != remote, "no_duplicate_shipment")
	duplicate.free()
	ship._physics_process(0.05)
	runner.expect(row.get_node("%Route").text.contains(str(remote.cell)) and row.get_node("%Cargo").get_parsed_text().contains("8"), "fleet refreshes on pickup without a status change")
	row.free()
	for tick in 600:
		ship._physics_process(0.05)
	runner.expect(world.inventory.depot_quantity(remote, food) == 8 and world.inventory.depot_quantity(remote, stone) == 4 and world.inventory.depot_quantity(dock, stone) == 12, "only_port_orders")
	runner.expect(ship.needs.satiety < ship.needs.capacity and ship.needs.satiety > 0, "travel costs energy")
	world.free()
	_test_construction(runner, level, option)
	_test_shared_jobs(runner, level, option)
	_test_limits(runner, level, option)
	_test_three_ports(runner, level, option)
	_test_port_couriers(runner, level, option)

func _test_generated_ports(runner: Node, option: SceneBuildOption, scattered: bool) -> void:
	var template := LevelLayout.DEFAULT_WORLD.instantiate() as World
	template.endless = true
	template.scattered_islands = scattered
	var rules := template.generation_rules()
	var neighbors := rules.scattered_count - 1 if scattered else rules.outer_island_count
	runner.expect(neighbors > 0, "Endless generates neighboring islands")
	for seed_value in [1, 52, 991, 8123]:
		var data := IslandGenerator.generate_data(template, seed_value, seed_value % 3, seed_value % 3)
		var world := LevelLayout.instantiate_world(data, null, true)
		runner.expect(world != null and LevelValidator.validate_world(world, "Endless").is_empty(), "valid generated archipelago %d" % seed_value)
		if world == null: continue
		var land := TileGrid.new()
		land.setup(world.map, [])
		var resources := {}
		for site in data.objects:
			if site.finite_supply and site.remaining_supply > 0:
				resources[land.component(site.cell)] = true
		runner.expect(land.component_count() == neighbors + 1 and resources.size() == land.component_count(), "separate islands with deposits %d" % seed_value)
		if seed_value == 1:
			runner.expect(LevelLayout.encode(data) == LevelLayout.encode(IslandGenerator.generate_data(template, 1, 1, 1)), "same seed reproduces the archipelago")
		runner.add_child(world)
		world.match_controller.start(world.inventory)
		world.build_controller.unlock_option(option)
		var home := land.component(world.logistics.main_nest.cell)
		var offset := world.logistics.main_nest.cell.distance_to(world.map.get_used_rect().get_center())
		runner.expect(offset >= rules.scattered_start_offset if scattered else offset == 0, "starting nest matches the selected layout")
		runner.expect(world.sea_routes.snapshot().component_count() == 1, "no landlocked ports")
		if scattered:
			for site in data.objects.slice(0, 2 + rules.starter_deposits_per_resource * IslandGenerator.MATERIAL_SITES.size()):
				runner.expect(land.component(site.cell) == home, "all starting supplies remain on the small home island")
			if seed_value == 1:
				var snapshot := SessionSave.capture(world)
				var copy := LevelLayout.create_world(snapshot.layout)
				runner.add_child(copy)
				runner.expect(copy.scattered_islands and SessionSave.apply(copy, snapshot), "scattered mode survives reload")
				copy.free()
		var coasts: Dictionary[int, Array] = {}
		for cell in world.sea_routes.snapshot().walkable_cells():
			var entries := Port.shore_entries(option, cell, world.route_service.snapshot())
			if entries.is_empty(): continue
			var id := land.component(entries[0])
			if not coasts.has(id): coasts[id] = []
			coasts[id].append(cell)
		var start := TileGrid.NO_CELL
		for cell in coasts.get(home, []):
			if world.build_controller.try_build(option, cell):
				start = cell
				break
		for ant in world.population.residents():
			if ant.role != AntAgent.Role.CARRIER: continue
			for tick in 1600:
				if world.registry.at(start) is Port: break
				ant._physics_process(0.05)
		var port := world.registry.at(start) as Port
		runner.expect(port != null, "starting shore served by a carrier")
		if port != null:
			var ship := world.population.spawn_ship(port)
			for id in [&"wood", &"stone", &"food"]:
				world.inventory.deposit(port, [runner.entry(world.inventory.type_by_id(id), 20)])
			var destinations: Array[Vector2i] = []
			var distance := world.sea_routes.distances_from(start)
			for id in coasts:
				if id == home: continue
				coasts[id].sort_custom(func(a: Vector2i, b: Vector2i): return distance.cost(a) < distance.cost(b))
				for cell in coasts[id]:
					if world.build_controller.can_build(option, cell):
						destinations.append(cell)
						break
			runner.expect(coasts.size() == neighbors + 1, "each island has at least one landing")
			runner.expect(not destinations.is_empty() if scattered else destinations.size() == neighbors, "ship can establish a neighboring port %d" % seed_value)
			if not destinations.is_empty():
				destinations.sort_custom(func(a: Vector2i, b: Vector2i): return distance.cost(a) < distance.cost(b))
				var target := destinations[0]
				runner.expect(world.build_controller.try_build(option, target), "place a port across open water")
				for tick in 2400:
					if world.registry.at(target) is Port: break
					ship._physics_process(0.05)
				runner.expect(world.registry.at(target) is Port, "ship constructs port on generated island %d" % seed_value)
		world.free()
	template.free()

func _test_endless_port(runner: Node, level: AuthoredLevel, option: SceneBuildOption) -> void:
	var layout := level.data()
	layout["endless"] = true
	var world := LevelLayout.create_world(layout)
	runner.add_child(world)
	runner.expect(not world.build_controller.options.has(option), "Endless uses the blueprint even on the strait")
	world.free()
	# Same coast without the prototype map flag, like a generated Endless island.
	layout.erase("ports_enabled")
	world = LevelLayout.create_world(layout)
	runner.add_child(world)
	world.match_controller.start(world.inventory)
	var unlock: ProgressionUnlock
	for candidate in world.progression.available_upgrades():
		if candidate.option == option: unlock = candidate
	runner.expect(unlock != null, "Endless offers a port blueprint")
	if unlock == null:
		world.free()
		return
	var royal := world.inventory.type_by_id(&"royal")
	var cell := Vector2i(16, 12)
	runner.expect(not world.build_controller.can_build(option, cell) and not world.progression.can_buy(unlock), "port starts locked")
	world.inventory.add(royal, 1)
	runner.expect(world.progression.try_buy(unlock) and world.inventory.quantity(royal) == 0, "one crown buys the port directly")
	runner.expect(not world.build_controller.options.has(world.voyage_rules.ship), "unlocking a port does not grant the departure vessel")
	runner.expect(world.sea_routes.walkable(cell) and world.build_controller.try_build(option, cell), "purchased port has water routes and can be placed")
	for ant in world.population.residents():
		if ant.role != AntAgent.Role.CARRIER: continue
		for tick in 1600:
			if world.registry.at(cell) is Port: break
			ant._physics_process(0.05)
	var dock := world.registry.at(cell) as Port
	runner.expect(dock != null, "carrier completes an Endless port")
	if dock != null:
		world.population.spawn_ship(dock)
		var data := SessionSave.capture(world)
		var copy := LevelLayout.create_world(data.layout)
		runner.add_child(copy)
		runner.expect(SessionSave.apply(copy, data) and copy.build_controller.options.has(option) and copy.sea_routes.walkable(cell) and copy.population.agents().back().role == AntAgent.Role.SHIP, "Endless port and ship survive reload")
		copy.free()
	world.free()

func _test_construction(runner: Node, level: AuthoredLevel, option: SceneBuildOption) -> void:
	var world := LevelLayout.create_world(level.data())
	runner.add_child(world)
	var start := Vector2i(16, 12)
	var end := Vector2i(29, 12)
	var build := world.build_controller
	var home := world.logistics.main_nest
	var wood := world.inventory.type_by_id(&"wood")
	var food := world.inventory.type_by_id(&"food")
	var stone := world.inventory.type_by_id(&"stone")
	runner.expect(build.try_build(option, start), "land port site")
	var carrier: AntAgent
	for ant in world.population.agents():
		if ant.role == AntAgent.Role.CARRIER: carrier = ant
	for tick in 2400:
		if world.registry.at(start) is Port: break
		carrier._physics_process(0.05)
	var dock := world.registry.at(start) as Port
	runner.expect(dock != null and dock.entry_cells() == [Vector2i(15, 12)], "shore port built by land carrier")
	if dock == null:
		world.free()
		return
	runner.expect(not build.can_build(option, end), "no fleet cannot reach B")
	dock.request("wood", 18)
	home.set_order("wood", "min", 0)
	for tick in 1800:
		if world.inventory.depot_quantity(dock, wood) == 18: break
		carrier._physics_process(0.05)
	runner.expect(world.inventory.depot_quantity(dock, wood) == 18, "physical timber deliveries to dock")
	world.inventory.deposit(dock, [runner.entry(food, 6), runner.entry(stone, 6)])
	var ship := world.population.spawn_ship(dock)
	var before := world.population.count()
	runner.expect(build.try_build(option, end), "remote_port_no_residents")
	var checked_load := false
	var checked_assembly := false
	for tick in 1800:
		if world.registry.at(end) is Port: break
		ship._physics_process(0.05)
		if not checked_load and ship.construction.has_cargo():
			checked_load = true
			_check_restore(runner, world, ship, "restore_loaded_ship", end)
		if not checked_assembly and ship.status == AntAgent.Status.CONSTRUCTING:
			checked_assembly = true
			_check_restore(runner, world, ship, "restore_port_assembly", end)
	runner.expect(checked_load and checked_assembly, "observed both phases")
	runner.expect(world.registry.at(end) is Port and world.population.count() == before and world.inventory.depot_quantity(dock, wood) == 0, "ship hauls twice and assembles alone")
	var far := world.registry.at(end) as Port
	if far != null:
		far.request("food", 4)
		for tick in 1200:
			ship._physics_process(0.05)
			if ship.transport.shipment: break
		runner.expect(ship.transport.shipment, "ship picks up regular food")
		_check_restore(runner, world, ship, "restore_food_cargo", end)
		for tick in 1200:
			ship._physics_process(0.05)
			if ship.berth == far: break
		ship.needs.satiety = 8.0
		ship._decide()
		_check_restore(runner, world, ship, "restore_ship_meal", end)
		world.inventory.deposit(dock, [runner.entry(wood, 12)])
		runner.expect(dock.order_ship(), "pending order before save")
		dock.shipyard.start(2.1)
		_check_restore(runner, world, ship, "restore_ship_order", end)
	world.free()

func _check_restore(runner: Node, world: World, ship: AntAgent, phase: String, end: Vector2i) -> void:
	var data := SessionSave.capture(world)
	runner.expect(SessionSave.is_valid_snapshot(data), phase + " valid")
	if not SessionSave.is_valid_snapshot(data): return
	var copy := LevelLayout.create_world(data.layout)
	runner.add_child(copy)
	runner.expect(SessionSave.apply(copy, data), phase + " applies")
	var restored := copy.population.agents().back() as AntAgent
	runner.expect(restored.role == AntAgent.Role.SHIP and restored.status == ship.status and restored.position == ship.position and is_equal_approx(restored.needs.satiety, ship.needs.satiety), phase + " actor")
	var dock := copy.registry.at(Vector2i(16, 12)) as Port
	if phase == "restore_ship_order":
		runner.expect(is_equal_approx(dock.shipyard.time_left, (world.registry.at(dock.cell) as Port).shipyard.time_left), "remaining paid time preserved")
	runner.expect(dock != null and dock.shipyard.is_stopped() == (phase != "restore_ship_order"), phase + " timer")
	for tick in 1600:
		restored._physics_process(0.05)
	if phase in ["restore_loaded_ship", "restore_port_assembly"]:
		runner.expect(copy.registry.at(end) is Port and copy.logistics.ports().size() == 2, phase + " construction resumes")
	else:
		var far := copy.registry.at(end) as Port
		var amount := copy.inventory.depot_quantity(far, copy.inventory.type_by_id(&"food"))
		runner.expect(amount == (4 if phase == "restore_food_cargo" else 3), phase + " food counted once")
	copy.free()

func _test_shared_jobs(runner: Node, level: AuthoredLevel, option: SceneBuildOption) -> void:
	var world := LevelLayout.create_world(level.data())
	runner.add_child(world)
	var dock := option.scene.instantiate() as Port
	dock.setup(Vector2i(16, 12), option)
	dock.position = world.route_service.cell_to_world(dock.cell)
	world.buildings.add_child(dock)
	world.registry.register(dock)
	var wood := world.inventory.type_by_id(&"wood")
	var food := world.inventory.type_by_id(&"food")
	var stone := world.inventory.type_by_id(&"stone")
	world.inventory.deposit(dock, [runner.entry(wood, 36), runner.entry(stone, 12), runner.entry(food, 8)])
	var first := world.population.spawn_ship(dock)
	var second := world.population.spawn_ship(dock)
	runner.expect(first.profile != second.profile, "per-instance ship tuning does not leak to other hulls")
	var site_cell := Vector2i(29, 12)
	var controller := world.build_controller
	runner.expect(controller.try_build(option, site_cell), "two ships share site")
	first._decide()
	second._decide()
	first._physics_process(0.05)
	second._physics_process(0.05)
	var site := world.construction_service.at(site_cell)
	runner.expect(site != null and site.transit.get(&"wood") == 18 and site.transit.get(&"stone") == 6, "two ship claims equal exact cost")
	runner.expect(controller.demolish_at(site_cell), "cancel_loaded_ship")
	for tick in 750:
		first._physics_process(0.05)
		second._physics_process(0.05)
	runner.expect(world.inventory.depot_quantity(dock, wood) == 36 and world.inventory.depot_quantity(dock, stone) == 12, "refund two loaded ships exactly once")
	world.logistics.main_nest.funds_construction = false
	var local := Vector2i(16, 13)
	runner.expect(controller.try_build(option, local), "mixed_port_builders")
	var carrier: AntAgent
	for ant in world.population.residents():
		if ant.role == AntAgent.Role.CARRIER: carrier = ant
	site = world.construction_service.at(local)
	if site != null:
		carrier._decide()
		first._decide()
		runner.expect(carrier.construction.job != null and first.construction.job != null, "simultaneous work on land and at sea")
		for tick in 1200:
			carrier._physics_process(0.05)
			first._physics_process(0.05)
			second._physics_process(0.05)
			if not site.active: break
		runner.expect(world.registry.at(local) is Port and world.logistics.ports().size() == 2, "one port after mixed assembly")
		runner.expect(world.inventory.depot_quantity(dock, wood) == 18 and world.inventory.depot_quantity(dock, stone) == 6, "one debit for mixed delivery")
	world.free()

func _test_limits(runner: Node, level: AuthoredLevel, option: SceneBuildOption) -> void:
	var world := LevelLayout.create_world(level.data())
	runner.add_child(world)
	var stock := world.inventory
	var food := stock.type_by_id(&"food")
	var wood := stock.type_by_id(&"wood")
	var stone := stock.type_by_id(&"stone")
	for cell in [Vector2i(16, 12), Vector2i(29, 12)]:
		var dock := option.scene.instantiate() as Port
		dock.setup(cell, option)
		dock.position = world.route_service.cell_to_world(cell)
		world.buildings.add_child(dock)
		world.registry.register(dock)
	var start := world.logistics.ports()[0]
	var end := world.logistics.ports()[1]
	var ship := world.population.spawn_ship(start)
	stock.deposit(start, [runner.entry(food, 1), runner.entry(wood, 18), runner.entry(stone, 6)])
	end.request("food", 1)
	ship._decide()
	runner.expect(ship.status != AntAgent.Status.EATING and start.held.is_empty(), "full ship keeps sole return meal")
	ship.needs.configure(ship.needs.safety_margin + 6.0)
	runner.expect(not world.build_controller.can_build(option, Vector2i(29, 13)), "near empty port cannot finance a site using an out-of-range donor")
	ship.needs.configure(ship.definition.satiety_capacity)
	stock.deposit(start, [runner.entry(food, 2)])
	ship.global_position = end.global_position
	end.request("food", 0)
	end.request("wood", 6)
	var before := stock.available(wood)
	ship._decide()
	runner.expect(ship.transport.reserved_pickup == 6 and stock.available(wood) == before - 6, "cargo reserved globally during approach")
	var snapshot := SessionSave.capture(world)
	runner.expect(SessionSave.is_valid_snapshot(snapshot), "save during empty approach")
	var copy := LevelLayout.create_world(snapshot.layout)
	runner.add_child(copy)
	if SessionSave.apply(copy, snapshot):
		var restored := copy.population.agents().back() as AntAgent
		runner.expect(restored.transport.reserved_pickup == 6 and copy.inventory.available(wood) == before - 6, "restore single pickup hold")
		for tick in 1200:
			restored._physics_process(0.05)
			if restored.berth == copy.registry.at(end.cell): break
		runner.expect(copy.inventory.depot_quantity(copy.registry.at(end.cell), wood) == 6, "reserved shipment arrives once")
	else:
		runner.expect(false, "approach save applies")
	copy.free()
	runner.expect(world.build_controller.demolish_at(end.cell), "empty recipient can be removed during approach")
	runner.expect(ship.transport.reserved_pickup == 0 and stock.available(wood) == before and SessionSave.is_valid_snapshot(SessionSave.capture(world)), "save after removing ship receiver")
	var grid := TileGrid.new()
	grid.configure(Rect2i(-1, 0, 3, 1), PackedFloat32Array([1, 0, 1]))
	runner.expect(Port.shore_entries(option, Vector2i.ZERO, grid).size() == 1 and not grid.connected(Vector2i.LEFT, Vector2i.RIGHT), "single entrance cannot bridge two shores")
	var isolated := WorldInventory.new()
	isolated.configure([runner.entry(food, 1)])
	var local := option.scene.instantiate() as Port
	isolated.register_depot(local)
	isolated.deposit(local, [runner.entry(food, 1)])
	var inland := isolated.reserve(food)
	var sea := isolated.reserve_port_meal(local)
	isolated.pay_at(null, [runner.entry(food, 1)])
	runner.expect(not isolated.consume(inland) and isolated.quantity(food) == 1, "generic meal cannot consume held port stock")
	runner.expect(isolated.consume_port_meal(sea, local) and isolated.quantity(food) == 0, "protected local meal consumed once")
	local.free()
	isolated.free()
	world.free()

func _test_three_ports(runner: Node, level: AuthoredLevel, option: SceneBuildOption) -> void:
	var world := LevelLayout.create_world(level.data())
	runner.add_child(world)
	var stock := world.inventory
	var food := stock.type_by_id(&"food")
	var wood := stock.type_by_id(&"wood")
	for cell in [Vector2i(16, 12), Vector2i(16, 13), Vector2i(29, 12)]:
		var dock := option.scene.instantiate() as Port
		dock.setup(cell, option)
		dock.position = world.route_service.cell_to_world(cell)
		world.buildings.add_child(dock)
		world.registry.register(dock)
	var ports := world.logistics.ports()
	var ship := world.population.spawn_ship(ports[0])
	stock.deposit(ports[0], [runner.entry(wood, 12), runner.entry(food, 4)])
	ports[2].request("wood", 6)
	ports[1].request("wood", 6)
	ship._decide()
	runner.expect(ship.transport.order_target == ports[1], "prefer shorter port order")
	for tick in 240:
		ship._physics_process(0.05)
		if stock.depot_quantity(ports[1], wood) == 6: break
	runner.expect(ship.transport.pickup_source == ports[1] and ship.transport.order_target == ports[2], "chain trips without sailing home")
	var other := world.population.spawn_ship(ports[0])
	var tuned := world.population.spawn_ship(ports[0])
	tuned.profile.sailing_cost = 2.0
	tuned.profile.carry_capacity = 5
	tuned.apply_profile()
	runner.expect(other.carry_capacity == 12 and tuned.carry_capacity == 5, "hold tuning per hull")
	for vessel in [other, tuned]:
		vessel._walk(world.sea_routes.request_route(ports[0].cell, ports[2].cell), &"berth")
	other._physics_process(2.0)
	for tick in 120: tuned._physics_process(1.0 / 60.0)
	var cost := other.needs.capacity - other.needs.satiety
	var tiles := other.movement_speed() * 2.0 / world.sea_routes.cell_size()
	runner.expect(other.position.is_equal_approx(tuned.position) and is_equal_approx(cost, tiles * other.definition.sailing_cost) and is_equal_approx(tuned.needs.capacity - tuned.needs.satiety, cost * 2.0), "sailing energy scales by distance and profile across frame rates")
	world.free()

func _test_port_couriers(runner: Node, level: AuthoredLevel, option: SceneBuildOption) -> void:
	var world := LevelLayout.create_world(level.data())
	runner.add_child(world)
	var dock := option.scene.instantiate() as Port
	dock.setup(Vector2i(29, 12), option)
	dock.position = world.route_service.cell_to_world(dock.cell)
	world.buildings.add_child(dock)
	world.registry.register(dock)
	var stock := world.inventory
	var food := stock.type_by_id(&"food")
	var wood := stock.type_by_id(&"wood")
	var population := world.population
	var before := population.count()
	var carrier := AntAgent.Role.CARRIER
	var road := preload("res://game/terrain/options/road.tres")
	var target := Vector2i(31, 12)
	runner.expect(not population.recruit(dock, carrier), "port recruitment cannot spend inland food")
	stock.deposit(dock, [runner.entry(food, 9), runner.entry(wood, 2)])
	runner.expect(not world.build_controller.can_build(road, target), "empty dock has no land crew")
	runner.expect(not population.recruit(dock, AntAgent.Role.WORKER) and not population.recruit(dock, AntAgent.Role.WARRIOR) and not population.recruit(dock, AntAgent.Role.SHIP), "only carriers live in ports")
	var menu: NestMenu = preload("res://game/colony/nests/ui/nest_menu.tscn").instantiate()
	menu.payload = {"world": world, "building": dock}
	runner.add_child(menu)
	menu.controls[&"residents"].pressed.emit()
	menu.controls[&"buy_carrier"].pressed.emit()
	runner.expect(dock.residents.size() == 1 and population.count() == before + 1 and stock.depot_quantity(dock, food) == 6, "hire one local port courier")
	if dock.residents.is_empty():
		menu.free()
		world.free()
		return
	var ant := dock.residents[0] as AntAgent
	runner.expect(ant.home == dock and ant.role == carrier and ant.route_service == world.route_service and ant.assignment_origin() == Vector2i(30, 12) and ant.global_position == world.route_service.cell_to_world(ant.assignment_origin()), "port resident spawns on land")
	runner.expect(population.recruit(dock, carrier) and not population.recruit(dock, carrier) and menu.controls[&"buy_carrier"].disabled and stock.depot_quantity(dock, food) == 3, "port bed limit does not overcharge")
	menu.controls[&"kill_carrier"].pressed.emit()
	runner.expect(dock.residents.size() == 1 and not menu.controls[&"buy_carrier"].disabled, "free port bed")
	menu.free()
	ant = dock.residents[0] as AntAgent
	var overlay := NavigationOverlay.new()
	overlay.configure(world)
	overlay._refresh_zones()
	var zones: Array[NavigationOverlay.NestZone] = []
	zones.assign(overlay._zones.values())
	runner.expect(overlay._zone_mask(target, world.route_service.snapshot(), zones) == NavigationOverlay.Zone.CARRIER, "remote shore shows courier coverage only")
	overlay.free()
	runner.expect(world.build_controller.try_build(road, target), "courier unlocks land construction on second island")
	for tick in 600:
		ant._physics_process(0.05)
		if world.construction_service.at(target, true) == null: break
	runner.expect(world.construction_service.at(target, true) == null and stock.depot_quantity(dock, wood) == 0 and world.map.get_cell_atlas_coords(target) == road.atlas_coords, "port courier completes local road")
	var data := SessionSave.capture(world)
	runner.expect(SessionSave.is_valid_snapshot(data), "port resident saves")
	var copy := LevelLayout.create_world(data.layout)
	runner.add_child(copy)
	var ok := SessionSave.apply(copy, data)
	var restored := copy.registry.at(dock.cell) as Port
	runner.expect(ok and restored.residents.size() == 1 and restored.residents[0].home == restored and copy.population.count() == before + 1 and copy.inventory.depot_quantity(restored, food) == 3, "port resident restored once without charge")
	copy.free()
	data.ants.back().role = AntAgent.Role.WORKER
	runner.expect(not SessionSave.is_valid_snapshot(data), "reject worker assigned to a port")
	stock.pay_at(dock, [runner.entry(food, 3)])
	runner.expect(world.build_controller.demolish_at(dock.cell) and population.count() == before, "demolishing port removes its couriers")
	world.free()
