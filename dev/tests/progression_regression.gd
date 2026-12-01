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
	var mill := rules.upgrades[2]
	var ship := rules.upgrades[3]
	var start_royal := inventory.quantity(royal)
	_check_legacy_save(world, hut, ship, royal)
	_expect(not world.progression.try_buy(mill) and inventory.quantity(royal) == start_royal, "Unmet dependency must not debit the purchase")
	_expect(not world.progression.try_buy(ship), "Ship must require funds")
	inventory.add(royal, 10)
	_expect(world.progression.try_buy(hut) and world.progression.try_buy(mill), "Buying the hut must make the mill purchasable")
	_expect(not world.progression.try_buy(mill) and inventory.quantity(royal) == start_royal + 7, "Repeat purchases must not charge again")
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

	_expect(not world.build_controller.options.has(ship.option) and world.progression.try_buy(ship), "The ship must unlock by purchase")
	_expect(not world.progression.capture_state(true).has(str(ship.id)) and world.progression.capture_state(true).has(str(mill.id)), "Only production purchases must travel")
	world.free()
	restored.free()
	_check_match_ui(false)
	_check_match_ui(true)
	await get_tree().process_frame
	print("PROGRESSION FAILURES ", _failures)
	get_tree().quit(0 if _failures == 0 else 1)

func _check_legacy_save(world: World, hut: ProgressionUnlock, ship: ProgressionUnlock, royal: ResourceType) -> void:
	var legacy := SessionSave.capture(world)
	legacy.erase("upgrades")
	legacy.stock.amounts.erase(&"planks")
	legacy.stock.main.erase(&"planks")
	legacy.options.append(str(hut.option.id))
	legacy.options.append(str(ship.option.id))
	var restored := LevelLayout.create_world(legacy.layout)
	restored.auto_start = false
	add_child(restored)
	_expect(SessionSave.apply(restored, legacy), "Old snapshots must load without planks or purchase IDs")
	_expect(restored.progression.has_purchase(hut) and restored.progression.has_purchase(ship), "Previously unlocked buildings must remain available")
	_expect(restored.inventory.quantity(royal) == world.inventory.quantity(royal), "Migration must not spend any regalia")
	restored.free()

func _check_match_ui(endless: bool) -> void:
	var screen := preload("res://game/match/match.tscn").instantiate()
	screen.payload = {"endless": endless}
	add_child(screen)
	screen.world.match_controller.start(screen.world.inventory)
	screen._select_section(&"build")
	_expect(not screen._construction.controls.has(&"quarry"), "The first construction palette hides locked upgrades")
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
	_expect(panel.cards.get_child_count() == (3 if endless else 4), "Only voyage offers the ship blueprint")
	requests.button_pressed = true
	_expect(not panel.visible and not upgrades.button_pressed, "Switching back to requests closes upgrades")
	upgrades.button_pressed = true
	var quarry: ProgressionCard = panel.cards.get_child(1)
	_expect(quarry.purchase.disabled, "The purchase button tracks funds")
	var royal := screen.world.inventory.type_by_id(&"royal") as ResourceType
	screen.world.inventory.add(royal, 1)
	_expect(not quarry.purchase.disabled, "The purchase button becomes available when funded")
	quarry.purchase.pressed.emit()
	screen._select_section(&"build")
	_expect(screen._construction.controls.has(&"quarry"), "Reopening an existing palette shows the newly purchased upgrade")
	if endless:
		var blueprint: ProgressionUnlock = screen.world.progression.rules.upgrades.back()
		screen.world.inventory.add(royal, 10)
		_expect(not screen.world.progression.try_buy(blueprint), "Endless cannot buy the voyage-only blueprint")
		var snapshot := SessionSave.capture(screen.world)
		_expect(SessionSave.is_valid_snapshot(snapshot), "An endless snapshot accepts purchases")
		var restored := LevelLayout.create_world(snapshot.layout)
		restored.auto_start = false
		restored.endless = true
		add_child(restored)
		_expect(SessionSave.apply(restored, snapshot) and restored.progression.has_purchase(restored.progression.rules.upgrades[1]), "Endless restores the purchased quarry")
		restored.free()
	screen.free()
