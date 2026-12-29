class_name AntTransport
extends RefCounted
## Owns cargo, reservations for incoming orders, and pickup and delivery decisions.

var ant: AntAgent
var cargo: Array[ResourceAmount] = []
var carrying := false
var shipment := false
var pickup_source: Building
var delivery_nest: Building
var order_target: Building
var _order_type: ResourceType
var _export_source: Warehouse

var reserved_pickup := 0
var _pickup_ticket: StockReservation

func claim_port_order() -> bool:
	var order := ant.logistics.nearest_port_order(ant)
	if order == null: return false
	pickup_source = order.source
	order_target = order.target
	_order_type = order.type
	if not _hold_pickup(order.amount): return false
	ant._walk(order.pickup, &"pickup")
	return true

func _hold_pickup(delta: int, restoring := false) -> bool:
	var inventory := ant.planner.inventory
	if delta > 0:
		_pickup_ticket = inventory.reserve_port_stock(pickup_source as Port, _order_type, delta, restoring)
		if _pickup_ticket == null: return false
	else:
		inventory.release(_pickup_ticket)
		_pickup_ticket = null
	if is_instance_valid(order_target):
		var id := str(_order_type.id)
		order_target.incoming[id] = maxi(0, int(order_target.incoming.get(id, 0)) + delta)
	reserved_pickup += delta
	return true

func port_removed(port: Port) -> void:
	if reserved_pickup > 0 and (pickup_source == port or order_target == port):
		_hold_pickup(-reserved_pickup)
		pickup_source = null
		order_target = null
	elif shipment and delivery_nest == port:
		_set_incoming(-WorldInventory.cargo_size(cargo))
		delivery_nest = null
		order_target = null
	else:
		return
	ant._set_status(AntAgent.Status.HOME)
	ant._timer = 0.0

func decide_pickup(foodless: bool) -> void:
	var cell: Vector2i = ant.route_service.world_to_cell(ant.global_position)
	var origin: Vector2i = ant.assignment_origin()
	var radius: int = ant.definition.assignment_radius
	var processor := ant.logistics.nearest_output(cell, ant.carry_capacity, can_start_pickup, origin, radius)
	if processor != null:
		pickup_source = processor
		order_target = null
		_order_type = null
		ant._walk(ant.logistics.route_to(processor, cell, origin, radius), &"pickup")
		return
	var order: ColonyLogistics.StockOrder = ant.logistics.nearest_order(cell, ant.carry_capacity, can_start_pickup, origin, radius)
	if order != null:
		pickup_source = order.source
		order_target = order.target
		_order_type = order.type
		ant._walk(order.pickup, &"pickup")
		return
	pickup_source = null
	order_target = null
	_order_type = null
	if foodless:
		ant._wander()
	elif not ant.needs.can_afford(ant.planner.escape_energy(cell, ant.unloaded_speed) + ant.needs.rules.travel_reserve):
		ant._seek_food()
	elif is_instance_valid(ant.home) and (cell - ant.planner.accessible_entry(ant.home)).length_squared() > 4:
		ant._go_home()
	else:
		ant._wander()

func can_start_pickup(pickup_cost: float, delivery_cost: float, start_cell: Vector2i, delivery_end: Vector2i) -> bool:
	var approach := ant.planner.approach_energy(ant.global_position, start_cell, ant.unloaded_speed)
	var energy: float = approach + ant.planner.travel_energy(pickup_cost, ant.unloaded_speed)
	energy += ant.planner.travel_energy(delivery_cost, ant.unloaded_speed * ant.planner.carry_speed_ratio)
	if ant._is_foodless():
		return ant.needs.satiety > energy
	return ant.needs.can_afford(energy + ant.planner.escape_energy(delivery_end, ant.unloaded_speed))

func load_pickup() -> void:
	var cell: Vector2i = ant.route_service.world_to_cell(ant.global_position)
	var origin: Vector2i = ant.assignment_origin()
	var radius: int = ant.definition.assignment_radius
	if not AntProfile.in_assignment_radius(origin, cell, radius):
		ant._decide()
		return
	if is_instance_valid(pickup_source) and pickup_source is Workplace and ant.logistics.owns(pickup_source):
		var count: int = mini(ant.carry_capacity, pickup_source.pending_output_amount())
		if count > 0 and ant.logistics.closest_depot(cell, count, origin, radius) != null:
			cargo = pickup_source.take_output(ant.carry_capacity)
		pickup_source = null
		if cargo.is_empty():
			ant._decide()
		else:
			deliver()
		return
	var source := pickup_source as Warehouse
	var target: Building = order_target
	var limit := ant.carry_capacity
	if reserved_pickup > 0:
		limit = reserved_pickup
		_hold_pickup(-reserved_pickup)
	var type: ResourceType = _order_type
	pickup_source = null
	# Other couriers may have loaded or reserved room while this one was walking.
	var amount := mini(limit, ant.logistics.transfer_amount(source, target, type))
	if amount > 0 and ant.role == AntAgent.Role.SHIP:
		var last_food := type.id == WorldInventory.FOOD_ID and ant.planner.inventory.unclaimed(source as Port, type) == amount
		if not ant.can_sail(ant.route_service.get_path_cost(cell, target.cell), target.cell, source as Port if last_food else null):
			amount = 0
	elif amount > 0 and not ant.logistics.route_to(target, cell, origin, radius).is_valid():
		amount = 0
	if amount > 0:
		var inventory: WorldInventory = ant.planner.inventory
		inventory.begin_update()
		if source is CargoShip:
			cargo = source.dispatch(type, amount, inventory)
		else:
			cargo = inventory.take_for_order(ant.logistics.store_of(source as StockDepot), type, amount)
		shipment = not cargo.is_empty()
		if shipment:
			pickup_source = source
			source.show_stock_transfer(cargo, false)
			_export_source = source if int(source.requests.get(str(type.id), 0)) < 0 else null
			source.record_export(str(type.id), WorldInventory.cargo_size(cargo))
		inventory.end_update()
	if cargo.is_empty():
		# Stock or need changed while this carrier was en route.
		order_target = null
		ant._decide()
	else:
		_set_incoming(WorldInventory.cargo_size(cargo))
		deliver()

func deliver() -> void:
	carrying = true
	var cell: Vector2i = ant.route_service.world_to_cell(ant.global_position)
	var count: int = WorldInventory.cargo_size(cargo)
	var origin: Vector2i = ant.assignment_origin()
	var radius: int = ant.definition.assignment_radius if ant.role == AntAgent.Role.CARRIER else 0
	var route: Route = Route.invalid()
	if ant.role == AntAgent.Role.SHIP:
		delivery_nest = order_target if shipment and _order_target_accepts(count) else ant.logistics.nearest_port(cell, false, count)
		if delivery_nest != null:
			route = ant.route_service.request_route(cell, delivery_nest.cell)
		if route.is_valid() and ant.needs.can_afford(route.cost * ant.definition.sailing_cost):
			ant._walk(route, &"delivery")
		elif delivery_nest != null:
			ant._seek_port_meal(cell)
		else:
			ant._set_waiting_reason(WorkPlan.WaitReason.STORAGE_FULL)
			ant._set_status(AntAgent.Status.HOME)
			ant._timer = ant.definition.retry_seconds
		return
	if shipment and _order_target_accepts(count):
		delivery_nest = order_target
		route = ant.logistics.route_to(delivery_nest, cell, origin, radius)
	if not route.is_valid() and ant.role == AntAgent.Role.WORKER:
		# Workers return only to the storage of the nest they live in.
		delivery_nest = _home_storage(count)
		route = ant.logistics.route_to(delivery_nest, cell)
	elif not route.is_valid():
		# A full or unreachable receiver redirects the load to a depot in the home zone.
		delivery_nest = ant.logistics.closest_depot(cell, count, origin, radius)
		route = ant.logistics.route_to(delivery_nest, cell, origin, radius)
	if route.is_valid() and _can_deliver(route, cell):
		ant._set_waiting_reason(WorkPlan.WaitReason.NONE)
		ant._walk(route, &"delivery")
		return
	var meal_energy: float = ant.planner.escape_energy(cell, ant.unloaded_speed * ant.planner.carry_speed_ratio)
	var meal_would_enable_delivery: bool = route.is_valid() and _delivery_energy(route, cell) + ant.needs.safety_margin <= ant.needs.capacity
	var meal_due: bool = meal_would_enable_delivery or ant.needs.satiety <= meal_energy + ant.needs.safety_margin + ant.needs.rules.travel_reserve
	if meal_due and ant.needs.satiety > meal_energy and not ant._is_foodless():
		ant._seek_food()
	elif ant.role == AntAgent.Role.WORKER:
		_idle_with_cargo()
	else:
		ant._set_status(AntAgent.Status.WAITING_FOR_FOOD)
		ant._timer = ant.definition.retry_seconds

## Home storage when it has room for this cargo, otherwise null.
func _home_storage(count: int) -> StockDepot:
	if not is_instance_valid(ant.home) or not ant.logistics.accepts_home(ant.home, count):
		return null
	return ant.home

## Holds cargo near home until storage frees up; _decide() retries delivery on each arrival.
func _idle_with_cargo() -> void:
	ant._set_waiting_reason(WorkPlan.WaitReason.STORAGE_FULL)
	var cell: Vector2i = ant.route_service.world_to_cell(ant.global_position)
	var origin: Vector2i = ant.planner.accessible_entry(ant.home) if is_instance_valid(ant.home) else cell
	var nearby := ant.route_service.snapshot().neighbors(cell).filter(func(next: Vector2i) -> bool:
		return absi(next.x - origin.x) + absi(next.y - origin.y) <= 2)
	if nearby.is_empty():
		ant._go_home()
	else:
		ant._walk(ant.route_service.make_route([cell, nearby.pick_random()]), &"wander")

func _can_deliver(route: Route, from_cell: Vector2i) -> bool:
	var energy: float = _delivery_energy(route, from_cell)
	return ant.needs.satiety > energy if ant._is_foodless() else ant.needs.can_afford(energy)

func _delivery_energy(route: Route, from_cell: Vector2i) -> float:
	var loaded_speed: float = ant.unloaded_speed * ant.planner.carry_speed_ratio
	var approach := ant.planner.approach_energy(ant.global_position, from_cell, loaded_speed)
	var energy: float = ant.planner.travel_energy(route.cost, loaded_speed) + approach
	if not ant._is_foodless():
		energy += ant.planner.escape_energy(route.cells.back(), ant.unloaded_speed)
	return energy

func _order_target_accepts(count: int) -> bool:
	if not is_instance_valid(order_target) or not ant.logistics.owns(order_target):
		return false
	if order_target is CargoShip:
		return order_target.accepts(cargo)
	if order_target is Workplace:
		return count <= order_target.input_room(cargo[0].type, false)
	if order_target is Canteen:
		return ant.planner.inventory.can_deliver_food(order_target, cargo)
	return ant.planner.inventory.can_deposit(ant.logistics.store_of(order_target), count)

## Units en route to the order target count toward its minimum, so no second trip is sent for them.
func _set_incoming(delta: int) -> void:
	if not is_instance_valid(order_target) or cargo.is_empty():
		return
	if order_target is Canteen:
		order_target.incoming_food = maxi(0, order_target.incoming_food + delta)
		return
	var key: String = str(cargo[0].type.id)
	order_target.incoming[key] = maxi(0, int(order_target.incoming.get(key, 0)) + delta)

func unload() -> void:
	if ant.role == AntAgent.Role.CARRIER:
		var cell: Vector2i = ant.route_service.world_to_cell(ant.global_position)
		if not AntProfile.in_assignment_radius(ant.assignment_origin(), cell, ant.definition.assignment_radius):
			deliver()
			return
	if shipment:
		if not _receive_shipment():
			# Destination lost its room while this load was en route; keep the cargo and retry.
			deliver()
			return
	elif ant.role == AntAgent.Role.SHIP:
		if not is_instance_valid(delivery_nest) or not ant.planner.inventory.deposit(delivery_nest as Port, cargo):
			deliver()
			return
		(delivery_nest as Port).show_stock_transfer(cargo, true)
	elif not ant.logistics.deposit(delivery_nest as StockDepot, cargo):
		deliver()
		return
	else:
		(delivery_nest as StockDepot).show_stock_transfer(cargo, true)
	_clear_cargo()
	ant._set_waiting_reason(WorkPlan.WaitReason.NONE)
	if ant.role == AntAgent.Role.SHIP:
		ant._decide()
	else:
		ant._go_home()

func _receive_shipment() -> bool:
	if not is_instance_valid(delivery_nest) or not ant.logistics.owns(delivery_nest):
		return false
	var count := WorldInventory.cargo_size(cargo)
	var type := cargo[0].type
	var inventory: WorldInventory = ant.planner.inventory
	if delivery_nest is CargoShip:
		if not delivery_nest.receive(cargo, inventory):
			return false
	elif delivery_nest is Workplace:
		if not delivery_nest.receive_inputs(cargo):
			return false
		delivery_nest.stock_changed.emit(type, count)
	else:
		var store: Building = delivery_nest if delivery_nest is Canteen else ant.logistics.store_of(delivery_nest)
		if not inventory.close_shipment(cargo, true, store):
			return false
		if delivery_nest is StockDepot:
			delivery_nest.show_stock_transfer(cargo, true)
			if delivery_nest == order_target:
				delivery_nest.fulfil(str(type.id), count)
		else:
			delivery_nest.stock_changed.emit(type, count)
	_set_incoming(-count)
	if delivery_nest == order_target and delivery_nest is Canteen:
		delivery_nest.fulfil_food_request(count)
	ant.logistics.shipment_delivered.emit(delivery_nest, type, count)
	if is_instance_valid(pickup_source):
		ant.logistics.stock_transferred.emit(pickup_source as Warehouse, delivery_nest, type, count)
	_notify_export()
	return true

func _clear_cargo() -> void:
	_export_source = null
	pickup_source = null
	cargo.clear()
	shipment = false
	order_target = null
	delivery_nest = null
	carrying = false

func _notify_export() -> void:
	if is_instance_valid(_export_source):
		ant.logistics.export_delivered.emit(_export_source, cargo[0].type, WorldInventory.cargo_size(cargo))

func discard() -> void:
	if reserved_pickup > 0: _hold_pickup(-reserved_pickup)
	if shipment:
		ant.planner.inventory.close_shipment(cargo, false)
		_set_incoming(-WorldInventory.cargo_size(cargo))
	_clear_cargo()

func capture_state(state: Dictionary, buildings: Array[Building]) -> void:
	if reserved_pickup > 0: state["reserved_pickup"] = reserved_pickup
	state["_carrying"] = carrying
	state["_shipment"] = shipment
	state["cargo"] = ResourceAmount.pack(cargo)
	state["pickup"] = buildings.find(pickup_source)
	state["delivery"] = buildings.find(delivery_nest)
	state["export_source"] = buildings.find(_export_source)
	if is_instance_valid(order_target):
		state["order_target"] = buildings.find(order_target)
		state["order_type"] = str(_order_type.id) if _order_type != null else ""

func restore_state(state: Dictionary, buildings: Array[Building]) -> void:
	cargo = ResourceAmount.unpack(state.cargo, ant.planner.inventory.type_by_id)
	pickup_source = buildings[state.pickup] if state.pickup >= 0 else null
	delivery_nest = buildings[state.delivery] if state.delivery >= 0 else null
	carrying = state._carrying
	shipment = state._shipment
	var export_index: int = int(state.get("export_source", -1))
	_export_source = buildings[export_index] as Warehouse if export_index >= 0 and export_index < buildings.size() else null
	if int(state.get("order_target", -1)) >= 0:
		order_target = buildings[state.order_target]
		_order_type = ant.planner.inventory.type_by_id(StringName(state.get("order_type", "")))
		if state.get("reserved_pickup", 0) > 0: _hold_pickup(state.reserved_pickup, true)
		if shipment and order_target != null:
			_set_incoming(WorldInventory.cargo_size(cargo))
