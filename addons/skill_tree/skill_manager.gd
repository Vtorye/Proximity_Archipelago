class_name SkillManager
extends Node

signal unlock_requested(id: StringName)
signal skill_unlocked(id: StringName)
signal state_changed

enum SkillState { HIDDEN, LOCKED, AVAILABLE, UNLOCKED, UNKNOWN }

@export var definition: SkillTreeDefinition

var _unlocked: Dictionary[StringName, bool] = {}
var _checker: Callable
var _request_id: StringName
var _answered: bool = false
var _approved: bool = false


func set_requirement_checker(checker: Callable) -> void:
	_checker = checker
	refresh_state()


func get_activatable_skill_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	if definition != null:
		for skill in definition.skills:
			if skill != null and _state_for(skill) == SkillState.AVAILABLE:
				ids.append(skill.id)
	return ids


func get_skill_state(id: StringName) -> SkillState:
	var skill := definition.get_skill(id) if definition != null else null
	return _state_for(skill) if skill != null else SkillState.UNKNOWN


## Emits a synchronous request. Returns true if the game approved and the skill opened.
func request_unlock(id: StringName) -> bool:
	if not _request_id.is_empty() or get_skill_state(id) != SkillState.AVAILABLE:
		return false

	_request_id = id
	_answered = false
	_approved = false
	unlock_requested.emit(id)

	var opened := _approved
	_request_id = &""
	if opened:
		_unlocked[id] = true
		skill_unlocked.emit(id)
	state_changed.emit()
	return opened


## True means this response was accepted. The unlock is committed after signal dispatch.
func resolve_unlock(id: StringName, approved: bool) -> bool:
	if _request_id.is_empty() or id != _request_id or _answered:
		return false
	_answered = true
	_approved = approved
	return true


func refresh_state() -> void:
	if _request_id.is_empty():
		state_changed.emit()


func export_state() -> Dictionary:
	return {"unlocked_ids": _unlocked.keys()}


func import_state(data: Dictionary) -> bool:
	if not _request_id.is_empty() or definition == null:
		return false
	var ids: Variant = data.get("unlocked_ids")
	if not ids is Array:
		return false

	var restored: Dictionary[StringName, bool] = {}
	for item: Variant in ids:
		if not (item is String or item is StringName):
			return false
		var id := StringName(item)
		if definition.get_skill(id) != null:
			restored[id] = true

	_unlocked = restored
	refresh_state()
	return true


func _state_for(skill: SkillDefinition) -> SkillState:
	if skill.branch != null and not _matches(skill.id, skill.branch.visibility_requirements):
		return SkillState.HIDDEN
	if _unlocked.has(skill.id):
		return SkillState.UNLOCKED
	if skill.id.is_empty() or not _has_required_parents(skill) or not _matches(skill.id, skill.requirements):
		return SkillState.LOCKED
	return SkillState.AVAILABLE


func _has_required_parents(skill: SkillDefinition) -> bool:
	if skill.prerequisite_rule != null:
		return skill.prerequisite_rule.is_met(_is_unlocked)
	if skill.prerequisites.is_empty():
		return true
	if skill.prerequisite_mode == SkillDefinition.PrerequisiteMode.ANY:
		for prerequisite in skill.prerequisites:
			if _unlocked.has(prerequisite):
				return true
		return false
	for prerequisite in skill.prerequisites:
		if not _unlocked.has(prerequisite):
			return false
	return true


func _is_unlocked(id: StringName) -> bool:
	return _unlocked.has(id)


func _matches(id: StringName, requirements: Array[SkillRequirement]) -> bool:
	for requirement in requirements:
		if requirement == null or not _checker.is_valid() or _checker.call(id, requirement) != true:
			return false
	return true
