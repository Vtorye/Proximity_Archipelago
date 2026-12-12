@tool
extends SkillIcon

func display(skill: SkillDefinition, state: SkillManager.SkillState, preview: bool) -> void:
	super.display(skill, state, preview)
	theme_type_variation = &"CompactButton"
	text = skill.title
	if state == SkillManager.SkillState.UNLOCKED:
		text = skill.title.get_slice("\n", 0) + "\n" + tr("ui.progression.purchased")
	tooltip_text = text
