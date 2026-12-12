@tool
class_name ProgressionTreeIcon
extends ConstructionCard

@export_range(0.0, 1.0, 0.05) var locked_opacity := 0.45

func show_upgrade(upgrade: ProgressionUnlock, skill: SkillDefinition, state: SkillManager.SkillState) -> void:
	show_option(upgrade.option, skill.icon)
	tooltip_text = skill.title
	_image.self_modulate.a = locked_opacity if state == SkillManager.SkillState.LOCKED else 1.0
	if state == SkillManager.SkillState.UNLOCKED:
		set_price([], tr("ui.progression.purchased"))
	else:
		set_price(upgrade.cost)
