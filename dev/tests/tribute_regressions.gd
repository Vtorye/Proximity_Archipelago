extends RefCounted

func _world(test: Node, tribute := true) -> World:
	var tiles: Array = []
	for y in range(6):
		for x in range(10):
			tiles.append([x, y, 3, 0, 0, 0])
	var world := LevelLayout.create_world({"version": 1, "tiles": tiles, "endless": true,
		"objects": [[0, 2, "build/base_nest"], [0, 1, "Food"]]})
	world.auto_start = false
	if tribute:
		world.match_controller.configure_tribute(world.voyage_rules, world.day_night_cycle)
	test.add_child(world)
	world.start()
	return world

func run(test: Node) -> void:
	var world := _world(test)
	var controller := world.match_controller
	var rules := world.voyage_rules.duplicate() as VoyageRules
	rules.tribute_amounts = [2, 1]
	test.expect(not rules.valid_tribute_schedule(), "a descending tribute schedule is invalid")
	var crown := world.inventory.type_by_id(&"royal")
	world.inventory.add(crown, 7)
	controller.add_time(50)
	controller.reduce_time(1000)
	world.day_night_cycle.advance_time(899)
	test.expect(controller.is_active() and controller.time_remaining == 0 and controller.tribute_balance() == 7
		and controller.tribute_due_day == 4 and controller.tribute_amount == 2, "three full days precede payment")
	var before := SessionSave.capture(world)
	test.expect(SessionSave.is_valid_snapshot(before), "a pre-payment snapshot can be loaded")
	var broken := before.duplicate(true)
	broken.tribute.due_day = broken.day_number
	test.expect(not SessionSave.is_valid_snapshot(broken, world), "a missed payment cannot be replayed as a valid save")
	broken = before.duplicate(true)
	broken.layout.queen_timer = true
	test.expect(not SessionSave.is_valid_snapshot(broken, world), "a save cannot enable both countdown and tribute")
	world.day_night_cycle.advance_time(1)
	test.expect(controller.tribute_balance() == 5 and controller.tributes_paid == 1
		and controller.tribute_due_day == 7 and controller.tribute_amount == 6, "one debit advances both price and date")
	var after := SessionSave.capture(world)
	var restored := _world(test)
	var saved := restored.match_controller
	test.expect(SessionSave.apply(restored, after) and saved.tribute_balance() == 5
		and saved.tributes_paid == 1 and saved.tribute_due_day == 7, "loading on collection morning never debits twice")
	var losses: Array[MatchSummary] = []
	saved.completed.connect(func(summary: MatchSummary): losses.append(summary))
	restored.day_night_cycle.advance_time(1250)
	test.expect(restored.day_night_cycle.day_number == 7 and restored.day_night_cycle.capture_time() == 0,
		"fast-forward stops at the failed payment")
	test.expect(losses.size() == 1 and losses[0].reason == &"unpaid_tribute" and losses[0].tribute_due_day == 7
		and losses[0].tribute_balance == 5 and losses[0].tribute_amount == 6 and saved.tribute_balance() == 5,
		"short payment ends the match without a partial debit")
	restored.free()
	restored = _world(test)
	before.tribute.amount = 3
	test.expect(SessionSave.apply(restored, before), "an earlier announced price remains valid")
	restored.day_night_cycle.advance_time(1)
	test.expect(restored.match_controller.tribute_balance() == 4 and restored.match_controller.tribute_amount == 6,
		"the locked price survives loading, then the current table takes effect")
	restored.free()
	world.inventory.add(crown, 200)
	for amount in [6, 10, 12, 15, 18, 21, 24, 24]:
		var balance := controller.tribute_balance()
		world.day_night_cycle.advance_time(900)
		test.expect(controller.tribute_balance() == balance - amount, "scheduled tribute of %d crowns" % amount)
	world.voyage.complete_departure()
	var next := world.voyage.travel(0)
	restored = _world(test)
	restored.voyage.apply(next.journey)
	test.expect(next.queen_tribute and restored.match_controller.tribute_due_day == 4
		and restored.match_controller.tributes_paid == 9 and restored.match_controller.tribute_amount == 24,
		"travel gives three fresh days while preserving the announced tribute")
	world.free()
	restored.free()
	var legacy := _world(test, false)
	var old := SessionSave.capture(legacy)
	test.expect(old.layout.queen_timer and not old.has("tribute") and SessionSave.is_valid_snapshot(old),
		"old countdown saves still work without a tribute record")
	legacy.free()
	_check_shortfall(test)

func _check_shortfall(test: Node) -> void:
	var world := _world(test)
	var crown := world.inventory.type_by_id(&"royal")
	world.inventory.add(crown, 2)
	var outcomes: Array[MatchSummary] = []
	world.match_controller.completed.connect(func(summary: MatchSummary): outcomes.append(summary))
	var woodcutters: ProgressionUnlock
	for upgrade in world.progression.available_upgrades():
		if upgrade.id == &"woodcutters":
			woodcutters = upgrade
	var hint := world.progression.tribute_preview(world.progression.purchase_price(woodcutters))
	test.expect(hint.contains("\n") and world.progression.try_buy(woodcutters),
		"a purchase leaving the treasury short warns without blocking the purchase")
	world.day_night_cycle.advance_time(900)
	test.expect(outcomes.size() == 1 and outcomes[0].reason == &"unpaid_tribute"
		and world.match_controller.tribute_balance() == 1, "one crown on day four is insufficient and remains unspent")
	world.free()
	world = _world(test)
	outcomes.clear()
	world.match_controller.completed.connect(func(summary: MatchSummary): outcomes.append(summary))
	var effigy := preload("res://game/campaign/tributes/wayside_effigy.tres")
	var building := effigy.scene.instantiate() as Building
	building.option = effigy
	building.royal_order = true
	world.tribute_effects.destroyed(building)
	test.expect(outcomes.size() == 1 and outcomes[0].reason == &"unpaid_commission",
		"an unpaid destruction penalty remains distinct from a missed dawn payment")
	building.free()
	world.free()
