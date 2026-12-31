extends RefCounted
## Reusable views own their authored controls and notify edits through signals.
func run(test: Node) -> void:
	var type: ResourceType = load("res://game/economy/stock/resource_types/wood.tres")
	var goal: Node = preload("res://game/match/hud/hud_resource_goal.tscn").instantiate()
	var icon: TextureRect = goal.get_node("Icon")
	var gauge: ProgressBar = goal.get_node("Progress")
	icon.name = "AuthoredIcon"
	gauge.name = "AuthoredGauge"
	test.add_child(goal)
	var goal_contract: bool = goal.has_method("configure") and goal.has_method("set_amount")
	test.expect(goal_contract, "resource goals expose their own typed presentation interface")
	if goal_contract:
		goal.call("configure", type, 80)
		goal.call("set_amount", 27)
		test.expect(icon.texture == type.icon and gauge.max_value == 80 and gauge.value == 27 and goal.tooltip_text == type.display_name, "renaming goal internals preserves resource identity, target and progress")
	goal.free()
	var order: Node = preload("res://game/colony/nests/ui/nest_order_row.tscn").instantiate()
	var minimum: SpinBox = order.get_node("Minimum")
	var maximum: SpinBox = order.get_node("Maximum")
	var owed: SpinBox = order.get_node("Owed")
	var label: RichTextLabel = order.get_node("Resource")
	for child in order.get_children(): child.name = "Authored" + str(child.name)
	test.add_child(order)
	var order_contract: bool = order.has_method("configure") and order.has_method("refresh") and order.has_signal("minimum_changed") and order.has_signal("maximum_changed") and order.has_signal("owed_changed")
	test.expect(order_contract, "resource orders expose typed presentation and edit notifications")
	if order_contract:
		var changes: Array[String] = []
		order.connect("minimum_changed", func(value: int): changes.append("min:%d" % value))
		order.connect("maximum_changed", func(value: int): changes.append("max:%d" % value))
		order.connect("owed_changed", func(value: int): changes.append("owed:%d" % value))
		order.call("configure", type, 400, 500, true)
		order.call("refresh", "∞", 4, 8, -3)
		test.expect(changes.is_empty() and minimum.value == 4 and maximum.value == 8 and owed.value == -3 and label.get_parsed_text().contains("∞"), "refreshing renamed order fields displays state without submitting edits")
		minimum.value = 5
		maximum.value = 9
		owed.value = -2
		test.expect(changes == ["min:5", "max:9", "owed:-2"], "native edits emit each order intent with the integer quantity")
		changes.clear()
		order.call("configure", type, 30, 500, false)
		order.call("refresh", "7", 2, 10, 3)
		test.expect(changes.is_empty() and minimum.max_value == 30 and maximum.max_value == 30 and owed.min_value == 0 and owed.max_value == 500, "canteen configuration disallows exports without emitting user edits")
	order.free()
	var resident: Node = preload("res://game/colony/nests/ui/nest_resident_row.tscn").instantiate()
	var count: Label = resident.get_node("Labels/Count")
	var price: RichTextLabel = resident.get_node("Labels/Price")
	var buy: Button = resident.get_node("Buy")
	var kill: Button = resident.get_node("Kill")
	for child in resident.get_children(): child.name = "Authored" + str(child.name)
	test.add_child(resident)
	var resident_contract: bool = resident.has_method("configure") and resident.has_method("refresh") and resident.has_signal("recruit_requested") and resident.has_signal("kill_requested")
	test.expect(resident_contract, "resident rows own their labels and expose role-specific intents")
	if resident_contract:
		var actions: Array[int] = []
		resident.connect("recruit_requested", func(role: int): actions.append(role))
		resident.connect("kill_requested", func(role: int): actions.append(-role - 1))
		resident.call("configure", AntAgent.Role.CARRIER)
		resident.call("refresh", 2, true, true, "")
		var costs: Array[ResourceAmount] = [test.entry(type, 7)]
		resident.call("set_price", costs)
		test.expect(not buy.disabled and not kill.disabled and count.text.ends_with(" · 2") and price.get_parsed_text().contains("7") and actions.is_empty(), "renamed resident controls show count, affordability and price without actions")
		buy.pressed.emit()
		kill.pressed.emit()
		test.expect(actions == [AntAgent.Role.CARRIER, -AntAgent.Role.CARRIER - 1], "resident actions preserve their configured role")
		resident.call("refresh", 0, false, false, "")
		resident.call("clear_price")
		test.expect(buy.disabled and kill.disabled and buy.tooltip_text == "ui.nest.full" and price.text == "—", "resident refresh preserves full/empty and unavailable-price feedback")
	resident.free()
	var summary: Node = preload("res://game/colony/ui/colony_summary.tscn").instantiate()
	test.add_child(summary)
	var totals: Control = summary.get_node("%Totals")
	var totals_contract: bool = summary.has_method("set_totals_visible")
	test.expect(totals_contract, "colony summaries expose tutorial totals visibility through their own interface")
	if totals_contract:
		summary.call("set_totals_visible", false)
		test.expect(not totals.visible, "tutorial presentation hides totals through the summary contract")
		summary.call("set_totals_visible", true)
		test.expect(totals.visible, "tutorial presentation restores totals through the summary contract")
	summary.free()
	await test.get_tree().process_frame

	# Exercise the owning menu too: it translates typed view intents into game APIs.
	var world: World = test.make_world()
	var menu: NestMenu = preload("res://game/colony/nests/ui/nest_menu.tscn").instantiate()
	var house: House = world.logistics.main_nest
	menu.payload = {"world": world, "building": house}
	test.add_child(menu)
	var order_view: NestOrderRow = menu.order_row(type.id)
	test.expect(order_view != null and order_view.resource_type == type, "nest menus publish typed resource order views")
	order_view.maximum_input.value = 9
	order_view.minimum_input.value = 4
	order_view.owed_input.value = -2
	test.expect(house.order_of(str(type.id)) == {"min": 4, "max": 9} and house.requests[str(type.id)] == -2, "typed order edits update the selected nest and preserve signed requests")
	menu.refresh()
	test.expect(house.requests[str(type.id)] == -2 and order_view.owed_input.value == -2, "menu refresh cannot resubmit or consume an order")
	var worker: NestResidentRow = menu.resident_row(AntAgent.Role.WORKER)
	var before: int = house.residents.size()
	worker.buy_button.pressed.emit()
	test.expect(house.residents.size() == before + 1, "typed recruit intent reaches the selected nest")
	worker.kill_button.pressed.emit()
	test.expect(house.residents.size() == before, "typed kill intent reaches the same selected role and nest")
	var catalog := world.population.recruitment.duplicate() as RecruitmentCatalog
	catalog.worker_costs = [test.entry(type, 5)]
	world.population.recruitment = catalog
	world.logistics.recruitment = catalog
	var inventory := world.inventory
	inventory.pay_at(null, [test.entry(type, inventory.stock_of(null, type))])
	inventory.add(type, 2)
	var residents := house.residents
	worker.buy_button.pressed.emit()
	test.expect(order_view.resource_label.get_parsed_text().ends_with("2 (-3)"), "show only missing wood beside physical stock")
	worker.buy_button.pressed.emit()
	test.expect(order_view.resource_label.get_parsed_text().ends_with("2 (-8)"), "unpaid hires share the same two wood")
	worker.kill_button.pressed.emit()
	test.expect(house.residents == residents and house.waiting_residents() == 1 and order_view.resource_label.get_parsed_text().ends_with("2 (-3)"), "remove one waiting worker before any live worker")
	inventory.add(type, 1)
	test.expect(order_view.resource_label.get_parsed_text().ends_with("3 (-2)"), "partial deliveries reduce the shortage")
	inventory.add(type, 2)
	test.expect(house.residents.size() == before + 1 and house.waiting_residents() == 0 and order_view.resource_label.get_parsed_text().ends_with(" 0"), "payment clears the shortage")
	menu.free()
	var canteen: Canteen = world.registry.canteens()[0]
	menu = preload("res://game/colony/nests/ui/nest_menu.tscn").instantiate()
	menu.payload = {"world": world, "building": canteen}
	test.add_child(menu)
	var food: NestOrderRow = menu.order_row(WorldInventory.FOOD_ID)
	food.maximum_input.value = 5
	food.minimum_input.value = 2
	food.owed_input.value = 3
	test.expect(canteen.food_minimum == 2 and canteen.food_maximum == 5 and canteen.requested_food == 3 and food.owed_input.min_value == 0, "canteen order intents retain capacity limits and unsigned food requests")
	menu.free()
	world.free()
	await test.get_tree().process_frame
