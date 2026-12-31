extends "res://dev/tests/ui_runner.gd"
## Exercise both clock boundaries through the running match and real HUD controls.

func _run() -> void:
	seed(20261025)
	get_viewport().add_child(BOOT.instantiate())
	await _wait_for_screen()
	AppSettings.language = "ru"
	AppSettings.apply()
	open_fixed_match(true, true)
	await _wait_for_screen()
	screen = Router._current
	var cycle: DayNightCycle = screen.world.day_night_cycle
	var calendar: Label = screen.hud.get_node("%Calendar")
	expect(calendar.is_visible_in_tree() and calendar.text == "День 1 · Утро", "day is visible alongside both timers")
	await capture("morning")
	await click(screen.hud.controls[&"pause"])
	var paused_at := cycle.capture_time()
	await click(screen.hud.get_node("%SpeedFastest"))
	expect(get_tree().paused and cycle.capture_time() == paused_at and Engine.time_scale == 4.0, "changing speed on pause leaves the calendar frozen")
	await click(screen.hud.controls[&"pause"])
	await cycle.night_started
	expect(calendar.text == "День 1 · Ночь", "a running match crosses into night")
	await capture("night")
	await cycle.calendar_changed
	expect(calendar.text == "День 1 · Под утро", "predawn still belongs to the first day")
	await cycle.day_started
	expect(calendar.text == "День 2 · Утро", "one dawn advances the date exactly once")
	await capture("day-two")
	await click(screen.hud.controls[&"pause"])
	AppSettings.text_size = AppSettings.TYPOGRAPHY.minimum_sizes.size() - 1
	AppSettings.apply()
	await frames(8)
	expect(get_viewport().get_visible_rect().encloses(screen.hud.get_node("%Top").get_global_rect()), "large HUD stays on screen")
	expect(calendar.get_line_count() == 1 and screen.hud.get_node("%WaveTimer").get_line_count() == 1,
		"large calendar and wave each fit on one line")
	await capture("large")
	AppSettings.language = "en"
	AppSettings.apply()
	await frames(5)
	expect(calendar.text == "Day 2 · Morning", "the calendar follows language changes")
	Router.restart_current()
	await _wait_for_screen()
	screen = Router._current
	expect(screen.world.day_night_cycle.day_number == 1, "restarting the map resets the day")
	Router.goto(&"main_menu")
	await _wait_for_screen()
	_finish()

func _wait_for_screen() -> void:
	await frames(2)
	while Router.is_navigating():
		await get_tree().process_frame
	await frames(5)
