@tool
class_name ProgressionTreeIcon
extends ConstructionCard

const REQUIREMENTS_TOOLTIP: PackedScene = preload("res://game/campaign/ui/progression_requirements_tooltip.tscn")

@export_range(0.0, 1.0, 0.05) var locked_opacity := 0.45

func _make_custom_tooltip(for_text: String) -> Control:
	if not for_text.contains("\n"):
		return null
	var label := REQUIREMENTS_TOOLTIP.instantiate() as Label
	var font_size := get_theme_font_size(&"font_size", &"TooltipLabel")
	var default_theme := ColonyStyle.theme_for_text_size(ColonyStyle.TYPOGRAPHY.default_index)
	var default_font_size := default_theme.get_font_size(&"font_size", &"TooltipLabel")
	var width := roundf(label.custom_minimum_size.x * font_size / default_font_size)
	label.custom_minimum_size.x = width
	label.custom_maximum_size.x = width
	label.text = for_text
	return label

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
