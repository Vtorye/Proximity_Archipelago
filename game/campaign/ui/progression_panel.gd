@tool
class_name ProgressionPanel
extends PanelContainer

signal buy_requested(unlock: ProgressionUnlock)
signal construction_requested(option: BuildOption)
signal info_requested(unlock: ProgressionUnlock)

## Rules shown when editing this scene. The running game uses its world's rules.
@export var preview_rules: VoyageRules:
	set(value):
		preview_rules = value
		if Engine.is_editor_hint() and is_node_ready():
			_show_rules(preview_rules)
@export var skill_tree: SkillTreeView
@export_tool_button("Update Layout") var _update_layout = _sync_editor_layout

var _progression: Progression
var _art: ArtCatalog
var _upgrades: Dictionary[StringName, ProgressionUnlock] = {}
var _locale := ""
var _preview: TranslationDomain
var _pending_prices: Dictionary[String, int] = {}

func _ready() -> void:
	skill_tree.button_display_requested.connect(_show_card)
	if Engine.is_editor_hint():
		_show_rules(preview_rules)
	else:
		skill_tree.skill_pressed.connect(_on_skill_pressed)

func configure(progression: Progression, art: ArtCatalog) -> void:
	_progression = progression
	_art = art
	_show_rules(progression.rules)
	skill_tree.bind_state_provider(_skill_state)
	if progression.rules != preview_rules:
		skill_tree.sync_layout()

func refresh(pending: Dictionary[String, int] = {}) -> void:
	if _progression == null:
		return
	_pending_prices = pending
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
	_preview = _preview_translations() if Engine.is_editor_hint() else null
	var definition := SkillTreeDefinition.new()
	if rules != null:
		for unlock in rules.upgrades:
			if unlock == null:
				definition.skills.append(null)
				continue
			_upgrades[unlock.id] = unlock
			var skill := SkillDefinition.new()
			skill.id = unlock.id
			if unlock.option != null:
				# Generic getters also read resource placeholders in the editor.
				skill.icon = _art.build_icon(unlock.option) if _art != null else unlock.option.get(&"icon") as Texture2D
			else:
				skill.icon = unlock.icon
			skill.title = _display_text(unlock.display_title())
			for required in unlock.required_upgrades():
				skill.prerequisites.append(required.id if required != null else &"")
			definition.skills.append(skill)
	skill_tree.show_definition(definition)

func _show_card(button: Button, skill: SkillDefinition, state: SkillManager.SkillState) -> void:
	var card := button as ProgressionTreeIcon
	if card == null:
		return
	var upgrade := _upgrades[skill.id]
	var cost := _progression.purchase_price(upgrade) if _progression != null else upgrade.cost
	if upgrade.purchase_construction and upgrade.option != null:
		cost = _progression.construction_price(upgrade, _pending_prices) if _progression != null else upgrade.option.get(&"costs")
	card.show_upgrade(upgrade, skill, state, cost, _display_text)
	if _progression != null and state == SkillManager.SkillState.AVAILABLE:
		var preview := _progression.tribute_preview(cost)
		if not preview.is_empty():
			card.tooltip_text += "\n" + preview
	if not Engine.is_editor_hint():
		var handler := _on_info_requested.bind(skill.id)
		if not card.info_requested.is_connected(handler):
			card.info_requested.connect(handler)

func _on_info_requested(_option: BuildOption, id: StringName) -> void:
	info_requested.emit(_upgrades[id])

func _preview_translations() -> TranslationDomain:
	# The editor's main translation domain does not contain project messages.
	var domain := TranslationDomain.new()
	domain.set_locale_override(TranslationServer.get_tool_locale())
	for path: String in ProjectSettings.get_setting("internationalization/locale/translations", []):
		var translation := load(path) as Translation
		if translation != null:
			domain.add_translation(translation)
	return domain

func _display_text(key: String) -> String:
	return str(_preview.translate(key)) if _preview != null else tr(key)

func _skill_state(id: StringName) -> SkillManager.SkillState:
	var unlock := _upgrades.get(id) as ProgressionUnlock
	if unlock == null or not _progression.offers(unlock):
		return SkillManager.SkillState.HIDDEN
	if _progression.is_mysterious(unlock):
		return SkillManager.SkillState.UNKNOWN
	if _progression.has_purchase(unlock):
		return SkillManager.SkillState.UNLOCKED
	var available := _progression.can_buy_construction(unlock, _pending_prices) if unlock.purchase_construction else _progression.can_buy(unlock)
	return SkillManager.SkillState.AVAILABLE if available else SkillManager.SkillState.LOCKED

func _on_skill_pressed(id: StringName) -> void:
	var unlock := _upgrades.get(id) as ProgressionUnlock
	if unlock != null:
		AppSettings.play_click()
		if unlock.purchase_construction:
			if _progression.can_buy_construction(unlock, _pending_prices):
				construction_requested.emit(unlock.option)
		else:
			buy_requested.emit(unlock)
