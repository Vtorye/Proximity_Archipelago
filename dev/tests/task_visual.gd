extends "res://dev/tests/ui_runner.gd"
## Placement/reward UI uses immediate construction to isolate progression from delivery timing.
## build_delivery_visual verifies the separate material delivery and assembly pipeline.
func _run() -> void:
	seed(20261031)
	AppSettings.reset_defaults()
	get_viewport().add_child(load("res://game/application/boot.tscn").instantiate())
	await frames(40)
	open_fixed_match()
	await frames(40)
	screen = Router._current
	use_immediate_construction_fixture(screen.world)
	# Keep the real service attached for snapshots; bypass it only during Apply.
	screen.world.build_controller.construction = screen.world.construction_service
	var tasks: TaskDirector = screen.world.tasks
	expect(tasks != null and tasks.slots.size() == 3, "three task cards replace the fixed objective")
	await _show_tasks()
	var requests: Node = screen.hud.task_panel.get_node("%Requests")
	expect(requests.get_child_count() == 3, "the board renders all three authored requests")
	for request: TaskRequest in requests.get_children():
		expect(request._offers.size() == request.task.variants.size(), "each request exposes its authored placement variants")
	_check_task_bounds()
	await capture("01-three-requests", 30)
	var stable_button: Button = requests.get_child(0)._offers[0].placement
	screen.world.inventory.add(screen.world.inventory.type_by_id(&"wood"), 1)
	screen.world.match_controller.time_changed.emit(179)
	await frames(4)
	expect(is_instance_valid(stable_button), "inventory and timer updates preserve the button being clicked")
	var before: float = screen.world.match_controller.time_remaining
	var royal: ResourceType = screen.world.inventory.type_by_id(&"royal")
	var quantity: int = screen.world.inventory.quantity(royal)
	# Freeze only the countdown while checking the exact authored time reward.
	screen.world.match_controller.countdown_suspended = true
	var completed: TaskBuildOrder = await action(false)
	screen.world.match_controller.countdown_suspended = false
	expect(completed != null and is_equal_approx(screen.world.match_controller.time_remaining, before + completed.time_reward())
		and tasks.closed == 1 and screen.world.inventory.quantity(royal) > quantity,
		"committing the requested building grants its authored time and rare-resource rewards")
	expect(screen.world.build_controller.options.has(load("res://game/colony/workplaces/sawmill.tres")), "a completed request unlocks its authored resource facility")
	await capture("02-time-and-rare-reward", 30)
	await action(true)
	await capture("03-cancelled-uncommitted-request", 30)
	# Controlled progression stock only; production balance and request definitions stay unchanged.
	for type in screen.world.inventory.registered_types(): screen.world.inventory.add(type, 1000)
	await frames(5)
	await _finish_stage(0)
	expect(tasks.level == 2, "completing the first pool and choosing a reward advances the colony")
	await capture("04-level-two-and-road-unlock", 30)
	await key(KEY_B)
	var editor: ConstructionMenu = screen._construction
	expect(editor.controls.has(&"road_plus") and not editor.controls.has(&"road") and editor.controls.has(&"canteen"), "palette replaces the ordinary road with its upgrade and offers the rare-resource canteen")
	await choose_building(editor, &"road_plus")
	await click_at(cell_point(Vector2i(27, 24)))
	await choose_building(editor, &"canteen")
	await click_at(cell_point(Vector2i(28, 24)))
	expect(editor.draft.size() == 2, "the upgraded road and feeding point share one funded plan")
	await capture("05-reward-buildings-in-plan", 30)
	await _apply_plan(editor)
	expect(screen.world.registry.at(Vector2i(28, 24)) is Canteen, "rare resources buy another working feeding point")
	expect(screen.world.route_service.entry_cost(Vector2i(27, 24)) < 0.35, "unlocked road changes actual travel time")
	await _finish_stage(1)
	expect(tasks.level == 3 and is_equal_approx(screen.world.prices.multiplier(), tasks.deck.discount_reward_factor), "choosing the second-stage reward discounts construction")
	await capture("06-level-three-discount", 30)
	var speed: float = screen.world.population.agents()[0].speed
	await _finish_stage(2)
	expect(tasks.level == 4 and is_equal_approx(screen.world.population.agents()[0].speed, speed * tasks.deck.speed_reward_factor), "choosing the speed reward improves ants as the final stage repeats")
	await capture("07-speed-upgrade-and-repeat", 30)
	await _check_resource_facilities()
	await click(screen.hud.controls[&"settings"])
	await click(Router.top_overlay().controls[&"settings"])
	await click(Router.top_overlay().controls[&"text_size_plus"])
	await click(Router.top_overlay().controls[&"done"])
	await click(Router.top_overlay().controls[&"resume"])
	await _show_tasks()
	await capture("08-task-panel-scale-100", 30)
	_check_task_text()
	_check_task_bounds()
	await key(KEY_N)
	await key(KEY_N)
	expect(screen.navigation_overlay.reference_speed > speed, "navigation display reflects the speed upgrade")
	await action(false)
	expect(tasks.closed == 1, "task placement remains usable in the navigation explanation mode")
	await _show_tasks()
	_check_task_bounds()
	# Offer and explanation windows are independently collapsible. Close the strip
	# after placement so the full explanation stays readable at maximum text size.
	await click(screen.hud.task_panel.get_node("%Category"))
	expect(not screen.hud.task_panel.get_node("%TaskStrip").visible,
		"the task category closes its offers while navigation remains active")
	await frames(90)
	for bounds in screen.hud.task_panel.visible_bounds():
		if screen.hud._toast.is_visible_in_tree():
			expect(not bounds.intersects(screen.hud._toast.get_global_rect()), "task windows leave the navigation hint unobstructed at full scale")
		if screen.hud.navigation_panel.is_visible_in_tree():
			expect(not screen.hud.navigation_panel.get_global_rect().intersects(bounds), "priority explanation and task offers remain separate at full scale")
	if screen.hud.navigation_panel.is_visible_in_tree():
		expect(get_viewport().get_visible_rect().encloses(screen.hud.navigation_panel.get_global_rect()), "priority explanation fits the viewport")
	await capture("09-navigation-and-task-actions", 30)
	await key(KEY_N)
	screen.world.match_controller._process(100000.0)
	await frames(8)
	expect(Router.top_overlay().payload.development_level == 4, "result reports the reached colony level")
	await capture("10-task-expiry-result", 30)
	load("res://dev/tests/pixel_font_checks.gd").verify(self, Router.top_overlay())
	await click(Router.top_overlay().controls[&"main"])
	await frames(40)
	AppSettings.reset_defaults()
	_finish()

func _show_tasks() -> void:
	var panel: TaskPanel = screen.hud.task_panel
	if not panel.is_visible_in_tree():
		await click(screen.hud.controls[&"tasks"])
	var category: Button = panel.get_node("%Category")
	if not category.button_pressed:
		await click(category)
	await frames(4)

func _check_task_bounds() -> void:
	var area: Rect2 = get_viewport().get_visible_rect()
	for bounds in screen.hud.task_panel.visible_bounds():
		expect(area.encloses(bounds), "each visible task window fits the viewport")

func _stock() -> Dictionary[StringName, int]:
	var quantities: Dictionary[StringName, int] = {}
	for type in screen.world.inventory.registered_types():
		quantities[type.id] = screen.world.inventory.quantity(type)
	return quantities

func _check_task_text() -> void:
	var typography: UiTypography = AppSettings.TYPOGRAPHY
	var minimum := AppSettings.minimum_text_size()
	var allowed: Array[int] = [maxi(minimum, typography.caption_size), maxi(minimum, typography.compact_button_size),
		maxi(minimum, typography.body_size), maxi(minimum, typography.heading_size)]
	for item in screen.hud.find_children("*", "Control", true, false):
		var control: Control = item
		if not control.is_visible_in_tree() or not (control is Label or control is Button): continue
		var pixels := control.get_theme_font_size(&"font_size")
		# The authored information and fold icons deliberately use 10px/9px symbols.
		var symbol: bool = control is Button and ((control.text == "i" and pixels == 10) or (control.text == "−" and pixels == 9))
		expect((pixels in allowed or symbol) and control.get_theme_font(&"font") == ColonyStyle.THEME.default_font
			and control.get_global_transform().get_scale().is_equal_approx(Vector2.ONE),
			"task text uses the selected pixel font and unscaled theme sizes or authored symbols")

func _apply_plan(menu: ConstructionMenu) -> void:
	var controller: BuildController = screen.world.build_controller
	var service := controller.construction
	controller.construction = null
	await click(menu.controls[&"apply"])
	controller.construction = service

func action(cancel: bool) -> TaskBuildOrder:
	await _show_tasks()
	var offer: TaskOffer
	for request: TaskRequest in screen.hud.task_panel.get_node("%Requests").get_children():
		for candidate: TaskOffer in request._offers:
			if candidate.order.variant.id == &"build" and not candidate.placement.disabled:
				offer = candidate
				break
		if offer != null: break
	expect(offer != null, "a current task placement offer is available")
	if offer == null: return null
	var order := offer.order
	var previous_closed: int = screen.world.tasks.closed
	var units: Node = screen.world.units
	var previous_mode := units.process_mode
	units.process_mode = Node.PROCESS_MODE_DISABLED
	var stock := _stock()
	await click(offer.placement)
	var menu: ConstructionMenu = screen._construction
	expect(menu != null and menu.order.task == order.task and menu.order.variant == order.variant,
		"the offer selects its task and variant for construction")
	expect(screen.world.tasks.closed == previous_closed and _stock() == stock,
		"previewing a task does not pay costs or grant rewards")
	# Close the offer strip to expose the map; selection remains active.
	await click(screen.hud.task_panel.get_node("%Category"))
	var cell := _placement_cell(order)
	await click_at(cell_point(cell))
	expect(menu.draft.size() == 1 and menu.draft.budget_check().allowed(), "a task offer creates a funded placement draft through map input")
	if cancel:
		await click(menu.controls[&"cancel"])
		expect(screen.world.tasks.closed == previous_closed and screen.world.tasks.slots.has(order.task)
			and screen.world.tasks.placed_order(order.task) == null and _stock() == stock,
			"cancelling an uncommitted plan preserves the request and all resources without rewards")
	else:
		await _apply_plan(menu)
		expect(screen.world.registry.at(cell) != null and not screen.world.registry.at(cell) is ConstructionSite
			and screen.world.tasks.closed == previous_closed + 1,
			"the committed requested building completes exactly one task")
	units.process_mode = previous_mode
	return order

func _placement_cell(order: TaskBuildOrder) -> Vector2i:
	var cells: Array[Vector2i] = screen.world.map.get_used_cells()
	cells.sort_custom(func(a: Vector2i, b: Vector2i): return a.distance_squared_to(Vector2i(26, 22)) < b.distance_squared_to(Vector2i(26, 22)))
	var area: Rect2 = get_viewport().get_visible_rect().grow(-8.0)
	var obstacles: Array[Rect2] = screen.hud.build_obstacles()
	obstacles.append_array(screen._construction.visible_bounds())
	var removed: Array[Building] = []
	for cell in cells:
		# Keep the later road/canteen demonstration cells available.
		if cell in [Vector2i(27, 24), Vector2i(28, 24)]: continue
		var point := cell_point(cell)
		if not area.has_point(point): continue
		var blocked := false
		for bounds in obstacles:
			if bounds.has_point(point):
				blocked = true
				break
		if not blocked and screen.world.build_controller.placement_check(order.variant.building, cell, removed, order).allowed():
			return cell
	expect(false, "the selected task has a visible legal map placement")
	return Vector2i(26, 22)

func _finish_stage(reward_index: int) -> void:
	var tasks: TaskDirector = screen.world.tasks
	var previous_level := tasks.level
	for index in range(tasks.stage().tasks.size()):
		if tasks.pending_reward: break
		await action(false)
	await frames(4)
	expect(tasks.pending_reward and screen.campaign_panel.is_visible_in_tree() and get_tree().paused,
		"completing the pool pauses for an explicit stage reward")
	await click(screen.campaign_panel.controls[reward_index])
	expect(tasks.level == previous_level + 1 and not tasks.pending_reward and not get_tree().paused,
		"the chosen reward advances to a playable next stage")

func _check_resource_facilities() -> void:
	var world: World = screen.world
	world.units.process_mode = Node.PROCESS_MODE_DISABLED
	var targets: Dictionary[StringName, Workplace] = {}
	for source in world.registry.workplaces():
		if source.recipe != null or source.output == null: continue
		match source.output.id:
			&"wood": targets[&"sawmill"] = source
			&"stone": targets[&"quarry"] = source
			&"food": targets[&"farm"] = source
	var timber := targets[&"sawmill"]
	var stone := targets[&"quarry"]
	var berries := targets[&"farm"]
	var slots: int = stone.work_slots
	# Current requests unlock the sawmill. Independently unlock the other authored
	# facilities here so their placement/exhaustion mechanics retain UI coverage.
	for id in [&"quarry", &"farm"]:
		world.build_controller.unlock_option(load("res://game/colony/workplaces/%s.tres" % id))
	await key(KEY_B)
	var menu: ConstructionMenu = screen._construction
	for id in targets:
		expect(menu.controls.has(id), "the available resource facility appears in construction")
		await choose_building(menu, id)
		await click_at(cell_point(targets[id].cell))
	expect(menu.draft.size() == 3, "all three facilities can be planned on existing resource cells")
	await capture("07a-resource-facilities-plan", 30)
	await _apply_plan(menu)
	expect(stone.improvement != null and stone.work_slots == slots + 2 and timber.improvement != null and berries.improvement != null, "applying the plan installs all facilities and increases their worker slots")
	await click_at(cell_point(stone.cell))
	await capture("07b-quarry-workplace-info", 30)
	# Release the progression fixture's surplus: workers correctly refuse new
	# harvests while their home storage is full. Return goods to authored stock.
	var surplus: Array[ResourceAmount] = []
	for entry in world.get_starting_resources():
		if entry.type.id == WorldInventory.CURRENCY_ID: continue
		var amount := world.inventory.quantity(entry.type) - entry.amount
		if amount > 0:
			var excess := ResourceAmount.new()
			excess.type = entry.type
			excess.amount = amount
			surplus.append(excess)
	expect(world.inventory.try_spend_all(surplus, false, true), "the harvest fixture releases surplus stock so workers have storage space")
	stone.finite_supply = true
	stone.remaining_supply = 2
	var worker: AntAgent = world.population.agents()[0]
	worker.work.release()
	worker.transport.discard()
	stone.take_output(1000000)
	# Hold the final produced batch at the source while inspecting/removing its
	# facility. Current sources retire only after their last pending load is taken.
	expect(stone.reserve_worker(worker) and stone.complete_work_period(worker, worker.work_time, true),
		"a finite harvest produces its remaining batch without discarding goods")
	stone.release_worker(worker)
	screen.hud.navigation_panel.refresh()
	expect(stone.remaining_supply == 0 and stone.pending_output_amount() == 2
		and screen.hud.navigation_panel._detail.get_parsed_text().contains(tr("ui.source.remaining") % 0),
		"finite resource exhaustion appears in the workplace inspector while cargo awaits pickup")
	await capture("07c-exhausted-quarry", 30)
	await key(KEY_B)
	menu = screen._construction
	await click(menu.controls[&"demolish"])
	await click_at(cell_point(stone.cell))
	await _apply_plan(menu)
	expect(world.registry.at(stone.cell) == stone and stone.improvement == null and stone.remaining_supply == 0
		and stone.pending_output_amount() == 2, "demolishing the quarry preserves its exhausted source and waiting goods")
	expect(not (stone.get_node("Sprite") as Sprite2D).visible, "removing the facility leaves no raw resource image on an exhausted tile")
	await capture("07d-facility-demolished-source-kept", 30)
	stone.remaining_supply = 1
	stone.take_output(1000000)
	expect((stone.get_node("Sprite") as Sprite2D).visible, "a replenished resource is visible before its last harvest")
	screen.hud.navigation_panel.refresh()
	await capture("07e-last-visible-resource", 30)
	worker.work.release()
	worker.transport.discard()
	var stone_cell: Vector2i = stone.cell
	worker.global_position = world.route_service.cell_to_world(stone.cell)
	worker.needs.eat()
	worker._decide()
	for frame in range(150):
		if not is_instance_valid(stone): break
		worker._physics_process(1.0 / 30.0)
		await frames(1)
	expect(not is_instance_valid(stone) and world.registry.at(stone_cell) == null
		and WorldInventory.cargo_size(worker.transport.cargo) == 1,
		"the last pickup retires the depleted source and leaves its exact cargo with the worker")
	screen.hud.navigation_panel.refresh()
	await capture("07f-depleted-resource-disappeared", 30)
	world.units.process_mode = Node.PROCESS_MODE_INHERIT
