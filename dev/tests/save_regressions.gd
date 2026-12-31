extends RefCounted
## Save boundaries preserve residents, slot companions and temporary building lifetimes.

func _world(test: Node, physical := true, endless := false) -> World:
	var tiles: Array = []
	for y in range(6):
		for x in range(10): tiles.append([x, y, 3, 0, 0, 0])
	var world := LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [[0, 2, "build/base_nest"], [0, 1, "Food"]], "endless": endless})
	world.auto_start = false
	world.build_controller.physical_construction = physical
	test.add_child(world)
	world.start()
	return world

func run(test: Node) -> void:
	var world := _world(test, false)
	var path := "user://voyage-immediate-regression.save"
	test.expect(SessionSave.write(world, path) == OK and not SessionSave.read(path).is_empty(), "immediate construction mode produces a readable save")
	var disabled := SessionSave.capture(world)
	disabled.ants[0].job = {"site": -1, "source": -1, "materials": [], "picked_up": false, "assembly": false}
	test.expect(not SessionSave.is_valid_snapshot(disabled, world), "disabled physical construction rejects saved jobs before restoring a null construction component")
	disabled.ants[0].erase("job")
	disabled.ants[0].status = AntAgent.Status.CONSTRUCTING
	test.expect(not SessionSave.is_valid_snapshot(disabled, world), "disabled physical construction rejects an agent constructing without a component")
	disabled.ants[0].status = AntAgent.Status.WALKING
	disabled.ants[0].merge({"_destination": &"site_pickup", "route": [Vector2i.ZERO], "route_index": 0, "finished": false}, true)
	test.expect(not SessionSave.is_valid_snapshot(disabled, world), "disabled physical construction rejects arrival at a construction-only destination")
	world.free()
	await test.get_tree().process_frame
	world = _world(test)
	world.match_controller.reset_countdown(143.0)
	var cycle := world.day_night_cycle
	var boundaries: Array[int] = []
	cycle.day_started.connect(func(day: int): boundaries.append(day))
	cycle.night_started.connect(func(day: int): boundaries.append(-day))
	test.expect(cycle.day_number == 1 and cycle.phase == DayNightCycle.Phase.MORNING, "a new map starts on the first morning")
	cycle.restore_time(149.75)
	cycle.advance_time(0.25)
	test.expect(cycle.phase == DayNightCycle.Phase.NIGHT and boundaries == [-1], "the night marker fires on the boundary")
	cycle.advance_time(150.0)
	test.expect(cycle.day_number == 2 and is_zero_approx(cycle.capture_time()) and boundaries == [-1, 2], "dawn belongs to the new day")
	cycle.advance_time(601.25)
	test.expect(boundaries == [-1, 2, -2, 3, -3, 4] and is_equal_approx(cycle.capture_time(), 1.25), "fast-forward preserves all days, nights and the remainder")
	cycle.restore_time(100.25, 7)
	test.expect(cycle.phase == DayNightCycle.Phase.EVENING and boundaries.size() == 6, "restoring another day does not simulate its events")
	var snapshot := SessionSave.capture(world)
	var available := world.build_controller.options
	var stock := world.inventory.capture_stock()
	var residents := world.population.agents()
	test.expect(SessionSave.is_valid_snapshot(snapshot, world), "a valid live snapshot passes the public preflight")
	test.expect(SessionSave.write(world, "user://voyage-isolation.save") == OK, "valid save isolation fixture writes successfully")
	test.expect(world.build_controller.options == available and world.inventory.capture_stock() == stock and world.population.agents() == residents, "validation and saving leave available options, stock and residents unchanged")
	var saved := SessionSave.read("user://voyage-isolation.save")
	var restored := _world(test)
	test.expect(SessionSave.apply(restored, saved) and is_equal_approx(restored.day_night_cycle.capture_time(), 100.25)
		and restored.day_night_cycle.day_number == 7 and restored.day_night_cycle.phase == DayNightCycle.Phase.EVENING
		and is_equal_approx(restored.day_night_cycle.night_amount, world.day_night_cycle.night_amount),
		"loading restores the exact evening position and its lighting immediately")
	saved.erase("day_number")
	test.expect(SessionSave.apply(restored, saved) and restored.day_night_cycle.day_number == 1
		and is_equal_approx(restored.day_night_cycle.capture_time(), 100.25), "older saves keep the time within day one")
	saved.erase("day_cycle_time")
	test.expect(SessionSave.apply(restored, saved) and is_zero_approx(restored.day_night_cycle.capture_time())
		and is_zero_approx(restored.day_night_cycle.night_amount), "legacy snapshots start in daylight")
	restored.free()
	_test_malformed_snapshots(test, snapshot)
	var orphan := world.population.agents()[0]
	var home := orphan.home
	orphan.home = null
	var invalid_path := SessionSave.new_path()
	test.expect(SessionSave.write(world, invalid_path) == ERR_INVALID_DATA and not FileAccess.file_exists(invalid_path), "an invalid captured snapshot is rejected before writing a file")
	orphan.home = home
	var bad := snapshot.duplicate(true)
	bad.ants[0].home = 1
	path = "user://voyage-malformed-regression.save"
	SessionSave._write_bytes(path, var_to_bytes(snapshot))
	SessionSave._write_bytes(path, var_to_bytes(bad))
	var recovered := SessionSave.read(path)
	test.expect(not recovered.is_empty() and recovered.ants[0].home == 0, "a malformed newest save falls back before restoring a resident into a non-house")
	SessionSave.apply(world, bad)
	test.expect(world.population.count() == 5 and world.build_controller.options == available and world.inventory.capture_stock() == stock and world.population.agents() == residents, "rejecting an invalid snapshot leaves the live colony untouched")
	world.free()
	await test.get_tree().process_frame
	_test_slot_deletion(test, snapshot)
	_test_endless_walls(test)
	await _test_lifetime(test)
	await _test_physical_lifetime(test)
	await _test_feast_currency(test)
	var invalid_option: SceneBuildOption = load("res://game/colony/nests/barracks.tres").duplicate(true)
	invalid_option.lifetime_seconds = 1.0
	var invalid_building: Building = invalid_option.scene.instantiate()
	test.expect(not invalid_building.setup(Vector2i.ZERO, invalid_option), "a temporary building without an authored lifetime Timer is rejected during setup")
	invalid_building.free()

func _test_endless_walls(test: Node) -> void:
	var world := _world(test, true, true)
	var wall := load("res://game/combat/defenses/wall.tres") as SceneBuildOption
	var legacy := SessionSave.capture(world)
	test.expect(legacy.options.has("wall"), "endless games without waves start with walls unlocked")
	legacy.options.erase("wall")
	var restored := _world(test, true, true)
	test.expect(SessionSave.apply(restored, legacy) and restored.build_controller.options.has(wall),
		"legacy endless saves without waves gain the wall option")
	var cell := Vector2i(3, 2)
	test.expect(restored.build_controller.try_build(wall, cell), "endless games without waves can start building a wall")
	var pending := SessionSave.capture(restored)
	test.expect(not pending.sites.is_empty() and SessionSave.is_valid_snapshot(pending),
		"a pending wall validates against a fresh snapshot probe without waves")
	world.free()
	restored.free()

func _test_malformed_snapshots(test: Node, snapshot: Dictionary) -> void:
	var cases: Dictionary[String, Callable] = {
		"missing resource totals": func(bad: Dictionary): bad.stock.amounts = {},
		"missing treasury totals": func(bad: Dictionary): bad.stock.main = {},
		"empty shipment": func(bad: Dictionary): bad.ants[0].merge({"_shipment": true, "cargo": [], "delivery": 0, "order_target": 0}, true),
		"unknown shipment resource": func(bad: Dictionary): bad.ants[0].merge({"_shipment": true, "cargo": [["missing_resource", 1]], "delivery": 0, "order_target": 0}, true),
		"missing meal": func(bad: Dictionary): bad.ants[0].erase("meal"),
		"workplace index": func(bad: Dictionary): bad.ants[0].workplace = 1000000,
		"tower type": func(bad: Dictionary): bad.ants[0].tower = 0,
		"cargo row": func(bad: Dictionary): bad.ants[0].cargo = [["food"]],
		"route cell": func(bad: Dictionary): bad.ants[0].merge({"route": ["bad"], "route_index": 0, "finished": false}, true),
		"job index": func(bad: Dictionary): bad.ants[0].job = {"site": 99, "source": 0, "materials": [], "picked_up": false, "assembly": true},
		"unknown site": func(bad: Dictionary): bad.sites = [{"option": "missing"}],
		"price state": func(bad: Dictionary): bad.prices.erase("counts"),
		"task state": func(bad: Dictionary): bad.tasks.erase("rng"),
		"voyage offer": func(bad: Dictionary): bad.voyage.offers = ["bad"],
		"canteen state": func(bad: Dictionary): bad.buildings[1].food_order = {"max": []},
		"lifetime value": func(bad: Dictionary): bad.buildings[0].lifetime_remaining = NAN,
		"day cycle time": func(bad: Dictionary): bad.day_cycle_time = NAN,
		"invalid day": func(bad: Dictionary): bad.day_number = 0,
		"fractional day": func(bad: Dictionary): bad.day_number = 1.5,
	}
	for label in cases:
		var bad := snapshot.duplicate(true)
		bad.time = 73.0
		cases[label].call(bad)
		var path := "user://voyage-schema-regression.save"
		SessionSave._write_bytes(path, var_to_bytes(snapshot))
		SessionSave._write_bytes(path, var_to_bytes(bad))
		var recovered := SessionSave.read(path)
		test.expect(not recovered.is_empty() and recovered.time == 143.0, "malformed %s uses the valid backup before application" % label)

func _test_slot_deletion(test: Node, snapshot: Dictionary) -> void:
	var path := "user://voyage-delete-regression.save"
	var checkpoint := "user://voyage-delete-regression.checkpoint"
	for base in [path, checkpoint, path + ".island-0"]:
		for suffix in ["", ".bak", ".tmp"]:
			var file := FileAccess.open(base + suffix, FileAccess.WRITE)
			file.store_buffer(var_to_bytes(snapshot))
			file.close()
	var incomplete := path + ".island-1.tmp"
	var neighbor := path + "-neighbor.island-1.tmp"
	for file_path in [incomplete, neighbor]:
		var file := FileAccess.open(file_path, FileAccess.WRITE)
		file.store_buffer(var_to_bytes(snapshot))
		file.close()
	test.expect(not SessionSave.island_paths(path).has(1), "an uncommitted island snapshot is excluded from the load menu")
	test.expect(SessionSave.delete_slot(path) == OK, "deleting a slot accepts its existing save")
	var remains := false
	for base in [path, checkpoint, path + ".island-0"]:
		for suffix in ["", ".bak", ".tmp"]: remains = remains or FileAccess.file_exists(base + suffix)
	test.expect(not remains, "slot deletion removes its actual checkpoint, island archives and backup/temp companions")
	test.expect(not FileAccess.file_exists(incomplete), "slot deletion also removes a lone uncommitted island temp file")
	test.expect(FileAccess.file_exists(neighbor), "deleting a slot leaves another slot's similarly prefixed island file alone")
	DirAccess.remove_absolute(neighbor)

func _test_lifetime(test: Node) -> void:
	var world := _world(test)
	var feast: SceneBuildOption = load("res://game/building/options/feast.tres").duplicate(true)
	feast.lifetime_seconds = 0.6
	world.build_controller.unlock_option(feast)
	var cell := Vector2i(3, 2)
	var construction := world.build_controller.construction
	world.build_controller.construction = null
	test.expect(world.build_controller.try_build(feast, cell), "lifetime save fixture creates a temporary feast")
	world.build_controller.construction = construction
	await test.get_tree().create_timer(0.2).timeout
	var snapshot := SessionSave.capture(world)
	var index: int = snapshot.layout.objects.find([cell.x, cell.y, "build/feast"])
	for target in ["pickup", "delivery", "order_target"]:
		var bad := snapshot.duplicate(true)
		bad.ants[0].merge({"_shipment": true, "cargo": [["wood", 1]], "order_type": "wood", target: index}, true)
		test.expect(not SessionSave.is_valid_snapshot(bad), "a generic feast cannot restore as a transport %s" % target)
	test.expect(index >= 0 and snapshot.buildings[index].get("lifetime_remaining", 0.0) > 0.0 and snapshot.buildings[index].get("lifetime_remaining", 1.0) < 0.5, "a save records the temporary building's remaining lifetime rather than its full configuration")
	var restored := LevelLayout.create_world(snapshot.layout)
	restored.auto_start = false
	test.add_child(restored)
	SessionSave.apply(restored, snapshot)
	restored.process_mode = Node.PROCESS_MODE_PAUSABLE
	var original_feast := world.registry.at(cell)
	var restored_feast := restored.registry.at(cell)
	test.get_tree().paused = true
	await test.get_tree().create_timer(0.8).timeout
	test.expect(is_instance_valid(original_feast) and is_instance_valid(restored_feast), "pausing gameplay also pauses original and restored feast lifetimes")
	test.get_tree().paused = false
	await test.get_tree().create_timer(0.5).timeout
	test.expect(not is_instance_valid(original_feast) and not is_instance_valid(restored_feast), "restoring a partially elapsed feast expires it after the remaining active time")
	var legacy := snapshot.duplicate(true)
	legacy.buildings[index].erase("lifetime_remaining")
	var legacy_world := LevelLayout.create_world(legacy.layout)
	legacy_world.auto_start = false
	test.add_child(legacy_world)
	SessionSave.apply(legacy_world, legacy)
	var legacy_feast := legacy_world.registry.at(cell)
	var timer: Variant = legacy_feast.get("lifetime_timer")
	test.expect(timer is Timer and timer.time_left > 9.0, "legacy version-one snapshots restart the authored temporary lifetime when remaining time was not saved")
	world.free()
	restored.free()
	legacy_world.free()
	await test.get_tree().process_frame

func _test_physical_lifetime(test: Node) -> void:
	var world := _world(test)
	var feast: SceneBuildOption = load("res://game/building/options/feast.tres").duplicate(true)
	feast.lifetime_seconds = 0.6
	world.build_controller.unlock_option(feast)
	var cell := Vector2i(3, 2)
	var queued := world.build_controller.try_build(feast, cell)
	var site: ConstructionSite = world.build_controller.construction.sites.back() if queued else null
	test.expect(queued and site != null and site.option == feast and site.cell == cell, "physical temporary construction initializes the reservation with its option and cell")
	if site == null or site.option == null:
		world.free()
		await test.get_tree().process_frame
		return
	test.expect(site.lifetime_timer == null and site.candidate.remaining_lifetime() == 0.0, "a temporary building reservation does not start the completed entity's lifetime")
	var snapshot := SessionSave.capture(world)
	var restored := LevelLayout.create_world(snapshot.layout)
	restored.auto_start = false
	test.add_child(restored)
	test.expect(SessionSave.apply(restored, snapshot), "an unfinished temporary building snapshot restores successfully")
	var restored_site: ConstructionSite = restored.build_controller.construction.at(cell)
	test.expect(restored_site != null and restored_site.option != null and restored_site.option.id == feast.id and restored_site.cell == cell, "restored temporary construction initializes the same reservation setup contract")
	if restored_site != null:
		test.expect(restored_site.lifetime_timer == null and restored_site.candidate.remaining_lifetime() == 0.0, "restoring an unfinished temporary building does not start its lifetime")
	for item in site.required: site.delivered[item.type.id] = item.amount
	site.crates.clear()
	site.progress = feast.construction_seconds
	test.expect(world.build_controller.finish_construction(site), "a supplied temporary construction site commissions its authored entity")
	var completed := world.registry.at(cell)
	test.expect(completed != null and not completed is ConstructionSite and completed.remaining_lifetime() > 0.0 and completed.remaining_lifetime() <= feast.lifetime_seconds, "commissioning starts the completed temporary entity's lifetime")
	await test.get_tree().create_timer(0.7).timeout
	test.expect(not is_instance_valid(completed), "a physically commissioned feast expires after its configured active lifetime")
	world.free()
	restored.free()
	await test.get_tree().process_frame

func _test_feast_currency(test: Node) -> void:
	var world := _world(test, true, true)
	var feast := world.tasks.deck.feast
	var star := world.tasks.deck.feast_reward.type
	var cell := Vector2i(3, 2)
	test.expect(not world.build_controller.try_build(feast, cell), "the feast is unavailable before its tier")
	var advanced: TaskSpec = world.tasks.slots.filter(world.tasks.is_advanced_order)[0]
	var variant: StringName = advanced.request_variants()[0].id
	test.expect(world.tasks.start_order(advanced.id, variant) == null, "advanced orders cannot start at tier one")
	for index in range(2):
		var basic := world.tasks.slots[0]
		world.build_controller.order_completed.emit(world.tasks.start_order(basic.id, basic.request_variants()[0].id))
		if index == 0:
			test.expect(world.tasks.level == 1 and world.tasks.closed == 1 and world.tasks.start_order(advanced.id, variant) == null,
				"finishing one basic order leaves tier two locked")
	test.expect(world.tasks.level == 2 and world.tasks.start_order(advanced.id, variant) != null,
		"finishing two basic orders opens tier two")
	var task := world.tasks.slots[0]
	test.expect(not world.tasks.replace_order(task), "replacement cannot debit an empty star balance")
	var queued := world.build_controller.try_build(feast, cell)
	test.expect(queued and world.inventory.quantity(star) == 0, "a standalone feast reserves a site without awarding currency")
	var snapshot := SessionSave.capture(world)
	var legacy := snapshot.duplicate(true)
	legacy.stock.amounts.erase(star.id)
	legacy.stock.main.erase(star.id)
	test.expect(SessionSave.is_valid_snapshot(legacy), "old snapshots without star stock start at zero")

	var restored := LevelLayout.create_world(snapshot.layout)
	restored.auto_start = false
	test.add_child(restored)
	test.expect(SessionSave.apply(restored, snapshot), "a standalone feast site can be restored")
	var site := restored.construction_service.at(cell)
	if site != null:
		for item in site.required:
			site.delivered[item.type.id] = item.amount
		site.crates.clear()
		site.progress = feast.construction_seconds
		test.expect(restored.build_controller.finish_construction(site), "the restored feast finishes through normal commissioning")
	test.expect(restored.inventory.quantity(star) == 1 and restored.tasks.slots[0] == task,
		"completing a restored feast gives one star and leaves the commission open")

	var completed := SessionSave.capture(restored)
	var reloaded := LevelLayout.create_world(completed.layout)
	reloaded.auto_start = false
	test.add_child(reloaded)
	test.expect(SessionSave.apply(reloaded, completed) and reloaded.inventory.quantity(star) == 1,
		"restoring a finished feast preserves its star without granting it twice")
	test.expect(reloaded.tasks.replace_order(task) and reloaded.tasks.slots[0] != task and reloaded.inventory.quantity(star) == 0,
		"buying a replacement swaps the offer and charges the star")
	var advanced_board: Array[TaskSpec] = reloaded.tasks.slots.filter(reloaded.tasks.is_advanced_order)
	reloaded.inventory.add(star, 1)
	test.expect(reloaded.tasks.replace_order(reloaded.tasks.slots[0]) and reloaded.inventory.quantity(star) == 0
		and reloaded.tasks.slots.filter(reloaded.tasks.is_advanced_order) == advanced_board,
		"later replacements remain available and leave the other board alone")
	reloaded.free()
	restored.free()
	world.free()
	await test.get_tree().process_frame
