class_name StockDepot
extends Warehouse
## Physical store shared by residential buildings and ports.

## Local storage in goods. Bases use NestDefaults.base_capacity instead.
@export_range(1, 10000) var storage_capacity := 120
## Whether this store's goods are earmarked for construction before stock orders.
@export var funds_construction := true

var _residents: Array[Node2D] = []
var residents: Array[Node2D]:
	get:
		_prune()
		return _residents.duplicate()

func resident_limit() -> int:
	return 0

func has_space() -> bool:
	_prune()
	return _residents.size() < resident_limit()

func add_resident(human: Node2D) -> bool:
	if not is_instance_valid(human) or _residents.has(human) or not has_space():
		return false
	_residents.append(human)
	return true

func remove_resident(human: Node2D) -> void:
	if not is_instance_valid(human):
		_prune()
		return
	_residents.erase(human)

func _prune() -> void:
	var alive: Array[Node2D] = []
	for resident in _residents:
		if is_instance_valid(resident):
			alive.append(resident)
	_residents = alive
