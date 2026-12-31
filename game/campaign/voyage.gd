class_name Voyage
extends RefCounted
## Travel carries cargo. Endless islands have their own blueprints and commissions.
var world: World
var island := 1
var seed_value := 1
var score := 0
var offers: Array[Dictionary] = []
var departed := false
var authored := false
var requires_evacuation := false
var travelling_characters: Array[String] = []
var departure_manifest: Dictionary = {}
var _destinations: Dictionary[int, LevelData] = {}
var _rules: VoyageRules

func configure(colony: World, rules: VoyageRules) -> void:
	world = colony
	_rules = rules
	authored = colony.campaign_island != null
	# The prologue is voyage stop one. Direct starts skip that stop.
	if authored:
		island = colony.campaign_island.number + 1
	seed_value = randi_range(1, _rules.random_seed_max)
	if world.progression == null:
		world.tasks.changed.connect(refresh)
	if world.endless:
		_configure_difficulty()
	world.registry.added.connect(_built)
	refresh()

func refresh() -> void:
	if world.progression == null and world.tasks.level >= _rules.ship_unlock_level and world.build_controller.unlock_option(_rules.ship):
		world.tasks.message = "ui.voyage.ship_unlocked"

func _built(building: Building) -> void:
	if _rules.ship == null or building.option == null or building.option.id != _rules.ship.id or building is ConstructionSite or departed: return
	if world.endless or requires_evacuation or (authored and world.campaign_island != null):
		return
	complete_departure()

func can_depart(ship: CargoShip) -> bool:
	if not world.endless and (world.campaign_island == null or not world.campaign_island.allows_departure(ship)):
		return false
	return not departed and world.match_controller.is_active() \
		and world.logistics.owns(ship) and ship.accepting_cargo and ship.supplied()

func depart(ship: CargoShip) -> void:
	if not can_depart(ship):
		return
	ship.accepting_cargo = false
	departure_manifest.clear()
	for type in world.inventory.registered_types():
		var id := str(type.id)
		departure_manifest[id] = world.inventory.quantity(type) if type.is_currency else ship.manifest.get(id, 0)
	complete_departure()

func complete_departure() -> void:
	if departed:
		return
	departed = true
	score += world.tasks.completed_count * _rules.points_per_task + island * _rules.points_per_island
	if not world.endless or world.match_controller.countdown_enabled:
		score += maxi(0, roundi(world.match_controller.time_remaining))
	offers.clear()
	if authored:
		world.match_controller.complete_objective()
		return
	# Preserve deterministic destinations for the existing three biome IDs.
	for index in range(3):
		offers.append({"seed": seed_value + island * 7919 + index * 1543, "difficulty": island, "biome": index})
	world.match_controller.complete_objective()

func destination(index: int) -> Dictionary:
	var data: LevelData = destination_data(index)
	return LevelLayout.encode(data) if data != null else {}

func destination_data(index: int) -> LevelData:
	if not departed or index < 0 or index >= offers.size():
		return null
	if not _destinations.has(index):
		var choice: Dictionary = offers[index]
		_destinations[index] = IslandGenerator.generate_data(world, choice.seed, choice.difficulty, choice.biome)
	return _destinations[index]

func travel(index: int) -> Dictionary:
	if authored:
		if not departed or index != 0 or island > LevelLayout.CAMPAIGN_ISLAND_IDS.size():
			return {}
		var journey := {"island": island + 1, "seed": seed_value, "score": score,
			"wealth": departure_manifest.duplicate(), "buffs": world.tasks.buffs.duplicate(),
			"characters": travelling_characters.duplicate(), "royal_options": world.tasks.tribute_options()}
		if world.progression != null:
			journey["upgrades"] = world.progression.capture_state(true)
		return {"campaign_island": island, "journey": journey}
	var layout: Dictionary = destination(index).duplicate()
	if layout.is_empty():
		return {}
	var choice: Dictionary = offers[index]
	layout["journey"] = {"island": island + 1, "seed": choice.seed, "score": score, "wealth": wealth()}
	layout.journey["characters"] = travelling_characters.duplicate()
	layout["wave_mode"] = world.combat != null and not requires_evacuation
	if world.endless:
		layout["endless"] = true
		var controller := world.match_controller
		layout["queen_tribute"] = controller.tribute_enabled or controller.countdown_enabled
		if controller.tribute_enabled:
			layout.journey["tribute"] = {"paid": controller.tributes_paid, "amount": controller.tribute_amount}
	else:
		layout.journey["buffs"] = world.tasks.buffs.duplicate()
		if world.progression != null:
			layout.journey["upgrades"] = world.progression.capture_state(true)
	return layout

func wealth() -> Dictionary:
	# Pre-cargo Endless victories have no manifest and still carry their saved stock.
	if requires_evacuation or (world.endless and not departure_manifest.is_empty()):
		return departure_manifest.duplicate()
	var result := {}
	for type in world.inventory.registered_types(): result[str(type.id)] = world.inventory.quantity(type)
	return result

func apply(data: Dictionary) -> void:
	if world.match_controller.tribute_enabled and data.has("tribute"):
		world.match_controller.tributes_paid = data.tribute.paid
		world.match_controller.tribute_amount = data.tribute.amount
	travelling_characters.assign(data.get("characters", []))
	island = int(data.get("island", 1))
	seed_value = int(data.get("seed", 1))
	score = int(data.get("score", 0))
	for id in data.get("wealth", {}):
		var type: ResourceType = world.inventory.type_by_id(StringName(id))
		if type != null:
			var difference: int = maxi(0, int(data.wealth[id]))
			if not authored and not world.endless:
				difference -= world.inventory.quantity(type)
			if difference >= 0:
				world.inventory.add(type, difference)
			else:
				var cost := ResourceAmount.new()
				cost.type = type
				cost.amount = -difference
				world.inventory.try_spend_all([cost], false, true)
	if not world.endless:
		for buff in data.get("buffs", []): world.tasks.grant_buff(int(buff))
		if world.progression != null:
			world.progression.restore_state(data.get("upgrades", []))
		if authored:
			world.tasks.restore_tribute_options(data.get("royal_options", []))
	_configure_difficulty()

func _configure_difficulty() -> void:
	if authored:
		return
	var completed_islands := maxi(0, island - 1)
	if world.progression != null:
		world.progression.set_island(island)
	if not world.match_controller.tribute_enabled:
		if _rules.match_time_override > 0.0:
			world.match_controller.match_duration = _rules.match_time_override
		world.match_controller.configure_duration_reduction(completed_islands * _rules.match_time_reduction, _rules.minimum_match_time)
	if world.combat != null:
		world.combat.configure_wave_interval_reduction(completed_islands * _rules.wave_interval_reduction, _rules.minimum_wave_interval)

func capture_state() -> Dictionary:
	return {
		"island": island, "seed_value": seed_value, "score": score,
		"departed": departed, "offers": offers.duplicate(true),
		"authored": authored,
		"characters": travelling_characters.duplicate(),
		"evacuation": requires_evacuation, "manifest": departure_manifest.duplicate(),
	}

func restore_state(state: Dictionary) -> void:
	requires_evacuation = state.get("evacuation", false)
	departure_manifest = state.get("manifest", {}).duplicate()
	travelling_characters.assign(state.get("characters", []))
	island = state.island
	seed_value = state.seed_value
	score = state.score
	departed = state.departed
	authored = state.get("authored", authored)
	offers.assign(state.offers.duplicate(true))
	_destinations.clear()
	if world.endless:
		_configure_difficulty()
