class_name TaskDeck
extends Resource
@export var requests: Array[TaskSpec] = []
@export var stages: Array[TaskStage] = []
@export_range(1, 24) var visible_order_count := 3
## Earliest tier at which an authored refusal can be built.
@export_range(1, 24) var feast_unlock_tier := 1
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
	var ids: Dictionary[StringName, bool] = {}
	for request in requests:
		if request == null: errors.append(resource_path + ": missing request")
		else: _validate_request(request, stock, prices, ids, errors)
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
	if task.build_count < 1 or task.build_count > 1 and task.variants.size() != 1:
		errors.append(resource_path + ": a multi-build request needs exactly one variant")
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
