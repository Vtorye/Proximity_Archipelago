class_name CargoShip
extends Warehouse
## Cargo is outside the colony ledger once physically unloaded on board.

## Total units of all resource types that can be loaded on board.
@export_range(1, 10000, 1) var storage_capacity := 150
var accepting_cargo := true
var manifest: Dictionary[String, int] = {}
var requirements: Array[ResourceAmount] = []

func fill() -> int:
	var total := 0
	for quantity in manifest.values():
		total += quantity
	return total

func required_amount(id: String) -> int:
	for item in requirements:
		if str(item.type.id) == id:
			return item.amount
	return 0

func _default_order(id: String) -> Dictionary:
	var required := required_amount(id)
	if required > 0:
		return {"min": required, "max": required}
	var defaults := NestDefaults.load_defaults()
	var maximum := defaults.stock_max_for(storage_capacity)
	return {"min": mini(defaults.barracks_min, maximum), "max": maximum}

## Carriers reserve room at pickup. The story's outstanding supplies also keep
## their space so optional orders cannot prevent the tutorial evacuation.
func loading_room(id: String) -> int:
	var reserved := manifest.duplicate()
	for resource in incoming:
		reserved[resource] = reserved.get(resource, 0) + int(incoming[resource])
	return maxi(0, _space_left(reserved, id))

func _space_left(stock: Dictionary[String, int], loading_id := "") -> int:
	var room := storage_capacity
	for quantity in stock.values():
		room -= quantity
	for item in requirements:
		var required := str(item.type.id)
		if required != loading_id:
			room -= maxi(0, item.amount - stock.get(required, 0))
	return room

func required_need(type: ResourceType) -> int:
	if not accepting_cargo:
		return 0
	var id := str(type.id)
	return maxi(0, required_amount(id) - manifest.get(id, 0) - int(incoming.get(id, 0)))

func accepts(cargo: Array[ResourceAmount]) -> bool:
	if not accepting_cargo or cargo.is_empty():
		return false
	var loaded := manifest.duplicate()
	for item in cargo:
		if item == null or item.type == null or item.amount <= 0:
			return false
		var id := str(item.type.id)
		loaded[id] = loaded.get(id, 0) + item.amount
	return _space_left(loaded) >= 0

func receive(cargo: Array[ResourceAmount], inventory: WorldInventory) -> bool:
	if not accepts(cargo):
		return false
	inventory.begin_update()
	inventory.close_shipment(cargo, false)
	for item in cargo:
		var id := str(item.type.id)
		manifest[id] = manifest.get(id, 0) + item.amount
		fulfil(id, item.amount)
	show_stock_transfer(cargo, true)
	inventory.end_update()
	return true

func dispatch(type: ResourceType, amount: int, inventory: WorldInventory) -> Array[ResourceAmount]:
	var id := str(type.id)
	var minimum := maxi(int(order_of(id).min), required_amount(id))
	if not accepting_cargo or amount <= 0 or manifest.get(id, 0) - minimum < amount:
		return []
	inventory.begin_update()
	var cargo := inventory.import_shipment(type, amount)
	if not cargo.is_empty():
		manifest[id] -= amount
	inventory.end_update()
	return cargo

func supplied() -> bool:
	return requests.is_empty() \
		and requirements.all(func(item: ResourceAmount): return manifest.get(str(item.type.id), 0) >= item.amount) \
		and orders.keys().all(func(id: String): return manifest.get(id, 0) >= int(orders[id].min))

func restore_storage_settings(state: Dictionary) -> void:
	super.restore_storage_settings(state)
	if not state.has("orders"):
		for id in state.get("cargo_targets", {}):
			var amount: int = state.cargo_targets[id]
			orders[id] = {"min": amount, "max": amount}

## Older ships loaded surplus independently for every resource. Return only the
## surplus that no longer fits, keeping the space needed by the chapter.
func fit_legacy_cargo(inventory: WorldInventory) -> void:
	for id in manifest:
		var returned := mini(-_space_left(manifest, id), manifest[id] - required_amount(id))
		if returned <= 0:
			continue
		var type := inventory.type_by_id(StringName(id))
		if type != null:
			manifest[id] -= returned
			inventory.add(type, returned)
