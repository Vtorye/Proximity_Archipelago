extends "res://dev/tests/ui_runner.gd"
## Play through the actual construction and port menus on the bundled strait.

func _run() -> void:
	seed(20261228)
	get_viewport().add_child(BOOT.instantiate())
	await frames(35)
	Router.goto(&"match", LevelStore.load_level("builtin/strait"))
	await frames(45)
	screen = Router._current
	var world: World = screen.world
	var a := Vector2i(16, 12)
	var b := Vector2i(29, 12)
	await _build(a)
	Engine.time_scale = 6.0
	for tick in 900:
		if world.registry.at(a) is Port: break
		await frames(1)
	var port := world.registry.at(a) as Port
	expect(port != null, "logist builds the first port")
	if port != null:
		await click_at(cell_point(a))
		var menu := screen.nest_popup as NestMenu
		expect(menu != null and menu.port == port, "open port controls")
		if menu != null:
			var order := menu.controls[&"ship_order"]
			expect(order.is_visible_in_tree() and not order.disabled and menu.controls[&"buy_carrier"].is_visible_in_tree(), "empty port takes orders for both roles")
			await _snapshot("00-hiring")
			await click(order)
			expect(port.pending_ships == 1 and menu.controls[&"cancel_ship"].visible, "order ship without manual timber deliveries")
			await _snapshot("01-awaiting-timber")
			for tick in 1300:
				if not port.shipyard.is_stopped(): break
				await frames(1)
			expect(port.pending_ships == 0 and not port.shipyard.is_stopped(), "timber starts the shipyard")
			await click(order)
			expect(order.disabled and port.pending_ships == 1, "second ship fills the final slot")
			await _snapshot("01a-full")
			await click(menu.controls[&"cancel_ship"])
			expect(not order.disabled and port.pending_ships == 0 and not port.shipyard.is_stopped(), "cancel only the extra ship")
			await _snapshot("01b-building")
			for tick in 180:
				if port.shipyard.is_stopped(): break
				await frames(1)
			await click(menu.controls[&"fleet"])
			await _snapshot("02-fleet")
			await key(KEY_ESCAPE)
			await _build(b)
			await frames(45)
			await _snapshot("02b-ship")
			for tick in 1800:
				if world.registry.at(b) is Port: break
				await frames(1)
			expect(world.registry.at(b) is Port, "ship finishes second port")
			await _snapshot("03-strait")
			if world.registry.at(b) is Port:
				var remote := world.registry.at(b) as Port
				await click_at(cell_point(b))
				menu = screen.nest_popup as NestMenu
				if menu != null and menu.controls.has(&"residents"):
					expect(menu.port == remote and menu.controls[&"fleet"].visible, "one port menu for hiring and fleet")
					await click(menu.controls[&"residents"])
					await click(menu.controls[&"buy_carrier"])
					expect(remote.waiting_residents() == 1 and menu.controls[&"cancel_carrier"].visible, "book a bed before food arrives")
					await _snapshot("03b-waiting")
					for tick in 1400:
						if not remote.residents.is_empty(): break
						await frames(1)
					expect(remote.residents.size() == 1 and remote.residents[0].home == remote, "hire courier from the remote port")
					await _snapshot("04-couriers")
				else:
					expect(false, "port residents menu available")
	Engine.time_scale = 1.0
	Router.goto(&"main_menu")
	await frames(45)
	_finish()

func _snapshot(label: String) -> void:
	await frames(3)
	if DisplayServer.get_name() != "headless":
		await capture(label, 1)

func _build(cell: Vector2i) -> void:
	# Keep both shores in view even after the player camera has moved.
	screen.camera.set_level(1)
	screen.camera.position = screen.world.route_service.cell_to_world(Vector2i(22, 12))
	screen.camera.force_update_scroll()
	await frames(3)
	await key(KEY_B)
	var menu := screen._construction as ConstructionMenu
	await choose_building(menu, &"port")
	await click_at(cell_point(cell))
	expect(menu.draft.size() == 1 and menu.draft.budget_check().allowed(), "port plan at " + str(cell))
	await key(KEY_ENTER)
