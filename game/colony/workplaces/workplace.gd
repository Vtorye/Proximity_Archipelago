class_name Workplace
extends Building

## Accounts for floating-point rounding when a full unit has just been produced.
const YIELD_ROUNDING_TOLERANCE := 0.000001

signal produced(type: ResourceType, amount: int)
signal supply_changed
signal improvement_changed

@export var recipe: WorkRecipe
## Capacity per ingredient delivered by couriers. Zero uses colony stock.
@export_range(0, 1000, 1, "or_greater") var local_input_capacity := 0
var incoming: Dictionary[String, int] = {}
var _local_inputs: Dictionary[StringName, int] = {}
var terrain_yield_multiplier := 1.0
var inventory: WorldInventory

@export_range(1, 1000) var work_slots: int = 1
## Raw resource output rate. The worker's work period determines the amount collected.
@export var output: ResourceType
@export_range(0.01, 1000.0, 0.01, "or_greater") var output_per_second := 1.0
## Finite sources count output units, not work cycles. Recipes use their input inventory.
@export var finite_supply := false:
	set(value):
		finite_supply = value
		if is_node_ready():
			refresh_appearance()
@export_range(0, 1000000) var remaining_supply := 100:
	set(value):
		remaining_supply = value
		if is_node_ready():
			refresh_appearance()
@export var improvement: WorkplaceUpgradeOption

## Total bonus already granted. Also keeps added stock out of the footprint calculation.
var supply_bonus := 0

@export_group("Expanded Deposit")
@export var expanded_deposit_type: ResourceType = preload("res://game/economy/stock/resource_types/stone.tres")
@export_range(0, 1000000) var expanded_deposit_threshold := 200
@export var expanded_deposit_offsets: Array[Vector2i] = [Vector2i.ZERO, Vector2i.RIGHT]
@export_group("")
var _source_texture: Texture2D
var _source_art: ArtCatalog
var _improvement_slots := 0
var _pending_output: Array[ResourceAmount] = []
var _workers: Array[Node2D] = []
var _working: Array[Node2D] = []
var workers: Array[Node2D]:
	get:
		_prune_workers()
		return _workers.duplicate()


func has_worker(worker: Node2D) -> bool:
	_prune_workers()
	return _workers.has(worker)

func worker_count() -> int:
	_prune_workers()
	return _workers.size()

func working_count() -> int:
	_prune_workers()
	return _working.size()

func incoming_count() -> int:
	return worker_count() - working_count()

func begin_work(worker: Node2D) -> bool:
	if not has_worker(worker) or (uses_local_inputs() and not can_run_recipe()):
		return false
	if not _working.has(worker):
		_working.append(worker)
	return true

func has_free_slot() -> bool:
	_prune_workers()
	return _workers.size() < work_slots


## Drops freed units. Written as a loop: a typed lambda cannot receive a freed Object.
func _prune_workers() -> void:
	var alive: Array[Node2D] = []
	for worker in _workers:
		if is_instance_valid(worker):
			alive.append(worker)
	_workers = alive
	var active: Array[Node2D] = []
	for worker in _working:
		if is_instance_valid(worker) and _workers.has(worker): active.append(worker)
	_working = active


func reserve_worker(human: Node2D) -> bool:
	if human is AntAgent and human.role != AntAgent.Role.WORKER:
		return false
	if not is_instance_valid(human) or _workers.has(human) or not has_free_slot():
		return false
	_workers.append(human)
	return true


func release_worker(human: Node2D) -> void:
	if _workers.has(human):
		_workers.erase(human)
		_working.erase(human)

func accepts_improvement(definition: WorkplaceUpgradeOption) -> bool:
	return matches_improvement(definition) and improvement == null and (not finite_supply or remaining_supply > 0)

func matches_improvement(definition: WorkplaceUpgradeOption) -> bool:
	return definition != null and definition.valid() and recipe == null and output != null and output.id == definition.source_type.id

func projected_supply_bonus(definition: WorkplaceUpgradeOption) -> int:
	if not finite_supply or supply_bonus > 0:
		return 0
	return roundi(remaining_supply * definition.supply_multiplier) - remaining_supply

func install_improvement(definition: WorkplaceUpgradeOption) -> bool:
	if not accepts_improvement(definition):
		return false
	improvement = definition
	_improvement_slots = definition.added_slots
	work_slots += _improvement_slots
	var bonus := projected_supply_bonus(definition)
	if bonus > 0:
		supply_bonus = bonus
		remaining_supply += bonus
		supply_changed.emit()
	refresh_appearance()
	improvement_changed.emit()
	return true

func remove_improvement() -> void:
	if improvement == null:
		return
	work_slots -= _improvement_slots
	_improvement_slots = 0
	improvement = null
	refresh_appearance()
	improvement_changed.emit()

func refresh_appearance(source: Texture2D = null) -> void:
	var sprite: Sprite2D = appearance_sprite
	if sprite == null:
		return
	if source != null:
		_source_texture = source
	elif _source_texture == null:
		_source_texture = sprite.texture
	if improvement != null:
		sprite.texture = improvement.icon
	elif _source_art != null and recipe == null and output != null:
		sprite.texture = _source_art.source_texture_for_size(output, _appearance_cell_bounds().size, _source_texture)
	else:
		sprite.texture = _source_texture
	sprite.visible = improvement != null or not finite_supply or remaining_supply > 0
	_fit_appearance(sprite)

func footprint() -> Array[Vector2i]:
	return footprint_for_supply(remaining_supply - supply_bonus) if finite_supply else super.footprint()

func footprint_for_supply(supply: int) -> Array[Vector2i]:
	if supply <= expanded_deposit_threshold or output == null or expanded_deposit_type == null or output.id != expanded_deposit_type.id:
		return super.footprint()
	var cells: Array[Vector2i] = []
	for offset in expanded_deposit_offsets:
		cells.append(cell + offset)
	return cells

func display_title() -> String:
	return improvement.display_name if improvement != null else super.display_title()

func _on_setup() -> bool:
	if improvement != null:
		_improvement_slots = improvement.added_slots
		work_slots += _improvement_slots
	refresh_appearance()
	return true

func _ready() -> void:
	refresh_appearance()
	_remove_if_depleted()


## Completes one second of work for compatibility with one-shot workplace callers.
func complete_cycle(human: Node2D, keep_output: bool = false) -> bool:
	return complete_work_period(human, 1.0, keep_output)

func _complete_recipe_cycle(human: Node2D, keep_output: bool) -> bool:
	if not _workers.has(human):
		return false
	if keep_output and not uses_local_inputs() and not _pending_output.is_empty():
		return true
	if not can_run_recipe():
		return false
	inventory.begin_update()
	if uses_local_inputs():
		for input in recipe.inputs:
			_local_inputs[input.type.id] -= input.amount
	elif not inventory.try_spend_all(recipe.inputs):
		inventory.end_update()
		return false
	for entry in recipe.outputs: _produce(entry.type, entry.amount, keep_output or uses_local_inputs())
	inventory.end_update()
	return true

func complete_work_period(human: Node2D, seconds: float, keep_output: bool = false) -> bool:
	if recipe != null:
		return _complete_recipe_cycle(human, keep_output)
	if not _workers.has(human) or output == null or not can_run_recipe(): return false
	if keep_output and not uses_local_inputs() and not _pending_output.is_empty(): return true
	var amount := harvest_units(seconds)
	if amount > 0: _produce(output, amount, keep_output)
	return true

func harvest_units(seconds: float) -> int:
	return floori(resource_rate() * maxf(0.0, seconds) + YIELD_ROUNDING_TOLERANCE)

func resource_rate() -> float:
	if recipe != null or output == null:
		return 0.0
	var improvement_multiplier := improvement.output_rate_multiplier if improvement != null else 1.0
	return output_per_second * terrain_yield_multiplier * improvement_multiplier

func _produce(type: ResourceType, amount: int, keep_output: bool) -> void:
	if finite_supply:
		amount = mini(amount, remaining_supply)
		remaining_supply -= amount
		if amount == 0:
			return
	if keep_output and inventory != null and inventory.is_registered(type):
		var item := ResourceAmount.new()
		item.type = type
		item.amount = amount
		_pending_output.append(item)
	produced.emit(type, amount)
	if finite_supply:
		supply_changed.emit()
	_remove_if_depleted()

func pending_output_amount() -> int:
	return WorldInventory.cargo_size(_pending_output)

func take_output(limit: int) -> Array[ResourceAmount]:
	var cargo: Array[ResourceAmount] = []
	while limit > 0 and not _pending_output.is_empty():
		var pending: ResourceAmount = _pending_output[0]
		var amount: int = mini(pending.amount, limit)
		var item := ResourceAmount.new()
		item.type = pending.type
		item.amount = amount
		cargo.append(item)
		pending.amount -= amount
		limit -= amount
		if pending.amount == 0:
			_pending_output.pop_front()
	_remove_if_depleted()
	if uses_local_inputs() and not cargo.is_empty():
		supply_changed.emit()
	return cargo

func _remove_if_depleted() -> void:
	if finite_supply and remaining_supply <= 0 and _pending_output.is_empty() and is_inside_tree() and not is_queued_for_deletion():
		queue_free()

func validate_definition() -> Array[String]:
	var errors: Array[String] = []
	if recipe != null and not recipe.valid(): errors.append("Workplace has an invalid recipe")
	if work_slots < 1 or output == null and recipe == null or not is_finite(output_per_second) or output_per_second <= 0:
		errors.append("Workplace needs positive slots and a valid resource output rate")
	if remaining_supply < 0 or finite_supply and recipe != null:
		errors.append("Finite supply needs a nonnegative amount and a raw resource source")
	if improvement != null and (not improvement.valid() or recipe != null or output == null or output.id != improvement.source_type.id):
		errors.append("Workplace improvement must match its raw resource source")
	return errors

func can_run_recipe() -> bool:
	if not _pending_output.is_empty(): return not uses_local_inputs()
	if finite_supply and remaining_supply <= 0: return false
	if recipe == null: return true
	if inventory == null or not recipe.valid(): return false
	for entry in recipe.outputs:
		if not inventory.is_registered(entry.type): return false
	if not uses_local_inputs():
		return inventory.can_afford_all(recipe.inputs)
	var required: Dictionary[StringName, int] = {}
	for input in recipe.inputs:
		required[input.type.id] = required.get(input.type.id, 0) + input.amount
		if local_quantity(input.type) < required[input.type.id]:
			return false
	return true

func uses_local_inputs() -> bool:
	return recipe != null and local_input_capacity > 0

func local_quantity(type: ResourceType) -> int:
	return _local_inputs.get(type.id, 0)

func input_room(type: ResourceType, include_incoming: bool) -> int:
	if not uses_local_inputs() or not recipe.inputs.any(func(input: ResourceAmount) -> bool: return input.type == type):
		return 0
	var reserved: int = incoming.get(str(type.id), 0) if include_incoming else 0
	return maxi(0, local_input_capacity - local_quantity(type) - reserved)

func receive_inputs(cargo: Array[ResourceAmount]) -> bool:
	if cargo.size() != 1 or cargo[0].amount <= 0 or cargo[0].amount > input_room(cargo[0].type, false):
		return false
	var item := cargo[0]
	_local_inputs[item.type.id] = local_quantity(item.type) + item.amount
	# Ingredients stored here leave the shared budget until demolition returns them.
	inventory.close_shipment(cargo, false)
	supply_changed.emit()
	return true

func return_local_stock() -> void:
	for id in _local_inputs:
		inventory.add(inventory.type_by_id(id), _local_inputs[id])
	_local_inputs.clear()
	for item in take_output(pending_output_amount()):
		inventory.add(item.type, item.amount)

func capture_production() -> Dictionary:
	return {"output": ResourceAmount.pack(_pending_output), "local_inputs": _local_inputs.duplicate()}

func restore_production(state: Dictionary, output_items: Array[ResourceAmount]) -> void:
	_pending_output = output_items
	_local_inputs.assign(state.get("local_inputs", {}))

func configure_appearance(art: ArtCatalog, tile_size: float) -> void:
	_source_art = art
	super.configure_appearance(art, tile_size)

func _apply_default_appearance(sprite: Sprite2D, art: ArtCatalog) -> void:
	if _source_texture != null:
		sprite.texture = _source_texture
		return
	if sprite.texture != null and (improvement == null or sprite.texture != improvement.icon):
		return
	var product: ResourceType = output
	if product == null and recipe != null and not recipe.outputs.is_empty():
		product = recipe.outputs[0].type
	match product.id if product != null else &"":
		&"food":
			sprite.texture = art.berries
		&"wood":
			sprite.texture = art.timber
		_:
			sprite.texture = art.stone

func _finalize_appearance(sprite: Sprite2D) -> void:
	refresh_appearance(sprite.texture)
