class_name Progression
extends RefCounted

signal changed

var rules: VoyageRules
var _inventory: WorldInventory
var _build: BuildController
var _match: MatchController
var _purchased: Array[String] = []
var _available: Array[ProgressionUnlock] = []
var _campaign: CampaignIsland
var _prices: PriceService
var _price_scale := 1.0

func configure(definitions: VoyageRules, inventory: WorldInventory, build: BuildController, match_controller: MatchController, has_voyage: bool, campaign: CampaignIsland = null, prices: PriceService = null) -> void:
	rules = definitions
	_inventory = inventory
	_build = build
	_match = match_controller
	_campaign = campaign
	_prices = prices
	_available = rules.upgrades.filter(func(upgrade: ProgressionUnlock) -> bool: return has_voyage or not upgrade.requires_voyage)
	if _prices != null:
		_prices.changed.connect(_refresh_construction_options)
	_refresh_construction_options()

func available_upgrades() -> Array[ProgressionUnlock]:
	return _available.duplicate()

func tribute_preview(cost: Array[ResourceAmount]) -> String:
	if not _match.tribute_enabled:
		return ""
	var remaining := _match.tribute_balance()
	for item in cost:
		if item.type.id == &"royal":
			remaining -= item.amount
	if remaining == _match.tribute_balance() or remaining < 0:
		return ""
	var hint := tr("ui.tribute.purchase") % [remaining, _match.tribute_amount]
	if remaining < _match.tribute_amount:
		hint += "\n" + tr("ui.tribute.short") % (_match.tribute_amount - remaining)
	return hint

func has_purchase(unlock: ProgressionUnlock) -> bool:
	return str(unlock.id) in _purchased

func offers(unlock: ProgressionUnlock) -> bool:
	return _available.has(unlock)

func is_mysterious(unlock: ProgressionUnlock) -> bool:
	return unlock.mystery and (_campaign == null or _campaign.finale == null or not _campaign.finale.revealed)

func set_island(number: int) -> void:
	_price_scale = minf(rules.blueprint_price_limit, 1.0 + maxi(0, number - 1) * rules.blueprint_price_growth)
	changed.emit()

func purchase_price(unlock: ProgressionUnlock) -> Array[ResourceAmount]:
	if _price_scale == 1.0:
		return unlock.cost
	var scaled: Array[ResourceAmount] = []
	for item in unlock.cost:
		scaled.append(_scaled_price(item) if item != null else null)
	return scaled

func _scaled_price(item: ResourceAmount) -> ResourceAmount:
	var price := ResourceAmount.new()
	price.type = item.type
	price.amount = ceili(item.amount * _price_scale)
	return price

func can_buy(unlock: ProgressionUnlock) -> bool:
	if unlock == null or unlock.purchase_construction or has_purchase(unlock):
		return false
	return _match.is_active() and _meets_requirements(unlock) and _inventory.can_afford_all(purchase_price(unlock))

func construction_price(unlock: ProgressionUnlock, pending: Dictionary[String, int] = {}) -> Array[ResourceAmount]:
	return _prices.quote(unlock.option, pending) if _prices != null else unlock.option.costs

func can_buy_construction(unlock: ProgressionUnlock, pending: Dictionary[String, int] = {}) -> bool:
	return unlock != null and unlock.purchase_construction and unlock.option != null and _match.is_active() \
		and _meets_requirements(unlock) and _inventory.can_afford_all(construction_price(unlock, pending))

func _meets_requirements(unlock: ProgressionUnlock) -> bool:
	if not offers(unlock):
		return false
	if is_mysterious(unlock) or (unlock.minimum_island > 0 and (_campaign == null or _campaign.number < unlock.minimum_island)):
		return false
	var construction := unlock.required_construction
	if construction != null:
		var event := GameEvents.Kind.TERRAIN_CHANGED if construction is TileBuildOption else GameEvents.Kind.BUILDING_BUILT
		if _prices == null or _prices.event_count(event, construction.id) < unlock.required_construction_count:
			return false
	for requirement in unlock.construction_requirements:
		if requirement == null or not requirement.is_met(_prices):
			return false
	for required in unlock.required_upgrades():
		if required == null or not has_purchase(required):
			return false
	return true

func _refresh_construction_options() -> void:
	var options := _build.options
	var updated := options.duplicate()
	for unlock in _available:
		if unlock.purchase_construction and unlock.option != null:
			if _meets_requirements(unlock):
				if not updated.has(unlock.option):
					updated.append(unlock.option)
			else:
				updated.erase(unlock.option)
	if updated != options:
		_build.set_available_options(updated)

func try_buy(unlock: ProgressionUnlock) -> bool:
	if not can_buy(unlock):
		return false
	_inventory.begin_update()
	if not _inventory.try_spend_all(purchase_price(unlock)):
		_inventory.end_update()
		return false
	_grant(unlock)
	_inventory.end_update()
	changed.emit()
	return true

func _grant(unlock: ProgressionUnlock) -> void:
	if unlock.purchase_construction:
		return
	_purchased.append(str(unlock.id))
	if unlock.option != null:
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
		if unlock.option != null and str(unlock.option.id) in ids and not has_purchase(unlock):
			_grant(unlock)

func grant_blueprints(options: Array[BuildOption]) -> void:
	if options.is_empty():
		return
	for unlock in _available:
		if unlock.option != null and unlock.option in options and not has_purchase(unlock):
			_grant(unlock)
	changed.emit()
	changed.emit()
