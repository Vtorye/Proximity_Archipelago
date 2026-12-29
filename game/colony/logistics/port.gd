class_name Port
extends StockDepot
## One berth in the water and one entrance on the adjacent shore.

signal ship_completed(port: Port)
signal order_changed

## Beds for land couriers. Ships never occupy them.
@export_range(1, 1000) var courier_capacity := 2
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
		order_changed.emit())

func can_order_ship() -> bool:
	return is_inside_tree() and shipyard.is_stopped() and inventory != null and inventory.nest_can_pay(self, ship_cost)

func order_ship() -> bool:
	if not can_order_ship(): return false
	shipyard.start()
	if not inventory.pay_at(self, ship_cost):
		shipyard.stop()
		return false
	order_changed.emit()
	return true

static func shore_entries(definition: SceneBuildOption, origin: Vector2i, grid: TileGrid) -> Array[Vector2i]:
	for entry in definition.entries_at(origin):
		if grid.walkable(entry):
			return [entry]
	return []

func capture_storage_settings() -> Dictionary:
	var state := super.capture_storage_settings()
	state["funds_construction"] = funds_construction
	state["ship_seconds"] = shipyard.time_left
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
