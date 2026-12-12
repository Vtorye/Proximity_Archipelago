@tool
class_name SkillPrerequisiteRule
extends Resource

## Unlocking every parent in any one alternative satisfies the rule.
@export var alternatives: Array[SkillPrerequisiteGroup] = []


## Override this method to implement scripted logic. The callback takes a parent ID.
func is_met(is_unlocked: Callable) -> bool:
	for group in get_parent_groups():
		if not group.is_empty() and _all_unlocked(group, is_unlocked):
			return true
	return false


## Each group becomes a separate path. The graph uses these IDs for layout and validation.
func get_parent_groups() -> Array[PackedStringArray]:
	var groups: Array[PackedStringArray] = []
	for alternative in alternatives:
		groups.append(PackedStringArray(alternative.parents) if alternative != null else PackedStringArray())
	return groups


func _all_unlocked(parents: PackedStringArray, is_unlocked: Callable) -> bool:
	for parent in parents:
		if is_unlocked.call(StringName(parent)) != true:
			return false
	return true
