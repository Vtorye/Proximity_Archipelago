extends Node

var _failures := 0

func _ready() -> void:
	call_deferred("_check")

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)

func _step_until(ant: AntAgent, condition: Callable) -> void:
	for step in range(1200):
		if condition.call():
			return
		ant._physics_process(1.0 / 60.0)

func _check() -> void:
	var world := LevelLayout.DEFAULT_WORLD.instantiate() as World
	world.auto_start = false
	add_child(world)
	world.match_controller.start(world.inventory)
	if world.progression == null:
		_expect(false, "Voyage world must have independent progression")
		world.free()
		get_tree().quit(1)
		return

	var rules := world.voyage_rules
	var inventory := world.inventory
	var royal := inventory.type_by_id(&"royal")
	var wood := inventory.type_by_id(&"wood")
	var planks := inventory.type_by_id(&"planks")
	var hut := rules.upgrades[0]
	var quarry := rules.upgrades[1]
	var mill := rules.upgrades[2]
	var trail := rules.upgrades[3]
	var ship := rules.upgrades.back() as ProgressionUnlock
	var start_royal := inventory.quantity(royal)
	_check_previous_ship_save(world, ship, royal)
	_check_previous_trail_save(world, trail, royal)
	_check_legacy_save(world, hut, ship, royal)
	_expect(not world.progression.try_buy(mill) and inventory.quantity(royal) == start_royal, "Unmet dependency must not debit the purchase")
	inventory.add(royal, 10)
	_expect(not world.progression.try_buy(ship) and inventory.quantity(royal) == start_royal + 10,
		"Ship cannot be bought with neither prerequisite even when funded")
	_expect(world.progression.try_buy(hut) and world.progression.try_buy(mill), "Buying the hut must make the mill purchasable")
	_expect(not world.progression.try_buy(mill) and inventory.quantity(royal) == start_royal + 7, "Repeat purchases must not charge again")
	_expect(not world.progression.try_buy(ship) and inventory.quantity(royal) == start_royal + 7,
		"The mill alone cannot unlock the ship")
	_expect(not world.tasks.plank_order_offered, "A purchase alone must not offer the plank order")

	world.build_controller.construction = null
	var home := world.logistics.main_nest
	var cell := Vector2i(27, 24)
	_expect(world.build_controller.try_build(mill.option, cell), "Purchased mill must place through the build controller")
	var sawmill := world.registry.at(cell) as Workplace
	if sawmill == null:
		world.free()
		get_tree().quit(1)
		return
	world.route_service.rebuild(world.registry.blocked_cells())
	_expect(world.tasks.plank_order_offered and not world.tasks.can_deliver_planks(), "Completed mill offers the plank order")
	_expect(inventory.available(wood) > 0 and not sawmill.can_run_recipe(), "Wood in the nest must not enable sawmill work")
	var worker := home.residents.filter(func(ant: AntAgent) -> bool: return ant.role == AntAgent.Role.WORKER)[0] as AntAgent
	var empty_plan := world.planner.plan_work(worker, home, worker.needs, worker.speed, worker.work_time, worker._meal)
	_expect(empty_plan == null or empty_plan.workplace != sawmill, "Workers must never be assigned to an empty mill")
	worker.work.release()
	if empty_plan != null and empty_plan.workplace != null:
		empty_plan.workplace.release_worker(worker)
	var courier := home.residents.filter(func(ant: AntAgent) -> bool: return ant.role == AntAgent.Role.CARRIER)[0] as AntAgent
	courier._decide()
	_step_until(courier, func() -> bool: return sawmill.local_quantity(wood) >= 2)
	_expect(sawmill.can_run_recipe() and sawmill.local_quantity(wood) >= 2, "A courier must deliver the wood to the building")
	var before := sawmill.local_quantity(wood)
	_expect(sawmill.reserve_worker(worker) and sawmill.begin_work(worker), "A worker must be able to start at the stocked sawmill")
	worker.work.workplace = sawmill
	worker.work.plan = WorkPlan.new()
	worker.work.plan.work_seconds = worker.work_time
	worker._timer = 0.0
	worker.work.tick(0.0)
	_expect(sawmill.local_quantity(wood) == before - 2 and worker.transport.cargo.is_empty(), "Production spends only local wood and assigns no cargo to the worker")
	_expect(sawmill.pending_output_amount() == 1 and inventory.quantity(planks) == 0, "Planks must wait at the sawmill until collected")
	sawmill.release_worker(worker)
	courier._decide()
	_step_until(courier, func() -> bool: return inventory.quantity(planks) == 1)
	_expect(inventory.quantity(planks) == 1 and sawmill.pending_output_amount() == 0, "A courier must deliver the planks to a warehouse")

	var snapshot := SessionSave.capture(world)
	_expect(SessionSave.is_valid_snapshot(snapshot), "The sawmill and its local stock must produce a valid save")
	var restored := LevelLayout.create_world(snapshot.layout)
	restored.auto_start = false
	add_child(restored)
	_expect(SessionSave.apply(restored, snapshot), "The save must restore in a fresh world")
	var restored_mill := restored.registry.at(cell) as Workplace
	_expect(restored.progression.has_purchase(mill) and restored_mill != null and restored_mill.local_quantity(wood) == sawmill.local_quantity(wood), "Restore must preserve purchase and local ingredients")
	restored.inventory.add(planks, 3)
	_expect(restored.tasks.deliver_planks() and restored.inventory.quantity(planks) == 0 and not restored.tasks.deliver_planks(), "The plank order must pay and consume goods once")

	_expect(world.progression.try_buy(quarry), "The quarry is an independent branch")
	var ship_price := ship.cost[0].amount
	var available := inventory.quantity(royal)
	inventory.try_spend_all(_regalia_cost(royal, available))
	_expect(not world.progression.try_buy(ship), "The ship still requires funds once both dependencies are purchased")
	inventory.add(royal, ship_price)
	_expect(not world.build_controller.options.has(ship.option) and world.progression.try_buy(ship), "The ship must unlock by purchase")
	_expect(inventory.quantity(royal) == 0 and not world.progression.try_buy(ship), "The ship is charged exactly once")
	var travelling := world.progression.capture_state(true)
	_expect(not travelling.has(str(ship.id)) and travelling.has(str(mill.id)) and travelling.has(str(quarry.id)),
		"Only production purchases must travel")
	world.free()
	restored.free()
	await _check_stonecutter()
	_check_match_ui(false)
	_check_match_ui(true)
	await get_tree().process_frame
	print("PROGRESSION FAILURES ", _failures)
	get_tree().quit(0 if _failures == 0 else 1)

func _regalia_cost(royal: ResourceType, quantity: int) -> Array[ResourceAmount]:
	var amount := ResourceAmount.new()
	amount.type = royal
	amount.amount = quantity
	return [amount]

func _check_stonecutter() -> void:
	var world := LevelLayout.DEFAULT_WORLD.instantiate() as World
	world.auto_start = false
	add_child(world)
	world.match_controller.start(world.inventory)
	var inventory := world.inventory
	var royal := inventory.type_by_id(&"royal")
	var stone := inventory.type_by_id(&"stone")
	var polished := inventory.type_by_id(&"polished_stone")
	var quarry := world.voyage_rules.upgrades[1]
	var unlock: ProgressionUnlock
	for upgrade in world.progression.available_upgrades():
		if upgrade.id == &"stonecutter": unlock = upgrade
	inventory.add(royal, 10)
	_expect(polished != null and not world.progression.try_buy(unlock), "Stonecutter needs the quarry even with enough funds")
	_expect(world.progression.try_buy(quarry) and world.progression.try_buy(unlock), "Quarry makes the stonecutter available")
	world.build_controller.construction = null
	var cell := Vector2i(27, 24)
	_expect(unlock != null and world.build_controller.try_build(unlock.option, cell), "The unlocked stonecutter can be placed")
	var stonecutter := world.registry.at(cell) as Workplace
	if stonecutter == null:
		world.free()
		return
	var home := world.logistics.main_nest
	var courier := home.residents.filter(func(ant: AntAgent) -> bool: return ant.role == AntAgent.Role.CARRIER)[0] as AntAgent
	courier._decide()
	_step_until(courier, func() -> bool: return stonecutter.can_run_recipe())
	var raw_before := stonecutter.local_quantity(stone)
	_expect(raw_before >= 2, "A courier supplies raw stone to the stonecutter")
	var worker := home.residents.filter(func(ant: AntAgent) -> bool: return ant.role == AntAgent.Role.WORKER)[0] as AntAgent
	_expect(stonecutter.reserve_worker(worker) and stonecutter.begin_work(worker) and stonecutter.complete_cycle(worker),
		"A worker runs the stonecutter's authored recipe")
	stonecutter.release_worker(worker)
	_expect(stonecutter.local_quantity(stone) == raw_before - 2 and stonecutter.pending_output_amount() == 1,
		"Each cycle turns two raw stones into one product awaiting collection")
	courier._decide()
	_step_until(courier, func() -> bool: return inventory.quantity(polished) == 1)
	_expect(inventory.quantity(polished) == 1 and stonecutter.pending_output_amount() == 0,
		"A courier delivers polished stone to the colony stock")
	var gate_option: SceneBuildOption = load("res://game/combat/defenses/gate.tres")
	var gate_cell := cell + Vector2i.LEFT
	_expect(world.build_controller.try_build(gate_option, gate_cell), "Gate can be added to a progression island")
	var gate := world.registry.at(gate_cell) as Gate
	_expect(gate != null and world.build_controller.toggle_gate(gate), "Gate opens before saving")
	var snapshot := SessionSave.capture(world)
	var restored := LevelLayout.create_world(snapshot.layout)
	restored.auto_start = false
	add_child(restored)
	_expect(SessionSave.apply(restored, snapshot), "The stonecutter and an open gate survive a save round trip")
	var restored_gate := restored.registry.at(gate_cell) as Gate
	_expect(restored_gate != null and restored_gate.is_open() and restored.route_service.walkable(gate_cell),
		"The restored open gate preserves the route through its cell")
	_expect(restored.progression.has_purchase(unlock) and restored.inventory.quantity(polished) == 1,
		"The restored stock and stonecutter purchase are preserved")
	restored.free()
	world.free()
	await _check_gate_input(snapshot, gate_cell)

func _check_gate_input(snapshot: Dictionary, cell: Vector2i) -> void:
	var screen := preload("res://game/match/match.tscn").instantiate()
	screen.payload = {"snapshot": snapshot}
	add_child(screen)
	screen.on_focus()
	var gate := screen.world.registry.at(cell) as Gate
	if gate == null:
		_expect(false, "Loaded match contains the gate to click")
		screen.free()
		return
	screen.camera.global_position = gate.global_position
	screen.camera.force_update_scroll()
	await get_tree().process_frame
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = gate.get_global_transform_with_canvas().origin
	for should_open in [false, true]:
		click.pressed = true
		get_viewport().push_input(click, true)
		click.pressed = false
		get_viewport().push_input(click, true)
		_expect(gate.is_open() == should_open and screen.world.route_service.walkable(cell) == should_open,
			"Each left click on the gate switches its appearance and passability")
	screen.free()

func _check_previous_ship_save(world: World, ship: ProgressionUnlock, royal: ResourceType) -> void:
	var previous := SessionSave.capture(world)
	previous.upgrades.append(str(ship.id))
	previous.options.append(str(ship.option.id))
	var restored := LevelLayout.create_world(previous.layout)
	restored.auto_start = false
	add_child(restored)
	_expect(SessionSave.apply(restored, previous), "An existing purchased blueprint loads without the new prerequisites")
	_expect(restored.progression.capture_state() == ["ship"] and restored.build_controller.options.has(ship.option),
		"Restoring an existing blueprint does not grant, buy, or require its predecessors")
	_expect(restored.inventory.quantity(royal) == world.inventory.quantity(royal), "Restoring a blueprint does not charge again")
	restored.free()

func _check_previous_trail_save(world: World, trail: ProgressionUnlock, royal: ResourceType) -> void:
	var previous := SessionSave.capture(world)
	var road_slot: int = previous.options.find(str(trail.replaces.id))
	previous.options[road_slot] = str(trail.option.id)
	var restored := LevelLayout.create_world(previous.layout)
	restored.auto_start = false
	add_child(restored)
	_expect(SessionSave.apply(restored, previous) and restored.progression.has_purchase(trail),
		"A fast trail unlocked in an older save is recognized without a purchase ID")
	_expect(restored.build_controller.options[road_slot] == trail.option
		and restored.inventory.quantity(royal) == world.inventory.quantity(royal),
		"Restoring an existing trail keeps its palette slot and does not charge again")
	restored.free()

func _check_legacy_save(world: World, hut: ProgressionUnlock, ship: ProgressionUnlock, royal: ResourceType) -> void:
	var legacy := SessionSave.capture(world)
	legacy.erase("upgrades")
	legacy.stock.amounts.erase(&"planks")
	legacy.stock.main.erase(&"planks")
	legacy.stock.amounts.erase(&"polished_stone")
	legacy.stock.main.erase(&"polished_stone")
	legacy.options.erase("gate")
	legacy.options.append(str(hut.option.id))
	legacy.options.append(str(ship.option.id))
	var restored := LevelLayout.create_world(legacy.layout)
	restored.auto_start = false
	add_child(restored)
	_expect(SessionSave.apply(restored, legacy), "Old snapshots must load without planks or purchase IDs")
	_expect(restored.progression.has_purchase(hut) and restored.progression.has_purchase(ship), "Previously unlocked buildings must remain available")
	_expect(restored.inventory.type_by_id(&"polished_stone") != null and restored.inventory.capture_stock().amounts[&"polished_stone"] == 0
		and restored.build_controller.options.any(func(option: BuildOption) -> bool: return option.id == &"gate"),
		"Old saves start with empty polished stone stock and gates in the palette")
	_expect(restored.inventory.quantity(royal) == world.inventory.quantity(royal), "Migration must not spend any regalia")
	restored.free()

func _check_match_ui(endless: bool) -> void:
	var screen := preload("res://game/match/match.tscn").instantiate()
	screen.payload = {"endless": endless}
	add_child(screen)
	_expect(screen.world.scattered_islands == endless, "Fresh procedural Endless matches default to scattered islands")
	screen.world.match_controller.start(screen.world.inventory)
	screen._select_section(&"build")
	_expect(not screen._construction.controls.has(&"quarry"), "The first construction palette hides locked upgrades")
	_expect(screen._construction.controls.has(&"road") and not screen._construction.controls.has(&"road_plus"),
		"The ordinary road is available before the trail purchase")
	var tab: Button = screen.hud.controls[&"tasks"]
	tab.pressed.emit()
	_expect(not screen.hud.has_node("%ProgressionTab") and screen.hud.task_panel.visible, "One toolbar button opens the progression section")
	var upgrades := screen.hud.task_panel.get_node_or_null("%Upgrades") as BaseButton
	if upgrades == null or screen.world.progression == null:
		_expect(false, "The progression section contains upgrades in both modes")
		screen.free()
		return
	var requests: BaseButton = screen.hud.task_panel.get_node("%Category")
	requests.button_pressed = true
	upgrades.button_pressed = true
	var panel: ProgressionPanel = screen.hud.task_panel.get_node("%ProgressionPanel")
	_expect(upgrades.visible and panel.visible and not requests.button_pressed, "Upgrades are a subtab alongside requests")
	var tree := panel.skill_tree
	var blueprint := tree.get_skill_icon(&"ship")
	_expect(blueprint != null and blueprint.is_visible_in_tree() and screen.world.voyage != null,
		"The ship blueprint and voyage are available in both modes")
	requests.button_pressed = true
	_expect(not panel.visible and not upgrades.button_pressed, "Switching back to requests closes upgrades")
	upgrades.button_pressed = true
	var quarry := tree.get_skill_icon(&"quarry")
	var fast_trail := tree.get_skill_icon(&"road_plus") as ConstructionCard
	_expect(fast_trail != null and fast_trail.is_visible_in_tree() and fast_trail.disabled,
		"The fast trail is visible and requires crowns")
	_expect(quarry.disabled, "Starting supplies cannot fund the quarry blueprint")
	var royal := screen.world.inventory.type_by_id(&"royal") as ResourceType
	if endless:
		var port := tree.get_skill_icon(&"port")
		_expect(port != null and port.is_visible_in_tree() and port.disabled, "Port appears in the starting Endless tree")
		if port != null:
			screen.world.inventory.add(royal, 1)
			_expect(not port.disabled, "First crown unlocks the port without prerequisites")
			port.pressed.emit()
			_expect(screen.world.progression.capture_state().has("port") and screen._construction.controls.has(&"port"), "Port enters construction palette on purchase")
	var details: BuildDetailsPanel = screen.hud.get_node("%TaskDetails")
	var info: Button = fast_trail.get_node("%Info")
	info.pressed.emit()
	_expect(details.visible and not info.disabled and not screen.world.progression.capture_state().has("road_plus"),
		"The construction info button opens the upgrade without buying it")
	requests.button_pressed = true
	_expect(not details.visible, "Leaving the upgrades tab closes its info window")
	upgrades.button_pressed = true
	screen.world.inventory.add(royal, 1)
	_expect(not quarry.disabled, "The purchase button becomes available when funded")
	quarry.pressed.emit()
	screen.world.inventory.add(royal, 1)
	var balance: int = screen.world.inventory.quantity(royal)
	fast_trail.pressed.emit()
	_expect(screen.world.progression.capture_state().has("road_plus") and fast_trail.disabled
		and screen.world.inventory.quantity(royal) == balance - 1, "The fast trail is bought once and can be paid for with crowns")
	screen.world.inventory.add(royal, 10)
	_expect(blueprint.disabled != endless, "The Endless ship blueprint is available without the production branches")
	tree.get_skill_icon(&"woodcutters").pressed.emit()
	tree.get_skill_icon(&"plank_sawmill").pressed.emit()
	_expect(not blueprint.disabled, "Production purchases leave the ship blueprint available")
	blueprint.pressed.emit()
	_expect(blueprint.disabled and screen.world.progression.capture_state().has("ship"),
		"Pressing the authored blueprint button buys it through progression")
	screen._hover_build_catalog()
	var menu: ConstructionMenu = screen._construction
	menu.category_buttons["ui.construction.category.production"].pressed.emit()
	var quarry_card: Button = menu.controls.get(&"quarry")
	_expect(quarry_card != null and quarry_card.is_visible_in_tree(),
		"The construction category picker shows the purchased quarry immediately")
	menu.category_buttons["ui.construction.category.terrain"].pressed.emit()
	var trail_card: Button = menu.controls.get(&"road_plus")
	_expect(trail_card != null and trail_card.is_visible_in_tree() and not menu.controls.has(&"road"),
		"The construction category picker shows the fast trail in place of the ordinary road")
	_expect(menu.category_buttons.has("ui.construction.category.voyage"),
		"The construction category picker adds the voyage category after buying the ship")
	if endless:
		_check_endless_voyage(screen.world)
	else:
		_check_figurines(screen, tree)
	screen.free()

func _check_figurines(screen, tree: SkillTreeView) -> void:
	var world: World = screen.world
	var speed := preload("res://game/campaign/speed_figurine_unlock.tres") as ProgressionUnlock
	var satiety := preload("res://game/campaign/satiety_figurine_unlock.tres") as ProgressionUnlock
	var royal := world.inventory.type_by_id(&"royal")
	world.inventory.add(royal, 10)
	for road in [&"road", &"road", &"road_plus", &"road_plus"]:
		world.prices.record(GameEvents.Kind.TERRAIN_CHANGED, road)
	world.prices.record(GameEvents.Kind.BUILDING_BUILT, &"apple_tree", 1)
	world.prices.record(GameEvents.Kind.BUILDING_BUILT, &"statue", 1)
	_expect(not world.progression.can_buy_construction(speed) and not world.build_controller.options.has(speed.option),
		"Completed roads alone do not open figurines")
	world.prices.record(GameEvents.Kind.BUILDING_BUILT, &"wayside_effigy", 1)
	_expect(world.progression.can_buy_construction(speed) and not world.progression.can_buy_construction(satiety),
		"Both road types and both queen monuments count, but satiety still requires a second bush")
	world.prices.record(GameEvents.Kind.BUILDING_BUILT, &"apple_tree", 1)
	var button := tree.get_skill_icon(&"satiety_figurine")
	var balance := world.inventory.quantity(royal)
	_expect(not button.disabled, "Completing the last requirement enables the figurine card")
	button.pressed.emit()
	_expect(screen._construction._selected == satiety.option and world.inventory.quantity(royal) == balance,
		"The Upgrades card selects the figurine for placement and charges on construction")

	var ant := world.population.agents()[0]
	var base_speed := ant.unloaded_speed
	var base_satiety := ant.needs.capacity
	ant.needs.consume(1.0, base_satiety * 0.4)
	var fullness := ant.needs.fraction()
	var cells: Array[Vector2i] = []
	for option in [speed.option, speed.option, satiety.option, satiety.option]:
		for cell in world.map.get_used_cells():
			if world.build_controller.try_build(option, cell):
				cells.append(cell)
				break
	_expect(cells.size() == 4 and world.inventory.quantity(royal) == balance - 6,
		"Both figurines can be built repeatedly and each type costs one then two regalia")
	if cells.size() != 4:
		return
	_expect(is_equal_approx(ant.unloaded_speed, base_speed * 1.2) and is_equal_approx(ant.needs.capacity, base_satiety * 1.2),
		"Two completed figurines of each type add twenty percent to the corresponding ant stat")
	_expect(is_equal_approx(ant.needs.fraction(), fullness), "Changing satiety capacity preserves fullness")

	var snapshot := SessionSave.capture(world)
	var restored := LevelLayout.create_world(snapshot.layout)
	_expect(restored != null, "The island layout resolves both figurine scenes")
	if restored == null:
		return
	restored.auto_start = false
	add_child(restored)
	_expect(SessionSave.apply(restored, snapshot), "Figurines and their construction conditions restore with the island")
	var resident := restored.population.agents()[0]
	_expect(is_equal_approx(resident.unloaded_speed, ant.unloaded_speed) and is_equal_approx(resident.needs.capacity, ant.needs.capacity),
		"Restoring a colony does not apply the figurine bonus twice")
	_expect(is_equal_approx(resident.needs.fraction(), fullness), "Restoring a colony preserves partial satiety")
	var new_resident := restored.population.restore_resident(resident.home, resident.role)
	_expect(new_resident != null and is_equal_approx(new_resident.needs.capacity, resident.needs.capacity)
		and is_equal_approx(new_resident.unloaded_speed, resident.unloaded_speed), "New residents receive both standing figurine bonuses")
	_expect(restored.build_controller.demolish_at(cells.back()) and is_equal_approx(resident.needs.capacity, base_satiety * 1.1),
		"Demolition removes the demolished figurine's bonus")
	_expect(restored.progression.can_buy_construction(satiety) and restored.progression.construction_price(satiety)[0].amount == 3,
		"Progress and construction prices survive saves and demolition")
	restored.free()

func _check_endless_voyage(world: World) -> void:
	_expect(world.tasks.deck == world.endless_task_deck and not world.tasks.can_build_feast(),
		"Endless starts with the tribute deck and a locked feast")
	_check_legacy_endless_orders(world)
	world.tasks.advance()
	_expect(world.tasks.can_build_feast(), "Endless unlocks feast construction at tier two")
	var snapshot := SessionSave.capture(world)
	_expect(SessionSave.is_valid_snapshot(snapshot), "Endless saves accept the blueprint and the voyage state")
	var legacy := snapshot.duplicate(true)
	legacy.erase("voyage")
	legacy.upgrades.erase("ship")
	legacy.options.erase("ship")
	_expect(SessionSave.is_valid_snapshot(legacy), "Endless saves from before voyages remain valid")
	var restored := LevelLayout.create_world(snapshot.layout)
	restored.auto_start = false
	restored.endless = true
	add_child(restored)
	_expect(SessionSave.apply(restored, snapshot) and restored.progression.capture_state() == world.progression.capture_state(),
		"Endless restores the ship and production purchases")
	_expect(restored.tasks.can_build_feast() and restored.build_controller.options.has(restored.tasks.deck.feast),
		"An endless save keeps the feast building option")
	restored.free()
	world.voyage.complete_departure()
	var departure := SessionSave.capture(world)
	_expect(departure.voyage.departed and SessionSave.is_valid_snapshot(departure), "Endless can save after departure")
	var next := world.voyage.travel(0)
	_expect(next.get("endless", false) and next.get("queen_tribute") == (world.match_controller.tribute_enabled or world.match_controller.countdown_enabled),
		"Sailing preserves endless mode and its countdown setting")
	_expect(not next.is_empty() and not next.journey.has("upgrades") and not next.journey.has("feast_permit"),
		"Sailing starts a new Endless progression tree and commission ladder")

func _check_legacy_endless_orders(world: World) -> void:
	var layout: Dictionary = SessionSave.capture(world).layout
	layout.erase("endless")
	var old := LevelLayout.create_world(layout)
	add_child(old)
	old.start()
	var task := old.tasks.slots[0] as TaskSpec
	var order := old.tasks.start_order(task.id, task.request_variants()[0].id)
	var origin := old.logistics.main_nest.cell
	for offset in [Vector2i(-3, 0), Vector2i(3, 0), Vector2i(0, -3), Vector2i(0, 3)]:
		if old.build_controller.try_build(order.variant.building, origin + offset, order):
			break
	var snapshot := SessionSave.capture(old)
	snapshot.layout["endless"] = true
	snapshot.tasks.erase("endless_tributes")
	snapshot.tasks.erase("feast_permit")
	old.free()
	_expect(snapshot.sites.size() == 1, "Legacy fixture has one paid statue order")
	var migrated := LevelLayout.create_world(snapshot.layout)
	if migrated == null:
		_expect(false, "Legacy endless terrain loads")
		return
	add_child(migrated)
	var loaded := SessionSave.apply(migrated, snapshot)
	var sites := migrated.construction_service.sites
	_expect(loaded and sites.size() == 1 and sites[0].order != null and sites[0].order.task.id == task.id,
		"An older endless save keeps its active statue commission")
	_expect(migrated.tasks.deck == world.endless_task_deck and migrated.tasks.slots.size() == 5,
		"An older endless save keeps the paid legacy offer alongside both new boards")
	migrated.free()
