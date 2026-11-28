class_name LevelValidator
extends RefCounted
## Runs on saved authored data without entering the world or creating agents.
static func validate(path: String) -> Array[String]:
	var definition: Resource = load(path)
	var root: Node
	if definition is AuthoredLevel:
		root = LevelLayout.create_world(definition.data())
	elif definition is PackedScene:
		root = definition.instantiate()
	if root == null: return [path + ": cannot load level"]
	var world: World = root as World
	if world == null:
		root.free()
		return [path + ": root must be World"]
	var errors: Array[String] = validate_world(world, path)
	world.free()
	return errors

static func validate_world(world: World, path: String) -> Array[String]:
	var errors: Array[String] = []
	if world.preview_mount == null:
		errors.append(path + ": missing construction preview layer")
	if world.satiety_rules == null or not world.satiety_rules.is_valid():
		errors.append(path + ": missing or invalid satiety rules")
	if world.island_generation == null or not world.island_generation.is_valid():
		errors.append(path + ": missing or invalid island generation rules")
	if world.waves.enabled:
		for error in world.waves.validate(): errors.append(path + ":Waves: " + error)
	for scene: PackedScene in [world.population.worker_scene, world.population.carrier_scene, world.population.warrior_scene]:
		if scene == null:
			errors.append(path + ": missing ant scene")
			continue
		var ant: Node = scene.instantiate()
		if not ant is AntAgent or ant.profile == null: errors.append(scene.resource_path + ": ant scene requires AntAgent and AntProfile")
		else: errors.append_array(ant.profile.validate())
		ant.free()
	var map: TileMapLayer = world.map
	if map == null or map.tile_set == null or map.get_used_cells().is_empty():
		errors.append(path + ": missing painted TileMap/TileSet")
	else:
		if map is TerrainMap:
			map.prepare_terrain()
			errors.append_array(map.catalog.validate())
			for cell in map.underlays:
				var surface: TerrainType = map.surface_at(cell)
				var ground: TerrainType = map.catalog.for_tile(map.underlays[cell])
				if surface == null or surface.kind != TerrainType.Kind.ROAD or ground == null or ground.kind != TerrainType.Kind.LAND or not ground.roads_allowed:
					errors.append(path + ":Map: invalid hidden terrain at " + str(cell))
		for cell in map.get_used_cells():
			var data: TileData = map.get_cell_tile_data(cell)
			if data == null:
				errors.append(path + ": invalid tile at " + str(cell))
				continue
			var value: Variant = data.get_custom_data("move_cost")
			if not (value is float or value is int) or not is_finite(float(value)) or float(value) < 0:
				errors.append(path + ": invalid movement cost at " + str(cell))
			elif map.tile_set.get_custom_data_layer_by_name("walkable") >= 0 and data.get_custom_data("walkable") and float(value) <= 0:
				errors.append(path + ": walkable tile has no positive movement cost at " + str(cell))
		var grid := TileGrid.new()
		grid.setup(map, [])
		var buildings: Array[Building] = world.placed_buildings()
		for building in buildings:
			building.cell = map.local_to_map(map.to_local(building.global_position))
			if map is TerrainMap:
				var soil: TerrainType = map.ground_at(building.cell)
				var kind: int = TerrainRules.building_kind(building)
				if soil != null and ((kind == BuildOption.PlacementKind.NEST and not soil.nests_allowed) or (kind == BuildOption.PlacementKind.BERRY and not soil.berries_allowed)):
					errors.append(path + ":" + str(world.get_path_to(building)) + ": terrain forbids this building")
			for error in building.validate_definition() + building.validate_lifetime(): errors.append(path + ":" + str(world.get_path_to(building)) + ": " + error)
			if building.option is SceneBuildOption and building.option.blocks_movement:
				var changes: Dictionary[Vector2i, float] = {}
				for cell in building.footprint(): changes[cell] = 0.0
				grid = grid.with_costs(changes)
		for building in buildings:
			var prefix: String = path + ":" + str(world.get_path_to(building))
			if not building.entry_cells().any(grid.walkable):
				errors.append(prefix + ": no accessible entry")
		var stock := WorldInventory.new()
		var types: Dictionary[StringName, bool] = {}
		for entry in world.get_starting_resources():
			if entry == null or entry.type == null or entry.type.id == &"" or entry.amount < 0: errors.append(path + ": invalid starting resource")
			elif types.has(entry.type.id): errors.append(path + ": duplicate resource " + str(entry.type.id))
			else: types[entry.type.id] = true
		for building in buildings:
			if building is Workplace:
				var ingredients: Array[ResourceAmount] = []
				if building.recipe != null: ingredients.append_array(building.recipe.inputs); ingredients.append_array(building.recipe.outputs)
				elif building.output != null:
					var product := ResourceAmount.new()
					product.type = building.output
					ingredients.append(product)
				for entry in ingredients:
					if entry == null or entry.type == null or not types.has(entry.type.id): errors.append(path + ":" + str(world.get_path_to(building)) + ": unknown recipe resource")
		if world.population.recruitment == null:
			errors.append(path + ": missing recruitment catalog")
		else:
			for costs in [world.population.recruitment.worker_costs, world.population.recruitment.carrier_costs] + ([world.population.recruitment.warrior_costs, world.waves.rules.trap_removal_costs] if world.waves.enabled and world.waves.rules != null else []):
				for cost in costs:
					if cost == null or cost.type == null or cost.amount < 0 or not types.has(cost.type.id):
						errors.append(path + ": invalid recruitment price")
		var options: Array[BuildOption] = world.build_controller.initial_options()
		if world.waves.enabled and world.waves.rules != null and world.waves.rules.defenses != null: options.append_array(world.waves.rules.defenses.options)
		var ids: Dictionary[StringName, bool] = {}
		var prices := PriceService.new()
		for option in options:
			if option == null:
				errors.append(path + ": missing catalog option")
				continue
			var prefix: String = option.resource_path if not option.resource_path.is_empty() else path
			if option.id == &"" or ids.has(option.id): errors.append(prefix + ": missing or duplicate build ID")
			ids[option.id] = true
			if not option.has_presentation():
				errors.append(prefix + ": building requires a name and description")
			if not prices.valid(option): errors.append(prefix + ": invalid price or event rule")
			for rule in option.price_rules:
				if rule != null and rule.resource != null and not types.has(rule.resource.id): errors.append(prefix + ": unknown rule resource " + str(rule.resource.id))
			for cost in option.costs:
				if cost != null and cost.type != null and not types.has(cost.type.id): errors.append(prefix + ": unknown resource " + str(cost.type.id))
			if option is SceneBuildOption:
				if (option.blocks_movement or option.requires_water) and option.entry_offsets.is_empty(): errors.append(prefix + ": building has no entrance")
				if option.scene == null: errors.append(prefix + ": missing building scene")
				else:
					var candidate: Node = option.scene.instantiate()
					if candidate is Building:
						for error in candidate.validate_definition() + candidate.validate_lifetime(option): errors.append(prefix + ": " + error)
					else: errors.append(prefix + ": scene root is not a Building")
					candidate.free()
		if world.task_deck != null and errors.is_empty():
			stock.configure(world.get_starting_resources())
			errors.append_array(world.task_deck.validate(stock))
		prices.free()
		stock.free()
	return errors
