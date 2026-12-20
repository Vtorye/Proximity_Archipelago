@tool
class_name SkillTreeDefinition
extends Resource

@export var skills: Array[SkillDefinition] = []:
	set(value):
		skills = value
		emit_changed()

@export_custom(PROPERTY_HINT_RESOURCE_TYPE, "SkillDefinition", PROPERTY_USAGE_EDITOR)
var skill_to_duplicate: SkillDefinition
@export_tool_button("Add skill") var _add_button = add_skill
@export_tool_button("Duplicate selected skill") var _duplicate_button = _duplicate_selected


func add_skill() -> SkillDefinition:
	var skill := SkillDefinition.new()
	skill.id = _new_id()
	_append_skill(skill, "Add skill")
	return skill


func duplicate_skill(id: StringName) -> SkillDefinition:
	var source := get_skill(id)
	if source == null:
		return null
	var copy := source.duplicate() as SkillDefinition
	copy.id = _new_id()
	copy.prerequisites = source.prerequisites.duplicate()
	if source.prerequisite_rule != null:
		copy.prerequisite_rule = source.prerequisite_rule.duplicate_deep() as SkillPrerequisiteRule
	copy.requirements = []
	for requirement in source.requirements:
		copy.requirements.append(requirement.duplicate() if requirement != null else null)
	_append_skill(copy, "Duplicate skill")
	return copy


func get_skill(id: StringName) -> SkillDefinition:
	for skill in skills:
		if skill != null and skill.id == id:
			return skill
	return null


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	var by_id: Dictionary[StringName, SkillDefinition] = {}
	for skill in skills:
		if skill == null or skill.id.is_empty():
			errors.append("Every skill needs an ID.")
		elif by_id.has(skill.id):
			errors.append("Duplicate skill ID: %s." % skill.id)
		else:
			by_id[skill.id] = skill

	for skill: SkillDefinition in by_id.values():
		for group in skill.get_parent_groups():
			if group.is_empty():
				errors.append("%s has an empty prerequisite group." % skill.id)
		for prerequisite in skill.get_parent_ids():
			if not by_id.has(prerequisite):
				errors.append("%s requires unknown skill %s." % [skill.id, prerequisite])

	if errors.is_empty():
		var resolved: Dictionary[StringName, int] = {}
		for skill in skills:
			if _get_depth(skill, by_id, resolved, {}) < 0:
				errors.append("Dependency cycle involving %s." % skill.id)
				break
	return errors


## Call after validate(). Parent skills are on earlier rows than their dependents.
func get_depths() -> Dictionary[StringName, int]:
	var by_id: Dictionary[StringName, SkillDefinition] = {}
	for skill in skills:
		by_id[skill.id] = skill

	var depths: Dictionary[StringName, int] = {}
	for skill in skills:
		_get_depth(skill, by_id, depths, {})
	return depths


func _get_depth(
	skill: SkillDefinition,
	by_id: Dictionary[StringName, SkillDefinition],
	resolved: Dictionary[StringName, int],
	active: Dictionary
) -> int:
	if resolved.has(skill.id):
		return resolved[skill.id]
	if active.has(skill.id):
		return -1

	active[skill.id] = true
	var depth: int = 0
	for prerequisite in skill.get_parent_ids():
		var parent_depth := _get_depth(by_id[prerequisite], by_id, resolved, active)
		if parent_depth < 0:
			return -1
		depth = maxi(depth, parent_depth + 1)
	active.erase(skill.id)
	resolved[skill.id] = depth
	return depth


func _duplicate_selected() -> void:
	if skill_to_duplicate == null or get_skill(skill_to_duplicate.id) != skill_to_duplicate:
		push_warning("Choose an existing entry from this tree in Skill to Duplicate.")
		return
	duplicate_skill(skill_to_duplicate.id)


func _append_skill(skill: SkillDefinition, action: String) -> void:
	var updated := skills.duplicate()
	updated.append(skill)
	if Engine.is_editor_hint():
		# Look up the editor singleton by name so export builds can parse this script.
		var undo: Object = Engine.get_singleton(&"EditorInterface").get_editor_undo_redo()
		undo.create_action(action, UndoRedo.MERGE_DISABLE, self)
		undo.add_do_property(self, &"skills", updated)
		undo.add_undo_property(self, &"skills", skills)
		undo.commit_action()
	else:
		skills = updated


func _new_id() -> StringName:
	return StringName("skill_" + Crypto.new().generate_random_bytes(8).hex_encode())
