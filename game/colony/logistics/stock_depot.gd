class_name StockDepot
extends Warehouse
## Physical store shared by residential buildings and ports.

## Local storage in goods. Bases use NestDefaults.base_capacity instead.
@export_range(1, 10000) var storage_capacity := 120
## Whether this store's goods are earmarked for construction before stock orders.
@export var funds_construction := true

## Unpaid orders share the stock on hand. Only beds are reserved.
var pending_hires: Dictionary[int, int] = {}

func waiting_residents() -> int:
	var total := 0
	for count in pending_hires.values(): total += count
	return total

func unit_demand(type: ResourceType, catalog: RecruitmentCatalog) -> int:
	return hire_demand(type, catalog)

## Ports also order ships, but only unpaid residents count towards hiring costs.
func hire_demand(type: ResourceType, catalog: RecruitmentCatalog) -> int:
	var amount := 0
	if catalog != null:
		for role in pending_hires:
			amount += pending_hires[role] * BuildController.price_amount(catalog.price(role), type)
	return amount

func remove_hire(role: AntAgent.Role) -> void:
	if pending_hires[role] == 1: pending_hires.erase(role)
	else: pending_hires[role] -= 1

var _residents: Array[Node2D] = []
var residents: Array[Node2D]:
	get:
		_prune()
		return _residents.duplicate()

func resident_limit() -> int:
	return 0

func has_space() -> bool:
	_prune()
	return _residents.size() + waiting_residents() < resident_limit()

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
	for index in range(_residents.size() - 1, -1, -1):
		if not is_instance_valid(_residents[index]):
			_residents.remove_at(index)
