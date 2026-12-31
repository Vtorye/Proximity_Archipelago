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
	var dial: TextureProgressBar = screen.hud.get_node("%DayDial")
	var canvas := get_viewport().get_visible_rect().size
	expect((dial.size / canvas).is_equal_approx(Vector2(28, 28) / Vector2(640, 360)),
		"the compact layout preserves the original physical dial size")
	expect((canvas / screen.camera.zoom).is_equal_approx(Vector2(320, 180)),
		"the initial 2x camera still frames the same area of the map")
	var wave: Label = screen.hud.get_node("%WaveTimer")
	var combat: CombatDirector = screen.world.combat
	var bill: Button = screen.hud.get_node("%Tribute")
	_check_calendar_layout()
	expect(bill.icon != null and bill.text.contains("через 3"), "the crown and full payment interval are visible")
	expect(calendar.is_visible_in_tree() and calendar.text == "День 1 · Утро"
		and screen.hud.get_node("%Tribute").is_visible_in_tree(), "day is visible alongside tribute and wave status")
	expect(wave.is_visible_in_tree() and wave.text == "Волна · ночь 2", "the first wave has a night instead of a countdown")
	await capture("morning")
	await click(screen.hud.controls[&"pause"])
	var paused_at := cycle.capture_time()
	var paused_dial := dial.ratio
	await click(screen.hud.get_node("%SpeedFastest"))
	expect(get_tree().paused and cycle.capture_time() == paused_at and Engine.time_scale == 4.0, "changing speed on pause leaves the calendar frozen")
	expect(dial.ratio == paused_dial, "the ring stays still while paused")
	await click(screen.hud.controls[&"pause"])
	while cycle.capture_time() < cycle.day_duration() / 4:
		await get_tree().process_frame
	expect(dial.ratio >= 0.24 and dial.ratio < 0.26 and dial.texture_over == dial.sun,
		"a quarter day fills six dots around the sun")
	await capture("quarter")
	await cycle.night_started
	expect(is_zero_approx(dial.ratio - 0.5) and dial.texture_over == dial.moon, "the clock is half full at nightfall")
	expect(calendar.text == "День 1 · Ночь", "a running match crosses into night")
	await capture("night")
	await cycle.calendar_changed
	expect(calendar.text == "День 1 · Под утро", "predawn still belongs to the first day")
	await capture("predawn")
	await cycle.day_started
	expect(is_zero_approx(dial.ratio) and dial.texture_over == dial.sun, "the clock resets at dawn")
	expect(calendar.text == "День 2 · Утро", "one dawn advances the date exactly once")
	expect(combat.spawner.number == 0 and wave.text == "Волна этой ночью", "the first day is safe and the raid warning appears at dawn")
	expect(bill.text.contains("через 2"), "the tribute countdown decreases at dawn")
	await capture("day-two")
	await click(screen.hud.controls[&"pause"])
	AppSettings.text_size = AppSettings.TYPOGRAPHY.minimum_sizes.size() - 1
	AppSettings.apply()
	await frames(8)
	_check_calendar_layout()
	expect(get_viewport().get_visible_rect().encloses(screen.hud.get_node("%Top").get_global_rect()), "large HUD stays on screen")
	expect(calendar.get_line_count() == 1 and screen.hud.get_node("%WaveTimer").get_line_count() == 1,
		"large calendar and wave each fit on one line")
	await capture("large")
	AppSettings.language = "en"
	AppSettings.apply()
	await frames(5)
	expect(calendar.text == "Day 2 · Morning", "the calendar follows language changes")
	expect(wave.text == "Wave tonight", "the raid warning follows language changes")
	AppSettings.reset_defaults()
	AppSettings.language = "ru"
	AppSettings.apply()
	await frames(5)
	await click(screen.hud.controls[&"pause"])
	await cycle.night_started
	expect(combat.spawner.number == 1 and combat.spiders.size() == 1 and wave.text == "Волна · ночь 5",
		"night two releases a single spider and announces night five")
	if not combat.spiders.is_empty():
		screen.camera.position = combat.spiders.front().global_position
		screen.camera.force_update_scroll()
	await frames(3)
	await capture("first-wave")
	var saved := SessionSave.capture(screen.world)
	expect(SessionSave.is_valid_snapshot(saved), "the live night raid can be saved")
	Router.restart_current()
	await _wait_for_screen()
	screen = Router._current
	expect(screen.world.day_night_cycle.day_number == 1, "restarting the map resets the day")
	Router.goto(&"match", {"snapshot": saved})
	await _wait_for_screen()
	screen = Router._current
	dial = screen.hud.get_node("%DayDial")
	expect(dial.texture_over == dial.moon and absf(dial.ratio - 0.5) < 0.02,
		"loading the raid restores the moon and the elapsed fraction of the day")
	expect(screen.world.combat.spiders.size() == 1 and screen.hud.get_node("%WaveTimer").text == "Волна · ночь 5",
		"loading during the wave preserves its spider and the following date")
	await capture("restored-night")
	# Check wide values on the last day of a late-game payment period.
	AppSettings.text_size = AppSettings.TYPOGRAPHY.minimum_sizes.size() - 1
	AppSettings.apply()
	screen.world.match_controller.tribute_amount = 24
	screen.world.match_controller.tribute_due_day = 25
	screen.world.combat.spawner.next_wave_day = 26
	screen.world.day_night_cycle.restore_time(250.0, 24)
	screen.world.inventory.add(screen.world.inventory.type_by_id(&"royal"), 123)
	await frames(8)
	_check_calendar_layout()
	expect(get_viewport().get_visible_rect().encloses(screen.hud.get_node("%Top").get_global_rect()),
		"the largest font fits late-game amounts and dates")
	await capture("late-game")
	AppSettings.reset_defaults()
	AppSettings.apply()
	Router.goto(&"main_menu")
	await _wait_for_screen()
	_finish()

func _wait_for_screen() -> void:
	await frames(2)
	while Router.is_navigating():
		await get_tree().process_frame
	await frames(5)

func _check_calendar_layout() -> void:
	var center := get_viewport().get_visible_rect().get_center().x
	var hud: MatchHud = screen.hud
	var date: Rect2 = hud.get_node("%DayDial").get_global_rect().merge(hud.get_node("%Calendar").get_global_rect())
	var bill: Rect2 = hud.get_node("%Tribute").get_global_rect()
	var wave: Rect2 = hud.get_node("%WaveTimer").get_global_rect()
	for row in [date, bill, wave]:
		expect(absf(row.get_center().x - center) <= 1.0, "each calendar row is centered on the screen")
	expect(date.end.y <= bill.position.y and bill.end.y <= wave.position.y, "clock, payment and raid occupy distinct rows")
	var status: Rect2 = hud.get_node("%MatchStatus").get_global_rect()
	expect(not status.intersects(hud.colony_summary.get_global_rect())
		and not status.intersects(hud.get_node("%MatchControls").get_global_rect()), "side panels leave the clock clear")
