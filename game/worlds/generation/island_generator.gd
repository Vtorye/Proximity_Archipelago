class_name IslandGenerator
extends RefCounted
## Deterministic map data, editable and saveable through the existing level editor.

const NEST_ID := &"base_nest"
# These identifiers and the three biome indices are part of the saved layout format.
const MATERIAL_SITES := ["Workplace", "Workplace2", "AppleTree"]
const BIOME_SOILS := [&"fertile", &"dry", &"rocky"]
const CARDINALS: Array[Vector2i] = [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT]

## A negative extent selects the authored default. Negative budgets use their authored values.
static func generate_data(template: World, seed_value: int, difficulty := 0, biome := 0, extent := -1, budgets := Vector3i(-1, -1, -1)) -> LevelData:
	var rules := template.generation_rules()
	var map := template.map as TerrainMap
	if rules == null or not rules.is_valid() or map == null or map.catalog == null:
		return null
	extent = clampi(rules.default_extent if extent < 0 else extent, rules.extent_limits.x, rules.extent_limits.y)
	for kind in range(MATERIAL_SITES.size()):
		if budgets[kind] < 0:
			budgets[kind] = rules.deposit_budgets[kind]
	var soil := map.catalog.by_id(&"soil")
	var water := map.catalog.by_id(&"water")
	if soil == null or water == null:
		return null
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var center := Vector2i(extent / 2, extent / 2)
	var layout := LevelData.new()
	var mainland := rules.mainland_extents.has(extent) and not template.scattered_islands
	var land: Dictionary[Vector2i, bool] = {}
	var outer_centers: Array[Vector2i] = []
	if template.scattered_islands:
		outer_centers = _paint_scattered(layout, rules, rng, extent, land, soil.tile, water.tile)
		if outer_centers.is_empty(): return null
		center = outer_centers.pop_front()
	elif mainland:
		land = _paint_mainland(layout, rules, seed_value, center, extent, soil.tile, water.tile)
	else:
		land = _paint_central_island(layout, rules, seed_value, center, extent, soil.tile, water.tile)
	var occupied: Dictionary[Vector2i, bool] = {}
	if not _place_start(layout, template, rules, rng, center, land, occupied):
		return null
	if not mainland and not template.scattered_islands and rules.outer_island_count > 0:
		outer_centers = _paint_outer_islands(layout, rules, rng, center, extent, land, soil.tile)
	var biome_index := clampi(biome, 0, BIOME_SOILS.size() - 1)
	var favored: int = [rules.fertile_favored_deposit, rules.dry_favored_deposit, rules.rocky_favored_deposit][biome_index]
	# Destinations are instantiated with the authored defaults. The live island
	# may have renamed or depleted deposits and cannot supply their templates.
	var authored := LevelLayout.DEFAULT_WORLD.instantiate() as World
	var prototypes := LevelLayout.prototypes(authored)
	var placed := _place_deposits(layout, rules, rng, center, land, occupied, budgets, difficulty, favored, mainland, prototypes, outer_centers)
	authored.free()
	if not placed:
		return null
	var result := _apply_soils(layout, rules, rng, seed_value, biome_index, center, land, occupied)
	if result == null:
		return null
	result.generated = true
	result.scattered_islands = template.scattered_islands
	result.seed_value = seed_value
	result.difficulty = difficulty
	result.biome = biome
	result.title = TranslationServer.translate("ui.world.generated_title") % seed_value
	return result

## Seed the whole archipelago before drawing coasts. Only the first seed avoids
## the center of the map; every island uses the same shape and size rules.
static func _paint_scattered(layout: LevelData, rules: IslandGenerationRules, rng: RandomNumberGenerator, extent: int, land: Dictionary[Vector2i, bool], soil: Vector4i, water: Vector4i) -> Array[Vector2i]:
	var centers: Array[Vector2i] = []
	var radii := rules.outer_island_radius
	var core := rules.scattered_core_radius
	if core < rules.canteen_distance or core > radii.x: return centers
	var margin := radii.y + 1
	var interior := Rect2i(0, 0, extent, extent).grow(-margin)
	var candidates: Array[Vector2i] = []
	var starts: Array[Vector2i] = []
	for y in extent:
		for x in extent:
			var cell := Vector2i(x, y)
			layout.tiles[cell] = water
			if not interior.has_point(cell): continue
			candidates.append(cell)
			if cell.distance_to(interior.get_center()) >= rules.scattered_start_offset:
				starts.append(cell)
	if starts.is_empty(): return centers
	centers.append(starts[rng.randi_range(0, starts.size() - 1)])
	var separation := 2 * core + rules.channel_width + 1
	while centers.size() < rules.scattered_count:
		var last: Vector2i = centers.back()
		candidates = candidates.filter(func(cell: Vector2i): return cell.distance_squared_to(last) >= separation * separation)
		if candidates.is_empty(): break
		centers.append(candidates[rng.randi_range(0, candidates.size() - 1)])

	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = rules.scattered_noise_frequency
	for origin in centers:
		var radius := rng.randf_range(radii.x, radii.y)
		var island: Dictionary[Vector2i, bool] = {}
		for y in range(-radii.y, radii.y + 1):
			for x in range(-radii.y, radii.y + 1):
				var cell := origin + Vector2i(x, y)
				var distance := cell.distance_to(origin)
				if distance > core:
					var coast := 1.0 + noise.get_noise_2d(cell.x, cell.y) * rules.scattered_noise_strength
					if distance > radius * coast: continue
					# Leave the boundary between the two closest islands underwater.
					if centers.any(func(other: Vector2i): return other != origin and cell.distance_to(other) <= distance + rules.channel_width):
						continue
				island[cell] = true
		for cell in _connected_cells(island, origin):
			land[cell] = true
	# A port on an enclosed pond would strand its ships. The outer rim is open sea.
	var water_cells: Dictionary[Vector2i, bool] = {}
	for cell in layout.tiles:
		if not land.has(cell): water_cells[cell] = true
	var ocean := _connected_cells(water_cells, Vector2i.ZERO)
	for cell in layout.tiles:
		if not ocean.has(cell):
			land[cell] = true
			layout.tiles[cell] = soil
	return centers

static func _paint_central_island(layout: LevelData, rules: IslandGenerationRules, seed_value: int, center: Vector2i, extent: int, soil: Vector4i, water: Vector4i) -> Dictionary[Vector2i, bool]:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = rules.coast_noise_frequency
	var land: Dictionary[Vector2i, bool] = {}
	var radius := extent * rules.central_radius_ratio
	var protected_radius_squared := rules.guaranteed_land_radius * rules.guaranteed_land_radius
	for y in range(extent):
		for x in range(extent):
			var cell := Vector2i(x, y)
			var distance := Vector2(x - center.x, (y - center.y) * rules.vertical_scale).length()
			var value := 1.0 - distance / radius
			if value + noise.get_noise_2d(x, y) * rules.coast_noise_strength > 0 or (cell - center).length_squared() < protected_radius_squared:
				land[cell] = true
			layout.tiles[cell] = soil if land.has(cell) else water
	# Coast noise can leave isolated cells. Keep the land reachable from the nest.
	var connected := _connected_cells(land, center)
	# Preserve scan order for seeded deposit placement.
	for cell in land.keys():
		if not connected.has(cell):
			land.erase(cell)
			layout.tiles[cell] = water
	return land

static func _connected_cells(cells: Dictionary[Vector2i, bool], center: Vector2i) -> Dictionary[Vector2i, bool]:
	var connected: Dictionary[Vector2i, bool] = {center: true}
	var pending: Array[Vector2i] = [center]
	while not pending.is_empty():
		var cell: Vector2i = pending.pop_back()
		for offset in CARDINALS:
			var neighbor := cell + offset
			if cells.has(neighbor) and not connected.has(neighbor):
				connected[neighbor] = true
				pending.append(neighbor)
	return connected

static func _paint_outer_islands(layout: LevelData, rules: IslandGenerationRules, rng: RandomNumberGenerator, center: Vector2i, extent: int, land: Dictionary[Vector2i, bool], soil: Vector4i) -> Array[Vector2i]:
	var centers: Array[Vector2i] = []
	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = rules.coast_noise_frequency
	var phase := rng.randf_range(0.0, TAU)
	var radii := rules.outer_island_radius
	# Spread the islands around the colony, leaving a navigable rim at the map edge.
	var mean_radius := (radii.x + radii.y) * 0.5
	var distance := floorf((extent - 1) * 0.5 - mean_radius)
	for index in rules.outer_island_count:
		var angle := phase + TAU * index / rules.outer_island_count
		var origin := center + Vector2i((Vector2.from_angle(angle) * distance).round())
		var radius := rng.randi_range(radii.x, radii.y)
		var edge := mini(mini(origin.x, origin.y), extent - 1 - maxi(origin.x, origin.y))
		radius = mini(radius, edge - 1)
		# Measure from the actual coastline, including previously painted islands.
		for cell in land:
			radius = mini(radius, ceili(origin.distance_to(cell)) - rules.channel_width - 1)
		if radius < radii.x: continue
		var island: Dictionary[Vector2i, bool] = {}
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				var cell := origin + Vector2i(x, y)
				if origin.distance_squared_to(cell) > radius * radius: continue
				var coast := 1.0 + noise.get_noise_2d(cell.x, cell.y) * rules.coast_noise_strength
				if Vector2(x, y * rules.vertical_scale).length() <= radius * coast:
					island[cell] = true
		for cell in _connected_cells(island, origin):
			layout.tiles[cell] = soil
			land[cell] = true
		centers.append(origin)
	return centers

static func _paint_mainland(layout: LevelData, rules: IslandGenerationRules, seed_value: int, center: Vector2i, extent: int, soil: Vector4i, water: Vector4i) -> Dictionary[Vector2i, bool]:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = rules.coast_noise_frequency
	var half_extent := 0.5 * (extent - 1)
	var exponent := rules.mainland_roundness
	var margin := IslandGenerationRules.MAINLAND_WATER_MARGIN
	var land: Dictionary[Vector2i, bool] = {}
	for y in range(-margin, extent + margin):
		var left := extent
		var right := -1
		if y == center.y:
			left = 0
			right = extent - 1
		elif y >= 0 and y < extent:
			# Every land row shares the center column, so the noisy coast stays connected.
			var latitude := absf(y - half_extent) / half_extent
			var half_width := half_extent * pow(1.0 - pow(latitude, exponent), 1.0 / exponent)
			var variation := half_width * rules.mainland_coast_variation * latitude
			left = clampi(roundi(half_extent - half_width + variation * noise.get_noise_2d(0, y)), 0, center.x)
			right = clampi(roundi(half_extent + half_width + variation * noise.get_noise_2d(extent - 1, y)), center.x, extent - 1)
		for x in range(-margin, extent + margin):
			var cell := Vector2i(x, y)
			var is_land := x >= left and x <= right
			if is_land: land[cell] = true
			layout.tiles[cell] = soil if is_land else water
	return land

static func _place_start(layout: LevelData, template: World, rules: IslandGenerationRules, rng: RandomNumberGenerator, center: Vector2i, land: Dictionary[Vector2i, bool], occupied: Dictionary[Vector2i, bool]) -> bool:
	var nest: SceneBuildOption
	for option in template.build_controller.initial_options():
		if option is SceneBuildOption and option.id == NEST_ID:
			nest = option
			break
	if nest == null:
		return false
	for offset in nest.occupied_cells:
		var cell := center + offset
		if not land.has(cell):
			return false
		occupied[cell] = true
	var canteen := center + CARDINALS[rng.randi_range(0, CARDINALS.size() - 1)] * rules.canteen_distance
	if not land.has(canteen) or occupied.has(canteen):
		return false
	layout.objects.append(LevelData.Placement.new(center, "build/" + String(NEST_ID)))
	layout.objects.append(LevelData.Placement.new(canteen, "Food"))
	occupied[canteen] = true
	return true

static func _place_deposits(layout: LevelData, rules: IslandGenerationRules, rng: RandomNumberGenerator, center: Vector2i, land: Dictionary[Vector2i, bool], occupied: Dictionary[Vector2i, bool], budgets: Vector3i, difficulty: int, favored: int, mainland: bool, prototypes: Dictionary[String, Building], outer_centers: Array[Vector2i]) -> bool:
	var distance_difficulty := clampi(difficulty, 0, rules.max_distance_difficulty)
	var search_radius := rules.deposit_distance.y
	var start_land := _connected_cells(land, center) if not outer_centers.is_empty() else land
	for deposit in range(rules.starter_deposits_per_resource * MATERIAL_SITES.size()):
		var kind := deposit % MATERIAL_SITES.size()
		var minimum := rules.deposit_distance.x
		if deposit < MATERIAL_SITES.size():
			minimum = rules.favored_deposit_distance if kind == favored else minimum + distance_difficulty
		var maximum := search_radius + distance_difficulty
		if deposit == MATERIAL_SITES.find("AppleTree") and rules.first_berry_distance != Vector2i.ZERO:
			minimum = rules.first_berry_distance.x
			maximum = rules.first_berry_distance.y
		var candidates: Array[Vector2i] = []
		for y in range(-search_radius, search_radius + 1):
			for x in range(-search_radius, search_radius + 1):
				var cell := center + Vector2i(x, y)
				var distance := absi(x) + absi(y)
				if distance >= minimum and distance <= maximum and start_land.has(cell) and not occupied.has(cell):
					candidates.append(cell)
		if candidates.is_empty():
			for cell in start_land:
				var distance := absi(cell.x - center.x) + absi(cell.y - center.y)
				if distance >= minimum and not occupied.has(cell):
					candidates.append(cell)
		if candidates.is_empty():
			return false
		var draw := rng.randi_range(0, candidates.size() - 1)
		var supply := maxi(rules.minimum_starter_supply, rng.randi_range(rules.starter_supply_range.x, rules.starter_supply_range.y) - difficulty * rules.starter_supply_loss_per_island)
		supply = mini(budgets[kind], supply + (rules.favored_supply_bonus if kind == favored else 0))
		var footprint := _deposit_offsets(prototypes, kind, supply)
		var cell := candidates[draw]
		if not _deposit_fits(cell, footprint, start_land, occupied):
			var fitting := candidates.filter(func(candidate: Vector2i): return _deposit_fits(candidate, footprint, start_land, occupied))
			if fitting.is_empty():
				return false
			cell = fitting[draw % fitting.size()]
		budgets[kind] -= supply
		layout.objects.append(LevelData.Placement.new(cell, MATERIAL_SITES[kind], supply, true))
		for offset in footprint:
			occupied[cell + offset] = true
	var protected_radius_squared := rules.guaranteed_land_radius * rules.guaranteed_land_radius
	var extra_supply := maxi(rules.minimum_extra_supply, rules.extra_deposit_supply - difficulty * rules.extra_supply_loss_per_island)
	# Reserve one deposit per outer island before scattering the remaining budget.
	var cells := land.keys()
	if not outer_centers.is_empty():
		cells = outer_centers + cells
	for index in cells.size():
		if mainland:
			if budgets == Vector3i.ZERO: break
			# Sample the mainland in seeded random order, without clustering the reserve at the first shore.
			var swap := rng.randi_range(index, cells.size() - 1)
			var selected: Vector2i = cells[swap]
			cells[swap] = cells[index]
			cells[index] = selected
		var cell: Vector2i = cells[index]
		var reserved := index < outer_centers.size()
		if not reserved and ((cell - center).length_squared() < protected_radius_squared or occupied.has(cell) or rng.randf() > rules.extra_deposit_chance):
			continue
		var kind := index % MATERIAL_SITES.size() if reserved else rng.randi_range(0, MATERIAL_SITES.size() - 1)
		var supply := mini(budgets[kind], extra_supply)
		var footprint := _deposit_offsets(prototypes, kind, supply)
		if supply > 0 and _deposit_fits(cell, footprint, land, occupied):
			layout.objects.append(LevelData.Placement.new(cell, MATERIAL_SITES[kind], supply, true))
			for offset in footprint:
				occupied[cell + offset] = true
			budgets[kind] -= supply
	return true

static func _deposit_offsets(prototypes: Dictionary[String, Building], kind: int, supply: int) -> Array[Vector2i]:
	var workplace := prototypes.get(MATERIAL_SITES[kind]) as Workplace
	if workplace == null:
		return [Vector2i.ZERO]
	var footprint := workplace.footprint_for_supply(supply)
	for index in footprint.size():
		footprint[index] -= workplace.cell
	return footprint

static func _deposit_fits(cell: Vector2i, offsets: Array[Vector2i], land: Dictionary[Vector2i, bool], occupied: Dictionary[Vector2i, bool]) -> bool:
	return offsets.all(func(offset: Vector2i): return land.has(cell + offset) and not occupied.has(cell + offset))

static func _apply_soils(layout: LevelData, rules: IslandGenerationRules, rng: RandomNumberGenerator, seed_value: int, biome: int, center: Vector2i, land: Dictionary[Vector2i, bool], occupied: Dictionary[Vector2i, bool]) -> LevelData:
	var world := LevelLayout.instantiate_world(layout)
	if world == null:
		return null
	var map := world.map as TerrainMap
	var buildings := world.placed_buildings()
	var nodes: Array[Node] = []
	nodes.assign(buildings)
	# Scan the smaller side of the coastline when finding the starting shore cells.
	TerrainPainter.populate(map, nodes, rules, seed_value, 2 * land.size() > layout.tiles.size())
	var preferred := map.catalog.by_id(BIOME_SOILS[biome])
	if preferred != null:
		var chance: float = [rules.fertile_bias, rules.dry_bias, rules.rocky_bias][biome]
		var radius_squared := rules.biome_protection_radius * rules.biome_protection_radius
		var protected: Dictionary[Vector2i, int] = {}
		for building in buildings:
			for cell in building.footprint():
				protected[cell] = TerrainRules.building_kind(building)
		for cell in land:
			if occupied.has(cell) or (cell - center).length_squared() < radius_squared:
				continue
			var ground := map.ground_at(cell)
			if ground != null and ground.kind == TerrainType.Kind.LAND and rng.randf() < chance and TerrainRules.supports(preferred, protected.get(cell, BuildOption.PlacementKind.ANY)):
				map.paint_tile(cell, preferred.tile, true)
	var result := LevelLayout.capture_data(map, nodes)
	world.free()
	return result
