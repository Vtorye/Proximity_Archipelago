class_name NestMenu
extends MenuBase
## Inventory, orders and resident management for land and coastal stores.

signal departure_requested

var world: World
var port: Port
var house: House
var depot: StockDepot
var canteen: Canteen
var ship: CargoShip
var warehouse: Warehouse
var controls: Dictionary[StringName, Button] = {}
@onready var _inventory_tab: VBoxContainer = %InventoryTab
@onready var _residents_tab: VBoxContainer = %ResidentsTab
var _stock_labels: Dictionary[StringName, NestStockLabel] = {}
var _resident_rows: Dictionary[int, NestResidentRow] = {}
@onready var _population: Label = %Population
@onready var _capacity: Label = %Capacity
@onready var _orders_tab: VBoxContainer = %OrdersTab
var _order_rows: Dictionary[String, NestOrderRow] = {}
@onready var _funds: CheckButton = %Funds
@onready var _dialog: PanelContainer = %Dialog

func _ready() -> void:
	if not payload is Dictionary:
		close_requested.emit.call_deferred(self)
		return
	world = payload.get("world") as World
	var building := payload.get("building") as Building
	port = building as Port
	house = building as House
	depot = building as StockDepot
	canteen = building as Canteen
	ship = building as CargoShip
	warehouse = building as Warehouse
	if not is_instance_valid(world) or (warehouse == null and canteen == null) or not world.logistics.owns(building):
		close_requested.emit.call_deferred(self)
		return
	var is_canteen := canteen != null
	var is_ship := ship != null
	%Title.visible = house != null
	if house == null:
		%WindowHeader.set_title(building.display_title())
	else:
		%Title.text = house.display_title()
	controls[&"close"] = %WindowHeader.toggle
	%WindowHeader.close_requested.connect(func(): close_requested.emit(self))
	controls[&"inventory"] = %Inventory
	%Inventory.pressed.connect(AppSettings.play_click)
	%Inventory.pressed.connect(_show_tab.bind(&"inventory"))
	controls[&"orders"] = %Orders
	%Orders.pressed.connect(AppSettings.play_click)
	%Orders.pressed.connect(_show_tab.bind(&"orders"))
	%Residents.visible = depot != null
	_funds.visible = warehouse is StockDepot
	if port != null:
		%Fleet.visible = true
		%PortStock.visible = true
		controls[&"fleet"] = %Fleet
		%Fleet.pressed.connect(_show_tab.bind(&"fleet"))
		%Fleet.pressed.connect(AppSettings.play_click)
		for agent in world.population.agents(): _add_ship(agent)
		world.population.spawned.connect(_add_ship)
		%Residents.text = "ui.port.hiring"
		%Shipyard.visible = true
		%ShipOrder.pressed.connect(AppSettings.play_click)
		controls[&"ship_order"] = %ShipOrder
		%ShipOrder.pressed.connect(port.order_ship)
		controls[&"cancel_ship"] = %CancelShip
		%CancelShip.pressed.connect(AppSettings.play_click)
		%CancelShip.pressed.connect(port.cancel_ship)
		%Assigned.text = "ui.port.courier_hint"
		%Assigned.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		port.order_changed.connect(refresh)
	set_process(port != null)
	if is_ship:
		%Depart.pressed.connect(AppSettings.play_click)
		%Depart.pressed.connect(func(): departure_requested.emit())
		controls[&"depart"] = %Depart
	for type in world.inventory.registered_types():
		if type.is_currency or (is_canteen and type.id != WorldInventory.FOOD_ID):
			continue
		var line: NestStockLabel = preload("res://game/colony/nests/ui/nest_stock_label.tscn").instantiate()
		line.configure(type)
		_stock_labels[type.id] = line
		%InventoryGrid.add_child(line)
		var row: NestOrderRow = preload("res://game/colony/nests/ui/nest_order_row.tscn").instantiate()
		var order_limit := canteen.food_capacity if is_canteen else WorldInventory.order_limit()
		row.configure(type, order_limit, WorldInventory.order_limit(), warehouse != null)
		row.minimum_changed.connect(_set_order.bind(str(type.id), "min"))
		row.maximum_changed.connect(_set_order.bind(str(type.id), "max"))
		row.owed_changed.connect(_set_owed.bind(str(type.id)))
		%OrderRows.add_child(row)
		_order_rows[str(type.id)] = row
	if is_canteen:
		canteen.food_request_changed.connect(refresh)
	elif depot != null:
		_setup_residents()
	world.inventory.changed.connect(refresh)
	building.tree_exiting.connect(func(): close_requested.emit(self))
	AppSettings.language_changed.connect(refresh)
	_show_tab(&"residents" if port != null else &"inventory")
	refresh()
	default_focus = controls[&"close"]

func _setup_residents() -> void:
	controls[&"residents"] = %Residents
	%Residents.pressed.connect(AppSettings.play_click)
	%Residents.pressed.connect(_show_tab.bind(&"residents"))
	_funds.toggled.connect(func(enabled: bool):
		if is_instance_valid(depot):
			depot.funds_construction = enabled)
	for role in world.population.roles(depot):
		var row: NestResidentRow = preload("res://game/colony/nests/ui/nest_resident_row.tscn").instantiate()
		row.configure(role, port != null)
		row.recruit_requested.connect(_recruit)
		row.cancel_requested.connect(_cancel_recruit)
		row.kill_requested.connect(_kill)
		controls[_control_key("buy", role)] = row.buy_button
		controls[_control_key("cancel", role)] = row.cancel_button
		controls[_control_key("kill", role)] = row.kill_button
		_resident_rows[role] = row
		%ResidentRows.add_child(row)
	world.population.changed.connect(refresh)

## Typed views are exposed for native UI interaction without knowing their hierarchy.
func set_lesson_hint(message: String) -> void:
	if %LessonHint.text != message:
		%LessonHint.text = message
		%LessonHint.visible = not message.is_empty()
		%WindowHeader.queue_layout()

func set_departure(action: String, enabled: bool, hint: String) -> void:
	%Depart.visible = true
	%Depart.text = action
	%Depart.disabled = not enabled
	%Depart.tooltip_text = "" if enabled else hint

func order_row(resource_id: StringName) -> NestOrderRow:
	return _order_rows.get(str(resource_id)) as NestOrderRow

func resident_row(role: AntAgent.Role) -> NestResidentRow:
	return _resident_rows.get(role) as NestResidentRow

func panel_bounds() -> Rect2:
	return _dialog.get_global_rect()

func _show_tab(key: StringName) -> void:
	%FleetTab.visible = key == &"fleet"
	_inventory_tab.visible = key == &"inventory"
	_orders_tab.visible = key == &"orders"
	_residents_tab.visible = key == &"residents"
	controls[key].set_pressed_no_signal(true)

func _set_order(value: float, id: String, field: String) -> void:
	if is_instance_valid(warehouse):
		warehouse.set_order(id, field, roundi(value))
	elif is_instance_valid(canteen):
		canteen.set_food_order(field, roundi(value))
	refresh()

## The value is saved as soon as it changes; it is the total still owed for this resource.
func _set_owed(value: float, id: String) -> void:
	if is_instance_valid(warehouse):
		warehouse.request(id, roundi(value))
		refresh()
	elif is_instance_valid(canteen):
		canteen.request_food(roundi(value))

func _recruit(role: AntAgent.Role) -> void:
	world.population.order_recruit(depot, role)
	refresh()

func _cancel_recruit(role: AntAgent.Role) -> void:
	world.population.cancel_recruit(depot, role)
	refresh()

func _kill(role: AntAgent.Role) -> void:
	world.population.kill_resident(depot, role)
	refresh()

func refresh() -> void:
	if not is_instance_valid(world) or (not is_instance_valid(warehouse) and not is_instance_valid(canteen)):
		return
	var used: int
	var capacity: int
	if is_instance_valid(canteen):
		used = world.inventory.depot_fill(canteen)
		capacity = canteen.food_capacity
	elif is_instance_valid(ship):
		used = ship.fill()
		capacity = ship.storage_capacity
	elif is_instance_valid(port):
		used = world.inventory.depot_fill(port) + port.construction_load
		capacity = port.storage_capacity
		_refresh_shipyard()
		BuildCostText.show_reward(%ShipPrice, port.ship_cost, port.shipyard.wait_time, "%s")
	elif house.is_main_nest:
		used = world.inventory.storage_load(world.logistics.store_of(house))
		capacity = WorldInventory.base_capacity()
	else:
		used = world.inventory.depot_fill(house)
		capacity = house.storage_capacity
	_capacity.text = tr("ui.storage.fill") % [used, capacity] if ship != null or world.inventory.quantities_known else tr("ui.storage.unlimited")
	for id in _order_rows:
		var row: NestOrderRow = _order_rows[id]
		var type: ResourceType = row.resource_type
		var stock: int
		var minimum: int
		var maximum: int
		var owed: int
		if is_instance_valid(canteen):
			stock = world.inventory.depot_quantity(canteen, type)
			minimum = canteen.food_minimum
			maximum = canteen.food_maximum
			owed = canteen.requested_food
		else:
			if is_instance_valid(ship):
				stock = ship.manifest.get(id, 0)
				for field in [row.minimum_input, row.maximum_input, row.owed_input]:
					field.editable = ship.accepting_cargo and (world.campaign_island == null or ship.required_amount(id) == 0)
			else:
				stock = world.inventory.nest_quantity(warehouse as StockDepot, world.logistics.main_nest, type)
			var order := warehouse.order_of(id)
			minimum = int(order.min)
			maximum = int(order.max)
			owed = int(warehouse.requests.get(id, 0))
		var display_amount: String = str(stock) if ship != null else world.inventory.display_amount(type, stock)
		var shortage := world.population.hire_shortage(depot, type) if depot != null and world.inventory.quantities_known else 0
		_stock_labels[type.id].set_amount(display_amount, shortage)
		row.refresh(display_amount, minimum, maximum, owed, shortage)
	if is_instance_valid(depot):
		_refresh_residents()

func _add_ship(agent: AntAgent) -> void:
	if agent.role != AntAgent.Role.SHIP: return
	var row = preload("res://game/colony/ants/ui/ship_info.tscn").instantiate()
	%Ships.add_child(row)
	row.configure(agent, %Ships.get_child_count() - 1)
	%EmptyFleet.hide()

func _process(_delta: float) -> void:
	if is_instance_valid(port):
		var incoming := 0
		var held := port.construction_load
		for amount in port.incoming.values(): incoming += int(amount)
		for amount in port.held.values(): held += amount
		%PortStock.text = tr("ui.port.stock") % [incoming, held]
		%EmptyFleet.visible = %Ships.get_child_count() == 1
		if _residents_tab.visible:
			_refresh_shipyard()

func _refresh_shipyard() -> void:
	var building := not port.shipyard.is_stopped()
	var immediate := not building and port.inventory.nest_can_pay(port, port.ship_cost)
	var occupied := port.occupied_ship_slots()
	%ShipOrder.disabled = not port.can_order_ship()
	%ShipOrder.text = "ui.port.order" if immediate else "ui.unit.order"
	%ShipOrder.tooltip_text = "ui.port.recruit" if immediate else "ui.unit.auto"
	if occupied >= port.ship_capacity:
		%ShipOrder.tooltip_text = "ui.port.fleet_full"
	%CancelShip.visible = port.pending_ships > 0
	%ShipTitle.text = tr("ui.port.ship_slots") % [occupied, port.ship_capacity]
	var hint := tr("ui.port.building") % ceili(port.shipyard.time_left) if building else tr(%ShipOrder.tooltip_text)
	if port.pending_ships > 0:
		var queue := tr("ui.port.queued") % port.pending_ships
		hint = hint + "  ·  " + queue if building else queue + "  ·  " + tr("ui.unit.auto")
	%ShipHint.text = hint

func _refresh_residents() -> void:
	_funds.set_pressed_no_signal(depot.funds_construction)
	_population.text = tr("ui.nest.population") % [depot.residents.size(), depot.resident_limit()]
	if depot.waiting_residents() > 0:
		_population.text += "  ·  " + tr("ui.unit.pending") % depot.waiting_residents()
	_population.tooltip_text = tr("ui.terrain.capacity_bonus") % roundi((house.terrain_capacity_multiplier - 1) * 100) if house != null and house.terrain_capacity_multiplier > 1 else ""
	var counts := {}
	for role in _resident_rows: counts[role] = 0
	for ant: AntAgent in depot.residents:
		counts[ant.role] += 1
	for role in counts:
		var row: NestResidentRow = _resident_rows[role]
		var hint: String = tr("ui.warrior.hint") % [world.waves.rules.warrior_health, world.waves.rules.attack_damage] if role == AntAgent.Role.WARRIOR else ""
		row.refresh(counts[role], world.population.can_order_recruit(depot, role), depot.has_space(), hint,
			depot.pending_hires.get(role, 0), world.population.can_recruit(depot, role))
		if world.population.recruitment != null:
			row.set_price(world.population.recruitment.price(role))
		else:
			row.clear_price()

func _control_key(action: String, role: int) -> StringName:
	return StringName(action + "_" + AntAgent.Role.keys()[role].to_lower())
