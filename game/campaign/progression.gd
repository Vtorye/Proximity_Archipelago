class_name Progression
extends RefCounted

signal changed

var rules: VoyageRules
var _inventory: WorldInventory
var _build: BuildController
var _match: MatchController
var _purchased: Array[String] = []
var _available: Array[ProgressionUnlock] = []

func configure(definitions: VoyageRules, inventory: WorldInventory, build: BuildController, match_controller: MatchController, has_voyage: bool) -> void:
	rules = definitions
	_inventory = inventory
	_build = build
	_match = match_controller
	_available = rules.upgrades.filter(func(upgrade: ProgressionUnlock) -> bool: return has_voyage or not upgrade.requires_voyage)

func available_upgrades() -> Array[ProgressionUnlock]:
	return _available.duplicate()

func has_purchase(unlock: ProgressionUnlock) -> bool:
	return str(unlock.id) in _purchased

func offers(unlock: ProgressionUnlock) -> bool:
	return _available.has(unlock)

func can_buy(unlock: ProgressionUnlock) -> bool:
	if unlock == null or not offers(unlock) or not _match.is_active() or has_purchase(unlock):
		return false
	for required in unlock.required_upgrades():
		if required == null or not has_purchase(required):
			return false
	return _inventory.can_afford_all(unlock.cost)

func try_buy(unlock: ProgressionUnlock) -> bool:
	if not can_buy(unlock):
		return false
	_inventory.begin_update()
	if not _inventory.try_spend_all(unlock.cost):
		_inventory.end_update()
		return false
	_grant(unlock)
	_inventory.end_update()
	changed.emit()
	return true

func _grant(unlock: ProgressionUnlock) -> void:
	_purchased.append(str(unlock.id))
	_build.unlock_option(unlock.option, unlock.replaces)

func capture_state(travelling := false) -> Array[String]:
	var ids: Array[String] = []
	for unlock in _available:
		if has_purchase(unlock) and (not travelling or unlock.carries_to_next_island):
			ids.append(str(unlock.id))
	return ids

func restore_state(ids: Array) -> void:
	for unlock in _available:
		# Older voyages may already have granted a replacement as a task reward.
		var legacy_replacement := unlock.replaces != null and _build.options.has(unlock.option)
		if not has_purchase(unlock) and (str(unlock.id) in ids or legacy_replacement):
			_grant(unlock)
	changed.emit()

func restore_legacy_options(ids: Array) -> void:
	for unlock in _available:
		if str(unlock.option.id) in ids and not has_purchase(unlock):
			_grant(unlock)
	changed.emit()
