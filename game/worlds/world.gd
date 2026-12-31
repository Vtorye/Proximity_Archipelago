extends Node2D
class_name World
## Composition root. Owns services and lifecycle, never shell navigation or input.

signal services_configured
signal tasks_configured(director: TaskDirector)

@export var art: ArtCatalog
@export var auto_start := true
@export var map: TileMapLayer
## External preset used when no scene-local entries are supplied.
@export var starting_stock: StartingStock
## Provision the initial dock without weakening minimum stock on other maps.
@export var maritime_stock: StartingStock
## Nonempty scene-local entries override the shared preset.
@export var starting_resources: Array[ResourceAmount] = []
@export var task_deck: TaskDeck
@export var endless_task_deck: TaskDeck
@export var tribute_effects: TributeEffects
@export var voyage_rules: VoyageRules:
	get:
		return endless_voyage_rules if endless and endless_voyage_rules != null else voyage_rules
@export var endless_voyage_rules: VoyageRules
@export var satiety_rules: SatietyRules
@export var island_generation: IslandGenerationRules
@export var chapter_rules: FirstChapterRules
@export var campaign_island: CampaignIsland
@export var queen: QueenActor
@export var chapter_spawn_points: Array[Marker2D] = []
var chapter: Node
var map_size: Vector2i:
	get:
		return map.get_used_rect().size
@export var diagnostics_enabled := false
var endless := false
var scattered_islands := false
var voyage: Voyage
@export var waves: CombatDirector
var combat: CombatDirector
var tasks: TaskDirector
var progression: Progression
var opening_order: TaskSpec
@export var prices: PriceService
var terrain: TerrainRules
@export var construction_service: ConstructionService
@export var terrain_rules: TerrainRules
@export var inventory: WorldInventory
@export var logistics: ColonyLogistics
@export var build_controller: BuildController
@export var sea_routes: RouteService
@export var route_service: RouteService
@export var registry: BuildingRegistry
@export var population: ColonyPopulation
@export var planner: TripPlanner
@export var match_controller: MatchController
@export var day_night_cycle: DayNightCycle
@export var units: Node2D
@export var buildings: Node2D
## World-space construction ghosts; owned by this world, independent of map ancestry.
@export var preview_mount: Node2D
var ready_for_play := false
var _navigation_update_queued := false

func _ready() -> void:
	if voyage_rules != null:
		prices.base_multiplier = voyage_rules.construction_price_multiplier
		population.starting_main_nest_carriers = voyage_rules.starting_carriers
		population.worker_speed_multiplier = voyage_rules.worker_speed_multiplier
		if voyage_rules.waves != null:
			waves.rules = voyage_rules.waves
	if waves.enabled:
		var errors: Array[String] = waves.validate()
		if not errors.is_empty():
			for error in errors:
				push_error(error)
			return
	else:
		waves.process_mode = Node.PROCESS_MODE_DISABLED
	build_controller.map = map
	var build_options: Array[BuildOption] = build_controller.initial_options(endless)
	var port_blueprint := has_port_blueprint()
	if port_blueprint:
		# A blueprint takes precedence over a map's free starting port.
		build_options.erase(build_controller.catalog.port)
	if waves.enabled:
		for option in waves.rules.defenses.options:
			if not build_options.has(option):
				build_options.append(option)
	if satiety_rules == null or not satiety_rules.is_valid():
		push_error("World requires valid satiety rules")
		return
	if map.tile_set == null or map.get_used_cells().is_empty():
		push_error("World requires a painted TileMapLayer with a TileSet")
		return
	if not inventory.configure(get_starting_resources()):
		return
	if map is TerrainMap and sea_routes != null and (map.ports_enabled or port_blueprint):
		var water := TileGrid.new()
		water.setup_water(map)
		sea_routes.setup(map)
		sea_routes.configure_grid(water)
	route_service.setup(map)
	route_service.rebuild()
	registry.added.connect(_configure_building)
	registry.changed.connect(_queue_navigation_update)
	if map is TerrainMap:
		terrain = terrain_rules
		terrain.configure(map, registry)
		prices.configure_terrain(terrain.price_multiplier)
	logistics.configure(inventory, route_service, registry)
	planner.configure(registry, route_service, inventory, inventory.type_by_id(&"food"), logistics, satiety_rules)
	logistics.sea_routes = sea_routes
	population.sea_routes = sea_routes
	population.configure(units, route_service, planner, registry, logistics)
	build_controller.prices = prices
	build_controller.route_service = route_service
	build_controller.configure(map, buildings, inventory, build_options)
	build_controller.registry = registry
	build_controller.population = population
	build_controller.logistics = logistics
	build_controller.terrain = terrain
	if terrain != null: terrain.changed.connect(func(): population.changed.emit())
	if build_controller.physical_construction:
		var construction := construction_service
		construction.configure(build_controller)
		build_controller.construction = construction
		logistics.construction = construction
		population.construction = construction
	build_controller.changed.connect(func(): _navigation_update_queued = false)
	services_configured.emit()
	_register_initial_buildings()
	_prepare_initial_routes()
	if uses_progression():
		progression = Progression.new()
		progression.configure(voyage_rules, inventory, build_controller, match_controller, supports_voyage(), campaign_island, prices)
	var orders := active_task_deck()
	if orders != null:
		var errors: Array[String] = orders.validate(inventory)
		if not errors.is_empty():
			for error in errors: push_error(error)
			return
		match_controller.task_mode = true
		tasks = TaskDirector.new()
		tasks.configure(self, orders, randi(), opening_order)
		tasks_configured.emit(tasks)
		match_controller.completed.connect(func(summary: MatchSummary):
			summary.development_level = tasks.level
			summary.tasks_completed = tasks.completed_count
			summary.tasks_skipped = tasks.skipped_count)
	if waves.enabled:
		combat = waves
		combat.configure(self, waves.rules)
	if supports_voyage():
		voyage = Voyage.new()
		voyage.configure(self, voyage_rules)
	if tribute_effects != null:
		tribute_effects.configure(self, uses_tribute_ladder() or chapter_rules is ZeroChapterRules)
	if campaign_island != null:
		campaign_island.configure(self)
	match_controller.completed.connect(_on_match_completed)
	ready_for_play = true
	if diagnostics_enabled:
		var observer := DebugProbe.new()
		observer.enabled = true
		observer.configure(self)
		add_child(observer)
	if auto_start:
		start()
	else:
		process_mode = Node.PROCESS_MODE_DISABLED

func _on_match_completed(_summary: MatchSummary) -> void:
	day_night_cycle.set_process(false)

func _register_initial_buildings() -> void:
	# All setup() calls must finish before navigation is generated,
	# otherwise units spawned by houses would appear before the grid exists.
	# A base snapshot already exists; registry commits then apply blocking footprints.
	var initial: Array[Building] = placed_buildings()
	# Authored bases must register before barracks, regardless of scene tree order.
	var bases: Array[Building] = []
	var others: Array[Building] = []
	for building in initial:
		if building is House and building.is_main_nest:
			bases.append(building)
		else:
			others.append(building)
	initial = bases + others
	for building in initial:
		if not building.has_meta(&"layout_kind"): building.set_meta(&"layout_kind", str(get_path_to(building)))
		var origin: Vector2i = map.local_to_map(map.to_local(building.global_position))
		if building.setup(origin, building.option):
			registry.register(building)

func _prepare_initial_routes() -> void:
	route_service.rebuild(registry.blocked_cells())
	planner.refresh_food()
	route_service.food_field()
	planner.prepare_workplaces()
	for building in registry.all():
		if building is House:
			planner.prepare_home(building)
	for ant in population.agents():
		ant.refresh_meal_reservation()

func get_starting_resources() -> Array[ResourceAmount]:
	var preset := voyage_rules.starting_stock if voyage_rules != null and voyage_rules.starting_stock != null else starting_stock
	if map is TerrainMap and map.ports_enabled and maritime_stock != null:
		preset = maritime_stock
	var entries := starting_resources if not starting_resources.is_empty() or preset == null else preset.entries
	var deck := active_task_deck()
	var has_feast := deck != null and deck.feast != null and deck.feast_reward != null
	var has_progression := uses_progression()
	if not has_progression and not has_feast:
		return entries
	var products: Array[ResourceType] = voyage_rules.additional_products.duplicate() if has_progression else []
	if has_progression and voyage_rules.plank_delivery != null:
		products.push_front(voyage_rules.plank_delivery.type)
	if has_feast:
		products.append(deck.feast_reward.type)
	entries = entries.duplicate()
	for product in products:
		if product == null or entries.any(func(entry: ResourceAmount) -> bool:
			return entry != null and entry.type != null and entry.type.id == product.id):
			continue
		var zero_stock := ResourceAmount.new()
		zero_stock.type = product
		zero_stock.amount = 0
		entries.append(zero_stock)
	return entries

func uses_progression() -> bool:
	return (chapter_rules == null or chapter_rules is HonourPrologueRules) and active_task_deck() != null and voyage_rules != null and not voyage_rules.upgrades.is_empty()

func has_port_blueprint() -> bool:
	var catalog := build_controller.catalog
	if catalog == null or catalog.port == null or not uses_progression(): return false
	return voyage_rules.upgrades.any(func(unlock: ProgressionUnlock) -> bool:
		return unlock.option == catalog.port)

func active_task_deck() -> TaskDeck:
	return endless_task_deck if endless and endless_task_deck != null else task_deck

func uses_tribute_ladder() -> bool:
	return campaign_island != null or chapter_rules is HonourPrologueRules or (endless and endless_task_deck != null)

func task_decks_for_save() -> Array[TaskDeck]:
	var decks: Array[TaskDeck] = []
	if task_deck != null:
		decks.append(task_deck)
	if endless and endless_task_deck != null and endless_task_deck != task_deck:
		decks.append(endless_task_deck)
	return decks

func supports_voyage() -> bool:
	return active_task_deck() != null and voyage_rules != null and voyage_rules.ship != null

func generation_rules() -> IslandGenerationRules:
	return voyage_rules.island_generation if voyage_rules != null and voyage_rules.island_generation != null else island_generation

func start() -> void:
	if not ready_for_play:
		return
	process_mode = Node.PROCESS_MODE_PAUSABLE
	if match_controller != null:
		match_controller.start(inventory)

func stop() -> void:
	if match_controller != null:
		match_controller.stop()
	process_mode = Node.PROCESS_MODE_DISABLED

## Publishes production events when work completes. Safe to call more than once.
func _subscribe_workplace(node: Node) -> void:
	if node is Workplace and not node.produced.is_connected(_on_workplace_produced):
		node.produced.connect(_on_workplace_produced)
		node.supply_changed.connect(planner.queue_workplace_refresh)
		node.improvement_changed.connect(planner.queue_workplace_refresh)

func _configure_building(building: Building) -> void:
	if building is Port:
		building.inventory = inventory
		building.ship_completed.connect(population.spawn_ship)
		building.shore = Port.shore_entries(building.option, building.cell, route_service.snapshot())
	if building is Workplace: building.inventory = inventory
	_subscribe_workplace(building)

func _on_workplace_produced(type: ResourceType, amount: int) -> void:
	prices.record(GameEvents.Kind.RESOURCE_PRODUCED, type.id, amount)

func move_resource_source(source: Workplace, target: Vector2i) -> bool:
	if not is_instance_valid(source) or source.option != null or not map.get_used_rect().has_point(target):
		return false
	if not route_service.walkable(target) or not registry.relocate_single_cell(source, target):
		return false
	source.global_position = route_service.cell_to_world(target)
	planner.queue_workplace_refresh()
	return true

func _queue_navigation_update() -> void:
	if ready_for_play and not _navigation_update_queued:
		_navigation_update_queued = true
		_update_navigation.call_deferred()

func _update_navigation() -> void:
	if not _navigation_update_queued:
		return
	_navigation_update_queued = false
	if is_inside_tree():
		route_service.rebuild(registry.blocked_cells())

func placed_buildings() -> Array[Building]:
	var found: Array[Building] = []
	_collect_buildings(self, found)
	return found

func _collect_buildings(root: Node, found: Array[Building]) -> void:
	for child in root.get_children():
		if child is Building:
			found.append(child)
		else:
			_collect_buildings(child, found)

func map_bounds() -> Rect2:
	var region: Rect2i = map.get_used_rect()
	return map.transform * Rect2(Vector2(region.position * map.tile_set.tile_size), Vector2(region.size * map.tile_set.tile_size))
