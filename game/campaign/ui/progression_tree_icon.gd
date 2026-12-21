@tool
class_name ProgressionTreeIcon
extends ConstructionCard

@export_range(0.0, 1.0, 0.05) var locked_opacity := 0.45

func show_upgrade(upgrade: ProgressionUnlock, skill: SkillDefinition, state: SkillManager.SkillState,
		cost: Array[ResourceAmount], translate: Callable) -> void:
	if state == SkillManager.SkillState.UNKNOWN:
		show_option(null, null)
		set_price([], "?")
		tooltip_text = ""
		_info.hide()
		return
	show_option(upgrade.option, skill.icon)
	_info.visible = upgrade.option != null
	var requirements := upgrade.requirement_labels(translate)
	tooltip_text = skill.title
	if not requirements.is_empty():
		tooltip_text += "\n" + (String(translate.call("ui.progression.requires")) % ", ".join(requirements))
	_image.self_modulate.a = locked_opacity if state == SkillManager.SkillState.LOCKED else 1.0
	if state == SkillManager.SkillState.UNLOCKED:
		set_price([], translate.call("ui.progression.purchased"))
	else:
		set_price(cost)
