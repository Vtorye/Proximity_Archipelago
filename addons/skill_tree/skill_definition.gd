@tool
class_name SkillDefinition
extends Resource

enum PrerequisiteMode { ALL, ANY }

## Keep this ID stable once it appears in a save or a prerequisite.
@export var id: StringName
@export var title: String = "New skill"
@export var icon: Texture2D
@export var prerequisites: Array[StringName] = []
## All requires every parent. Any requires at least one parent when the list is nonempty.
@export var prerequisite_mode: PrerequisiteMode = PrerequisiteMode.ALL
## An assigned rule supplies the parents and replaces Prerequisites and Prerequisite Mode.
@export var prerequisite_rule: SkillPrerequisiteRule
@export var requirements: Array[SkillRequirement] = []
@export var branch: SkillBranch


func get_parent_groups() -> Array[PackedStringArray]:
	if prerequisite_rule != null:
		return prerequisite_rule.get_parent_groups()

	var groups: Array[PackedStringArray] = []
	if prerequisite_mode == PrerequisiteMode.ANY:
		for parent in prerequisites:
			groups.append(PackedStringArray([parent]))
	elif not prerequisites.is_empty():
		groups.append(PackedStringArray(prerequisites))
	return groups


func get_parent_ids() -> Array[StringName]:
	var seen: Dictionary[StringName, bool] = {}
	for group in get_parent_groups():
		for parent in group:
			seen[StringName(parent)] = true
	return seen.keys()
