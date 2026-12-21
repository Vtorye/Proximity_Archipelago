class_name LevelLayout
extends RefCounted
## Map files describe cells and refer to authored objects by name.
## Load lazily because world components also use level layout APIs.
static var DEFAULT_WORLD: PackedScene:
	get:
		return load("res://game/worlds/maps/starter_island.tscn") as PackedScene
const VERSION := 1
const ZERO_ISLAND_ID := "zero_island"
const HONOUR_ISLAND_ID := "honour_island"
const CAMPAIGN_ISLAND_IDS := ["supply_island", "tribute_island", "crown_island"]
const CELL_LIMIT := 32768
## Maximum decoded tiles, including water. Allows a 1000-cell island and its shoreline.
const TILE_LIMIT := 1024 * 1024
## Keep the readable version-one rows for the sizes that already used them.
const TEXT_TILE_LIMIT := 262144
const TILE_RECORD_INTS := 6
const INT32_BYTES := 4

static func prototypes(world: World) -> Dictionary[String, Building]:
	var buildings: Array[Building] = world.placed_buildings()
	var result: Dictionary[String, Building] = {}
	for building in buildings:
		result[str(world.get_path_to(building))] = building
	return result

## Catalog brushes are owned by the editor template and saved by stable build IDs.
static func editor_prototypes(world: World) -> Dictionary[String, Building]:
	var result: Dictionary[String, Building] = prototypes(world)
	for building in result.values():
		if building is House:
			building.is_main_nest = false
			building.option = load("res://game/colony/nests/barracks.tres")
	for option in world.build_controller.initial_options():
		if not option is SceneBuildOption or option.scene == null:
			continue
		var instance: Node = option.scene.instantiate()
		if not instance is Building:
			instance.free()
			continue
		var building := instance as Building
		building.option = option
		world.add_child(building, true)
		result["build/" + str(option.id)] = building
	return result

static func capture(map: TileMapLayer, buildings: Array[Node]) -> Dictionary:
	return encode(capture_data(map, buildings))

static func capture_data(map: TileMapLayer, buildings: Array[Node]) -> LevelData:
	var data := LevelData.new()
	for cell in map.get_used_cells():
		var atlas: Vector2i = map.get_cell_atlas_coords(cell)
		data.tiles[cell] = Vector4i(map.get_cell_source_id(cell), atlas.x, atlas.y, map.get_cell_alternative_tile(cell))
	for node in buildings:
		var building: Building = node as Building
		var cell: Vector2i = map.local_to_map(map.to_local(building.global_position))
		var kind: String = building.get_meta(&"layout_kind")
		if building is House and building.is_main_nest:
			kind = "build/base_nest"
		var placement := LevelData.Placement.new(cell, kind)
		if building is Workplace:
			placement.finite_supply = building.finite_supply
			placement.remaining_supply = building.remaining_supply
			placement.supply_bonus = building.supply_bonus
			if building.improvement != null:
				placement.improvement_id = building.improvement.id
		data.objects.append(placement)
	if map is TerrainMap:
		data.underlays = map.underlays.duplicate()
	return data

static func encode(data: LevelData) -> Dictionary:
	var objects: Array = []
	for placement in data.objects:
		var row: Array = [placement.cell.x, placement.cell.y, placement.kind]
		if placement.remaining_supply >= 0:
			var supply := {"finite_supply": placement.finite_supply, "remaining_supply": placement.remaining_supply}
			if placement.supply_bonus > 0:
				supply["supply_bonus"] = placement.supply_bonus
			if placement.improvement_id != &"":
				supply["improvement"] = str(placement.improvement_id)
			row.append(supply)
		objects.append(row)
	var layout := {"version": VERSION, "tiles": _encode_tiles(data.tiles), "objects": objects}
	if not data.underlays.is_empty():
		layout["underlays"] = _encode_tiles(data.underlays)
	if not data.title.is_empty():
		layout["title"] = data.title
	if not data.description.is_empty():
		layout["description"] = data.description
	if data.generated:
		layout["seed"] = data.seed_value
		layout["difficulty"] = data.difficulty
		layout["biome"] = data.biome
	return layout

static func decode(layout: Dictionary) -> LevelData:
	var tiles: Variant = layout.get("tiles")
	var objects: Variant = layout.get("objects")
	var underlays: Variant = layout.get("underlays", [])
	if layout.get("version") != VERSION or not objects is Array:
		return null
	var tile_count := _tile_count(tiles)
	var underlay_count := _tile_count(underlays)
	if tile_count < 0 or tile_count > TILE_LIMIT or objects.size() > tile_count or underlay_count < 0 or underlay_count > tile_count:
		return null
	var data := LevelData.new()
	if not _decode_tiles(tiles, data.tiles) or not _decode_tiles(underlays, data.underlays):
		return null
	for row in objects:
		if not row is Array or row.size() not in [3, 4] or not _integers(row, 2) or not row[2] is String:
			return null
		var cell := Vector2i(int(row[0]), int(row[1]))
		if not supports_cell(cell):
			return null
		var placement := LevelData.Placement.new(cell, row[2])
		if row.size() == 4 and not _decode_supply(row[3], placement):
			return null
		data.objects.append(placement)
	data.title = str(layout.get("title", ""))
	data.description = str(layout.get("description", ""))
	if layout.has("seed"):
		data.generated = true
		data.seed_value = int(layout.seed) if layout.seed is int or layout.seed is float else 0
		data.difficulty = int(layout.difficulty) if layout.get("difficulty") is int or layout.get("difficulty") is float else 0
		data.biome = int(layout.biome) if layout.get("biome") is int or layout.get("biome") is float else 0
	return data

static func create_world(layout: Dictionary) -> World:
	var data: LevelData = decode(layout)
	var template := DEFAULT_WORLD
	match layout.get("chapter"):
		"first_island": template = load("res://visual_novel/chapters/first/first_island.tscn")
		ZERO_ISLAND_ID: template = load("res://visual_novel/chapters/zero/zero_island.tscn")
		HONOUR_ISLAND_ID: template = load("res://visual_novel/chapters/honour/honour_island.tscn")
		_:
			var campaign_number := CAMPAIGN_ISLAND_IDS.find(layout.get("chapter")) + 1
			if campaign_number > 0:
				template = campaign_scene(campaign_number)
	return instantiate_world(data, template, layout.get("endless", false) == true) if data != null else null

static func campaign_scene(number: int) -> PackedScene:
	if number < 1 or number > CAMPAIGN_ISLAND_IDS.size():
		return null
	return load("res://game/campaign/islands/%s.tscn" % CAMPAIGN_ISLAND_IDS[number - 1]) as PackedScene

static func instantiate_world(data: LevelData, template: PackedScene = null, endless := false) -> World:
	if data == null or data.tiles.size() > TILE_LIMIT or data.objects.size() > data.tiles.size():
		return null
	var world: World = (template if template != null else DEFAULT_WORLD).instantiate()
	world.endless = endless
	var map: TileMapLayer = world.map
	if map is TerrainMap:
		map.prepare_terrain()
		map.underlays.clear()
	map.clear()
	if not _restore_tiles(map, data.tiles) or not _restore_underlays(map, data.underlays) or not _restore_objects(world, map, data.objects):
		world.free()
		return null
	return world

## Prepare a fresh Endless world before buildings register and navigation starts.
static func keep_starting_island(world: World) -> void:
	var map := world.map as TerrainMap
	var buildings := world.placed_buildings()
	var home: House
	for building in buildings:
		if building is House and (home == null or building.is_main_nest):
			home = building
			if home.is_main_nest:
				break
	if map == null or map.catalog == null or home == null:
		return
	var water := map.catalog.by_id(&"water")
	if water == null:
		return

	map.prepare_terrain()
	var grid := TileGrid.new()
	grid.setup(map, [])
	if grid.component_count() <= 1:
		return
	home.cell = map.local_to_map(map.to_local(home.global_position))
	var island := grid.component(home.cell)
	for entry in home.entry_cells():
		if island >= 0:
			break
		island = grid.component(entry)
	if island < 0:
		return

	for building in buildings:
		building.cell = map.local_to_map(map.to_local(building.global_position))
		var component := grid.component(building.cell)
		if component == island:
			continue
		# A shore building can stand in water and still belong to the starting island.
		if component < 0 and building.entry_cells().any(func(cell: Vector2i) -> bool: return grid.component(cell) == island):
			continue
		building.free()
	for cell in grid.walkable_cells():
		if grid.component(cell) != island:
			map.paint_tile(cell, water.tile, true)

static func supports_cell(cell: Vector2i) -> bool:
	return cell.x >= -CELL_LIMIT and cell.y >= -CELL_LIMIT and cell.x < CELL_LIMIT and cell.y < CELL_LIMIT

static func _encode_tiles(tiles: Dictionary[Vector2i, Vector4i]) -> Variant:
	if tiles.size() > TEXT_TILE_LIMIT:
		var records := PackedInt32Array()
		records.resize(tiles.size() * TILE_RECORD_INTS)
		var offset := 0
		for cell in tiles:
			var key: Vector4i = tiles[cell]
			records[offset] = cell.x
			records[offset + 1] = cell.y
			records[offset + 2] = key.x
			records[offset + 3] = key.y
			records[offset + 4] = key.z
			records[offset + 5] = key.w
			offset += TILE_RECORD_INTS
		var compressed := records.to_byte_array().compress(FileAccess.COMPRESSION_DEFLATE)
		return {"count": tiles.size(), "deflate_s32": Marshalls.raw_to_base64(compressed)}
	var rows: Array = []
	for cell in tiles:
		var key: Vector4i = tiles[cell]
		rows.append([cell.x, cell.y, key.x, key.y, key.z, key.w])
	return rows

static func _tile_count(encoded: Variant) -> int:
	if encoded is Array:
		return encoded.size()
	if not encoded is Dictionary or not encoded.get("deflate_s32") is String:
		return -1
	var count: Variant = encoded.get("count")
	return int(count) if _integers([count], 1) and count > 0 else -1

static func _decode_tiles(rows: Variant, result: Dictionary[Vector2i, Vector4i]) -> bool:
	if rows is Dictionary:
		var count: int = int(rows.count)
		var size := count * TILE_RECORD_INTS * INT32_BYTES
		var compressed := Marshalls.base64_to_raw(rows.deflate_s32)
		if compressed.is_empty(): return false
		var bytes := compressed.decompress(size, FileAccess.COMPRESSION_DEFLATE)
		if bytes.size() != size: return false
		var records := bytes.to_int32_array()
		for offset in range(0, records.size(), TILE_RECORD_INTS):
			var cell := Vector2i(records[offset], records[offset + 1])
			if not supports_cell(cell) or result.has(cell): return false
			result[cell] = Vector4i(records[offset + 2], records[offset + 3], records[offset + 4], records[offset + 5])
		return true
	for row in rows:
		if not row is Array or row.size() != 6 or not _integers(row, 6):
			return false
		var cell := Vector2i(int(row[0]), int(row[1]))
		if not supports_cell(cell) or result.has(cell):
			return false
		result[cell] = Vector4i(int(row[2]), int(row[3]), int(row[4]), int(row[5]))
	return true

static func _restore_tiles(map: TileMapLayer, tiles: Dictionary[Vector2i, Vector4i]) -> bool:
	for cell in tiles:
		var tile: Vector4i = tiles[cell]
		var atlas := Vector2i(tile.y, tile.z)
		if not map.tile_set.has_source(tile.x):
			return false
		var source := map.tile_set.get_source(tile.x) as TileSetAtlasSource
		if source == null or not source.has_tile(atlas) or not source.has_alternative_tile(atlas, tile.w):
			return false
		map.set_cell(cell, tile.x, atlas, tile.w)
	return true

static func _restore_underlays(map: TileMapLayer, tiles: Dictionary[Vector2i, Vector4i]) -> bool:
	if tiles.is_empty():
		return true
	if not map is TerrainMap:
		return false
	for cell in tiles:
		var key: Vector4i = tiles[cell]
		var type: TerrainType = map.catalog.for_tile(key)
		var surface: TerrainType = map.surface_at(cell)
		if surface == null or surface.kind != TerrainType.Kind.ROAD or type == null or type.kind != TerrainType.Kind.LAND or not type.roads_allowed:
			return false
		map.underlays[cell] = key
	return true

static func _restore_objects(world: World, map: TileMapLayer, objects: Array[LevelData.Placement]) -> bool:
	var originals: Dictionary[String, Building] = prototypes(world)
	var catalog: Dictionary[String, SceneBuildOption] = {}
	var improvements: Dictionary[String, WorkplaceUpgradeOption] = {}
	var build_catalog := world.build_controller.catalog
	if build_catalog != null:
		for category in build_catalog.categories:
			if category == null: continue
			for option in category.options:
				if option is WorkplaceUpgradeOption:
					improvements[str(option.id)] = option
	for deck in world.task_decks_for_save():
		if deck.feast != null:
			catalog["build/" + str(deck.feast.id)] = deck.feast
		for stage in deck.stages:
			if stage == null: continue
			for task in stage.tasks:
				if task == null: continue
				for variant in task.variants:
					if variant != null and variant.building is SceneBuildOption:
						catalog["build/" + str(variant.building.id)] = variant.building
				if task.refusal != null and task.refusal.building is SceneBuildOption:
					catalog["build/" + str(task.refusal.building.id)] = task.refusal.building
				for option in task.unlocks:
					if option is WorkplaceUpgradeOption:
						improvements[str(option.id)] = option
	var definitions: Array[BuildOption] = world.build_controller.initial_options(world.endless)
	if world.chapter_rules != null:
		definitions.append_array(world.chapter_rules.wishes)
		for option in world.chapter_rules.wishes:
			if option is WorkplaceUpgradeOption:
				improvements[str(option.id)] = option
	if world.waves.rules != null and world.waves.rules.defenses != null:
		definitions.append_array(world.waves.rules.defenses.options)
	if world.voyage_rules != null:
		if world.voyage_rules.ship != null:
			definitions.append(world.voyage_rules.ship)
		for unlock in world.voyage_rules.upgrades:
			definitions.append(unlock.option)
	for option in definitions:
		if option is SceneBuildOption:
			catalog["build/" + str(option.id)] = option
		elif option is WorkplaceUpgradeOption and not improvements.has(str(option.id)):
			improvements[str(option.id)] = option
	var occupied: Dictionary[Vector2i, bool] = {}
	for placement in objects:
		var kind: String = placement.kind
		if not originals.has(kind) and not catalog.has(kind):
			return false
		var cell: Vector2i = placement.cell
		var building: Building
		if catalog.has(kind):
			if catalog[kind].scene == null:
				return false
			var instance: Node = catalog[kind].scene.instantiate()
			if not instance is Building:
				instance.free()
				return false
			building = instance as Building
			building.option = catalog[kind]
			building.colony_owned = true
		else:
			building = originals[kind].duplicate()
			# Legacy Home rows mean a starter nest followed by small local nests.
			if building is House:
				building.is_main_nest = false
				building.option = load("res://game/colony/nests/barracks.tres")
		if placement.remaining_supply >= 0:
			var workplace := building as Workplace
			if workplace == null:
				building.free()
				return false
			var inexhaustible_timber := world.chapter_rules is ZeroChapterRules and workplace.output != null \
				and workplace.output.id == &"wood" and not workplace.finite_supply
			workplace.finite_supply = placement.finite_supply and not inexhaustible_timber
			workplace.remaining_supply = placement.remaining_supply
			workplace.supply_bonus = placement.supply_bonus
			if placement.improvement_id != &"":
				var improvement: WorkplaceUpgradeOption = improvements.get(str(placement.improvement_id))
				if improvement == null or not workplace.matches_improvement(improvement):
					building.free()
					return false
				workplace.improvement = improvement
		building.cell = cell
		for tile in building.footprint():
			if not supports_cell(tile) or occupied.has(tile):
				building.free()
				return false
			occupied[tile] = true
		building.position = map.transform * map.map_to_local(cell)
		building.set_meta(&"layout_kind", kind)
		world.add_child(building, true)
	for building in originals.values():
		# Saves made before the Bay had a royal ship omit it from the layout.
		if building is CargoShip and building.royal_order and not occupied.has(map.local_to_map(map.to_local(building.global_position))):
			continue
		building.free()
	return true

static func _decode_supply(data: Variant, placement: LevelData.Placement) -> bool:
	if not data is Dictionary or not data.get("finite_supply") is bool:
		return false
	var improvement: Variant = data.get("improvement", "")
	if data.has("improvement") and (not improvement is String or improvement.is_empty()):
		return false
	var amount: Variant = data.get("remaining_supply")
	var bonus: Variant = data.get("supply_bonus", 0)
	if data.size() != 2 + int(data.has("improvement")) + int(data.has("supply_bonus")):
		return false
	if not _integers([amount, bonus], 2) or amount < 0 or bonus < 0 or amount - bonus > 1000000:
		return false
	placement.finite_supply = data.finite_supply
	placement.remaining_supply = int(amount)
	placement.supply_bonus = int(bonus)
	placement.improvement_id = StringName(improvement)
	return true

static func _integers(row: Array, count: int) -> bool:
	for index in range(count):
		var value: Variant = row[index]
		if not (value is int or value is float) or not is_finite(float(value)):
			return false
		if float(value) != floorf(float(value)) or absf(float(value)) > 2147483647:
			return false
	return true
