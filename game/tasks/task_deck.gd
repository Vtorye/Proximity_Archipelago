class_name TaskDeck
extends Resource
@export var requests: Array[TaskSpec] = []
@export var stages: Array[TaskStage] = []
@export_range(1, 24) var visible_order_count := 3
@export_group("Endless Orders")
## Concurrent boards. The basic board uses orders that can be built with raw materials.
@export var endless_basic_orders: Array[TaskSpec] = []
@export var endless_advanced_orders: Array[TaskSpec] = []
@export_range(2, 8, 1) var endless_orders_per_board := 2
@export_range(1.0, 5.0, 0.1) var endless_advanced_reward_multiplier := 2.5
@export_group("Feasts")
## Standard build option available after reaching the feast tier.
@export var feast: SceneBuildOption
## Currency awarded when the standalone feast finishes.
@export var feast_reward: ResourceAmount
## Currency spent to exchange a commission for an unused offer.
@export var replacement_cost: ResourceAmount
## Earliest tier at which feasts and replacements are available.
@export_range(1, 24) var feast_unlock_tier := 1
@export_group("")
@export var choose_upgrades := false
@export var loop_last_stage := true
@export var unlocked_road: TileBuildOption
@export var replaced_road: TileBuildOption
@export_group("Level Rewards")
@export_range(0.01, 1.0, 0.01) var discount_reward_factor := 0.9
@export_range(1.0, 5.0, 0.01, "or_greater") var speed_reward_factor := 1.15
@export_range(1.0, 5.0, 0.01, "or_greater") var satiety_reward_factor := 1.2
@export var development_tints := PackedColorArray([Color.WHITE, Color("efd38e"), Color("a8d4e9"), Color("d2b3ed")])
@export_group("")
## IDs from older saves mapped to their replacement task IDs.
@export var legacy_task_ids: Dictionary[String, String] = {}

func validate(stock: WorldInventory) -> Array[String]:
	var errors: Array[String] = []
	var prices := PriceService.new()
	if stages.is_empty(): errors.append(resource_path + ": empty stages")
	if feast != null:
		if feast.id == &"" or not prices.valid(feast):
			errors.append(resource_path + ": invalid feast option")
		for cost in feast.costs:
			if cost == null or not stock.is_registered(cost.type):
				errors.append(resource_path + ": unknown feast cost resource")
		for amount in [feast_reward, replacement_cost]:
			if amount == null or not stock.is_registered(amount.type) or not amount.type.is_currency or amount.amount <= 0:
				errors.append(resource_path + ": invalid feast currency amount")
		if feast_reward != null and replacement_cost != null and feast_reward.type != replacement_cost.type:
			errors.append(resource_path + ": feast reward and replacement must use the same currency")
	var ids: Dictionary[StringName, bool] = {}
	for request in requests:
		if request == null: errors.append(resource_path + ": missing request")
		else: _validate_request(request, stock, prices, ids, errors)
	if not endless_basic_orders.is_empty() or not endless_advanced_orders.is_empty():
		var board_orders: Array[TaskSpec] = []
		for board: Array[TaskSpec] in [endless_basic_orders, endless_advanced_orders]:
			if board.size() <= endless_orders_per_board:
				errors.append(resource_path + ": each Endless board needs a spare order for replacements")
			for task in board:
				if task == null or task not in requests or task in board_orders:
					errors.append(resource_path + ": Endless boards need distinct orders from the request catalog")
				board_orders.append(task)
	for stage in stages:
		if stage == null or stage.tasks.is_empty():
			errors.append(resource_path + ": empty stage")
			continue
		if stage.completed_to_advance > stage.tasks.size():
			errors.append(resource_path + ": more completions needed than there are orders")
		for option in stage.endless_blueprints:
			if option == null or option.id == &"" or not prices.valid(option):
				errors.append(resource_path + ": invalid endless blueprint")
		if stage.upgrade == 0:
			if unlocked_road == null or replaced_road == null:
				errors.append(resource_path + ": road upgrade needs both road definitions")
			elif unlocked_road.id == replaced_road.id:
				errors.append(resource_path + ": upgraded road must replace a different option")
		if stage.upgrade not in [0, 1, 2] or stage.upgrade_factor <= 0 or not is_finite(stage.upgrade_factor): errors.append(resource_path + ": invalid upgrade")
		if stage.upgrade == 1 and stage.upgrade_factor > 1: errors.append(resource_path + ": discount factor must not exceed one")
		if stage.upgrade == 2 and stage.upgrade_factor < 1: errors.append(resource_path + ": speed upgrade must not slow ants")
		for task in stage.tasks:
			if task == null: errors.append(resource_path + ": missing task")
			elif not ids.has(task.id): _validate_request(task, stock, prices, ids, errors)
	prices.free()
	return errors

func _validate_request(task: TaskSpec, stock: WorldInventory, prices: PriceService, ids: Dictionary[StringName, bool], errors: Array[String]) -> void:
	if task.id == &"" or ids.has(task.id): errors.append(resource_path + ": duplicate or missing task ID")
	ids[task.id] = true
	if task.reward_seconds < 0 or not is_finite(task.reward_seconds): errors.append(resource_path + ": invalid time reward")
	if task.variants.is_empty(): errors.append(resource_path + ": request needs at least one variant")
	var variant_ids: Dictionary[StringName, bool] = {}
	var rewards := task.rewards.duplicate()
	var definitions: Array[TaskVariant] = task.variants.duplicate()
	if task.refusal != null:
		definitions.append(task.refusal)
	for variant in definitions:
		if variant == null or variant.id == &"" or variant_ids.has(variant.id):
			errors.append(resource_path + ": invalid or duplicate variant ID")
			continue
		variant_ids[variant.id] = true
		var option: BuildOption = variant.building
		if option == null or option.id == &"" or not prices.valid(option):
			errors.append(resource_path + ": invalid request option")
		else:
			for cost in option.costs:
				if cost == null or not stock.is_registered(cost.type): errors.append(resource_path + ": unknown request cost resource")
		if not is_finite(variant.reward_seconds) or (variant.reward_seconds != -1.0 and variant.reward_seconds < 0.0):
			errors.append(resource_path + ": invalid variant time reward")
		rewards.append_array(variant.rewards)
	for reward in rewards:
		if reward == null or reward.type == null or not stock.is_registered(reward.type): errors.append(resource_path + ": invalid request reward")
	for option in task.unlocks:
		if option == null or option.id == &"" or not prices.valid(option): errors.append(resource_path + ": invalid building unlock")
		elif option is WorkplaceUpgradeOption and (not option.valid() or not stock.is_registered(option.source_type)): errors.append(resource_path + ": invalid resource facility")
