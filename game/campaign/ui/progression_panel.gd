@tool
class_name ProgressionPanel
extends PanelContainer

signal buy_requested(unlock: ProgressionUnlock)

## Rules shown when editing this scene. The running game uses its world's rules.
@export var preview_rules: VoyageRules:
	set(value):
		preview_rules = value
		if Engine.is_editor_hint() and is_node_ready():
			_show_rules(preview_rules)
@export var skill_tree: SkillTreeView
@export_tool_button("Update Layout") var _update_layout = _sync_editor_layout

var _progression: Progression
var _upgrades: Dictionary[StringName, ProgressionUnlock] = {}
var _locale := ""

func _ready() -> void:
	if Engine.is_editor_hint():
		_show_rules(preview_rules)
	else:
		skill_tree.skill_pressed.connect(_on_skill_pressed)

func configure(progression: Progression) -> void:
	_progression = progression
	_show_rules(progression.rules)
	skill_tree.bind_state_provider(_skill_state)
	if progression.rules != preview_rules:
		skill_tree.sync_layout()

func refresh() -> void:
	if _progression == null:
		return
	if _locale != TranslationServer.get_locale():
		_show_rules(_progression.rules)
	skill_tree.refresh()

func _sync_editor_layout() -> void:
	if preview_rules == null:
		push_warning("Assign Preview Rules before updating the upgrade tree layout.")
		return
	_show_rules(preview_rules)
	skill_tree.sync_layout()

func _show_rules(rules: VoyageRules) -> void:
	_upgrades.clear()
	_locale = TranslationServer.get_locale()
	var preview := _preview_translations() if Engine.is_editor_hint() else null
	var definition := SkillTreeDefinition.new()
	if rules != null:
		for unlock in rules.upgrades:
			if unlock == null:
				definition.skills.append(null)
				continue
			_upgrades[unlock.id] = unlock
			var skill := SkillDefinition.new()
			skill.id = unlock.id
			var title := unlock.title
			if unlock.option != null:
				# Generic getters also read resource placeholders in the editor.
				skill.icon = unlock.option.get(&"icon") as Texture2D
				if title.is_empty():
					title = unlock.option.get(&"display_name")
			var price := PackedStringArray()
			for cost in unlock.cost:
				var type := cost.get(&"type") as ResourceType if cost != null else null
				if type != null:
					price.append("%s ×%d" % [_display_text(type.get(&"display_name"), preview), cost.get(&"amount")])
			skill.title = str(skill.id) if title.is_empty() else _display_text(title, preview)
			if not price.is_empty():
				skill.title += "\n" + ", ".join(price)
			for required in unlock.required_upgrades():
				skill.prerequisites.append(required.id if required != null else &"")
			definition.skills.append(skill)
	skill_tree.show_definition(definition)

func _preview_translations() -> TranslationDomain:
	# The editor's main translation domain does not contain project messages.
	var domain := TranslationDomain.new()
	domain.set_locale_override(TranslationServer.get_tool_locale())
	for path: String in ProjectSettings.get_setting("internationalization/locale/translations", []):
		var translation := load(path) as Translation
		if translation != null:
			domain.add_translation(translation)
	return domain

func _display_text(key: String, preview: TranslationDomain) -> String:
	return str(preview.translate(key)) if preview != null else tr(key)

func _skill_state(id: StringName) -> SkillManager.SkillState:
	var unlock := _upgrades.get(id) as ProgressionUnlock
	if unlock == null or not _progression.offers(unlock):
		return SkillManager.SkillState.HIDDEN
	if _progression.has_purchase(unlock):
		return SkillManager.SkillState.UNLOCKED
	return SkillManager.SkillState.AVAILABLE if _progression.can_buy(unlock) else SkillManager.SkillState.LOCKED

func _on_skill_pressed(id: StringName) -> void:
	var unlock := _upgrades.get(id) as ProgressionUnlock
	if unlock != null:
		AppSettings.play_click()
		buy_requested.emit(unlock)
