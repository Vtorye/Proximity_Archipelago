@tool
class_name SkillIcon
extends Button


func display(skill: SkillDefinition, state: SkillManager.SkillState, preview: bool) -> void:
	icon = skill.icon
	text = "" if icon != null else skill.title.left(2).to_upper()
	tooltip_text = skill.title
	disabled = state != SkillManager.SkillState.AVAILABLE
	mouse_filter = Control.MOUSE_FILTER_IGNORE if preview else Control.MOUSE_FILTER_STOP
	match state:
		SkillManager.SkillState.AVAILABLE:
			theme_type_variation = &"SkillAvailable"
		SkillManager.SkillState.UNLOCKED:
			theme_type_variation = &"SkillUnlocked"
		_:
			theme_type_variation = &"SkillLocked"
