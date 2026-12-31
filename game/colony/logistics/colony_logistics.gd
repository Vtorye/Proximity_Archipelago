class_name ColonyLogistics
extends Node

const TIMING := preload("res://game/navigation/navigation_timing.gd")
## Owns warehouse membership and routes. WorldInventory owns the stock ledger.

var main_nest: House
var recruitment: RecruitmentCatalog
var construction: ConstructionService
var inventory: WorldInventory
var navigation: RouteService
var sea_routes: RouteService
var _ports: Array[Port] = []
var _depots: Array[House] = []
var _canteens: Array[Canteen] = []
var _processors: Array[Workplace] = []
var _ships: Array[CargoShip] = []
var _fields: Dictionary[Building, NavigationField] = {}
signal shipment_delivered(target: Building, type: ResourceType, amount: int)
signal export_delivered(source: Warehouse, type: ResourceType, amount: int)
signal stock_transferred(source: Warehouse, target: Building, type: ResourceType, amount: int)

func configure(stock: WorldInventory, routes: RouteService, registry: BuildingRegistry) -> void:
	inventory = stock
	navigation = routes
	registry.added.connect(_add_building)
	registry.removed.connect(_remove_building)

func nearest_port(cell: Vector2i, food_required := false, space := 0, exclude: Port = null, require_ship_slot := false) -> Port:
	var best: Port
	var lowest := INF
	for port in _ports:
		if port == exclude: continue
		if require_ship_slot and port.occupied_ship_slots() >= port.ship_capacity: continue
		if food_required and inventory.unclaimed(port, inventory.type_by_id(WorldInventory.FOOD_ID)) <= 0:
			continue
		if space > 0 and _order_room(port, "") < space: continue
		var distance := sea_routes.get_path_cost(cell, port.berth_cell())
		if distance < lowest:
			best = port
			lowest = distance
	return best

func port_at(cell: Vector2i) -> Port:
	for port in _ports:
		if port.berth_cell() == cell: return port
	return null

func ports() -> Array[Port]:
	return _ports.duplicate()

func _add_building(building: Building) -> void:
	if building is Port and building.colony_owned:
		_ports.append(building)
		inventory.register_depot(building)
	if building is CargoShip and building.colony_owned:
		_ships.append(building)
	if building is Workplace and building.colony_owned and building.uses_local_inputs():
		_processors.append(building)
	if building is Canteen and building.colony_owned:
		_canteens.append(building)
		inventory.register_depot(building)
	if not building is House:
		return
	var house: House = building as House
	if not is_instance_valid(main_nest):
		main_nest = house
		house.is_main_nest = true
	else:
		_depots.append(house)
		inventory.register_depot(house)

func _remove_building(building: Building) -> void:
	if building is Port:
		_ports.erase(building)
		_fields.erase(building)
		inventory.destroy_nest(building, main_nest)
		inventory.unregister_depot(building)
	if building is CargoShip:
		_ships.erase(building)
		_fields.erase(building)
	if building is Workplace and _processors.has(building):
		_processors.erase(building)
		_fields.erase(building)
		building.return_local_stock()
	if building is Canteen and _canteens.has(building):
		_canteens.erase(building)
		_fields.erase(building)
		inventory.unregister_depot(building)
	if not building is House:
		return
	var house: House = building as House
	_fields.erase(house)
	if house == main_nest:
		main_nest = null
		if not _depots.is_empty():
			for candidate in _depots:
				if candidate.is_main_nest:
					main_nest = candidate
					break
			if main_nest == null:
				main_nest = _depots.front()
			_depots.erase(main_nest)
			main_nest.is_main_nest = true
			inventory.unregister_depot(main_nest)
	else:
		_depots.erase(house)
		inventory.unregister_depot(house)

func owns(building: Building) -> bool:
	if not is_instance_valid(building):
		return false
	if building is CargoShip:
		return _ships.has(building)
	if building is Port:
		return _ports.has(building)
	if building is Canteen:
		return _canteens.has(building)
	if building is Workplace:
		return _processors.has(building)
	return building is House and (building == main_nest or _depots.has(building))

## A worker's cargo goes only to the storage of the nest it lives in.
func accepts_home(house: StockDepot, count: int) -> bool:
	return owns(house) and inventory.can_deposit(null if house == main_nest else house, count)

func can_remove(house: StockDepot) -> bool:
	if house is Port and (not house.shipyard.is_stopped() or house.construction_load > 0): return false
	return house != main_nest and inventory.depot_fill(house) == 0

func closest_depot(cell: Vector2i, count: int, origin := TileGrid.NO_CELL, radius := 0) -> StockDepot:
	var best: StockDepot
	var lowest := INF
	for house in depots():
		if not accepts_home(house, count):
			continue
		var field := field_to(house, origin, radius)
		if field == null:
			continue
		var cost := field.cost(cell)
		if cost < lowest:
			lowest = cost
			best = house
	return best

func construction_sources(entries: Array[Vector2i], removed: Array[Building] = []) -> Array[House]:
	var grid: TileGrid = navigation.snapshot()
	var sources: Array[House] = []
	for house: House in [main_nest] + _depots:
		if not owns(house) or not house.funds_construction or removed.has(house):
			continue
		for entry in entries:
			if house.entry_cells().any(func(cell: Vector2i) -> bool: return grid.connected(cell, entry)):
				sources.append(house)
				break
	return sources

func route_to(house: Building, cell: Vector2i, origin := TileGrid.NO_CELL, radius := 0) -> Route:
	var field := field_to(house, origin, radius)
	return navigation.make_route(field.path(cell)) if field != null else Route.invalid()

func field_to(house: Building, origin := TileGrid.NO_CELL, radius := 0) -> NavigationField:
	if not owns(house):
		return null
	if radius > 0:
		var entries := house.entry_cells()
		var allowed := AntProfile.assignment_entries(entries, origin, radius)
		if allowed.is_empty():
			return null
		if allowed.size() != entries.size():
			return navigation.reverse_field(allowed)
	return _field(house)

func deposit(house: StockDepot, cargo: Array[ResourceAmount]) -> bool:
	return owns(house) and inventory.deposit(store_of(house), cargo)

## Both kinds of local store can receive land deliveries.
func depots() -> Array[StockDepot]:
	var stores: Array[StockDepot] = []
	stores.assign(nests())
	stores.append_array(_ports)
	return stores

## Every owned nest; the first base is main_nest and is stored under the null key in WorldInventory.
func nests() -> Array[House]:
	var list: Array[House] = []
	if owns(main_nest):
		list.append(main_nest)
	for house in _depots:
		list.append(house)
	return list

## Key used by WorldInventory for this nest's stock: null for the first base.
func store_of(house: StockDepot) -> StockDepot:
	return null if house == main_nest else house

func _order_types() -> Array[ResourceType]:
	var list: Array[ResourceType] = []
	for type in inventory.registered_types():
		if not type.is_currency:
			list.append(type)
	return list

func _incoming_total(house: Warehouse) -> int:
	var total := 0
	for count in house.incoming.values():
		total += int(count)
	return total

func _order_stock(receiver: Warehouse, type: ResourceType) -> int:
	if receiver is CargoShip:
		return receiver.manifest.get(str(type.id), 0)
	return inventory.stock_of(store_of(receiver as StockDepot), type)

func _order_room(receiver: Warehouse, id: String) -> int:
	if receiver is CargoShip:
		return receiver.loading_room(id) if receiver.accepting_cargo else 0
	return inventory.free_space(store_of(receiver as StockDepot)) - _incoming_total(receiver)

## Refill to the maximum below the minimum or when accepting another warehouse's surplus.
## One-time requests also contribute to demand, within the available space.
func order_need(house: Building, type: ResourceType, accept_surplus := false) -> int:
	if not owns(house):
		return 0
	if house is Workplace:
		return house.input_room(type, true)
	if house is Canteen:
		return house.food_needed(inventory.depot_quantity(house, type), accept_surplus) if type.id == WorldInventory.FOOD_ID else 0
	var receiver := house as Warehouse
	var id: String = str(type.id)
	var order := receiver.order_of(id)
	var on_the_way: int = int(receiver.incoming.get(id, 0))
	var have := _order_stock(receiver, type) + on_the_way
	var wanted := 0
	if int(receiver.requests.get(id, 0)) >= 0 and (accept_surplus or have < int(order.min)):
		wanted = int(order.max) - have
	if receiver is StockDepot:
		var available := inventory.unclaimed(store_of(receiver), type) + on_the_way
		wanted = maxi(wanted, receiver.unit_demand(type, recruitment) - available)
	if receiver is Port and type.id == WorldInventory.FOOD_ID and have == 0 and construction != null and construction.needs_return_meal(receiver):
		wanted = maxi(wanted, 1)
	wanted = maxi(wanted, int(receiver.requests.get(id, 0)) - on_the_way)
	return maxi(0, mini(wanted, _order_room(receiver, id)))

## Units a warehouse can give away without dropping below its own minimum.
func order_surplus(source: Warehouse, type: ResourceType) -> int:
	var id := str(type.id)
	var minimum := int(source.order_of(id).min)
	if source is StockDepot:
		minimum = maxi(minimum, source.unit_demand(type, recruitment))
	if source is CargoShip:
		if not source.accepting_cargo:
			return 0
		minimum = maxi(minimum, source.required_amount(id))
	if source is Port:
		return maxi(0, inventory.unclaimed(source, type) - minimum)
	return maxi(0, _order_stock(source, type) - minimum)

## Refill below a receiver's minimum, or distribute an overflowing donor's stock
## to any warehouse below its maximum. Manual shipments still need physical room.
func transfer_amount(source: Warehouse, target: Building, type: ResourceType) -> int:
	if type == null or source == target or not owns(source) or not owns(target):
		return 0
	var id := str(type.id)
	var overflow := _order_stock(source, type) > int(source.order_of(id).max)
	var wanted := order_need(target, type, overflow)
	if target is Port and source is StockDepot and _ports.size() > 1 and construction != null:
		wanted = maxi(wanted, mini(_order_room(target, id), _unit_relay_need(source, target, type)))
	var exported := maxi(0, -int(source.requests.get(id, 0)))
	if exported > 0 and target is Warehouse and int(target.requests.get(id, 0)) >= 0:
		wanted = maxi(wanted, mini(exported, _order_room(target, id)))
	var surplus := order_surplus(source, type)
	if source is StockDepot:
		surplus = mini(surplus, inventory.available(type))
	return maxi(0, mini(surplus, wanted))

## Extend a real order one crossing inland. Unlike construction crates these
## goods stay in the shared inventory, including after an order is cancelled.
func _unit_relay_need(source: StockDepot, target: Port, type: ResourceType) -> int:
	var needed := 0
	var provision := false
	var supply_meal := source is House and type.id == WorldInventory.FOOD_ID
	for home in depots():
		if home == source or home == target: continue
		if home.pending_hires.is_empty() and not (home is Port and home.pending_ships > 0): continue
		var demand := home.unit_demand(type, recruitment)
		var missing := demand - inventory.unclaimed(store_of(home), type) - int(home.incoming.get(type.id, 0))
		if missing <= 0 and not supply_meal: continue
		var route := construction.plan_supply(home.entry_cells(), home.cell, false, [], false)
		if route.via.get(source) != target: continue
		if source is House:
			var receiving: Port = route.via.get(target)
			if receiving == null: continue
			if supply_meal: provision = true
			if receiving != home:
				missing -= order_surplus(receiving, type) + int(receiving.incoming.get(type.id, 0))
		needed += maxi(0, missing)
	# Leave a meal for the return even if the whole first shipment is food.
	if provision: needed += 1
	return maxi(0, needed - order_surplus(target, type) - int(target.incoming.get(type.id, 0)))

class StockOrder:
	var source: Warehouse
	var target: Building
	var type: ResourceType
	var amount: int
	var pickup: Route

	func _init(origin: Warehouse, destination: Building, resource: ResourceType, quantity: int, approach: Route) -> void:
		source = origin
		target = destination
		type = resource
		amount = quantity
		pickup = approach

## Best (source, target) pair for one trip. Flow fields score candidates in constant time;
## only the winning pickup route is reconstructed. can_collect receives pickup and delivery costs,
## the carrier's start cell, and the target entrance cell.
func nearest_order(from_cell: Vector2i, capacity: int, can_collect: Callable, origin := TileGrid.NO_CELL, radius := 0) -> StockOrder:
	if not TIMING.enabled: return _nearest_order(from_cell, capacity, can_collect, origin, radius)
	TIMING.begin(&"carrier_order")
	var result := _nearest_order(from_cell, capacity, can_collect, origin, radius)
	TIMING.end()
	return result

func _nearest_order(from_cell: Vector2i, capacity: int, can_collect: Callable, origin: Vector2i, radius: int) -> StockOrder:
	var best: StockOrder
	var best_priority := false
	var fields: Dictionary[Building, NavigationField] = {}
	var lowest := INF
	var houses := depots()
	var warehouses: Array[Warehouse] = []
	warehouses.assign(houses)
	warehouses.append_array(_ships)
	var targets: Array[Building] = []
	targets.assign(houses)
	targets.append_array(_canteens)
	targets.append_array(_processors)
	targets.append_array(_ships)
	var types := _order_types()
	var pending: Dictionary[StockDepot, bool] = {}
	if construction != null: pending = construction.pending_supply_sources()
	var surplus_by_type: Dictionary[ResourceType, Dictionary] = {}
	for type in types:
		var sources: Dictionary[Warehouse, int] = {}
		for warehouse in warehouses:
			var surplus := order_surplus(warehouse, type)
			if surplus > 0: sources[warehouse] = surplus
		if not sources.is_empty(): surplus_by_type[type] = sources
	for target in targets:
		for type in surplus_by_type:
			var sources: Dictionary[Warehouse, int] = surplus_by_type[type]
			var priority: bool = target is CargoShip and target.required_need(type) > 0
			# Waiting construction crates are already paid. Free goods can
			# still provide the carrier, ship or meal needed to move them.
			var provisions: bool = target is Port and type.id == WorldInventory.FOOD_ID
			var unit_order: bool = target is StockDepot and target.unit_demand(type, recruitment) > 0
			for source in sources:
				if not priority and (best_priority or (not provisions and not unit_order and source is StockDepot and pending.has(source))):
					continue
				var need := mini(transfer_amount(source, target, type), capacity)
				if need <= 0:
					continue
				if not fields.has(source): fields[source] = field_to(source, origin, radius)
				var source_field: NavigationField = fields[source]
				if source_field == null:
					continue
				var pickup_cost: float = source_field.cost(from_cell)
				if not is_finite(pickup_cost):
					continue
				var pickup_end := source_field.destination(from_cell)
				if not fields.has(target): fields[target] = field_to(target, origin, radius)
				var target_field: NavigationField = fields[target]
				if target_field == null:
					continue
				var delivery_cost: float = target_field.cost(pickup_end)
				var cost: float = pickup_cost + delivery_cost
				if (cost < lowest or (priority and not best_priority)) and can_collect.call(pickup_cost, delivery_cost, from_cell, target_field.destination(pickup_end)):
					lowest = cost
					best_priority = priority
					best = StockOrder.new(source, target, type, need, null)
	if best != null:
		best.pickup = navigation.make_route(fields[best.source].path(from_cell))
	return best

## Same demand and surplus as land carriers. Only the graph and endpoints differ.
func nearest_port_order(ship: AntAgent) -> StockOrder:
	var start := sea_routes.world_to_cell(ship.global_position)
	var best: StockOrder
	var best_cost := INF
	var oldest := 0
	var types := _order_types()
	for source in _ports:
		var approach := sea_routes.get_path_cost(start, source.cell)
		if not is_finite(approach) or approach > best_cost: continue
		for target in _ports:
			if source == target: continue
			var distance := approach + sea_routes.get_path_cost(source.cell, target.cell)
			if not is_finite(distance) or distance > best_cost: continue
			for type in types:
				var count := mini(ship.carry_capacity, transfer_amount(source, target, type))
				if count <= 0: continue
				var age: int = target.order_age.get(str(type.id), 0)
				if distance == best_cost and age >= oldest: continue
				var last_food := type.id == WorldInventory.FOOD_ID and inventory.unclaimed(source, type) == count
				if not ship.can_sail(distance, target.cell, source if last_food else null):
					# Leave a meal for the return when the donor is the only pantry.
					if not last_food or count <= 1 or not ship.can_sail(distance, target.cell): continue
					count -= 1
				best_cost = distance
				oldest = age
				best = StockOrder.new(source, target, type, count, null)
	if best != null:
		best.pickup = sea_routes.request_route(start, best.source.cell)
	return best

func nearest_output(from_cell: Vector2i, capacity: int, can_collect: Callable, origin := TileGrid.NO_CELL, radius := 0) -> Workplace:
	var nearest: Workplace
	var best_cost := INF
	for workplace in _processors:
		var count := mini(capacity, workplace.pending_output_amount())
		if count == 0:
			continue
		var pickup_field := field_to(workplace, origin, radius)
		if pickup_field == null:
			continue
		var pickup_cost := pickup_field.cost(from_cell)
		if not is_finite(pickup_cost):
			continue
		var entry := pickup_field.destination(from_cell)
		var destination := closest_depot(entry, count, origin, radius)
		if not is_instance_valid(destination):
			continue
		var delivery_field := field_to(destination, origin, radius)
		var delivery_cost := delivery_field.cost(entry)
		if pickup_cost + delivery_cost < best_cost and can_collect.call(pickup_cost, delivery_cost, from_cell, delivery_field.destination(entry)):
			best_cost = pickup_cost + delivery_cost
			nearest = workplace
	return nearest

func _field(house: Building) -> NavigationField:
	var field: NavigationField = _fields.get(house)
	if field == null or field.revision != navigation.revision:
		field = navigation.reverse_field(house.entry_cells(), field)
		_fields[house] = field
	return field
