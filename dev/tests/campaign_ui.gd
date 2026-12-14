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
