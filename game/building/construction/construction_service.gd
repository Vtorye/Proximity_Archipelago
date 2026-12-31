class_name ConstructionService
extends Node

const TIMING := preload("res://game/navigation/navigation_timing.gd")
## Orders reserve space immediately; carriers deliver crates and assemble buildings. Workers only gather resources.
signal changed
signal order_cancelled
signal site_added(site: ConstructionSite)

@export var site_scene: PackedScene = preload("res://game/building/construction/construction_site.tscn")
var controller: BuildController
var sites: Array[ConstructionSite] = []
var _servicing := false

## One crossing at most. Each handoff moves a paid crate closer to its final site.
class Supply:
	var sources: Array[StockDepot] = []
	var via: Dictionary[StockDepot, Port] = {}
	var coastal := false
	var code := PlacementCheck.Code.OK

## One possible pickup or assembly claim, retaining its original tie priority.
class ClaimCandidate:
	var site: ConstructionSite
	var entries: Array[Vector2i]
	var source: StockDepot
	var handoff: Port
	var start: Vector2i
	var pickup_cost: float
	var bound: float
	var order: int

	func _init(target: ConstructionSite, allowed: Array[Vector2i], origin: Vector2i, depot: StockDepot, approach_cost: float, estimate: float, ordinal: int) -> void:
		site = target
		entries = allowed
		start = origin
		source = depot
		pickup_cost = approach_cost
		bound = estimate
		order = ordinal

func configure(building_controller: BuildController) -> void:
	controller = building_controller
	controller.registry.removed.connect(_source_removed)

func _source_removed(building: Building) -> void:
	for site in sites.duplicate():
		if site.demolition_target == building:
			cancel(site)
			site.queue_free()
	if building is StockDepot:
		for site in sites: site.crates.erase(building)
	elif building is Workplace:
		for site in sites.duplicate():
			if site.option is WorkplaceUpgradeOption and site.cell == building.cell: controller._remove_site(site)

static func needs_builders(option: BuildOption, quote: Array[ResourceAmount]) -> bool:
	# Any crown-funded purchase is commissioned instantly, including mixed prices.
	for item in quote:
		if item != null and item.type != null and item.type.id == &"royal" and item.amount > 0: return false
	return option != null

func at(cell: Vector2i, terrain: bool = false) -> ConstructionSite:
	for site in sites:
		if site.active and (site.option is TileBuildOption) == terrain and site.footprint().has(cell): return site
	return null

func active_order_for(task: TaskSpec) -> TaskBuildOrder:
	for site in sites:
		if site.active and site.order != null and site.order.task == task:
			return site.order
	return null

func enqueue(command: BuildCommand, candidate: Building, quote: Array[ResourceAmount], crates: Dictionary) -> ConstructionSite:
	var site: ConstructionSite = instantiate_site()
	site.order = command.order
	site.candidate = candidate
	site.required = _aggregate(quote)
	site.crates = crates
	site.setup(command.cell, command.option)
	register_site(site)
	return site

func enqueue_demolition(target: Building, quote: Array[ResourceAmount], crates: Dictionary) -> void:
	var site := instantiate_site()
	site.demolition_target = target
	site.demolition_duration = target.demolition_rules.work_seconds
	site.required = _aggregate(quote)
	site.crates = crates
	site.setup(target.cell, target.option)
	register_site(site)

func register_site(site: ConstructionSite) -> void:
	for source: StockDepot in site.crates:
		if source is Port: source.construction_load += WorldInventory.cargo_size(site.crates[source])
	site.position = controller.buildings.to_local(controller.route_service.cell_to_world(site.cell))
	sites.append(site)
	controller.buildings.add_child(site)
	site_added.emit(site)
	if site.demolition_target == null:
		if site.option is SceneBuildOption: controller.registry.register(site)
		if controller.prices != null: controller.prices.queue_order(site.option, 1)
	changed.emit()

func instantiate_site() -> ConstructionSite:
	var site: ConstructionSite = site_scene.instantiate() as ConstructionSite
	site.service = self
	return site

## A port can receive supplies before its first carrier is hired.
func serving_homes(entries: Array[Vector2i], removed: Array[Building] = [], allow_empty_port := false) -> Dictionary[Vector2i, int]:
	var result: Dictionary[Vector2i, int] = {}
	var grid := controller.route_service.snapshot()
	for house in controller.logistics.depots():
		if removed.has(house) or (house is Port and not allow_empty_port and house.residents.is_empty()): continue
		var profile := controller.population.carrier_definition(house)
		if profile == null: continue
		var origin := controller.population.planner.accessible_entry(house)
		var radius := profile.assignment_radius
		if result.has(origin) and (result[origin] == 0 or (radius > 0 and result[origin] >= radius)):
			continue
		for entry in AntProfile.assignment_entries(entries, origin, radius):
			if grid.connected(origin, entry):
				result[origin] = radius
				break
	return result

func supply_sources(homes: Dictionary[Vector2i, int], removed: Array[Building] = [], for_construction := true) -> Array[StockDepot]:
	var result: Array[StockDepot] = []
	var grid := controller.route_service.snapshot()
	for source in controller.logistics.depots():
		if (for_construction and not source.funds_construction) or removed.has(source): continue
		var entries := source.entry_cells()
		for origin in homes:
			var radius: int = homes[origin]
			if entries.any(func(entry: Vector2i) -> bool:
				return AntProfile.in_assignment_radius(origin, entry, radius) and grid.connected(origin, entry)):
				result.append(source)
				break
	return result

## Check capacity per donor so busy ships count, but unreachable stock stays free.
func add_marine_sources(sources: Array[StockDepot], cell: Vector2i, removed: Array[Building] = [], for_construction := true) -> PlacementCheck.Code:
	var routes := controller.logistics.sea_routes
	if routes == null: return PlacementCheck.Code.NO_SEA_ACCESS
	var result := PlacementCheck.Code.NO_SEA_ACCESS
	var ships: Array[AntAgent] = []
	for agent in controller.population.agents():
		if agent.role == AntAgent.Role.SHIP and routes.snapshot().connected(routes.world_to_cell(agent.global_position), cell):
			ships.append(agent)
	for port in controller.logistics.ports():
		if port.cell == cell or (for_construction and not port.funds_construction) or removed.has(port) or not routes.snapshot().connected(cell, port.cell): continue
		if result == PlacementCheck.Code.NO_SEA_ACCESS:
			result = PlacementCheck.Code.NO_SHIP if ships.is_empty() else PlacementCheck.Code.SHIP_RANGE
		var round_trip := 2.0 * routes.distances_from(port.cell).cost(cell)
		for agent in ships:
			if round_trip * agent.definition.sailing_cost + agent.needs.safety_margin > agent.needs.capacity: continue
			if not sources.has(port): sources.append(port)
			result = PlacementCheck.Code.OK
			break
	return result

func plan_supply(entries: Array[Vector2i], cell: Vector2i, building_port: bool, removed: Array[Building] = [], for_construction := true) -> Supply:
	var result := Supply.new()
	var homes := serving_homes(entries, removed, not building_port)
	result.sources = supply_sources(homes, removed, for_construction)
	var donors: Array[StockDepot] = []
	if building_port:
		var access := add_marine_sources(donors, cell, removed)
		if homes.is_empty(): result.code = access
		# A lone, empty relay with no land suppliers cannot fund another crossing.
		result.coastal = not homes.is_empty() and not donors.is_empty()
	elif homes.is_empty():
		result.code = PlacementCheck.Code.NO_BUILD_COVERAGE
		return result
	else:
		for receiver in result.sources:
			if not receiver is Port: continue
			result.coastal = true
			var ports: Array[StockDepot] = []
			add_marine_sources(ports, receiver.cell, removed, for_construction)
			for donor in ports:
				if result.sources.has(donor): continue
				if donors.has(donor):
					if _room(result.via[donor]) <= 0 and _room(receiver) > 0:
						result.via[donor] = receiver
					continue
				result.via[donor] = receiver
				donors.append(donor)
	# All eligible docks are known before adding any inland sources, so a dock
	# never sends a crate back to an earlier stop on the same connection.
	for donor in donors:
		if not result.sources.has(donor): result.sources.append(donor)
	for donor in donors:
		var exporters := serving_homes(donor.entry_cells(), removed)
		for source in supply_sources(exporters, removed, for_construction):
			if source is Port: continue
			if result.sources.has(source):
				if result.via.has(source) and _room(result.via[source], true) <= 0 and _room(donor, true) > 0:
					result.via[source] = donor
				continue
			result.coastal = true
			result.sources.append(source)
			result.via[source] = donor
	return result

## A vessel needs a real meal available for its return before it may sail.
func needs_return_meal(port: Port) -> bool:
	for site in sites:
		if not site.active or site.supplied() or not site.crates.has(port) or site.crates[port].is_empty(): continue
		if site.candidate is Port or plan_supply(site.entry_cells(), site.cell, false).via.has(port):
			return true
	return false

func pending_supply_sources() -> Dictionary[StockDepot, bool]:
	var result: Dictionary[StockDepot, bool] = {}
	for site in sites:
		if not site.active or site.supplied(): continue
		for source in site.crates:
			if site.crates[source].is_empty(): continue
			result[source] = true
	return result

func reconcile_restored_supply() -> void:
	for site in sites:
		if site.active and not site.supplied():
			_replenish(site)

func claim(ant: AntAgent) -> ConstructionJob:
	if not TIMING.enabled: return _claim(ant)
	TIMING.begin(&"construction_claim")
	var result := _claim(ant)
	TIMING.end()
	return result

func _claim(ant: AntAgent) -> ConstructionJob:
	if _servicing or ant.role not in [AntAgent.Role.CARRIER, AntAgent.Role.SHIP]: return null
	_servicing = true
	var best := _find_ship_job(ant) if ant.role == AntAgent.Role.SHIP else _find_job(ant)
	if best != null:
		if best.assembly:
			best.site.builder = ant
		else:
			var limit: int = ant.carry_capacity
			if best.handoff != null:
				limit = mini(limit, _room(best.handoff, ant.role == AntAgent.Role.CARRIER))
			var crate: Array = best.site.crates[best.source]
			for item: ResourceAmount in crate:
				var count: int = mini(limit, item.amount)
				if count <= 0: continue
				best.materials.append(_item(item.type, count))
				item.amount -= count
				best.site.transit[item.type.id] = best.site.transit.get(item.type.id, 0) + count
				limit -= count
			best.site.crates[best.source] = crate.filter(func(item: ResourceAmount) -> bool: return item.amount > 0)
			var amount := WorldInventory.cargo_size(best.materials)
			if best.handoff != null: best.handoff.construction_load += amount
	_servicing = false
	return best

func _room(port: Port, exporting := false) -> int:
	var room := controller.inventory.free_space(port)
	for amount in port.incoming.values(): room -= int(amount)
	# Don't fill the only pantry with crates and leave no space for a return meal.
	if exporting and port.incoming.get(WorldInventory.FOOD_ID, 0) == 0 and controller.logistics.nearest_port(port.cell, true) == null:
		room -= 1
	return room

## Wait for a carrier already bringing the rest of this load, never for future production.
func _loading(site: ConstructionSite, dock: Port) -> bool:
	for carrier in controller.population.residents():
		if carrier.construction == null: continue
		var job := carrier.construction.job
		if job != null and job.site == site and job.handoff == dock and carrier.status == AntAgent.Status.WALKING:
			return true
	return false

func _find_ship_job(ship: AntAgent) -> ConstructionJob:
	var routes := ship.route_service
	var origin := routes.world_to_cell(ship.global_position)
	var lowest := INF
	var best: ConstructionJob
	for site in sites:
		if not site.active: continue
		if site.supplied():
			if not site.candidate is Port or is_instance_valid(site.builder): continue
			var approach := routes.get_path_cost(origin, site.cell)
			if approach >= lowest or not ship.can_sail(approach, site.cell): continue
			lowest = approach
			best = ConstructionJob.new()
			best.site = site
			best.assembly = true
			continue
		var supply := _replenish(site)
		for source: StockDepot in site.crates:
			if not is_instance_valid(source) or not source is Port or site.crates[source].is_empty(): continue
			var handoff: Port = supply.via.get(source)
			if handoff == null and not site.candidate is Port: continue
			if handoff != null and _room(handoff) <= 0: continue
			if WorldInventory.cargo_size(site.crates[source]) < ship.carry_capacity and _loading(site, source): continue
			var target := handoff.cell if handoff != null else site.cell
			var distance := routes.get_path_cost(origin, source.cell) + routes.get_path_cost(source.cell, target)
			if distance >= lowest or not ship.can_sail(distance, target): continue
			lowest = distance
			best = ConstructionJob.new()
			best.site = site
			best.source = source
			best.handoff = handoff
	return best

func _find_job(ant: AntAgent) -> ConstructionJob:
	var navigation := controller.route_service
	var grid := navigation.snapshot()
	var cell := navigation.world_to_cell(ant.global_position)
	var origin := ant.assignment_origin()
	var radius := ant.definition.assignment_radius
	var candidates: Array[ClaimCandidate] = []
	for site in sites:
		if not site.active: continue
		var entries := AntProfile.assignment_entries(site.entry_cells(), origin, radius)
		if site.supplied():
			if entries.is_empty() or is_instance_valid(site.builder): continue
			var bound := site.route_lower_bound(grid, cell, entries)
			if is_finite(bound): candidates.append(ClaimCandidate.new(site, entries, cell, null, 0.0, bound, candidates.size()))
			continue
		var supply := _replenish(site)
		for source: StockDepot in site.crates:
			if not is_instance_valid(source) or not source.is_inside_tree() or site.crates[source].is_empty(): continue
			var handoff: Port = supply.via.get(source)
			if handoff != null and (source is Port or _room(handoff, true) <= 0): continue
			var stops := entries if handoff == null else AntProfile.assignment_entries(handoff.entry_cells(), origin, radius)
			if stops.is_empty(): continue
			var pickup := controller.logistics.field_to(source, origin, radius)
			if pickup == null: continue
			var pickup_cost := pickup.cost(cell)
			if not is_finite(pickup_cost): continue
			var start := pickup.destination(cell)
			var bound := pickup_cost + site.route_lower_bound(grid, start, stops)
			if is_finite(bound):
				var claim := ClaimCandidate.new(site, stops, start, source, pickup_cost, bound, candidates.size())
				claim.handoff = handoff
				candidates.append(claim)
	candidates.sort_custom(func(a: ClaimCandidate, b: ClaimCandidate) -> bool:
		return a.bound < b.bound if a.bound != b.bound else a.order < b.order)
	var best: ConstructionJob
	var lowest := INF
	var best_order := candidates.size()
	for candidate in candidates:
		# Equal bounds remain eligible: an earlier authored candidate may tie the winner.
		if candidate.bound > lowest: break
		var site := candidate.site
		var cost: float
		if candidate.source == null:
			var field := site.flow_field(candidate.entries)
			cost = field.cost(cell)
			if not is_finite(cost): continue
			var energy: float = ant.planner.travel_energy(cost, ant.unloaded_speed) + maxf(0.0, site.work_seconds() - site.progress) * ant.needs.rules.work_rate
			if not ant._is_foodless(): energy += ant.planner.escape_energy(field.destination(cell), ant.unloaded_speed)
			if not ant.needs.can_afford(energy): continue
		else:
			# Road deliveries still share a source field. Buildings retain their reverse
			# fields, incremental repairs, and established entrance tie behavior.
			var outward: NavigationField
			var delivery_end: Vector2i
			if candidate.handoff != null:
				outward = controller.logistics.field_to(candidate.handoff, origin, radius)
				if outward == null: continue
			elif site.option is TileBuildOption:
				outward = navigation.distances_from(candidate.start)
				delivery_end = site.cell
			else:
				outward = site.flow_field(candidate.entries)
			var delivery_cost := outward.cost(candidate.start if outward.reverse else delivery_end)
			cost = candidate.pickup_cost + delivery_cost
			if not is_finite(cost): continue
			if outward.reverse: delivery_end = outward.destination(candidate.start)
			if not ant.transport.can_start_pickup(candidate.pickup_cost, delivery_cost, cell, delivery_end): continue
		if cost > lowest or (cost == lowest and candidate.order >= best_order): continue
		best = ConstructionJob.new()
		best.site = site
		best.source = candidate.source
		best.handoff = candidate.handoff
		best.assembly = candidate.source == null
		lowest = cost
		best_order = candidate.order
	return best

func deliver(job: ConstructionJob) -> bool:
	if not job.live() or not job.picked_up: return false
	for item in job.materials:
		job.site.transit[item.type.id] -= item.amount
		if job.handoff == null:
			job.site.delivered[item.type.id] = job.site.delivered.get(item.type.id, 0) + item.amount
	if job.handoff != null:
		job.site.store_crate(job.handoff, job.materials)
		job.handoff.show_stock_transfer(job.materials, true)
	job.materials.clear()
	job.site.progress_changed.emit()
	changed.emit()
	return true

func release(job: ConstructionJob) -> void:
	if job == null: return
	if is_instance_valid(job.handoff): job.handoff.construction_load -= WorldInventory.cargo_size(job.materials)
	if job.live():
		if job.assembly:
			job.site.builder = null
		else:
			for item in job.materials: job.site.transit[item.type.id] -= item.amount
			if not job.picked_up and is_instance_valid(job.source) and job.source.is_inside_tree():
				job.site.store_crate(job.source, job.materials)
	elif not job.picked_up and not job.materials.is_empty():
		if is_instance_valid(job.source) and job.source is Port:
			job.source.construction_load -= WorldInventory.cargo_size(job.materials)
		_refund(job.source, job.materials)
	job.materials.clear()
	changed.emit()

func assemble(job: ConstructionJob, delta: float) -> bool:
	if not job.live() or not job.assembly or not job.site.supplied(): return false
	var site: ConstructionSite = job.site
	site.progress = minf(site.work_seconds(), site.progress + delta)
	site.progress_changed.emit()
	if site.progress >= site.work_seconds():
		return controller.finish_construction(site)
	return false

## Completion rechecks today's navigation and occupants, not the placement-time snapshot.
func complete(site: ConstructionSite) -> bool:
	if not TIMING.enabled: return _complete(site)
	TIMING.begin(&"construction_complete")
	var result := _complete(site)
	TIMING.end()
	return result

func _complete(site: ConstructionSite) -> bool:
	if controller._committing or not site.active: return false
	if site.demolition_target != null:
		return controller.finish_demolition(site)
	var command := BuildCommand.create(site.cell, site.option)
	var candidates: Array[Building] = []
	if is_instance_valid(site.candidate): candidates.append(site.candidate)
	if site.option is WorkplaceUpgradeOption:
		var source := controller.registry.at(site.cell) as Workplace
		if source == null or not source.accepts_improvement(site.option):
			controller._remove_site(site)
			return true
	if controller.terrain != null and not (site.option is SceneBuildOption and site.option.requires_water) and not controller.terrain.allows(site.option, site.cell):
		controller._remove_site(site)
		return true
	var safety := controller._safety()
	if safety.check([command], candidates) != PlacementCheck.Code.OK: return false
	controller._committing = true
	controller._evacuate_ants(safety.exits)
	var option: BuildOption = site.option
	var cell: Vector2i = site.cell
	if option is TileBuildOption:
		controller.apply_surface(option, cell)
	elif option is WorkplaceUpgradeOption:
		(controller.registry.at(cell) as Workplace).install_improvement(option)
	var candidate: Building = site.candidate
	var cells: Array[Vector2i] = site.footprint()
	site.candidate = null
	finished(site)
	site.demolish()
	site.queue_free()
	if candidate != null:
		var blocked: Array[Vector2i] = controller.registry.blocked_cells()
		if candidate.blocks_movement(): blocked.append_array(candidate.footprint())
		controller.route_service.update_cells(cells, blocked)
		candidate.position = controller.buildings.to_local(controller.route_service.cell_to_world(cell))
		controller.buildings.add_child(candidate)
		controller.registry.register(candidate)
	else:
		controller.route_service.update_cells(cells, controller.registry.blocked_cells())
	controller._committing = false
	if controller.prices != null: controller.prices.record(GameEvents.Kind.TERRAIN_CHANGED if option is TileBuildOption else GameEvents.Kind.BUILDING_BUILT, option.id)
	controller.built.emit(option, cell)
	if site.order != null: controller.order_completed.emit(site.order)
	if option is SceneBuildOption and option.lifetime_seconds > 0.0:
		controller._start_lifetime(controller.registry.at(cell), option.lifetime_seconds)
	if option is WorkplaceUpgradeOption:
		controller.population.planner.queue_workplace_refresh()
	controller.changed.emit()
	return true

func cancel(site: ConstructionSite) -> void:
	if not site.active: return
	site.active = false
	sites.erase(site)
	for source: StockDepot in site.crates:
		if source is Port: source.construction_load -= WorldInventory.cargo_size(site.crates[source])
		_refund(source, site.crates[source])
	site.crates.clear()
	if controller.prices != null and site.demolition_target == null: controller.prices.queue_order(site.option, -1)
	if site.order != null: order_cancelled.emit()
	changed.emit()

func finished(site: ConstructionSite) -> void:
	site.active = false
	sites.erase(site)
	if controller.prices != null and site.demolition_target == null: controller.prices.queue_order(site.option, -1)
	changed.emit()

func _replenish(site: ConstructionSite) -> Supply:
	# A killed courier loses its load. Replacement materials must be paid for again.
	var supply := plan_supply(site.entry_cells(), site.cell, site.candidate is Port)
	var sources := supply.sources
	# Old saves can contain crates paid for by a base outside the site's service area.
	for source: StockDepot in site.crates.keys():
		if sources.has(source):
			continue
		var materials: Array = site.crates[source]
		site.crates.erase(source)
		if source is Port: source.construction_load -= WorldInventory.cargo_size(materials)
		_refund(source, materials)
	var missing: Array[ResourceAmount] = []
	for required in site.required:
		var accounted: int = site.delivered.get(required.type.id, 0) + site.reserved_amount(required.type.id)
		if accounted < required.amount: missing.append(_item(required.type, required.amount - accounted))
	if missing.is_empty(): return supply
	var primary: House = controller.logistics.main_nest
	var replacements: Variant = controller.inventory.allocate_build_materials(missing, primary, sources, {}, supply.coastal)
	if replacements == null or replacements.is_empty(): return supply
	controller.inventory.debit_build_materials(replacements, primary)
	for source: StockDepot in replacements:
		site.store_crate(source, replacements[source])
		if source is Port: source.construction_load += WorldInventory.cargo_size(replacements[source])
	return supply

func _refund(source, materials: Array) -> void:
	var cargo: Array[ResourceAmount] = []
	cargo.assign(materials)
	if not is_instance_valid(source) or not controller.logistics.owns(source): return
	controller.inventory.deposit(null if source == controller.logistics.main_nest else source, cargo, true)

static func _item(type: ResourceType, count: int) -> ResourceAmount:
	var item := ResourceAmount.new()
	item.type = type
	item.amount = count
	return item

static func _aggregate(entries: Array[ResourceAmount]) -> Array[ResourceAmount]:
	var totals: Dictionary[StringName, ResourceAmount] = {}
	for item in entries:
		if not totals.has(item.type.id): totals[item.type.id] = _item(item.type, 0)
		totals[item.type.id].amount += item.amount
	var result: Array[ResourceAmount] = []
	result.assign(totals.values())
	return result
