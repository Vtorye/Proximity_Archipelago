class_name NavigationPanel
extends PanelContainer
## Compact key and live enterprise breakdown, separate from the world labels.
var overlay: NavigationOverlay
var inspected_cell: Variant = null
var building_hover_active := false
@onready var _legend: VBoxContainer = %Legend
@onready var _heading: Label = %Heading
@onready var _source: Label = %Source
@onready var _detail: RichTextLabel = %Detail
@onready var _clear_trap: Button = %ClearTrap
@onready var _header: WindowHeader = %WindowHeader
var _trap_cell := Vector2i.ZERO
var _elapsed := 0.0
func _ready() -> void:
	var role := NavigationOverlay.Zone
	var masks: Array[int] = [role.WORKER, role.CARRIER, role.WARRIOR, role.WORKER | role.CARRIER,
		role.WORKER | role.WARRIOR, role.CARRIER | role.WARRIOR, role.WORKER | role.CARRIER | role.WARRIOR]
	for index in masks.size():
		%ZoneKey.get_child(index).add_theme_color_override("font_color", NavigationOverlay.zone_color(masks[index]))
	_clear_trap.pressed.connect(AppSettings.play_click)
	_clear_trap.pressed.connect(func():
		if overlay.world.combat != null:
			overlay.world.combat.clear_trap(_trap_cell)
		refresh())
	if overlay != null:
		configure(overlay)

func configure(routes: NavigationOverlay) -> void:
	overlay = routes
	%Formula.text = tr("ui.nav.formula") % str(overlay.world.planner.load_penalty_seconds)
	refresh()

func _process(delta: float) -> void:
	if overlay == null: return
	_elapsed += delta
	if _elapsed >= NavigationOverlay.PRESENTATION.navigation_refresh:
		_elapsed = 0.0
		refresh()
func inspect_cell(cell: Variant) -> void:
	inspected_cell = cell
	refresh()

func refresh() -> void:
	if overlay == null:
		return
	var show_routes: bool = overlay.mode > 0
	var show_reach := overlay.mode == NavigationOverlay.Mode.REACH
	var show_zones := overlay.mode == NavigationOverlay.Mode.ZONES
	var show_scores := show_routes and not show_reach and not show_zones
	var world := overlay.world
	var hovered_building: Building = world.registry.at(overlay.hovered) if building_hover_active else null
	var show_building_hover := hovered_building != null and (hovered_building.royal_order or hovered_building.option != null)
	var inspecting: bool = inspected_cell != null and (not show_building_hover or inspected_cell == overlay.hovered)
	var cell: Vector2i = inspected_cell if inspecting else overlay.hovered
	var map: TileMapLayer = world.map
	var terrain: TileData = map.get_cell_tile_data(cell) if inspecting or show_building_hover or overlay.hover_active or (show_routes and not show_zones) else null
	var building: Building = world.build_controller.demolition_target(cell) if terrain != null else null
	var combat: CombatDirector = overlay.world.combat
	var has_trap: bool = terrain != null and combat != null and combat.traps.has(cell)
	_clear_trap.visible = has_trap and inspecting
	%TrapPrice.visible = _clear_trap.visible
	if has_trap:
		_trap_cell = cell
		_clear_trap.text = "ui.trap.clear_action"
		if _clear_trap.visible:
			BuildCostText.show_price(%TrapPrice, combat.rules.trap_removal_costs, tr("ui.construction.price"))
		_clear_trap.disabled = not overlay.world.inventory.can_afford_all(combat.rules.trap_removal_costs)
	mouse_filter = Control.MOUSE_FILTER_STOP if show_routes or inspecting else Control.MOUSE_FILTER_IGNORE
	visible = show_routes or building != null or has_trap or (inspecting and terrain != null)
	if not visible:
		return
	_header.set_title("ui.nav.terrain" if inspecting and terrain != null else "ui.window.navigation")
	_legend.visible = show_routes
	%Help.visible = show_scores
	%Formula.visible = show_scores
	%Keys.visible = show_scores
	%ReachKey.visible = show_reach
	%ZoneKey.visible = show_zones
	_source.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if show_reach or show_zones else TextServer.AUTOWRAP_OFF
	if show_zones:
		_heading.text = "ui.nav.zones"
		_source.text = "ui.nav.zones_help"
	elif show_reach:
		_heading.text = "ui.nav.reach"
		_source.text = tr("ui.nav.reach_source") % [overlay.reach_origin.x, overlay.reach_origin.y, overlay.reach_capacity] if overlay.reach_origin != TileGrid.NO_CELL else "ui.nav.reach_no_entrance"
		var canteen := overlay.reach_canteen
		%Canteen.text = tr("ui.nav.reach_canteen") % [canteen.x, canteen.y] if canteen != TileGrid.NO_CELL else "ui.nav.reach_no_canteen"
	elif show_routes:
		_heading.text = "ui.nav.entry" if overlay.mode == NavigationOverlay.Mode.ENTRY else "ui.nav.priority"
		_source.text = tr("ui.nav.origin") % [overlay.origin.x, overlay.origin.y, overlay.reference_speed]
	var value: Dictionary = overlay.sample(cell) if not show_zones and (show_routes or terrain != null) else {}
	var description := ""
	var product: ResourceType
	if has_trap:
		description = tr("ui.trap.title") + "\n" + tr("ui.trap.hint")
		if not inspecting:
			description += "\n" + tr("ui.trap.inspect")
	elif building is ConstructionSite:
		description = building.display_title() + "\n" + building.assembly_status()
	elif building is Workplace:
		var workload: String = tr("ui.hud.workload") % [building.working_count(), building.incoming_count(), building.work_slots]
		description = "%s\n%s" % [tr(building.display_title()), workload]
		if building.recipe == null and building.output != null:
			description += "\n" + (tr("ui.source.remaining") % building.remaining_supply if building.finite_supply and overlay.world.inventory.quantities_known else tr("ui.source.infinite"))
			description += "\n" + tr("ui.construction.production_rate") % String.num(building.resource_rate(), 2)
			product = building.output
		elif building.uses_local_inputs():
			for input in building.recipe.inputs:
				description += "\n" + tr("ui.workplace.local_input") % [tr(input.type.display_name), building.local_quantity(input.type), building.local_input_capacity]
			description += "\n" + tr("ui.workplace.local_output") % building.pending_output_amount()
			product = building.recipe.outputs[0].type
		if show_scores:
			description += "\n" + overlay.explanation(building)
	elif building is Port:
		description = tr(building.display_title()) + "\n" + tr("ui.nest.population") % [building.residents.size(), building.resident_limit()]
	elif building is House:
		description = _stock_header(building)
	elif building != null:
		description = tr(building.display_title())
		if building is DefenseBuilding and building.kind == DefenseBuilding.Kind.TOWER:
			description += "\n" + tr("ui.tower.active" if building.staffed() else "ui.tower.inactive")
		if show_scores:
			description += "\n" + (tr("ui.nav.no_path") if not is_finite(value.seconds) else tr("ui.nav.path") % value.seconds)
	elif terrain != null:
		var time: float = overlay.world.planner.travel_seconds(overlay.world.route_service.entry_cost(cell), overlay.reference_speed)
		description = (tr("ui.terrain.entry") % roundi(time * 1000)) if is_finite(time) else tr("ui.terrain.impassable")
	elif not show_zones:
		description = tr("ui.nav.reach_help" if show_reach else "ui.nav.howto")
	if building != null and not has_trap and not building is ConstructionSite:
		var details := _building_details(building)
		if not details.is_empty():
			description += "\n" + "\n".join(details)
	if show_reach and terrain != null and overlay.reach_origin != TileGrid.NO_CELL:
		var reach := overlay.sample_reach(cell)
		var reachable: bool = reach.remaining > 0.0
		var spendable: float = reach.spendable
		if building != null:
			reachable = false
			spendable = -INF
			var workplace := building as Workplace
			var carries_output := workplace == null or not workplace.uses_local_inputs()
			for entry in building.entry_cells():
				var entrance := overlay.sample_reach(entry, carries_output)
				reachable = reachable or entrance.remaining > 0.0
				spendable = maxf(spendable, entrance.spendable)
		var status := tr("ui.nav.reach_budget") % maxf(0.0, spendable) if reachable else tr("ui.nav.reach_unreachable")
		if reachable and building is Workplace:
			var issue := overlay.workplace_reach_issue(building, spendable)
			if not issue.is_empty(): status += "\n" + tr(issue)
		description = status + "\n" + description
	if building is Workplace and not is_equal_approx(building.terrain_yield_multiplier, 1):
		description += "\n" + tr("ui.terrain.harvest") % roundi(building.terrain_yield_multiplier * 100)
	if building is House and building.terrain_capacity_multiplier > 1:
		description += "\n" + tr("ui.terrain.capacity_bonus") % roundi((building.terrain_capacity_multiplier - 1) * 100)
	var combat_target: Building = building.demolition_target if building is ConstructionSite and building.demolition_target != null else building
	if combat != null and combat_target != null and combat.is_spider_target(combat_target):
		description += "\n" + tr("ui.combat.health") % [combat.health(combat_target), combat.maximum_health(combat_target)]
	if inspecting and terrain != null and map is TerrainMap:
		var ground: TerrainType = map.ground_at(cell)
		var surface: TerrainType = map.surface_at(cell)
		var soil := TerrainRules.describe(ground)
		if surface != null and surface != ground:
			soil = tr(surface.display_name) + "\n" + soil
		if not soil.is_empty():
			description += "\n\n" + soil
	_detail.clear()
	_detail.add_text(description)
	if inspecting and not has_trap and building is House:
		_append_stock(building)
	elif not has_trap and building is ConstructionSite:
		for item in building.required:
			_detail.add_text("\n")
			BuildCostText.append_resource(_detail, item.type, "%d / %d" % [building.delivered.get(item.type.id, 0), item.amount])
			var reserved: int = building.reserved_amount(item.type.id)
			if reserved > 0: _detail.add_text("  " + tr("ui.site.reserved") % reserved)
	elif product != null:
		_detail.add_text("\n" + tr("ui.construction.production_resource") + " ")
		BuildCostText.append_resource(_detail, product)
	_detail.add_theme_color_override("default_color", value.get("color", ColonyStyle.color(&"text")))

func _building_details(building: Building) -> PackedStringArray:
	var details := PackedStringArray()
	var option := building.option
	if building is Workplace and building.improvement != null:
		option = building.improvement
	if option != null and not option.description.is_empty():
		details.append(tr(option.description))
	var world := overlay.world
	var ticking := world.match_controller.is_countdown_running()
	var commission := world.tribute_effects.commission_for(building) if world.tribute_effects != null else null
	if commission != null:
		var effects := commission.effect_labels(ticking)
		details.append_array(effects)
		if not effects.is_empty():
			details.append(tr("ui.building.destruction_effects_end"))
		details.append_array(commission.destruction_labels(ticking))
	if ticking and building.demolition_rules is CountdownDemolitionRules and building.demolition_rules.time_penalty > 0.0:
		details.append(tr("ui.building.destruction_time") % String.num(building.demolition_rules.time_penalty, 2))
	if building.royal_order:
		details.append(tr("ui.campaign.royal_protected"))
	return details

func _stock_header(house: House) -> String:
	var inventory: WorldInventory = overlay.world.inventory
	var is_main: bool = house.is_main_nest
	var used: int = inventory.storage_load(null if overlay.world.logistics.main_nest == house else house) if is_main else inventory.depot_fill(house)
	var capacity: int = WorldInventory.base_capacity() if is_main else house.storage_capacity
	return tr("ui.storage.main" if is_main else "ui.storage.local") + "\n" + tr("ui.storage.fill") % [used, capacity]

func _append_stock(house: House) -> void:
	var inventory: WorldInventory = overlay.world.inventory
	for type in inventory.registered_types():
		if type.is_currency:
			continue
		var id: String = str(type.id)
		var count: int = inventory.nest_quantity(house, overlay.world.logistics.main_nest, type)
		_detail.add_text("\n")
		var shortage := overlay.world.population.hire_shortage(house, type) if inventory.quantities_known else 0
		BuildCostText.append_resource(_detail, type, inventory.display_amount(type, count), shortage)
		var order: Dictionary = house.order_of(id)
		if not order.is_empty():
			_detail.add_text("\n  " + tr("ui.order.range") % [order.min, order.max])
		var owed: int = int(house.requests.get(id, 0))
		if owed != 0:
			_detail.add_text("\n  " + tr("ui.order.owed") % owed)
		var arriving: int = int(house.incoming.get(id, 0))
		if arriving > 0:
			_detail.add_text("\n  " + tr("ui.order.arriving") % arriving)
