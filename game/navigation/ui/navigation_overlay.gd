class_name NavigationOverlay
extends Node2D

const PRESENTATION: UiPresentation = preload("res://game/ui/ui_presentation.tres")
const WORKER_APPEARANCE: AntAppearance = preload("res://graphics/ants/worker_appearance.tres")
const CARRIER_APPEARANCE: AntAppearance = preload("res://graphics/ants/carrier_appearance.tres")
enum Mode { HIDDEN, ENTRY, PRIORITY, REACH, ZONES }
enum Zone { WORKER = 1, CARRIER = 2, WARRIOR = 4 }
const ROLE_ZONES: Dictionary[int, int] = {
	AntAgent.Role.WORKER: Zone.WORKER,
	AntAgent.Role.CARRIER: Zone.CARRIER,
	AntAgent.Role.WARRIOR: Zone.WARRIOR,
}

class NestZone:
	var entrance: Vector2i
	var component: int
	var bounds: Rect2i
	var radii: Dictionary[int, int] = {}

## Uses the colony's route fields for priorities and worker reach from a nest.
## The zone tint draws between the terrain and the ants.
@export var zone_z_index := 1
@onready var _route_z_index := z_index
var world: World
var mode: int = Mode.HIDDEN
var origin := Vector2i.ZERO
var hovered := Vector2i.ZERO
var hover_active := false
var reference_speed: float = PRESENTATION.navigation_fallback_speed
var _field: NavigationField
var _revision := -1
var _refresh := 0.0
var _points: Dictionary[Vector2i, Building] = {}
var _work_entries: Dictionary[Vector2i, Array] = {}
var reach_home: House
var reach_origin := TileGrid.NO_CELL
var reach_canteen := TileGrid.NO_CELL
var reach_capacity := 0.0
var _reach_field: NavigationField
var _reach_return: NavigationField
var _reach_walk_energy := 0.0
var _reach_loaded_energy := 0.0
var _reach_food_after_home := INF
var _reach_work_seconds := 0.0
var _zones: Dictionary[House, NestZone] = {}

func cycle() -> void:
	set_mode((mode + 1) % Mode.size())

func set_mode(next: int) -> void:
	if mode == Mode.ZONES:
		_zones.clear()
		z_index = _route_z_index
	mode = next
	if mode == Mode.ZONES:
		z_index = zone_z_index
		_refresh_zones()
		queue_redraw()
		return
	var ants: Array[AntAgent] = world.population.agents()
	if not ants.is_empty(): reference_speed = ants[0].unloaded_speed
	if mode == Mode.REACH:
		_refresh_reach()
		queue_redraw()
		return
	if mode != Mode.HIDDEN and _field == null:
		for building in world.registry.all():
			if building is House:
				origin = building.cell
				break
	if mode != Mode.HIDDEN:
		_update_field()
	queue_redraw()

func select_origin(cell: Vector2i) -> void:
	origin = cell
	_update_field()
	queue_redraw()

func _update_field() -> void:
	_field = world.route_service.distances_from(origin)
	_revision = world.route_service.revision
	_refresh_points()

func _refresh_points() -> void:
	_points.clear()
	_work_entries.clear()
	for building in world.registry.all():
		for cell in building.footprint(): _points[cell] = building
		if building is Workplace:
			for entry in building.entry_cells():
				if not _work_entries.has(entry): _work_entries[entry] = []
				_work_entries[entry].append(building)
	if world.build_controller.construction != null:
		for site in world.build_controller.construction.sites:
			for cell in site.footprint(): _points[cell] = site

func configure(session: World) -> void:
	world = session
	if is_node_ready():
		_connect_world()

func _ready() -> void:
	if world != null:
		_connect_world()

func _connect_world() -> void:
	world.registry.changed.connect(_refresh_points)
	if world.build_controller.construction != null: world.build_controller.construction.changed.connect(_refresh_points)

func _process(delta: float) -> void:
	if mode == Mode.HIDDEN: return
	if mode == Mode.ENTRY or mode == Mode.PRIORITY:
		var ants: Array[AntAgent] = world.population.agents()
		if not ants.is_empty(): reference_speed = ants[0].unloaded_speed
		if _revision != world.route_service.revision: _update_field()
	_refresh += delta
	if _refresh >= PRESENTATION.navigation_refresh:
		_refresh = 0.0
		if mode == Mode.REACH: _refresh_reach()
		if mode == Mode.ZONES: _refresh_zones()
		queue_redraw()

func _refresh_zones() -> void:
	var grid := world.route_service.snapshot()
	var current: Dictionary[House, NestZone] = {}
	for house in world.logistics.nests():
		var entrance := world.planner.accessible_entry(house)
		if not grid.walkable(entrance): continue
		var zone := NestZone.new()
		zone.entrance = entrance
		zone.component = grid.component(entrance)
		for resident: AntAgent in house.residents:
			if resident.status == AntAgent.Status.DEAD: continue
			var flag := ROLE_ZONES[resident.role]
			var radius := resident.definition.assignment_radius
			var current_radius: int = zone.radii.get(flag, -1)
			if current_radius != 0:
				zone.radii[flag] = 0 if radius == 0 else maxi(current_radius, radius)
		if zone.radii.is_empty(): continue
		var radii := zone.radii.values()
		if radii.has(0):
			zone.bounds = grid.rect()
		else:
			var size := grid.rect().size
			var extent := mini(radii.max(), maxi(size.x, size.y))
			var reach := Vector2i.ONE * extent
			zone.bounds = Rect2i(entrance - reach, reach * 2 + Vector2i.ONE)
		current[house] = zone
	_zones = current

static func zone_color(mask: int) -> Color:
	match mask:
		Zone.WORKER: return WORKER_APPEARANCE.abdomen_color
		Zone.CARRIER: return CARRIER_APPEARANCE.abdomen_color
		Zone.WORKER | Zone.CARRIER: return ColonyStyle.color(&"nav_zone_worker_carrier")
		Zone.WARRIOR: return ColonyStyle.color(&"nav_zone_warrior")
		Zone.WORKER | Zone.WARRIOR: return ColonyStyle.color(&"nav_zone_worker_warrior")
		Zone.CARRIER | Zone.WARRIOR: return ColonyStyle.color(&"nav_zone_carrier_warrior")
		Zone.WORKER | Zone.CARRIER | Zone.WARRIOR: return ColonyStyle.color(&"nav_zone_all")
	return Color.TRANSPARENT

func _zone_mask(cell: Vector2i, grid: TileGrid, zones: Array[NestZone]) -> int:
	var component := grid.component(cell)
	if component < 0: return 0
	var mask := 0
	for zone in zones:
		if zone.component != component or not zone.bounds.has_point(cell): continue
		for flag in zone.radii:
			if not (mask & flag) and AntProfile.in_assignment_radius(zone.entrance, cell, zone.radii[flag]):
				mask |= flag
		if mask == (Zone.WORKER | Zone.CARRIER | Zone.WARRIOR): break
	return mask

func select_reach_home(house: House) -> void:
	if not world.logistics.owns(house):
		return
	reach_home = house
	_refresh_reach()
	queue_redraw()

func _refresh_reach() -> void:
	var routes := world.route_service
	if not world.logistics.owns(reach_home):
		reach_home = world.logistics.main_nest
	var cell := world.planner.accessible_entry(reach_home) if is_instance_valid(reach_home) else TileGrid.NO_CELL
	if cell == TileGrid.NO_CELL:
		reach_origin = TileGrid.NO_CELL
		reach_canteen = TileGrid.NO_CELL
		_reach_field = null
		_reach_return = null
		return
	if _reach_field == null or cell != reach_origin or _reach_field.revision != routes.revision:
		_reach_field = routes.distances_from(cell, _reach_field if cell == reach_origin else null)
	if _reach_return == null or cell != reach_origin or _reach_return.revision != routes.revision:
		_reach_return = routes.reverse_field([cell], _reach_return if cell == reach_origin else null)
	reach_origin = cell
	var speed := AntAgent.DEFAULT_PROFILE.speed * world.planner.walk_speed_multiplier
	reach_capacity = AntAgent.DEFAULT_PROFILE.satiety_capacity * world.population.satiety_multiplier
	_reach_work_seconds = AntAgent.DEFAULT_PROFILE.work_seconds
	for resident: AntAgent in reach_home.residents:
		if resident.role == AntAgent.Role.WORKER and resident.status != AntAgent.Status.DEAD:
			speed = resident.unloaded_speed
			reach_capacity = resident.needs.capacity
			_reach_work_seconds = resident.work_time
			break
	_reach_walk_energy = world.planner.travel_energy(1.0, speed)
	_reach_loaded_energy = world.planner.travel_energy(1.0, speed * world.planner.carry_speed_ratio)
	var food_field := routes.food_field()
	reach_canteen = food_field.destination(cell) if is_finite(food_field.cost(cell)) else TileGrid.NO_CELL
	_reach_food_after_home = world.planner.escape_energy(cell, speed)

func sample_reach(cell: Vector2i, carries_output := true) -> Dictionary:
	if _reach_field == null:
		return {"remaining": -INF, "spendable": -INF, "safe_return": false}
	var remaining := reach_capacity - _reach_field.cost(cell) * _reach_walk_energy
	var return_rate := _reach_loaded_energy if carries_output else _reach_walk_energy
	var return_energy := _reach_return.cost(cell) * return_rate + _reach_food_after_home
	return_energy += world.satiety_rules.safety_margin + world.satiety_rules.travel_reserve
	var spendable := remaining - return_energy
	return {"remaining": remaining, "spendable": spendable, "safe_return": spendable >= 0.0}

func workplace_reach_issue(workplace: Workplace, spendable: float) -> String:
	if not workplace.uses_local_inputs() and not world.logistics.accepts_home(reach_home, 1):
		return "ui.nav.reach_storage"
	if not workplace.can_run_recipe():
		return "ui.nav.reach_inputs"
	if spendable < world.planner.minimum_work_energy(workplace, _reach_work_seconds):
		return "ui.nav.reach_short"
	if not workplace.has_free_slot():
		return "ui.nav.reach_slots"
	return ""

func preview_work_route(cell: Vector2i) -> Array[Vector2i]:
	var workplace := _points.get(cell) as Workplace
	if workplace == null or _reach_field == null:
		return []
	var nearest := TileGrid.NO_CELL
	var shortest := INF
	for entry in workplace.entry_cells():
		var cost := _reach_field.cost(entry)
		if cost >= shortest:
			continue
		var budget: float = sample_reach(entry, not workplace.uses_local_inputs()).spendable
		if workplace_reach_issue(workplace, budget).is_empty():
			nearest = entry
			shortest = cost
	if nearest == TileGrid.NO_CELL:
		return []
	return _reach_field.path(nearest)

func _reach_label(cell: Vector2i) -> Dictionary:
	var reach := sample_reach(cell)
	if not _work_entries.has(cell):
		return {"remaining": reach.remaining, "spendable": reach.spendable, "available": reach.spendable > 0.0}
	var spendable := -INF
	var available := false
	for workplace: Workplace in _work_entries[cell]:
		var budget: float = sample_reach(cell, not workplace.uses_local_inputs()).spendable
		spendable = maxf(spendable, budget)
		available = available or workplace_reach_issue(workplace, budget).is_empty()
	return {"remaining": reach.remaining, "spendable": spendable, "available": available}

func sample(cell: Vector2i) -> Dictionary:
	var building: Building = _points.get(cell)
	var kind: StringName = &"terrain"
	if building is House: kind = &"home"
	elif building is Canteen: kind = &"food"
	elif building is Workplace:
		kind = &"food" if _produces_food(building) else &"work"
	var travel := INF
	if _field != null:
		if building != null:
			for entry in building.entry_cells(): travel = minf(travel, world.planner.travel_seconds(_field.cost(entry), reference_speed))
		else: travel = world.planner.travel_seconds(_field.cost(cell), reference_speed)
	var load: int = building.working_count() if building is Workplace else 0
	var score := world.planner.workplace_score(travel, load)
	return {"building": building, "kind": kind, "color": ColonyStyle.color(StringName("nav_" + String(kind))), "seconds": travel, "load": load, "score": score}

func _produces_food(workplace: Workplace) -> bool:
	if workplace.output != null and workplace.output.id == &"food": return true
	if workplace.recipe != null:
		for entry in workplace.recipe.outputs:
			if entry.type.id == &"food": return true
	return false

func explanation(workplace: Workplace) -> String:
	var value: Dictionary = sample(workplace.cell)
	if not is_finite(value.seconds): return tr("ui.nav.unreachable")
	return tr("ui.nav.breakdown") % [value.seconds, world.planner.load_penalty_seconds, value.load, value.score, tr("ui.nav.no_slots") if not workplace.has_free_slot() else ""]

func _draw() -> void:
	if mode == Mode.ZONES:
		_draw_zones()
		return
	if mode == Mode.HIDDEN or (mode != Mode.REACH and _field == null): return
	var map: TileMapLayer = world.map
	var canvas: Transform2D = map.get_global_transform_with_canvas()
	var canvas_scale := canvas.get_scale()
	var screen_size := Vector2(map.tile_set.tile_size) * canvas_scale
	var show_point_labels := canvas_scale.x >= PRESENTATION.navigation_point_label_zoom
	var font: Font = ColonyStyle.THEME.default_font
	var view: Rect2 = get_viewport_rect()
	var reach_labels: Array[Dictionary] = []
	# Visit only visible cells. A larger ocean never adds work to the overlay.
	var first: Vector2i = map.local_to_map(canvas.affine_inverse() * view.position) - Vector2i.ONE
	var last: Vector2i = map.local_to_map(canvas.affine_inverse() * view.end) + Vector2i.ONE
	draw_set_transform_matrix(get_global_transform_with_canvas().affine_inverse())
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var cell := Vector2i(x, y)
			var important := _points.has(cell)
			if not world.route_service.walkable(cell) and not important: continue
			var center: Vector2 = (canvas * map.map_to_local(cell)).round()
			if not view.intersects(Rect2(center - screen_size * 0.5, screen_size)): continue
			var color: Color
			var text: String
			if mode == Mode.REACH:
				var reach := _reach_label(cell)
				if not world.route_service.walkable(cell) or reach.remaining <= 0.0:
					continue
				color = ColonyStyle.color(&"nav_food" if reach.available else &"nav_work")
				var budget: float = maxf(0.0, reach.spendable)
				text = "%.1f" % budget if budget > 0.0 and budget < 1.0 else str(floori(budget))
			else:
				var value := sample(cell)
				var seconds: float = world.planner.travel_seconds(world.route_service.entry_cost(cell), reference_speed) if mode == Mode.ENTRY else value.score
				color = value.color
				text = "—" if not is_finite(seconds) else ("%d" % roundi(seconds * 1000) if mode == Mode.ENTRY else "%.1f" % seconds)
			draw_rect(Rect2(center - screen_size * 0.5, screen_size), Color(color.r * PRESENTATION.navigation_cell_brightness, color.g * PRESENTATION.navigation_cell_brightness, color.b * PRESENTATION.navigation_cell_brightness, PRESENTATION.navigation_cell_opacity))
			var text_width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, PRESENTATION.navigation_font_size).x
			if mode == Mode.REACH:
				if screen_size.x < maxf(PRESENTATION.navigation_font_size * 2.0, text_width + 2.0): continue
			elif text_width + 2.0 > screen_size.x:
				continue
			elif screen_size.x < PRESENTATION.navigation_min_label_width and not (important and show_point_labels):
				continue
			var baseline := PRESENTATION.navigation_baseline
			if mode == Mode.REACH:
				baseline += PRESENTATION.navigation_font_size * 0.5
			var text_position: Vector2 = center + Vector2(-text_width / 2, baseline)
			if mode == Mode.REACH:
				reach_labels.append({"position": text_position, "text": text, "color": color})
			else:
				_draw_cell_label(font, text_position, text, color)
	if mode == Mode.REACH:
		_draw_reach_routes()
		for label in reach_labels:
			_draw_cell_label(font, label.position, label.text, label.color)
	if mode == Mode.REACH and reach_canteen != TileGrid.NO_CELL:
		var entrance := (canvas * map.map_to_local(reach_canteen)).round()
		draw_rect(Rect2(entrance - screen_size * 0.5, screen_size), ColonyStyle.color(&"nav_home"), false, 1.0)

func _draw_zones() -> void:
	if _zones.is_empty(): return
	var map := world.map
	var grid := world.route_service.snapshot()
	var canvas := map.get_global_transform_with_canvas()
	var inverse := canvas.affine_inverse()
	var view := get_viewport_rect()
	var first := map.local_to_map(inverse * view.position) - Vector2i.ONE
	var last := map.local_to_map(inverse * view.end) + Vector2i.ONE
	var cells := Rect2i(first, last - first + Vector2i.ONE).intersection(grid.rect())
	var zones: Array[NestZone] = []
	var coverage := Rect2i()
	for zone: NestZone in _zones.values():
		var intersection := zone.bounds.intersection(cells)
		if not intersection.has_area(): continue
		coverage = intersection if zones.is_empty() else coverage.merge(intersection)
		zones.append(zone)
	if zones.is_empty(): return
	var size := Vector2(map.tile_set.tile_size) * canvas.get_scale()
	draw_set_transform_matrix(get_global_transform_with_canvas().affine_inverse())
	# Merge consecutive cells of one color into a single draw call.
	for y in range(coverage.position.y, coverage.end.y):
		var start := coverage.position.x
		var mask := 0
		for x in range(start, coverage.end.x + 1):
			var next := _zone_mask(Vector2i(x, y), grid, zones) if x < coverage.end.x else 0
			if next == mask: continue
			if mask != 0:
				var corner := canvas * map.map_to_local(Vector2i(start, y)) - size * 0.5
				var color := zone_color(mask)
				color.a = PRESENTATION.navigation_zone_opacity
				draw_rect(Rect2(corner, Vector2(size.x * (x - start), size.y)), color)
			start = x
			mask = next

func _draw_cell_label(font: Font, point: Vector2, text: String, color: Color) -> void:
	draw_string(font, point + Vector2.ONE, text, HORIZONTAL_ALIGNMENT_LEFT, -1, PRESENTATION.navigation_font_size, Color.BLACK)
	draw_string(font, point, text, HORIZONTAL_ALIGNMENT_LEFT, -1, PRESENTATION.navigation_font_size, color)

func _draw_reach_routes() -> void:
	if not world.logistics.owns(reach_home):
		return
	var canvas := get_canvas_transform()
	var width := PRESENTATION.navigation_trail_width
	if hover_active:
		var preview := preview_work_route(hovered)
		var color := ColonyStyle.color(&"nav_home")
		for index in range(1, preview.size()):
			var start := canvas * world.route_service.cell_to_world(preview[index - 1])
			var end := canvas * world.route_service.cell_to_world(preview[index])
			draw_dashed_line(start, end, color, width, width * 3.0, false, true)
	var color := ColonyStyle.color(&"accent")
	for resident: AntAgent in reach_home.residents:
		if resident.role != AntAgent.Role.WORKER:
			continue
		var points := resident.walking_route_points()
		if points.size() < 2:
			continue
		for index in points.size():
			points[index] = canvas * points[index]
		draw_polyline(points, Color(0.12, 0.09, 0.06, 0.85), width * 2.0, true)
		draw_polyline(points, color, width, true)
		draw_circle(points[-1], width * 1.5, color, true, -1.0, true)
