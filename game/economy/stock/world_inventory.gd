class_name WorldInventory
extends Node

signal changed
## Chapter presentation only; transactions always use the finite physical ledger.
var quantities_known := true:
	set(value):
		if quantities_known != value:
			quantities_known = value
			_notify()

func display_amount(type: ResourceType, amount: int) -> String:
	return str(amount) if quantities_known or type.id == CURRENCY_ID else "∞"

const CURRENCY_ID := &"royal"
const FOOD_ID := &"food"

## Goods one base nest can hold; set in nest_defaults.tres. Royal is currency, not counted.
static func base_capacity() -> int:
	return NestDefaults.load_defaults().base_capacity

## Upper bound for any order value or request; separate from storage capacity.
static func order_limit() -> int:
	return NestDefaults.load_defaults().order_limit

var _types: Dictionary[StringName, ResourceType] = {}
var _amounts: Dictionary[StringName, int] = {}
var _main_stock: Dictionary[StringName, int] = {}
var _depots: Dictionary[Building, Dictionary] = {}
var _transit: Dictionary[StringName, int] = {}
var _reserved: Dictionary[StringName, int] = {}
var _tickets: Dictionary[int, StockReservation] = {}
var _next_ticket := 1
var _batch_depth := 0
var _dirty := false


## Reject the entire configuration on invalid entries; never mutate definitions.
func configure(entries: Array[ResourceAmount]) -> bool:
	var types: Dictionary[StringName, ResourceType] = {}
	var amounts: Dictionary[StringName, int] = {}
	for entry in entries:
		if entry == null or entry.type == null or entry.type.id == &"" or entry.amount < 0:
			push_error("Invalid world resource registration")
			return false
		if types.has(entry.type.id):
			push_error("Duplicate world resource ID: %s" % entry.type.id)
			return false
		types[entry.type.id] = entry.type
		amounts[entry.type.id] = entry.amount
	for ticket in _tickets.values():
		ticket.active = false
	_tickets.clear()
	_reserved.clear()
	_types = types
	_amounts = amounts
	_main_stock = amounts.duplicate()
	_transit.clear()
	for stock in _depots.values():
		stock.clear()
	_notify()
	return true


func is_registered(type: ResourceType) -> bool:
	return type != null and _types.has(type.id)


func quantity(type: ResourceType) -> int:
	return _amounts.get(type.id, 0) if type != null else 0


func registered_types() -> Array[ResourceType]:
	return _types.values()


func can_afford(cost: ResourceAmount) -> bool:
	return can_afford_all([cost])


func try_spend(cost: ResourceAmount) -> bool:
	return try_spend_all([cost])


## Duplicate resource IDs share one budget, including outstanding food reservations.
func can_afford_all(costs: Array[ResourceAmount], main_only: bool = false, use_reserved_food := false) -> bool:
	var totals: Dictionary[StringName, int] = {}
	for cost in costs:
		if cost == null or cost.amount < 0 or not is_registered(cost.type):
			return false
		totals[cost.type.id] = totals.get(cost.type.id, 0) + cost.amount
		var limit: int = _physical_stock(cost.type) if use_reserved_food and cost.type.id == FOOD_ID else available(cost.type)
		if main_only:
			limit = mini(limit, main_quantity(cost.type))
		if totals[cost.type.id] > limit:
			return false
	return true


## Validate every component before spending; observers see only the complete purchase.
func try_spend_all(costs: Array[ResourceAmount], main_only: bool = false, use_reserved_food := false) -> bool:
	if not can_afford_all(costs, main_only, use_reserved_food):
		return false
	for cost in costs:
		_withdraw(cost.type.id, cost.amount, main_only)
	if not costs.is_empty():
		_notify()
	return true


func _store_stock(store: Building) -> Dictionary:
	return _main_stock if store == null else _depots.get(store, {})

## Physical goods at one store (null is the first base). Meal reservations are ignored on purpose:
## recruiting may use food that is already promised to meals.
func nest_can_pay(store: House, costs: Array[ResourceAmount]) -> bool:
	if store != null and not _depots.has(store):
		return false
	var totals: Dictionary[StringName, int] = {}
	for cost in costs:
		if cost == null or cost.amount < 0 or not is_registered(cost.type):
			return false
		totals[cost.type.id] = totals.get(cost.type.id, 0) + cost.amount
	var stock: Dictionary = _store_stock(store)
	for id: StringName in totals:
		if int(stock.get(id, 0)) < totals[id]:
			return false
	return true

## Pay from one store only; the other nests' stock is never touched.
func pay_at(store: House, costs: Array[ResourceAmount]) -> bool:
	if not nest_can_pay(store, costs):
		return false
	var stock: Dictionary = _store_stock(store)
	for cost in costs:
		var id: StringName = cost.type.id
		stock[id] = int(stock.get(id, 0)) - cost.amount
		_amounts[id] -= cost.amount
	if not costs.is_empty():
		_notify()
	return true

## Preview crates without debiting any stock. Orders share a temporary ledger.
func allocate_build_materials(costs: Array[ResourceAmount], primary: House, sources: Array[House], planned: Dictionary) -> Variant:
	var crates: Dictionary = {}
	for cost in costs:
		var remaining: int = cost.amount
		for source in sources:
			var stock := _store_stock(null if source == primary else source)
			if not planned.has(source):
				planned[source] = {}
			var used: int = planned[source].get(cost.type.id, 0)
			var taken: int = mini(remaining, stock.get(cost.type.id, 0) - used)
			if taken <= 0:
				continue
			planned[source][cost.type.id] = used + taken
			var item := ResourceAmount.new()
			item.type = cost.type
			item.amount = taken
			if not crates.has(source):
				crates[source] = []
			crates[source].append(item)
			remaining -= taken
			if remaining == 0:
				break
		if remaining > 0:
			return null
	return crates

## Reserve stock for a whole batch. A flexible site can yield a crate to one with fewer suppliers.
func allocate_build_batch(quotes: Dictionary, suppliers: Dictionary, primary: House, treasury: Dictionary) -> Variant:
	var demand: Dictionary[ResourceType, Dictionary] = {}
	var allocations := {}
	for command: BuildCommand in suppliers:
		allocations[command] = {}
		for cost: ResourceAmount in quotes[command]:
			if not demand.has(cost.type): demand[cost.type] = {}
			var orders: Dictionary = demand[cost.type]
			orders[command] = int(orders.get(command, 0)) + cost.amount
	for type in demand:
		var remaining_stock: Dictionary[House, int] = {}
		var assigned: Dictionary[BuildCommand, Dictionary] = {}
		for command: BuildCommand in demand[type]:
			assigned[command] = {}
			for source: House in suppliers[command]:
				if not remaining_stock.has(source):
					var reserved: int = treasury.get(type.id, 0) if source == primary else 0
					remaining_stock[source] = stock_of(null if source == primary else source, type) - reserved
			var needed: int = demand[type][command]
			while needed > 0:
				var moved := _assign_build_material(command, needed, suppliers, remaining_stock, assigned)
				if moved == 0: return null
				needed -= moved
		for command in assigned:
			var crates: Dictionary = allocations[command]
			for source: House in assigned[command]:
				var amount: int = assigned[command][source]
				if amount <= 0: continue
				if not crates.has(source): crates[source] = []
				var item := ResourceAmount.new()
				item.type = type
				item.amount = amount
				crates[source].append(item)
	return allocations

func _assign_build_material(order: BuildCommand, needed: int, suppliers: Dictionary, stock: Dictionary[House, int], assigned: Dictionary[BuildCommand, Dictionary]) -> int:
	var queue: Array[BuildCommand] = [order]
	var previous_source: Dictionary[BuildCommand, House] = {order: null}
	var previous_order: Dictionary[House, BuildCommand] = {}
	var available: House
	var cursor := 0
	while cursor < queue.size() and available == null:
		var command := queue[cursor]
		cursor += 1
		for source: House in suppliers[command]:
			if previous_order.has(source): continue
			previous_order[source] = command
			if stock[source] > 0:
				available = source
				break
			for earlier in assigned:
				if not previous_source.has(earlier) and int(assigned[earlier].get(source, 0)) > 0:
					previous_source[earlier] = source
					queue.append(earlier)
	if available == null: return 0
	var amount := mini(needed, stock[available])
	var depot := available
	while previous_order[depot] != order:
		var earlier := previous_order[depot]
		depot = previous_source[earlier]
		amount = mini(amount, assigned[earlier][depot])
	stock[available] -= amount
	depot = available
	while depot != null:
		var command := previous_order[depot]
		var crates := assigned[command]
		crates[depot] = int(crates.get(depot, 0)) + amount
		depot = previous_source[command]
		if depot != null: crates[depot] -= amount
	return amount

## Commit the allocation once all orders and their combined budget have passed preflight.
func debit_build_materials(crates: Dictionary, primary: House) -> void:
	for source: House in crates:
		var stock := _store_stock(null if source == primary else source)
		for item: ResourceAmount in crates[source]:
			stock[item.type.id] -= item.amount
			_amounts[item.type.id] -= item.amount
	if not crates.is_empty():
		_notify()


func add(type: ResourceType, amount: int) -> bool:
	if not is_registered(type) or amount < 0:
		return false
	_amounts[type.id] += amount
	_main_stock[type.id] += amount
	_notify()
	return true

func available(type: ResourceType) -> int:
	return _physical_stock(type) - int(_reserved.get(type.id, 0)) if type != null else 0

func _physical_stock(type: ResourceType) -> int:
	return quantity(type) - int(_transit.get(type.id, 0))

func reserve(type: ResourceType, amount: int = 1, restoring := false) -> StockReservation:
	if amount <= 0 or not is_registered(type) or (not restoring and available(type) < amount):
		return null
	var ticket := StockReservation.new()
	ticket.id = _next_ticket
	_next_ticket += 1
	ticket.type = type
	ticket.amount = amount
	_tickets[ticket.id] = ticket
	_reserved[type.id] = int(_reserved.get(type.id, 0)) + amount
	_notify()
	return ticket

func release(ticket: StockReservation) -> bool:
	if ticket == null or not ticket.active or _tickets.get(ticket.id) != ticket:
		return false
	_reserved[ticket.type.id] -= ticket.amount
	_tickets.erase(ticket.id)
	ticket.active = false
	_notify()
	return true

## Recruitment and construction can spend stock after a meal is reserved.
func can_consume(ticket: StockReservation) -> bool:
	return ticket != null and ticket.active and _tickets.get(ticket.id) == ticket and _physical_stock(ticket.type) >= ticket.amount

func consume(ticket: StockReservation, canteen: Canteen = null) -> bool:
	if not can_consume(ticket):
		release(ticket)
		return false
	begin_update()
	var remaining := ticket.amount
	if ticket.type.id == FOOD_ID and _depots.has(canteen):
		var stock := _store_stock(canteen)
		var local: int = stock.get(FOOD_ID, 0)
		var served := mini(local, remaining)
		if served > 0:
			stock[FOOD_ID] = local - served
			_amounts[FOOD_ID] -= served
			remaining -= served
	if remaining > 0:
		_withdraw(ticket.type.id, remaining)
	release(ticket)
	end_update()
	return true

func main_quantity(type: ResourceType) -> int:
	if type == null:
		return 0
	var amount: int = _main_stock.get(type.id, 0)
	for house in _depots:
		if house is House and house.is_main_nest:
			amount += depot_quantity(house, type)
	return amount

## The first base owns starting stock; other nests have separate physical inventories.
func nest_quantity(house: House, primary: House, type: ResourceType) -> int:
	return _main_stock.get(type.id, 0) if house == primary and type != null else depot_quantity(house, type)

## Enemy destruction loses physical stock; it cannot be promoted or refunded to another base.
func destroy_nest(house: House, primary: House) -> void:
	begin_update()
	var stock: Dictionary = _main_stock if house == primary else _depots.get(house, {})
	for id: StringName in stock:
		_amounts[id] -= stock[id]
		if house == primary: stock[id] = 0
	if house != primary: stock.clear()
	# Meals reserved against destroyed supplies must become unavailable, never negative stock.
	for ticket: StockReservation in _tickets.values().duplicate():
		if available(ticket.type) < 0: release(ticket)
	_notify()
	end_update()

func register_depot(building: Building) -> void:
	_depots[building] = {}

func unregister_depot(building: Building) -> void:
	var stock: Dictionary = _depots.get(building, {})
	for id: StringName in stock:
		_main_stock[id] += stock[id]
	_depots.erase(building)
	if not stock.is_empty():
		_notify()

func depot_quantity(building: Building, type: ResourceType) -> int:
	return _depots.get(building, {}).get(type.id, 0) if type != null else 0

func depot_fill(building: Building) -> int:
	var count := 0
	for amount: int in _depots.get(building, {}).values():
		count += amount
	return count

## Physical goods held by one base (null is the first base). Royal is currency, not cargo.
func storage_load(house: House) -> int:
	var stock: Dictionary = _main_stock if house == null else _depots.get(house, {})
	var total := 0
	for id: StringName in stock:
		if id != CURRENCY_ID:
			total += stock[id]
	return total

## True when at least one base can take this many goods.
func has_base_room(count: int) -> bool:
	if can_deposit(null, count):
		return true
	for house in _depots:
		if house is House and house.is_main_nest and can_deposit(house, count):
			return true
	return false

## Each base holds up to base_capacity(); barracks use their own storage_capacity.
func can_deposit(house: House, count: int) -> bool:
	if count < 0:
		return false
	if house == null:
		return storage_load(null) + count <= base_capacity()
	if not _depots.has(house):
		return false
	if house.is_main_nest:
		return storage_load(house) + count <= base_capacity()
	return count <= house.storage_capacity - depot_fill(house)

## force skips capacity limits for refunds so paid materials are never lost.
func deposit(house: House, cargo: Array[ResourceAmount], force := false) -> bool:
	for item in cargo:
		if item == null or item.amount <= 0 or not is_registered(item.type):
			return false
	var fits: bool = (force and (house == null or _depots.has(house))) or can_deposit(house, cargo_size(cargo))
	if not fits:
		return false
	var stock := _store_stock(house)
	for item in cargo:
		var id: StringName = item.type.id
		stock[id] = int(stock.get(id, 0)) + item.amount
		_amounts[id] += item.amount
	if not cargo.is_empty():
		_notify()
	return true

## Goods a nest can still accept. Each base holds base_capacity(); barracks use storage_capacity.
func free_space(house: House) -> int:
	if house == null:
		return base_capacity() - storage_load(null)
	if not _depots.has(house):
		return 0
	if house.is_main_nest:
		return base_capacity() - storage_load(house)
	return house.storage_capacity - depot_fill(house)

func stock_of(house: House, type: ResourceType) -> int:
	if type == null:
		return 0
	if house == null:
		return int(_main_stock.get(type.id, 0))
	return int(_depots.get(house, {}).get(type.id, 0))

## Move exactly `amount` of one resource out of a nest for an order. null house is the first base.
## The goods stay in colony totals while in transit.
func take_for_order(house: House, type: ResourceType, amount: int) -> Array[ResourceAmount]:
	if amount <= 0 or not is_registered(type) or stock_of(house, type) < amount or available(type) < amount:
		return []
	var stock := _store_stock(house)
	stock[type.id] -= amount
	return _open_shipment(type, amount)

## Goods removed from a ship join the colony ledger while physically in transit.
func import_shipment(type: ResourceType, amount: int) -> Array[ResourceAmount]:
	if amount <= 0 or not is_registered(type):
		return []
	_amounts[type.id] += amount
	return _open_shipment(type, amount)

func _open_shipment(type: ResourceType, amount: int) -> Array[ResourceAmount]:
	_transit[type.id] = int(_transit.get(type.id, 0)) + amount
	var item := ResourceAmount.new()
	item.type = type
	item.amount = amount
	_notify()
	return [item]

func can_deliver_food(canteen: Canteen, cargo: Array[ResourceAmount]) -> bool:
	if not _depots.has(canteen) or cargo.is_empty():
		return false
	var food_stock := _store_stock(canteen)
	for item in cargo:
		if item == null or item.type == null or item.type.id != FOOD_ID or item.amount <= 0:
			return false
	return int(food_stock.get(FOOD_ID, 0)) + cargo_size(cargo) <= canteen.food_capacity

## Close transit when cargo reaches a store with room or is lost.
func close_shipment(cargo: Array[ResourceAmount], delivered: bool, destination: Building = null) -> bool:
	if delivered:
		if destination is Canteen:
			if not can_deliver_food(destination, cargo):
				return false
		elif (destination != null and not destination is House) or not can_deposit(destination as House, cargo_size(cargo)):
			return false
	var stock := _store_stock(destination)
	for item in cargo:
		var id: StringName = item.type.id
		_transit[id] -= item.amount
		if delivered:
			stock[id] = int(stock.get(id, 0)) + item.amount
		else:
			_amounts[id] -= item.amount
	if not cargo.is_empty():
		_notify()
	return true

static func cargo_size(cargo: Array[ResourceAmount]) -> int:
	var count := 0
	for item in cargo:
		count += item.amount
	return count

func _withdraw(id: StringName, count: int, main_only: bool = false) -> void:
	_amounts[id] -= count
	var from_main: int = mini(_main_stock[id], count)
	_main_stock[id] -= from_main
	var remaining: int = count - from_main
	if remaining == 0:
		return
	for house in _depots:
		if main_only and (not house is House or not house.is_main_nest):
			continue
		var stock: Dictionary = _depots[house]
		var taken: int = mini(stock.get(id, 0), remaining)
		if taken > 0:
			stock[id] -= taken
			remaining -= taken
		if remaining == 0:
			return

func begin_update() -> void:
	_batch_depth += 1

func end_update() -> void:
	assert(_batch_depth > 0)
	_batch_depth -= 1
	if _batch_depth == 0 and _dirty:
		_dirty = false
		changed.emit()

func _notify() -> void:
	if _batch_depth > 0:
		_dirty = true
	else:
		changed.emit()

func type_by_id(id: StringName) -> ResourceType:
	return _types.get(id)

## The snapshot stores totals and transit separately. Residents rebuild meal reservations on load.
func capture_stock() -> Dictionary:
	return {"amounts": _amounts.duplicate(), "main": _main_stock.duplicate(), "transit": _transit.duplicate()}

func restore_stock(state: Dictionary) -> void:
	_amounts.assign(state.amounts)
	_main_stock.assign(state.main)
	for id in _types:
		if not _amounts.has(id): _amounts[id] = 0
		if not _main_stock.has(id): _main_stock[id] = 0
	_transit.assign(state.transit)
	for ticket in _tickets.values():
		ticket.active = false
	_reserved.clear()
	_tickets.clear()

func capture_depot(building: Building) -> Dictionary:
	return _depots.get(building, {}).duplicate()

func restore_depot(building: Building, stock: Dictionary) -> void:
	if _depots.has(building):
		_depots[building] = stock.duplicate()
