class_name TaskBuildOrder
extends RefCounted
## Identifies the exact task and variant behind a placement or construction site.
var task: TaskSpec
var variant: TaskVariant
var _reward_multiplier: float

func _init(spec: TaskSpec, choice: TaskVariant, reward_multiplier := 1.0) -> void:
	task = spec
	variant = choice
	_reward_multiplier = reward_multiplier

func time_reward() -> float:
	if is_refusal():
		return 0.0
	return variant.reward_seconds if variant.reward_seconds >= 0.0 else task.reward_seconds

func resources() -> Array[ResourceAmount]:
	if is_refusal():
		return []
	var base := variant.rewards if not variant.rewards.is_empty() else task.rewards
	if _reward_multiplier == 1.0:
		return base
	var result: Array[ResourceAmount] = []
	for item in base:
		var reward := ResourceAmount.new()
		reward.type = item.type
		reward.amount = roundi(item.amount * _reward_multiplier)
		result.append(reward)
	return result

func is_refusal() -> bool:
	return task.refusal != null and variant == task.refusal
