class_name Port
extends StockDepot
## One berth in the water and one entrance on the adjacent shore.

signal ship_completed(port: Port)
signal order_changed

## Beds for carriers at the shore entrance. Ships never occupy them.
@export_range(1, 1000) var courier_capacity := 2
## Ships assigned to this port, including those at sea, under construction or queued.
@export_range(1, 1000) var ship_capacity := 2
@export var ship_cost: Array[ResourceAmount]
@export var shipyard: Timer
var inventory: WorldInventory
## Goods claimed by ships approaching for a meal or pickup.
var held: Dictionary[StringName, int] = {}

func hold(type: ResourceType, delta: int) -> void:
	var amount: int = held.get(type.id, 0) + delta
	assert(amount >= 0)
	if amount == 0: held.erase(type.id)
	else: held[type.id] = amount

var shore: Array[Vector2i] = []
## Paid construction crates stored here or on their way. Excluded from trade.
var construction_load := 0
## Unpaid hulls only. The shipyard timer represents a separately paid hull.
var pending_ships := 0
## Completed ships. Updated when a ship gains or loses its home port.
var ship_count := 0

func occupied_ship_slots() -> int:
	return ship_count + pending_ships + int(not shipyard.is_stopped())

func unit_demand(type: ResourceType, catalog: RecruitmentCatalog) -> int:
	return super.unit_demand(type, catalog) + pending_ships * BuildController.price_amount(ship_cost, type)

## Keep unloaded supplies here unless another store actually requests them.
func _default_order(_id: String) -> Dictionary:
	return {"min": 0, "max": storage_capacity}

var order_age: Dictionary[String, int] = {}

func request(id: String, amount: int) -> void:
	order_age[id] = Engine.get_physics_frames()
	super.request(id, amount)

func set_order(id: String, field: String, value: int) -> void:
	order_age[id] = Engine.get_physics_frames()
	super.set_order(id, field, value)

func resident_limit() -> int:
	return courier_capacity

func berth_cell() -> Vector2i:
	return cell

func _ready() -> void:
	shipyard.timeout.connect(func():
		ship_completed.emit(self)
		start_waiting_ship()
		order_changed.emit())

func can_order_ship() -> bool:
	return (
		is_inside_tree() and inventory != null
		and occupied_ship_slots() < ship_capacity and pending_ships < WorldInventory.order_limit()
	)

func order_ship() -> bool:
	if not can_order_ship(): return false
	pending_ships += 1
	start_waiting_ship()
	order_changed.emit()
	return true

func cancel_ship() -> void:
	if pending_ships == 0: return
	pending_ships -= 1
	order_changed.emit()

func start_waiting_ship() -> void:
	if pending_ships == 0 or ship_count >= ship_capacity or not shipyard.is_stopped(): return
	if not inventory.nest_can_pay(self, ship_cost): return
	pending_ships -= 1
	shipyard.start()
	if not inventory.pay_at(self, ship_cost):
		shipyard.stop()
		pending_ships += 1

static func shore_entries(definition: SceneBuildOption, origin: Vector2i, grid: TileGrid) -> Array[Vector2i]:
	for entry in definition.entries_at(origin):
		if grid.walkable(entry):
			return [entry]
	return []

func capture_storage_settings() -> Dictionary:
	var state := super.capture_storage_settings()
	state["funds_construction"] = funds_construction
	state["ship_seconds"] = shipyard.time_left
	state["pending_ships"] = pending_ships
	state["order_age"] = order_age.duplicate()
	return state

func restore_storage_settings(state: Dictionary) -> void:
	super.restore_storage_settings(state)
	funds_construction = state.get("funds_construction", funds_construction)
	order_age.assign(state.get("order_age", {}))
	var remaining: float = state.get("ship_seconds", 0.0)
	if remaining > 0.0:
		var duration := shipyard.wait_time
		shipyard.start(remaining)
		shipyard.wait_time = duration

func entry_cells() -> Array[Vector2i]:
	return shore if not shore.is_empty() else super.entry_cells()
