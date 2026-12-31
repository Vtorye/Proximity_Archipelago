class_name BuildController
extends Node
## Commits validated placement commands; occupancy belongs to the world registry.

signal built(option: BuildOption, cell: Vector2i)
signal order_placed
signal order_completed(order: TaskBuildOrder)
signal changed
signal options_changed

@export var catalog: BuildCatalog
@export var physical_construction := true
## Share of the build cost returned on demolition. Zero disables refunds.
@export_range(0.0, 1.0, 0.01) var demolish_refund_ratio := 0.0
var construction: ConstructionService
var terrain: TerrainRules
var prices: PriceService
var registry: BuildingRegistry
var population: ColonyPopulation
var logistics: ColonyLogistics
var map: TileMapLayer
var buildings: Node2D
var inventory: WorldInventory
var route_service: RouteService
var options: Array[BuildOption]:
	get:
		return _options.duplicate()
var _options: Array[BuildOption] = []
var can_place_order: Callable
## Optional session restriction for player-initiated building and demolition.
var placement_allowed: Callable
## Optional limit for the current player demolition plan. Zero allows any number of targets.
var demolition_limit := 0
var _committing := false
var last_result := PlacementCheck.new()

func configure(tile_map: TileMapLayer, building_root: Node2D, stock: WorldInventory, available_options: Array[BuildOption]) -> void:
	map = tile_map
	buildings = building_root
	inventory = stock
	set_available_options(available_options)

func set_available_options(available_options: Array[BuildOption]) -> void:
	var availability_changed := _options != available_options
	_options = available_options.duplicate()
	if prices != null:
		prices.track_options(_options)
	if availability_changed:
		options_changed.emit()

## Returns true only when the option was added. An upgrade may take an existing slot.
func unlock_option(option: BuildOption, replaces: BuildOption = null) -> bool:
	if option == null or _options.has(option):
		return false
	var position := -1
	if replaces != null:
		position = _options.find_custom(func(current: BuildOption) -> bool: return current.id == replaces.id)
	if position >= 0:
		_options[position] = option
	else:
		_options.append(option)
	if prices != null:
		prices.track_options(_options)
	options_changed.emit()
	return true

func initial_options(endless := false) -> Array[BuildOption]:
	if catalog == null:
		return []
	var available := catalog.options.duplicate()
	if map is TerrainMap and map.ports_enabled and catalog.port != null:
		available.append(catalog.port)
	if endless:
		for option in catalog.endless_options:
			if not available.has(option):
				available.append(option)
	return available

func footprint_at(option: BuildOption, cell: Vector2i) -> Array[Vector2i]:
	return _footprint(option, cell)

func check(option: BuildOption, cell: Vector2i) -> PlacementCheck:
	var placement: PlacementCheck = placement_check(option, cell)
	if not placement.allowed():
		return placement
	var command := BuildCommand.create(cell, option)
	return PlacementCheck.result(_funding({command: price(option, cell)}, []).code)

## Geometry-only check for a draft. The final command validates its entire budget and grid.
func placement_check(option: BuildOption, cell: Vector2i, removed: Array[Building] = [], order: TaskBuildOrder = null) -> PlacementCheck:
	if _committing:
		return PlacementCheck.result(PlacementCheck.Code.BUSY)
	if placement_allowed.is_valid() and not placement_allowed.call(option, cell, order):
		return PlacementCheck.result(PlacementCheck.Code.TUTORIAL_RESTRICTED)
	if option == null:
		return PlacementCheck.result(PlacementCheck.Code.INVALID_OPTION)
	if order != null and (not can_place_order.is_valid() or not can_place_order.call(order) or order.variant.building != option):
		return PlacementCheck.result(PlacementCheck.Code.INVALID_OPTION)
	if order == null and not _options.has(option):
		return PlacementCheck.result(PlacementCheck.Code.INVALID_OPTION)
	if construction != null and construction.at(cell, option is TileBuildOption) != null and not removed.has(construction.at(cell, option is TileBuildOption)):
		return PlacementCheck.result(PlacementCheck.Code.OCCUPIED)
	# Soil permissions follow the selected cell. The whole footprint must still fit.
	if terrain != null and terrain.restricts(option, cell):
		return PlacementCheck.result(PlacementCheck.Code.SOIL_RESTRICTED)
	if option is WorkplaceUpgradeOption:
		var workplace := registry.at(cell) as Workplace
		if workplace == null or removed.has(workplace) or not workplace.accepts_improvement(option):
			return PlacementCheck.result(PlacementCheck.Code.RESOURCE_SITE)
		return PlacementCheck.new()
	if option is TileBuildOption:
		var tile: TileBuildOption = option as TileBuildOption
		var source: TileSetAtlasSource = map.tile_set.get_source(tile.source_id) as TileSetAtlasSource if map.tile_set.has_source(tile.source_id) else null
		if source == null or not source.has_tile(tile.atlas_coords) or not source.has_alternative_tile(tile.atlas_coords, tile.alternative_tile):
			return PlacementCheck.result(PlacementCheck.Code.INVALID_TILE)
		var key := Vector4i(tile.source_id, tile.atlas_coords.x, tile.atlas_coords.y, tile.alternative_tile)
		var result: Vector4i = map.result_key(cell, key) if map is TerrainMap else key
		if map.get_cell_source_id(cell) == result.x and map.get_cell_atlas_coords(cell) == Vector2i(result.y, result.z) and map.get_cell_alternative_tile(cell) == result.w:
			return PlacementCheck.result(PlacementCheck.Code.ALREADY_PLACED)
	elif option is SceneBuildOption:
		if option.scene == null or option.occupied_cells.is_empty() or not option.occupied_cells.has(Vector2i.ZERO) or option.spawn_count < 0 or option.spawn_speed <= 0.0:
			return PlacementCheck.result(PlacementCheck.Code.INVALID_BUILDING)
		if (option.blocks_movement or option.requires_water) and option.entry_offsets.is_empty():
			return PlacementCheck.result(PlacementCheck.Code.INVALID_BUILDING)
		if not allows_another(option, removed):
			return PlacementCheck.result(PlacementCheck.Code.INSTANCE_LIMIT)
	else:
		return PlacementCheck.result(PlacementCheck.Code.INVALID_OPTION)
	var water_site: bool = option is SceneBuildOption and option.requires_water
	for target in _footprint(option, cell):
		if map.get_cell_source_id(target) == -1:
			return PlacementCheck.result(PlacementCheck.Code.OUTSIDE_MAP)
		var tile_data: TileData = map.get_cell_tile_data(target)
		if water_site:
			var surface: TerrainType = map.surface_at(target) if map is TerrainMap else null
			if surface == null or surface.kind != TerrainType.Kind.WATER:
				return PlacementCheck.result(PlacementCheck.Code.WATER_REQUIRED)
		else:
			if map.tile_set.get_custom_data_layer_by_name("buildable") >= 0 and not tile_data.get_custom_data("buildable"):
				return PlacementCheck.result(PlacementCheck.Code.UNBUILDABLE)
			if not route_service.walkable(target) and not removed.has(registry.at(target)):
				return PlacementCheck.result(PlacementCheck.Code.IMPASSABLE)
		if registry.at(target) != null and not removed.has(registry.at(target)) and (option is SceneBuildOption or not option.allow_when_occupied):
			return PlacementCheck.result(PlacementCheck.Code.OCCUPIED)
	if water_site and not option.entries_at(cell).any(route_service.walkable):
		return PlacementCheck.result(PlacementCheck.Code.SHORE_REQUIRED)
	return PlacementCheck.new()

func allows_another(option: SceneBuildOption, removed: Array[Building], planned: int = 0) -> bool:
	if option.instance_limit == 0:
		return true
	var count := planned
	for building in registry.all():
		if not removed.has(building) and building.option != null and building.option.id == option.id:
			count += 1
	return count < option.instance_limit

func can_build(option: BuildOption, cell: Vector2i) -> bool:
	return check(option, cell).allowed()

func funding_check(commands: Array[BuildCommand], removed: Array[Building]) -> PlacementCheck:
	return PlacementCheck.result(_funding(_quote_orders(commands), removed).code)

func plan_costs(commands: Array[BuildCommand]) -> Array[ResourceAmount]:
	var result: Array[ResourceAmount] = []
	for quote: Array in _quote_orders(commands).values():
		result.append_array(quote)
	return result

func _quote_orders(commands: Array[BuildCommand]) -> Dictionary:
	if prices != null:
		return prices.quote_commands(commands)
	var quotes := {}
	for command in commands:
		if command.is_courier_demolition():
			quotes[command] = command.removed_building.demolition_rules.costs
		elif not command.is_removal():
			quotes[command] = command.option.costs
	return quotes

func _funding(quotes: Dictionary, removed: Array[Building]) -> Dictionary:
	var costs: Array[ResourceAmount] = []
	for quote: Array in quotes.values():
		costs.append_array(quote)
	if construction == null:
		for command: BuildCommand in quotes:
			if command != null and command.is_courier_demolition():
				return {"code": PlacementCheck.Code.NO_BUILD_COVERAGE}
	if construction == null and not inventory.can_afford_all(costs, true, true):
		return {"code": PlacementCheck.Code.RESOURCES}
	var allocations := {}
	if construction != null:
		var immediate: Array[ResourceAmount] = []
		for command: BuildCommand in quotes:
			if not _uses_couriers(command, quotes[command]):
				immediate.append_array(quotes[command])
		if not inventory.can_afford_all(immediate, true, true):
			return {"code": PlacementCheck.Code.RESOURCES}
		# Instant purchases still need the treasury. Reserve their share before allocating crates.
		var treasury := {}
		for item in immediate:
			treasury[item.type.id] = int(treasury.get(item.type.id, 0)) + item.amount
		var suppliers := {}
		var deferred: Array[BuildCommand] = []
		var upfront := immediate.duplicate()
		for command: BuildCommand in quotes:
			if not _uses_couriers(command, quotes[command]):
				continue
			var entries := command.removed_building.entry_cells() if command.is_courier_demolition() else construction_entries(command.option, command.cell)
			var building_port := command.option != null and catalog != null and command.option == catalog.port
			var supply := construction.plan_supply(entries, command.cell, building_port, removed)
			if supply.code != PlacementCheck.Code.OK: return {"code": supply.code}
			suppliers[command] = supply.sources
			if supply.coastal and not command.is_courier_demolition():
				deferred.append(command)
			else:
				upfront.append_array(quotes[command])
		if not inventory.can_afford_all(upfront, false, true):
			return {"code": PlacementCheck.Code.RESOURCES}
		var batch: Variant = inventory.allocate_build_batch(quotes, suppliers, logistics.main_nest, treasury, deferred)
		if batch == null:
			return {"code": PlacementCheck.Code.NO_BUILD_SUPPLY}
		allocations = batch
	return {"code": PlacementCheck.Code.OK, "crates": allocations, "costs": costs}

func _uses_couriers(command: BuildCommand, quote: Array[ResourceAmount]) -> bool:
	return command.is_courier_demolition() or ConstructionService.needs_builders(command.option, quote)

func construction_entries(option: BuildOption, cell: Vector2i) -> Array[Vector2i]:
	if option is SceneBuildOption:
		if catalog != null and option == catalog.port:
			return Port.shore_entries(option, cell, route_service.snapshot())
		return option.entries_at(cell)
	if option is WorkplaceUpgradeOption:
		var workplace := registry.at(cell) as Workplace
		if workplace != null:
			return workplace.entry_cells()
		return []
	return [cell]

func try_build(option: BuildOption, cell: Vector2i, order: TaskBuildOrder = null) -> bool:
	return try_build_plan([BuildCommand.create(cell, option, order)])

## All placements either commit together or leave stock, buildings, and navigation untouched.
func try_build_batch(commands: Dictionary[Vector2i, BuildOption]) -> bool:
	var plan: Array[BuildCommand] = []
	for cell in commands: plan.append(BuildCommand.create(cell, commands[cell]))
	return try_build_plan(plan)

func try_build_plan(commands: Array[BuildCommand]) -> bool:
	last_result = PlacementCheck.new()
	if _committing:
		last_result = PlacementCheck.result(PlacementCheck.Code.BUSY)
		return false
	if commands.is_empty():
		return true
	var removed: Array[Building] = []
	var removed_improvements: Array[Workplace] = []
	var demolition_orders: Dictionary[Building, BuildCommand] = {}
	var placements: Array[BuildCommand] = []
	for command in commands:
		if command == null:
			last_result = PlacementCheck.result(PlacementCheck.Code.INVALID_OPTION)
			return false
		if command.is_removal():
			if demolition_limit > 0 and removed.size() + removed_improvements.size() + demolition_orders.size() >= demolition_limit:
				last_result = PlacementCheck.result(PlacementCheck.Code.INSTANCE_LIMIT)
				return false
			if placement_allowed.is_valid() and not placement_allowed.call(null, command.cell, null):
				last_result = PlacementCheck.result(PlacementCheck.Code.TUTORIAL_RESTRICTED)
				return false
			var building: Building = command.removed_building
			if not is_instance_valid(building) or demolition_target(command.cell) != building \
					or removed.has(building) or demolition_orders.has(building) \
					or (building is Workplace and removed_improvements.has(building)):
				last_result = PlacementCheck.result(PlacementCheck.Code.NO_BUILDING)
				return false
			if building is StockDepot and logistics != null and not logistics.can_remove(building):
				last_result = PlacementCheck.result(PlacementCheck.Code.STOCK_DEPOT)
				return false
			if building.royal_order:
				last_result = PlacementCheck.result(PlacementCheck.Code.ROYAL_PROTECTED)
				return false
			if command.is_courier_demolition():
				last_result = _courier_demolition_check(building)
				if not last_result.allowed():
					return false
				demolition_orders[building] = command
			elif building is Workplace and building.improvement != null:
				removed_improvements.append(building)
			else:
				removed.append(building)
		else:
			placements.append(command)
	var quotes: Dictionary = {}
	var funding: Dictionary = {}
	var cells: Array[Vector2i] = []
	for building in removed: cells.append_array(building.footprint())
	var occupied: Dictionary[Vector2i, bool] = {}
	var terrain: Dictionary[Vector2i, bool] = {}
	var planned_instances: Dictionary[StringName, int] = {}
	var planned_tasks: Dictionary[TaskSpec, bool] = {}
	var candidates: Array[Building] = []
	for command in placements:
		var cell: Vector2i = command.cell
		var option: BuildOption = command.option
		last_result = placement_check(option, cell, removed, command.order)
		if not last_result.allowed():
			break
		if command.order != null:
			if planned_tasks.has(command.order.task):
				last_result = PlacementCheck.result(PlacementCheck.Code.INSTANCE_LIMIT)
				break
			planned_tasks[command.order.task] = true
		if option is SceneBuildOption:
			var already_planned: int = planned_instances.get(option.id, 0)
			if not allows_another(option, removed, already_planned):
				last_result = PlacementCheck.result(PlacementCheck.Code.INSTANCE_LIMIT)
				break
			planned_instances[option.id] = already_planned + 1
		var layer: Dictionary[Vector2i, bool] = terrain if option is TileBuildOption else occupied
		for target in _footprint(option, cell):
			if layer.has(target):
				last_result = PlacementCheck.result(PlacementCheck.Code.OCCUPIED)
				break
			cells.append(target)
			layer[target] = true
		if not last_result.allowed():
			break
		if option is SceneBuildOption:
			var candidate: Node = option.scene.instantiate()
			if not candidate is Building:
				candidate.free()
				last_result = PlacementCheck.result(PlacementCheck.Code.INVALID_BUILDING)
				break
			var building: Building = candidate as Building
			building.colony_owned = true
			building.royal_order = option is TributeBuildOption and command.order != null
			candidates.append(building)
			if building is Port:
				building.shore = construction_entries(option, cell)
			if not building.setup(cell, option):
				last_result = PlacementCheck.result(PlacementCheck.Code.INVALID_BUILDING)
				break
	if last_result.allowed():
		quotes = _quote_orders(commands)
		funding = _funding(quotes, removed)
		last_result = PlacementCheck.result(funding.code)
	var safety: ConstructionSafety
	if last_result.allowed():
		safety = _safety()
		last_result = PlacementCheck.result(safety.check(placements, candidates, removed))
		if last_result.allowed() and not funding.crates.is_empty():
			# Queued sites use the full plan for preflight, but do not close their cells yet.
			var immediate: Array[BuildCommand] = []
			var buildings_now: Array[Building] = []
			var scene_index := 0
			for command in placements:
				if not funding.crates.has(command):
					immediate.append(command)
					if command.option is SceneBuildOption:
						buildings_now.append(candidates[scene_index])
				if command.option is SceneBuildOption:
					scene_index += 1
			last_result = PlacementCheck.result(safety.check(immediate, buildings_now, removed))
	if not last_result.allowed():
		for candidate in candidates: candidate.free()
		return false
	# No awaits or notifications until the world and inventory agree.
	_committing = true
	inventory.begin_update()
	var allocations: Dictionary = funding.crates
	var queued_candidates: Array[Building] = []
	if construction == null:
		inventory.try_spend_all(funding.costs, true, true)
	else:
		for crates: Dictionary in allocations.values():
			inventory.debit_build_materials(crates, logistics.main_nest)
		for command in placements:
			if not allocations.has(command):
				inventory.try_spend_all(quotes[command], true, true)
	for command in placements:
		var cell: Vector2i = command.cell
		var option: BuildOption = command.option
		if option is TileBuildOption and not allocations.has(command):
			apply_surface(option, cell)
	for workplace in removed_improvements:
		var definition: WorkplaceUpgradeOption = workplace.improvement
		workplace.remove_improvement()
		_refund_for_demolish(definition)
		if prices != null: prices.record(GameEvents.Kind.BUILDING_DEMOLISHED, definition.id)
	for command in placements:
		if command.option is WorkplaceUpgradeOption and not allocations.has(command):
			var workplace := registry.at(command.cell) as Workplace
			workplace.install_improvement(command.option)
	for building in removed:
		if building is ConstructionSite:
			_remove_site(building)
			continue
		if construction != null:
			var pending: ConstructionSite = construction.at(building.cell)
			if pending != null: _remove_site(pending)
		_refund_for_demolish(building.option)
		building.demolish()
		if prices != null: prices.record(GameEvents.Kind.BUILDING_DEMOLISHED, building.option.id if building.option != null else &"initial")
		building.free()
	var candidate_index := 0
	for command: BuildCommand in demolition_orders.values():
		construction.enqueue_demolition(command.removed_building, quotes[command], allocations[command])
	for command in placements:
		var candidate: Building
		if command.option is SceneBuildOption:
			candidate = candidates[candidate_index]
			candidate_index += 1
		if allocations.has(command):
			construction.enqueue(command, candidate, quotes[command], allocations[command])
			if candidate != null: queued_candidates.append(candidate)
	for candidate in queued_candidates: candidates.erase(candidate)
	_evacuate_ants(safety.exits)
	var blocked: Array[Vector2i] = registry.blocked_cells()
	for candidate in candidates:
		if candidate.blocks_movement():
			blocked.append_array(candidate.footprint())
	# New residents must see the final grid when the registry announces their home.
	route_service.update_cells(cells, blocked)
	for candidate in candidates:
		candidate.position = buildings.to_local(route_service.cell_to_world(candidate.cell))
		buildings.add_child(candidate)
		registry.register(candidate)
	_committing = false
	inventory.end_update()
	for command in placements:
		if allocations.has(command):
			if command.order != null: order_placed.emit()
			continue
		if prices != null: prices.record(GameEvents.Kind.TERRAIN_CHANGED if command.option is TileBuildOption else GameEvents.Kind.BUILDING_BUILT, command.option.id)
		built.emit(command.option, command.cell)
		if command.order != null: order_completed.emit(command.order)
		if command.option is SceneBuildOption and command.option.lifetime_seconds > 0.0:
			_start_lifetime(registry.at(command.cell), command.option.lifetime_seconds)
	if not removed_improvements.is_empty() or placements.any(func(command: BuildCommand) -> bool: return command.option is WorkplaceUpgradeOption):
		population.planner.queue_workplace_refresh()
	changed.emit()
	return true

func _evacuate_ants(exits: Dictionary[AntAgent, Vector2i]) -> void:
	for ant in exits:
		if is_instance_valid(ant):
			ant.step_clear_of_construction(exits[ant])

func toggle_gate(gate: Gate) -> bool:
	if _committing or registry.at(gate.cell) != gate or not gate.colony_owned:
		return false
	gate.set_open(not gate.is_open())
	if not gate.is_open():
		var safety := _safety()
		if safety.check([], [gate]) != PlacementCheck.Code.OK:
			gate.set_open(true)
			return false
		_evacuate_ants(safety.exits)
	route_service.update_cells(gate.footprint(), registry.blocked_cells())
	return true

func _start_lifetime(building: Building, seconds: float) -> void:
	if not building.lifetime_expired.is_connected(_expire_building):
		building.lifetime_expired.connect(_expire_building, CONNECT_ONE_SHOT)
	building.start_lifetime(seconds)

func _expire_building(building: Building) -> void:
	if not is_instance_valid(building) or building.is_queued_for_deletion(): return
	var cells := building.footprint()
	building.demolish()
	building.queue_free()
	route_service.update_cells(cells, registry.blocked_cells())
	changed.emit()

func finish_construction(site: ConstructionSite) -> bool:
	return construction.complete(site)

func _remove_site(site: ConstructionSite) -> void:
	construction.cancel(site)
	site.demolish()
	site.queue_free()

func demolition_target(cell: Vector2i) -> Building:
	if construction != null:
		var site: ConstructionSite = construction.at(cell)
		if site == null: site = construction.at(cell, true)
		if site != null: return site
	return registry.at(cell)

func demolition_check(cell: Vector2i) -> PlacementCheck:
	if _committing:
		return PlacementCheck.result(PlacementCheck.Code.BUSY)
	if placement_allowed.is_valid() and not placement_allowed.call(null, cell, null):
		return PlacementCheck.result(PlacementCheck.Code.TUTORIAL_RESTRICTED)
	var building: Building = demolition_target(cell)
	if building is ConstructionSite: return PlacementCheck.new()
	if building != null and building.royal_order:
		return PlacementCheck.result(PlacementCheck.Code.ROYAL_PROTECTED)
	if building is StockDepot and logistics != null and not logistics.can_remove(building):
		return PlacementCheck.result(PlacementCheck.Code.STOCK_DEPOT)
	if not _safety().can_remove_food(building):
		return PlacementCheck.result(PlacementCheck.Code.NO_ESCAPE)
	if building != null and building.requires_courier_demolition():
		return _courier_demolition_check(building)
	return PlacementCheck.result(PlacementCheck.Code.OK if building != null else PlacementCheck.Code.NO_BUILDING)

func _courier_demolition_check(building: Building) -> PlacementCheck:
	if construction == null: return PlacementCheck.result(PlacementCheck.Code.NO_BUILD_COVERAGE)
	if not building.option is SceneBuildOption or building is Workplace:
		return PlacementCheck.result(PlacementCheck.Code.INVALID_BUILDING)
	return PlacementCheck.new()

## Cancels a site, orders courier demolition, or immediately removes an ordinary building.
func demolish_at(cell: Vector2i) -> bool:
	last_result = demolition_check(cell)
	if not last_result.allowed():
		return false
	var building := demolition_target(cell)
	if building is ConstructionSite:
		_remove_site(building)
		changed.emit()
		return true
	if building.requires_courier_demolition():
		return try_build_plan([BuildCommand.remove(building)])
	return _demolish_building(building)

func finish_demolition(site: ConstructionSite) -> bool:
	if _committing or not site.active or not site.supplied() or site.progress < site.work_seconds():
		return false
	var building := site.demolition_target
	if not is_instance_valid(building) or registry.at(building.cell) != building:
		_remove_site(site)
		return true
	if building is StockDepot and logistics != null and not logistics.can_remove(building): return false
	if not _safety().can_remove_food(building): return false
	return _demolish_building(building, site)

func _demolish_building(building: Building, site: ConstructionSite = null) -> bool:
	_committing = true
	inventory.begin_update()
	if site != null:
		construction.finished(site)
		_remove_site(site)
	if building is Workplace and building.improvement != null:
		var definition: WorkplaceUpgradeOption = building.improvement
		building.remove_improvement()
		_refund_for_demolish(definition)
		if prices != null: prices.record(GameEvents.Kind.BUILDING_DEMOLISHED, definition.id)
		_committing = false
		inventory.end_update()
		population.planner.queue_workplace_refresh()
		changed.emit()
		return true
	_refund_for_demolish(building.option)
	var changed_cells: Array[Vector2i] = building.footprint()
	building.demolish()
	if prices != null: prices.record(GameEvents.Kind.BUILDING_DEMOLISHED, building.option.id if building.option != null else &"initial")
	building.free()
	route_service.update_cells(changed_cells, registry.blocked_cells())
	_committing = false
	inventory.end_update()
	changed.emit()
	return true

## Returns part of the build cost. Buildings without an option (placed in the scene) refund nothing.
func _refund_for_demolish(option: BuildOption) -> void:
	if option == null or demolish_refund_ratio == 0.0:
		return
	var costs := prices.base_costs(option) if prices != null else option.costs
	for type in inventory.registered_types():
		var amount: int = floori(price_amount(costs, type) * demolish_refund_ratio)
		if amount > 0:
			inventory.add(type, amount)

func _footprint(option: BuildOption, origin: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if option is SceneBuildOption:
		for offset in option.occupied_cells:
			if not cells.has(origin + offset):
				cells.append(origin + offset)
	else:
		cells.append(origin)
	return cells

func _safety() -> ConstructionSafety:
	return ConstructionSafety.new(map, registry, population, route_service)

func price(option: BuildOption, cell := TileGrid.NO_CELL, pending: Dictionary[String, int] = {}) -> Array[ResourceAmount]:
	return prices.quote_at(option, cell, pending) if prices != null else option.costs

func apply_surface(option: TileBuildOption, cell: Vector2i) -> void:
	if map is TerrainMap:
		map.paint_tile(cell, Vector4i(option.source_id, option.atlas_coords.x, option.atlas_coords.y, option.alternative_tile))
	else: map.set_cell(cell, option.source_id, option.atlas_coords, option.alternative_tile)

static func price_amount(costs: Array[ResourceAmount], type: ResourceType) -> int:
	var result := 0
	for entry in costs:
		if entry != null and entry.type != null and type != null and entry.type.id == type.id: result += entry.amount
	return result
