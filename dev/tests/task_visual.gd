extends "res://dev/tests/ui_runner.gd"
## Placement/reward UI uses immediate construction to isolate progression from delivery timing.
## build_delivery_visual verifies the separate material delivery and assembly pipeline.
func _run() -> void:
	seed(20261031)
	AppSettings.reset_defaults()
	get_viewport().add_child(load("res://game/application/boot.tscn").instantiate())
	await frames(40)
	await click(Router._current.controls[&"play"])
	await click(Router._current.get_node("%Add"))
	var mode: OptionButton = Router._current.get_node("%Mode")
	mode.select(1)
	mode.item_selected.emit(1)
	await click(Router._current.get_node("%Start"))
	await frames(40)
	var opened: World = Router._current.world
	expect(opened.ready_for_play and opened.endless and opened.tasks.deck == opened.endless_task_deck,
		"the main menu starts endless mode with the shared tribute deck")
	var opening_task: TaskSpec = opened.tasks.slots[0]
	var untimed_order := TaskBuildOrder.new(opening_task, opening_task.request_variants()[0])
	expect(not opened.match_controller.countdown_enabled and opened.tasks.time_reward(untimed_order) == 0.0,
		"endless mode without the countdown offers no time reward")
	screen = Router._current
	await key(KEY_B)
	var opening_menu: ConstructionMenu = screen._construction
	opening_menu.toggle_picker()
	await frames(3)
	expect(opening_menu.category_buttons[ConstructionMenu.FEAST_CATEGORY].disabled,
		"the feast is locked in the initial construction picker")
	await capture("00-feast-locked", 1)
	open_fixed_match(false, true)
	await frames(40)
	screen = Router._current
	use_immediate_construction_fixture(screen.world)
	# Keep the real service attached for snapshots; bypass it only during Apply.
	screen.world.build_controller.construction = screen.world.construction_service
	await _check_endless_draft()
	var tasks: TaskDirector = screen.world.tasks
	expect(tasks != null and tasks.slots.size() == 4 and not tasks.can_build_feast(), "endless starts with two commissions on each board and a locked feast")
	await _show_tasks()
	var requests: Node = screen.hud.task_panel.get_node("%Requests")
	expect(requests.get_child_count() == 2, "Requests I renders both basic commissions")
	for request: TaskRequest in requests.get_children():
		expect(request._offers.size() == 1 and not request.has_node("%Refusal"), "the request only offers its commissioned building")
	_check_task_bounds()
	await capture("01-first-endless-request", 30)
	var advanced_tab: Button = screen.hud.task_panel.get_node("%AdvancedRequests")
	expect(advanced_tab.disabled, "Requests II starts locked")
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
		and tasks.level == 1 and tasks.closed == 1 and screen.world.inventory.quantity(royal) > quantity,
		"committing the requested building grants its authored time and rare-resource rewards")
	expect(advanced_tab.disabled and not tasks.can_build_feast(), "one basic commission leaves Requests II and feasts locked")
	await action(false, true)
	expect(tasks.level == 2 and tasks.closed == 0 and not advanced_tab.disabled, "finishing two basic commissions opens Requests II")
	await _show_tasks()
	await click(advanced_tab)
	expect(requests.get_child_count() == 2 and tasks.is_advanced_order(requests.get_child(0).task),
		"Requests II renders the advanced commissions independently")
	await capture("01b-advanced-endless-requests", 30)
	expect(not screen.world.build_controller.options.has(load("res://game/colony/workplaces/sawmill.tres")), "earning regalia leaves the purchase to the player")
	await capture("02-time-and-rare-reward", 30)
	# Controlled progression stock only; production balance and request definitions stay unchanged.
	for type in screen.world.inventory.registered_types():
		if type != tasks.deck.feast_reward.type:
			screen.world.inventory.add(type, 1000)
	await frames(5)
	await action(true)
	await capture("03-cancelled-uncommitted-request", 30)
	await _check_feast()
	await _show_tasks()
	var panel: TaskPanel = screen.hud.task_panel
	expect(panel.get_node("%Heading").tooltip_text.is_empty(), "the next commission tier leaves production purchases in the tree")
	await click(panel.get_node("%Upgrades"))
	var upgrades: ProgressionPanel = panel.get_node("%ProgressionPanel")
	var tree := upgrades.skill_tree
	expect(upgrades.is_visible_in_tree() and tree.get_skill_icon(&"ship").is_visible_in_tree(),
		"endless shows the tree with the ship blueprint")
	_check_task_bounds()
	await capture("04-endless-upgrades", 30)
	await click(tree.get_skill_icon(&"woodcutters"))
	await click(tree.get_skill_icon(&"quarry"))
	await key(KEY_B)
	var editor: ConstructionMenu = screen._construction
	expect(editor.controls.has(&"road") and editor.controls.has(&"canteen"), "ordinary construction remains available")
	await choose_building(editor, &"road")
	await click_at(cell_point(Vector2i(27, 24)))
	await choose_building(editor, &"canteen")
	await click_at(cell_point(Vector2i(28, 24)))
	expect(editor.draft.size() == 2, "the road and feeding point share one funded plan")
	await capture("05-reward-buildings-in-plan", 30)
	await _apply_plan(editor)
	expect(screen.world.registry.at(Vector2i(28, 24)) is Canteen, "rare resources buy another working feeding point")
	var mill: BuildOption = load("res://game/colony/workplaces/plank_sawmill.tres")
	var stonecutter: BuildOption = load("res://game/colony/workplaces/stonecutter.tres")
	var controller: BuildController = screen.world.build_controller
	expect(not controller.options.has(mill) and not controller.options.has(stonecutter), "processing blueprints can be purchased early")
	var before_tier_three: int = screen.world.inventory.quantity(royal)
	await _finish_stage()
	expect(not controller.options.has(mill) and not controller.options.has(stonecutter)
		and screen.world.inventory.quantity(royal) == before_tier_three + 4,
		"tier three pays crowns and leaves both processing blueprints available for purchase")
	await _show_tasks()
	if not panel.get_node("%Upgrades").button_pressed:
		await click(panel.get_node("%Upgrades"))
	await click(tree.get_skill_icon(&"plank_sawmill"))
	await click(tree.get_skill_icon(&"stonecutter"))
	expect(controller.options.has(mill) and controller.options.has(stonecutter), "both processing blueprints can be bought in the tree")
	await _finish_stage()
	expect(tasks.level == 4, "orders continue as the final stage repeats")
	await _show_tasks()
	await capture("07-repeating-orders", 30)
	await _check_resource_facilities()
	AppSettings.text_size += 1
	AppSettings.apply()
	await _show_tasks()
	await capture("08-task-panel-scale-100", 30)
	_check_task_text()
	_check_task_bounds()
	await key(KEY_N)
	await key(KEY_N)
	await action(false, true)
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
		var symbol: bool = (control is Label and control.name == &"Handle" and control.text.is_empty() and pixels == 9) \
			or (control is Button and ((control.text == "i" and pixels == 10)
			or (control.text in ["+", "−"] and pixels == 9)
			or (control.name in [&"ZoomIn", &"ZoomOut"] and control.text in ["+", "-"] and pixels == 12)))
		expect((pixels in allowed or symbol) and control.get_theme_font(&"font") == ColonyStyle.THEME.default_font
			and control.get_global_transform().get_scale().is_equal_approx(Vector2.ONE),
			"%s uses the selected pixel font and unscaled theme sizes or authored symbols (%d px)" % [control.name, pixels])

func _apply_plan(menu: ConstructionMenu) -> void:
	var controller: BuildController = screen.world.build_controller
	var service := controller.construction
	controller.construction = null
	await click(menu.controls[&"apply"])
	controller.construction = service

func action(cancel: bool, fund_order := false) -> TaskBuildOrder:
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
	var previous_completed: int = screen.world.tasks.completed_count
	var units: Node = screen.world.units
	var previous_mode := units.process_mode
	units.process_mode = Node.PROCESS_MODE_DISABLED
	if fund_order:
		# The resource exhaustion test returns stock to starting quantities.
		var inventory: WorldInventory = screen.world.inventory
		for cost in screen.world.build_controller.price(order.variant.building):
			var missing: int = cost.amount - inventory.available(cost.type)
			if missing > 0:
				inventory.add(cost.type, missing)
	var stock := _stock()
	await click(offer.placement)
	var menu: ConstructionMenu = screen._construction
	expect(menu != null and menu.order.task == order.task and menu.order.variant == order.variant,
		"the offer selects its task and variant for construction")
	expect(screen.world.tasks.closed == previous_closed and _stock() == stock,
		"previewing a task does not pay costs or grant rewards")
	# Close the offer strip to expose the map; selection remains active.
	await click(screen.hud.task_panel.get_node("%Category"))
	var cell := _placement_cell(order.variant.building, order)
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
			and screen.world.tasks.completed_count == previous_completed + 1,
			"the committed requested building completes exactly one task")
	units.process_mode = previous_mode
	return order

func _placement_cell(option: BuildOption, order: TaskBuildOrder = null) -> Vector2i:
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
		if not blocked and screen.world.build_controller.placement_check(option, cell, removed, order).allowed():
			return cell
	expect(false, "the selected task has a visible legal map placement")
	return Vector2i(26, 22)

func _finish_stage() -> void:
	var tasks: TaskDirector = screen.world.tasks
	var previous_level := tasks.level
	for index in range(tasks.required_completions() - tasks.closed):
		await action(false)
	expect(tasks.level == previous_level + 1 and not tasks.pending_reward and not get_tree().paused,
		"completing the pool advances without a mandatory purchase")

func _check_feast() -> void:
	await _show_tasks()
	var tasks: TaskDirector = screen.world.tasks
	expect(tasks.slots.size() == 4, "both commission boards remain populated after unlocking feasts")
	if tasks.slots.size() < 2:
		return
	var original := tasks.slots[0]
	var first := TaskBuildOrder.new(original, original.request_variants()[0])
	var second := TaskBuildOrder.new(tasks.slots[1], tasks.slots[1].request_variants()[0])
	expect(ResourceAmount.pack(first.variant.building.costs) != ResourceAmount.pack(second.variant.building.costs)
		and first.time_reward() == second.time_reward()
		and first.resources()[0].amount == second.resources()[0].amount, "different commissions give equal rewards")
	var requests: HBoxContainer = screen.hud.task_panel.get_node("%Requests")
	expect(requests.get_child(0).get_node("%ReplaceOrder").disabled, "the replacement button requires stars")
	var stock: WorldInventory = screen.world.inventory
	var star := tasks.deck.feast_reward.type
	expect(screen.hud.stock_chips.has(star.id), "the HUD displays stars alongside regalia")
	await key(KEY_B)
	var menu: ConstructionMenu = screen._construction
	menu.toggle_picker()
	await frames(3)
	var category := menu.category_buttons[ConstructionMenu.FEAST_CATEGORY]
	expect(category.visible and not category.disabled, "the feast opens in construction at the second endless tier")
	await click(category)
	await click(menu.controls[tasks.deck.feast.id])
	var cell := _placement_cell(tasks.deck.feast)
	var crowns := stock.type_by_id(&"royal")
	var balance := stock.quantity(crowns)
	await click_at(cell_point(cell))
	expect(menu.draft.size() == 1 and menu.order == null and stock.quantity(star) == 0,
		"drafting a feast is independent of commissions and gives no star")
	await capture("03b-endless-feast-construction", 1)
	await _apply_plan(menu)
	expect(stock.quantity(star) == 1 and tasks.slots[0] == original, "completing a feast grants one star and keeps the order")
	await _show_tasks()
	var replace: Button = requests.get_child(0).get_node("%ReplaceOrder")
	expect(not replace.disabled and replace.icon == star.icon, "the card shows the star price and enables replacement")
	await click(replace)
	expect(stock.quantity(star) == 0 and stock.quantity(crowns) == balance and tasks.skipped_count == 1
		and tasks.closed == 0 and tasks.completed_count == 2 and not tasks.slots.has(original)
		and not tasks.is_advanced_order(tasks.slots[0]),
		"one star replaces the selected order without completion credit")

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
	# The farm is a fixture to retain placement coverage for this older facility.
	world.build_controller.unlock_option(load("res://game/colony/workplaces/farm.tres"))
	await key(KEY_B)
	var menu: ConstructionMenu = screen._construction
	for id in targets:
		expect(menu.controls.has(id), "the available resource facility appears in construction")
		await choose_building(menu, id)
		_center_map_on(targets[id].cell)
		await click_at(cell_point(targets[id].cell))
	expect(menu.draft.size() == 3, "all three facilities can be planned on existing resource cells")
	await capture("07a-resource-facilities-plan", 30)
	await _apply_plan(menu)
	expect(stone.improvement != null and stone.work_slots == slots + 2 and timber.improvement != null and berries.improvement != null, "applying the plan installs all facilities and increases their worker slots")
	_center_map_on(stone.cell)
	await click_at(cell_point(stone.cell))
	await capture("07b-quarry-workplace-info", 30)
	# Release the progression fixture's surplus: workers correctly refuse new
	# harvests while their home storage is full. Return goods to authored stock.
	var surplus: Array[ResourceAmount] = []
	for entry in world.get_starting_resources():
		if entry.type.is_currency: continue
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
	await choose_demolition(menu)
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

func _center_map_on(cell: Vector2i) -> void:
	screen.camera.position = screen.world.route_service.cell_to_world(cell)
	screen.camera.force_update_scroll()

func _check_endless_draft() -> void:
	var camera: WorldCamera = screen.camera
	var previous_position := camera.position
	camera.position = Vector2(400, 464)
	camera.force_update_scroll()
	await key(KEY_B)
	var menu: ConstructionMenu = screen._construction
	await choose_building(menu, &"road")
	await click_at(cell_point(Vector2i(23, 28)))
	expect(menu.draft.size() == 1, "endless mode drafts one path tile")
	await key(KEY_ESCAPE)
	await key(KEY_ENTER)
	await click_at(cell_point(screen.world.logistics.main_nest.cell))
	expect(not menu.is_editing() and menu.draft.size() == 1 and is_instance_valid(screen.nest_popup), "Esc restores nest inspection and Enter leaves the endless draft intact")
	await capture("00-endless-saved-draft", 1)
	await key(KEY_ESCAPE)
	await key(KEY_B)
	await click(menu.controls[&"cancel"])
	camera.position = previous_position
	camera.force_update_scroll()
