extends "res://dev/tests/task_visual.gd"
## Use real request placement and delivery. Skip idle days, then let the clock cross each due dawn.

func _run() -> void:
	seed(20261031)
	AppSettings.reset_defaults()
	get_viewport().add_child(BOOT.instantiate())
	await frames(40)
	AppSettings.language = "ru"
	AppSettings.apply()
	await click(Router._current.controls[&"play"])
	await click(Router._current.get_node("%Add"))
	var mode: OptionButton = Router._current.get_node("%Mode")
	mode.select(1)
	mode.item_selected.emit(1)
	await frames(5)
	await click(Router._current.get_node("%TributeOption"))
	await capture("setup")
	await click(Router._current.get_node("%Start"))
	await frames(40)
	screen = Router._current
	expect(screen.world.match_controller.tribute_enabled and not screen.world.match_controller.countdown_enabled,
		"the tribute option starts a calendar match")
	var cycle: DayNightCycle = screen.world.day_night_cycle
	var controller: MatchController = screen.world.match_controller
	var bill: Button = screen.hud.get_node("%Tribute")
	expect(bill.text.contains("0/2") and bill.tooltip_text.contains("7"), "today's balance and following date are visible")
	await click(bill)
	expect(screen.hud.task_panel.get_node("%TaskStrip").is_visible_in_tree(), "tribute opens the request board")
	await capture("requests")
	await action(false)
	expect(controller.tribute_balance() == 2 and controller.time_remaining == 0, "one request pays the first bill")
	var panel: TaskPanel = screen.hud.task_panel
	await click(panel.get_node("%Upgrades"))
	var tree: SkillTreeView = panel.get_node("%ProgressionPanel").skill_tree
	var card := tree.get_skill_icon(&"woodcutters")
	expect(card.tooltip_text.contains("Не хватает корон: 1") and not card.disabled,
		"an affordable blueprint warns about the shortfall without disabling the purchase")
	await click(bill)
	expect(panel.get_node("%TaskStrip").is_visible_in_tree(), "the tribute link switches from upgrades to orders")
	await click(panel.get_node("%Category"))
	cycle.advance_time(600.0 - cycle.capture_time())
	await frames(4)
	expect(bill.text.contains("через 1 день") and bill.text.contains("2/2"), "last day warning shows sufficient funds")
	await capture("tomorrow")
	cycle.restore_time(299.5, 3)
	await frames(25)
	expect(controller.tributes_paid == 1 and bill.text.contains("0/6"), "first collection announces the next bill")
	await capture("paid")
	cycle.advance_time(600.0 - cycle.capture_time())
	await frames(4)
	await capture("short")
	cycle.restore_time(299.5, 6)
	await frames(30)
	var result := Router.top_overlay()
	expect(result != null and controller.is_finished(), "unpaid tribute opens the result screen")
	await capture("loss")
	if result != null:
		await click(result.controls[&"again"])
		await frames(45)
		screen = Router._current
		expect(screen.world.day_night_cycle.day_number == 6 and screen.world.match_controller.tribute_due_day == 7
			and screen.world.match_controller.tribute_amount == 6, "retry restores the morning before collection")
		await capture("retry")
	Router.goto(&"main_menu")
	await frames(45)
	_finish()

func _apply_plan(menu: ConstructionMenu) -> void:
	var completed: int = screen.world.tasks.completed_count
	await click(menu.controls[&"apply"])
	screen.world.units.process_mode = Node.PROCESS_MODE_INHERIT
	await click(screen.hud.get_node("%SpeedFastest"))
	for frame in range(2400):
		if screen.world.tasks.completed_count > completed:
			break
		await get_tree().process_frame
	await click(screen.hud.get_node("%SpeedNormal"))
