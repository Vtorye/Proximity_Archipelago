extends SceneTree
## Verifies that WallSurface rasterizes walls, towers and construction sites into the mask.

func _amount(id: String, amount: int) -> ResourceAmount:
	var entry := ResourceAmount.new()
	entry.type = load("res://game/resources/resource_types/%s.tres" % id)
	entry.amount = amount
	return entry

func _init() -> void:
	if not await _placed_buildings():
		quit(1)
		return
	if not await _construction_site():
		quit(1)
		return
	print("WALL SURFACE TEST PASS")
	quit(0)

## Authored walls and towers appear as blue/green tiles; demolition erases them.
func _placed_buildings() -> bool:
	var world: World = load("res://game/worlds/zero_island.tscn").instantiate()
	root.add_child(world)
	await process_frame
	await process_frame
	var mask: TileMapLayer = world.map.get_node("WallSurface/SpriteSubViewport/MaskMap")
	var walls := 0
	var towers := 0
	for building in world.registry.all():
		if building is DefenseBuilding:
			if building.kind == DefenseBuilding.Kind.TOWER: towers += building.footprint().size()
			else: walls += building.footprint().size()
	var used := mask.get_used_cells()
	var origin: Vector2i = world.map.get_used_rect().position
	var wall_tiles := 0
	var tower_tiles := 0
	for cell in used:
		var atlas := mask.get_cell_atlas_coords(cell)
		if atlas == WallSurface.WALL_TILE: wall_tiles += 1
		elif atlas == WallSurface.TOWER_TILE: tower_tiles += 1
	if wall_tiles != walls or tower_tiles != towers or used.size() != walls + towers:
		print("FAIL: walls=%d wall_tiles=%d towers=%d tower_tiles=%d" % [walls, wall_tiles, towers, tower_tiles])
		return false
	var victim: DefenseBuilding
	for building in world.registry.all():
		if building is DefenseBuilding and building.kind == DefenseBuilding.Kind.WALL:
			victim = building
			break
	var cell: Vector2i = victim.cell - origin
	victim.demolish()
	victim.free()
	await process_frame
	if mask.get_cell_source_id(cell) != -1:
		print("FAIL: demolished wall cell still painted")
		return false
	world.free()
	return true

## An active construction site paints the red channel; cancelling it erases the tile.
func _construction_site() -> bool:
	var tiles: Array = []
	for x in range(14):
		for y in range(7): tiles.append([x, y, 3, 0, 0, 0])
	var world: World = LevelLayout.create_world({"version": 1, "tiles": tiles, "objects": [[0, 3, "build/base_nest"]]})
	world.auto_start = false
	world.task_deck = null
	world.waves.enabled = true
	world.waves.rules = load("res://game/combat/default_waves.tres").duplicate(true)
	world.waves.rules.first_wave_seconds = 1000
	world.starting_resources = [_amount("wood", 100), _amount("stone", 100), _amount("food", 100)]
	root.add_child(world)
	await process_frame
	await process_frame
	var mask: TileMapLayer = world.map.get_node("WallSurface/SpriteSubViewport/MaskMap")
	var origin: Vector2i = world.map.get_used_rect().position
	var option: BuildOption = load("res://game/combat/wall.tres")
	var target := Vector2i(5, 2)
	if not world.build_controller.try_build(option, target):
		print("FAIL: try_build refused (", world.build_controller.last_result.code, ")")
		return false
	var mask_cell: Vector2i = target - origin
	if mask.get_cell_atlas_coords(mask_cell) != WallSurface.CONSTRUCTION_TILE:
		print("FAIL: construction site not painted (atlas=%s)" % mask.get_cell_atlas_coords(mask_cell))
		return false
	var site: ConstructionSite = world.construction_service.at(target)
	if site == null:
		print("FAIL: no active site after placement")
		return false
	site.demolish()
	site.free()
	await process_frame
	if mask.get_cell_source_id(mask_cell) != -1:
		print("FAIL: cancelled site still painted")
		return false
	world.free()
	return true
