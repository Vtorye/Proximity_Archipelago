class_name Warehouse
extends Building
## Stock orders shared by land warehouses and cargo holds.

signal delivery_requested(resource_id: String, amount: int)
signal stock_order_changed

## Explicit minimum and maximum by resource ID. Unset entries use building defaults.
var orders: Dictionary = {}
## Positive quantities request delivery. Negative quantities request export.
var requests: Dictionary = {}
## Units in transit to this warehouse, by resource ID.
var incoming: Dictionary = {}

func order_of(id: String) -> Dictionary:
	return orders[id] if orders.has(id) else _default_order(id)

func _default_order(_id: String) -> Dictionary:
	return {"min": 0, "max": 0}

## Keeps min <= max when editing either limit.
func set_order(id: String, field: String, value: int) -> void:
	var order := order_of(id).duplicate()
	order[field] = clampi(value, 0, WorldInventory.order_limit())
	if order.min > order.max:
		if field == "min":
			order.max = order.min
		else:
			order.min = order.max
	orders[id] = order
	stock_order_changed.emit()

func request(id: String, amount: int) -> void:
	var owed := clampi(amount, -WorldInventory.order_limit(), WorldInventory.order_limit())
	if owed == 0:
		requests.erase(id)
	else:
		requests[id] = owed
	delivery_requested.emit(id, owed)

func fulfil(id: String, amount: int) -> void:
	if int(requests.get(id, 0)) <= 0:
		return
	requests[id] = maxi(0, int(requests[id]) - amount)
	if requests[id] == 0:
		requests.erase(id)

func record_export(id: String, amount: int) -> void:
	if int(requests.get(id, 0)) >= 0:
		return
	requests[id] = mini(0, int(requests[id]) + amount)
	if requests[id] == 0:
		requests.erase(id)

func show_stock_transfer(cargo: Array[ResourceAmount], incoming_stock: bool) -> void:
	for entry in cargo:
		if entry != null and entry.amount > 0:
			stock_changed.emit(entry.type, entry.amount if incoming_stock else -entry.amount)

func capture_storage_settings() -> Dictionary:
	return {"orders": orders.duplicate(true), "requests": requests.duplicate()}

func restore_storage_settings(state: Dictionary) -> void:
	var saved_orders: Dictionary = state.get("orders", orders)
	var saved_requests: Dictionary = state.get("requests", requests)
	orders = saved_orders.duplicate(true)
	requests = saved_requests.duplicate()
