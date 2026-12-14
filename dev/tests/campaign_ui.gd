extends "res://dev/tests/ui_runner.gd"
## Exercises the authored campaign through the normal Match and its controls.

var _slot: String

func _run() -> void:
	_slot = _output.path_join(SessionSave.new_path().get_file())
	get_viewport().add_child(BOOT.instantiate())
	await _navigation(&"main_menu")
	Router.goto(&"match", {"tutorial": true, "zero_tutorial": true, "skip_lessons": true, "save_path": _slot})
	await _navigation(&"match")
	screen = Router._current
	var world: World = screen.world
	expect(screen.chapter is ZeroChapter and world.voyage.authored, "new campaign opens the existing prologue")
	# The tutorial suite exercises the evacuation itself. This fixture starts at
	# the departure signal so it can also exercise both later victory routes.
	screen.story.finish()
	world.voyage.departure_manifest = {"wood": 30, "stone": 30}
	world.voyage.complete_departure()
	await frames()
	expect(screen.campaign_panel.controls.size() == 2, "campaign offers a single authored destination")
	await click(screen.campaign_panel.controls[0])
	await _navigation(&"match")
	screen = Router._current
	world = screen.world
	if not is_instance_valid(world.campaign_island):
		expect(false, "departure opens the supply island")
		get_tree().quit(1)
		return
	expect(world.campaign_island.number == 1 and not world.match_controller.countdown_enabled and world.combat == null, "supply island is peaceful")
	expect(not world.campaign_island.can_depart(world.campaign_island.left_cargo), "the colony must fund the selected cargo")
	await _capture_campaign("01-sheltered-bay")
	world.inventory.add(world.inventory.type_by_id(&"wood"), 20)
	await click(screen.island_objectives.get_node("%First"))
	await frames()
	expect(world.voyage.departure_manifest.get("wood") == 80, "the selected cargo is reserved for the next island")
	await click(screen.campaign_panel.controls[0])
	await _navigation(&"match")
	screen = Router._current
	world = screen.world
	expect(world.campaign_island.number == 2 and world.match_controller.countdown_enabled, "the second authored island starts the timer")
	expect(world.inventory.quantity(world.inventory.type_by_id(&"wood")) >= 175, "bonus cargo adds to the authored stock")
	expect(not SessionSave.read(SessionSave.island_checkpoint_path(_slot, 2)).is_empty(), "chapter checkpoint restores an authored island")
	await _capture_campaign("02-island-of-tributes")
	world.match_controller.reduce_time(world.match_controller.time_remaining + 1.0)
	await frames()
	expect(world.match_controller.is_finished(), "time expiry ends the current attempt")
	screen.retry_game()
	await _navigation(&"match")
	screen = Router._current
	world = screen.world
	expect(world.campaign_island.number == 2 and world.match_controller.time_remaining > 300.0, "retry restores the second island with its original deadline")
	await click(screen.hud.get_node("%TasksTab"))
	await click(screen.hud.task_panel.get_node("%Category"))
	await _capture_campaign("03-royal-demand-and-feast")
	var first := world.tasks.slots[0] as TaskSpec
	var refused := world.tasks.start_order(first.id, &"refuse")
	var crowns := world.inventory.type_by_id(&"royal")
	var before := world.inventory.quantity(crowns)
	expect(refused != null and _place(world, refused) != TileGrid.NO_CELL, "a feast can be placed for the visible demand")
	expect(world.tasks.skipped_count == 1 and world.tasks.closed == 0 and world.tasks.completed_count == 0, "the feast replaces the demand without tier credit")
	expect(world.inventory.quantity(crowns) == before - 1 and world.tasks.slots[0] != first, "refusal charges the displayed crowns and exposes a replacement")
	first = world.tasks.slots[0]
	var built := world.tasks.start_order(first.id, &"build")
	var cell := _place(world, built)
	expect(cell != TileGrid.NO_CELL, "the new commission begins physical construction")
	if cell == TileGrid.NO_CELL:
		get_tree().quit(1)
		return
	var scale := Engine.time_scale
	Engine.time_scale = 8.0
	for index in range(600):
		if world.tasks.level == 2 or not world.match_controller.is_active():
			break
		await frames(1)
	Engine.time_scale = scale
	expect(world.tasks.level == 2 and world.tasks.slots.size() == 2, "completing a commission opens the next authored tier")
	expect(world.build_controller.demolition_check(cell).code == PlacementCheck.Code.ROYAL_PROTECTED, "commissions are protected from player demolition")
	expect(world.build_controller.options.has(built.variant.building), "the completed tribute becomes available for free placement after promotion")
	await _capture_campaign("04-tribute-tier-two")
	print("CAMPAIGN CHECKS ", assertions, " FAILURES ", failures.size())
	get_tree().quit(0 if failures.is_empty() else 1)

func _navigation(key: StringName) -> void:
	for index in range(240):
		if is_instance_valid(Router._current) and Router._current_key == key and not Router.is_navigating():
			await frames(2)
			return
		await frames(1)
	expect(false, "the screen finishes navigation to " + str(key))

func _capture_campaign(label: String) -> void:
	if DisplayServer.get_name() != "headless":
		await capture(label, 3)

func _place(world: World, order: TaskBuildOrder) -> Vector2i:
	if order == null:
		return TileGrid.NO_CELL
	var origin := world.logistics.main_nest.cell
	for offset in [Vector2i(-3, 0), Vector2i(3, 0), Vector2i(0, -3), Vector2i(0, 3), Vector2i(3, 3)]:
		var cell: Vector2i = origin + offset
		if world.build_controller.try_build(order.variant.building, cell, order):
			return cell
	return TileGrid.NO_CELL
