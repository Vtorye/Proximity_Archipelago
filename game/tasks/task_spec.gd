class_name TaskSpec
extends Resource
@export var id: StringName
@export var title: String
## Number of structures needed to fulfil this request.
@export_range(1, 100, 1) var build_count := 1
@export var reward_seconds := 20.0
@export var rewards: Array[ResourceAmount] = []
@export var unlocks: Array[BuildOption] = []
@export var variants: Array[TaskVariant] = []
## A separate building paid to close this request without fulfilling it.
@export var refusal: TaskVariant

func request_variants() -> Array[TaskVariant]:
	return variants.filter(func(variant: TaskVariant) -> bool:
		return variant != null and not variant.legacy_only)

func variant_by_id(variant_id: StringName) -> TaskVariant:
	if refusal != null and refusal.id == variant_id:
		return refusal
	for variant in variants:
		if variant != null and variant.id == variant_id:
			return variant
	return null
