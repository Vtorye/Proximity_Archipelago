class_name SessionSave
extends RefCounted
## Versioned, object-free snapshots. Replacements are atomic; the previous save remains a backup.
const PATH := "user://voyage.save"
const LAST_PLAYED_PATH := "user://last_played.save"
const VERSION := 1
const LIMIT := 32 * 1024 * 1024

static func new_path() -> String:
	return "user://voyage-%s.save" % Crypto.new().generate_random_bytes(16).hex_encode()

static func paths() -> PackedStringArray:
	var result := PackedStringArray()
	for filename: String in DirAccess.get_files_at("user://"):
		var base := filename.trim_suffix(".bak")
		if not base.begins_with("voyage-") or base.get_extension() != "save":
			continue
		var path := "user://".path_join(base)
		if not result.has(path):
			result.append(path)
	if FileAccess.file_exists(PATH) or FileAccess.file_exists(PATH + ".bak"):
		result.append(PATH)
	return result

static func checkpoint_path(slot: String) -> String:
	return FirstChapter.CHECKPOINT if slot == PATH else slot.get_basename() + ".checkpoint"

static func island_checkpoint_path(slot: String, number: int) -> String:
	return "%s.chapter-%d.checkpoint" % [slot.get_basename(), number]

static func delete_slot(path: String) -> Error:
	if not paths().has(path):
		return ERR_FILE_NOT_FOUND
	var checkpoint := checkpoint_path(path)
	var files: Array[String] = []
	files.assign(island_paths(path).values())
	# Uncommitted island files are hidden from load menus but still owned by this slot.
	var prefix := path.get_file() + ".island-"
	for filename: String in DirAccess.get_files_at(path.get_base_dir()):
		if not filename.begins_with(prefix) or not filename.ends_with(".tmp"): continue
		var number := filename.trim_prefix(prefix).trim_suffix(".tmp")
		if number.is_valid_int() and int(number) >= 0:
			files.append(path.get_base_dir().path_join(filename.trim_suffix(".tmp")))
	files.append(checkpoint)
	for number in range(1, LevelLayout.CAMPAIGN_ISLAND_IDS.size() + 1):
		files.append(island_checkpoint_path(path, number))
	files.append(path)
	for base in files:
		for suffix in [".tmp", ".bak", ""]:
			var file_path: String = base + suffix
			if FileAccess.file_exists(file_path):
				var error := DirAccess.remove_absolute(file_path)
				if error != OK:
					return error
	return OK

static func island_number(snapshot: Dictionary) -> int:
	# Voyage counts its starting island as one. The campaign menu starts at zero.
	var voyage: Dictionary = snapshot.get("voyage", {})
	return maxi(0, int(voyage.get("island", 1)) - 1)

static func island_paths(path: String) -> Dictionary[int, String]:
	var result: Dictionary[int, String] = {}
	var prefix := path.get_file() + ".island-"
	for filename: String in DirAccess.get_files_at(path.get_base_dir()):
		var base := filename.trim_suffix(".bak")
		if not base.begins_with(prefix):
			continue
		var number := base.trim_prefix(prefix)
		if number.is_valid_int() and int(number) >= 0:
			result[int(number)] = path.get_base_dir().path_join(base)
	return result

static func write(world: World, path := PATH, tutorial: Dictionary = {}, archive_island := false) -> Error:
	if world == null or not world.ready_for_play: return ERR_UNAVAILABLE
	var completed_chapter := world.campaign_island != null and world.campaign_island.won
	if world.match_controller.is_finished() and not completed_chapter and (world.voyage == null or not world.voyage.departed): return ERR_UNAVAILABLE
	return _write_snapshot(world, path, tutorial, archive_island)

## A menu preview can also show the island at the end of a finished match.
static func remember_played(world: World) -> Error:
	if not world.ready_for_play:
		return ERR_UNAVAILABLE
	return _write_snapshot(world, LAST_PLAYED_PATH, {}, false)

static func read_last_played() -> Dictionary:
	var snapshot := read(LAST_PLAYED_PATH)
	if not snapshot.is_empty():
		return snapshot
	# Profiles from before the preview was added can already have playable saves.
	var slots := Array(paths())
	slots.sort_custom(func(a: String, b: String) -> bool:
		return _modified_time(a) > _modified_time(b))
	for slot: String in slots:
		snapshot = read(slot)
		if not snapshot.is_empty():
			return snapshot
	return {}

static func _modified_time(path: String) -> int:
	return FileAccess.get_modified_time(path if FileAccess.file_exists(path) else path + ".bak")

static func _write_snapshot(world: World, path: String, tutorial: Dictionary, archive_island: bool) -> Error:
	var snapshot := capture(world)
	if snapshot.is_empty() or not is_valid_snapshot(snapshot, world): return ERR_INVALID_DATA
	if not tutorial.is_empty():
		snapshot["tutorial"] = tutorial
	var bytes: PackedByteArray = var_to_bytes(snapshot)
	if bytes.size() > LIMIT: return ERR_OUT_OF_MEMORY
	if archive_island:
		var archive := "%s.island-%d" % [path, island_number(snapshot)]
		var error := _write_bytes(archive, bytes)
		if error != OK:
			return error
	return _write_bytes(path, bytes)

static func _write_bytes(path: String, bytes: PackedByteArray) -> Error:
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	file.store_buffer(_digest(bytes))
	file.store_buffer(bytes)
	file.flush()
	var error: Error = file.get_error()
	file.close()
	if error != OK: return error
	if FileAccess.file_exists(path):
		error = DirAccess.copy_absolute(path, path + ".bak")
		if error != OK: return error
	return DirAccess.rename_absolute(path + ".tmp", path)

static func _digest(bytes: PackedByteArray) -> PackedByteArray:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish()

static func read(path := PATH) -> Dictionary:
	var data: Dictionary = _read_file(path)
	return _read_file(path + ".bak") if data.is_empty() else data

static func _read_file(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 32 or file.get_length() > LIMIT + 32: return {}
	var digest: PackedByteArray = file.get_buffer(32)
	var content: PackedByteArray = file.get_buffer(file.get_length() - 32)
	if _digest(content) != digest: return {}
	var value: Variant = bytes_to_var(content)
	if not value is Dictionary or value.get("save_version") != VERSION: return {}
	if not value.get("layout") is Dictionary or not value.get("ants") is Array or not value.get("buildings") is Array or not value.get("stock") is Dictionary: return {}
	var probe: World = LevelLayout.create_world(value.layout)
	if probe == null: return {}
	var valid: bool = is_valid_snapshot(value, probe)
	probe.free()
	return value if valid else {}

## Validates the version-one protocol before any saved state changes live nodes.
## A supplied world/probe avoids instantiating a second authored layout.
static func is_valid_snapshot(data: Variant, probe: World = null) -> bool:
	if not data is Dictionary: return false
	if data.get("save_version") != VERSION or not data.get("layout") is Dictionary: return false
	for key in ["buildings", "ants", "options", "sites"]:
		if not data.get(key) is Array: return false
	if not data.get("stock") is Dictionary or not data.get("prices") is Dictionary: return false
	if not data.layout.get("objects") is Array or data.buildings.size() != data.layout.objects.size() or data.ants.size() > 10000: return false
	if not _number(data.get("time")) or not data.get("finished", false) is bool: return false
	if not _number(data.get("day_cycle_time", 0.0)): return false
	if data.has("day_number") and (not data.day_number is int or data.day_number < 1): return false
	var owned_probe := probe == null
	if owned_probe: probe = LevelLayout.create_world(data.layout)
	if probe == null: return false
	if owned_probe:
		probe.endless = data.layout.get("endless", false) == true
	var valid := _valid_contents(data, probe)
	if owned_probe: probe.free()
	return valid

static func _valid_contents(data: Dictionary, probe: World) -> bool:
	for key in ["wave_mode", "endless", "queen_timer", "queen_tribute", "scattered_islands"]:
		if data.layout.has(key) and not data.layout[key] is bool: return false
	if data.layout.get("queen_tribute", false) != data.has("tribute"): return false
	if data.has("tribute"):
		if not data.layout.get("endless", false) or data.layout.get("queen_timer", false): return false
		if not data.tribute is Dictionary or not data.get("day_number") is int: return false
		if not data.tribute.get("paid") is int or data.tribute.paid < 0: return false
		if not data.tribute.get("amount") is int or data.tribute.amount < 1: return false
		if not data.tribute.get("due_day") is int or data.tribute.due_day <= data.day_number: return false
	var layout := LevelLayout.decode(data.layout)
	if layout == null: return false
	var by_cell: Dictionary[Vector2i, Building] = {}
	for building in probe.placed_buildings():
		if not building is ConstructionSite:
			var cell := probe.map.local_to_map(probe.map.to_local(building.global_position))
			by_cell[cell] = building
	var buildings: Array[Building] = []
	for placement in layout.objects:
		if not by_cell.has(placement.cell): return false
		buildings.append(by_cell[placement.cell])
	for key in ["amounts", "main", "transit"]:
		if not _counts(data.stock.get(key)): return false
	var resource_ids: Array[StringName] = []
	var deck := probe.active_task_deck()
	for entry in probe.get_starting_resources():
		if entry == null or entry.type == null: return false
		var id := entry.type.id
		if not data.stock.amounts.has(id) or not data.stock.main.has(id):
			var legacy_planks := not data.has("upgrades") and probe.uses_progression() \
				and probe.voyage_rules.plank_delivery != null and probe.voyage_rules.plank_delivery.type.id == id
			var new_product: bool = entry.amount == 0 and not data.stock.amounts.has(id) and not data.stock.main.has(id) \
				and probe.uses_progression() and probe.voyage_rules.additional_products.any(func(product: ResourceType) -> bool:
					return product != null and product.id == id)
			var new_feast_currency: bool = entry.amount == 0 and not data.stock.amounts.has(id) and not data.stock.main.has(id) \
				and deck != null and deck.feast != null and deck.feast_reward != null \
				and deck.feast_reward.type != null and deck.feast_reward.type.id == id
			if not legacy_planks and not new_product and not new_feast_currency: return false
		resource_ids.append(id)
	if not _number(data.prices.get("multiplier")) or data.prices.multiplier <= 0.0 or not _counts(data.prices.get("counts")): return false
	for id in data.options:
		if not id is String: return false
	for index in range(buildings.size()):
		if not _valid_building_state(data.buildings[index], buildings[index], probe): return false
	var definitions := _definitions(probe)
	var pending_demolitions: Dictionary[int, bool] = {}
	for site in data.sites:
		if not _valid_site(site, buildings, definitions): return false
		if site.has("demolition_target"):
			var index: int = site.demolition_target
			if pending_demolitions.has(index) or layout.objects[index].cell != site.cell: return false
			pending_demolitions[index] = true
	if not data.sites.is_empty() and not probe.build_controller.physical_construction: return false
	var port_counts: Dictionary[Port, int] = {}
	var fleet_counts: Dictionary[Port, int] = {}
	for index in buildings.size():
		var home := buildings[index] as StockDepot
		if home == null: continue
		var hires: Variant = data.buildings[index].get("pending_hires", {})
		if not hires is Dictionary: return false
		var beds := 0
		for role in hires:
			if not role is int or role not in [AntAgent.Role.WORKER, AntAgent.Role.CARRIER, AntAgent.Role.WARRIOR]: return false
			if home is Port and role != AntAgent.Role.CARRIER: return false
			if role == AntAgent.Role.WARRIOR and not data.has("combat"): return false
			if not hires[role] is int or hires[role] <= 0 or hires[role] > WorldInventory.order_limit(): return false
			beds += hires[role]
		if home is Port:
			if beds > home.resident_limit(): return false
			port_counts[home as Port] = beds
			fleet_counts[home as Port] = int(data.buildings[index].get("ship_seconds", 0.0) > 0.0)
	for ant in data.ants:
		if not _valid_ant(ant, buildings, data.sites.size(), resource_ids): return false
		if ant.role == AntAgent.Role.CARRIER and buildings[ant.home] is Port:
			var port := buildings[ant.home] as Port
			port_counts[port] = port_counts.get(port, 0) + 1
			if port_counts[port] > port.resident_limit(): return false
		if ant.role == AntAgent.Role.SHIP:
			if probe.sea_routes == null or not (layout.ports_enabled or probe.has_port_blueprint()): return false
			if ant.get("home_port", -1) >= 0:
				var port := buildings[ant.home_port] as Port
				fleet_counts[port] += 1
				if fleet_counts[port] > port.ship_capacity: return false
			if ant.has("job"):
				if not ant.job.has("handoff") and ant.job.site >= 0 and definitions[data.sites[ant.job.site].option] != probe.build_controller.catalog.port: return false
				if not _reference(ant.job.source, buildings, false, Port): return false
		if not probe.build_controller.physical_construction and (ant.has("job") or ant.status == AntAgent.Status.CONSTRUCTING or ant._destination in [&"site_pickup", &"site_delivery", &"site_assembly"]): return false
	if data.has("tasks") and not _valid_tasks(data.tasks, probe.active_task_deck()): return false
	if data.has("upgrades"):
		if not probe.uses_progression() or not data.upgrades is Array: return false
		var known: Array[String] = []
		for unlock in probe.voyage_rules.upgrades:
			if probe.supports_voyage() or not unlock.requires_voyage:
				known.append(str(unlock.id))
		var seen: Array[String] = []
		for id in data.upgrades:
			if not id is String or id not in known or id in seen: return false
			seen.append(id)
	if data.has("voyage"):
		if not probe.supports_voyage() or not _valid_voyage(data.voyage): return false
	if data.has("campaign"):
		if probe.campaign_island == null or not data.campaign is Dictionary: return false
		if not data.campaign.get("introduction_seen") is bool or not data.campaign.get("won") is bool: return false
		if not data.has("voyage") or not data.voyage.get("authored", false) or island_number(data) != probe.campaign_island.number: return false
		if data.campaign.won and (probe.campaign_island.number != 3 or not data.get("finished", false) or data.voyage.departed): return false
		if data.campaign.has("finale"):
			var finale: Variant = data.campaign.finale
			if probe.campaign_island.finale == null or not finale is Dictionary: return false
			if not finale.get("revealed") is bool or not finale.get("route") is int or finale.route not in [0, 1, 2]: return false
			if not finale.get("health") is int or finale.health < 0 or finale.health > probe.queen.maximum_health: return false
			if not _vector(finale.get("position")): return false
			if data.campaign.won and (finale.health > 0 or finale.route == 0): return false
	if data.has("combat"):
		if not data.layout.get("wave_mode", false) or (probe.ready_for_play and probe.combat == null) or not _valid_combat(data.combat): return false
		if data.combat.has("next_wave_day"):
			if not data.layout.get("endless", false) or not data.get("day_number") is int: return false
			if data.combat.next_wave_day < data.day_number: return false
			if data.combat.next_wave_day == data.day_number and data.get("day_cycle_time", 0.0) >= probe.day_night_cycle.night_start_time(): return false
	if data.has("chapter"):
		if not data.chapter is Dictionary: return false
		for key in ["created", "topics"]:
			if data.chapter.has(key) and not data.chapter[key] is Array: return false
		for record in data.chapter.get("created", []):
			if not record is Dictionary or not record.get("id") is String or not record.get("cell") is Vector2i: return false
		for topic in data.chapter.get("topics", []):
			if not topic is String: return false
		if data.chapter.has("queen_position") and not _vector(data.chapter.queen_position): return false
		for key in ["version", "stage", "phase", "wish", "queen_health", "transport_delivered", "quarry_mined"]:
			if data.chapter.has(key) and not data.chapter[key] is int: return false
		for key in ["reprimand", "attack", "recruited", "transport_requested", "zoom_tried", "queen_walking", "seen_priority", "wall_ordered"]:
			if data.chapter.has(key) and not data.chapter[key] is bool: return false
		if data.chapter.has("first_choice") and not data.chapter.first_choice is String: return false
		if data.chapter.has("camera_distance") and not _number(data.chapter.camera_distance): return false
	return true

static func _valid_building_state(state: Variant, building: Building, probe: World) -> bool:
	if not state is Dictionary: return false
	if state.has("lifetime_remaining") and not _number(state.lifetime_remaining): return false
	if state.has("health") and (not state.health is int or state.health < 0 or (probe.ready_for_play and probe.combat == null)): return false
	if building is Warehouse:
		if state.has("requests") and not _counts(state.requests, true): return false
		if state.has("orders"):
			if not state.orders is Dictionary: return false
			for id in state.orders:
				var order: Variant = state.orders[id]
				if not _string(id) or not order is Dictionary or not order.get("min") is int or not order.get("max") is int: return false
	if building is StockDepot:
		if building is Port:
			if not _number(state.get("ship_seconds", 0.0)) or not _counts(state.get("order_age", {})): return false
			var ships: Variant = state.get("pending_ships", 0)
			if not ships is int or ships < 0 or ships > WorldInventory.order_limit(): return false
		if state.has("funds_construction") and not state.funds_construction is bool: return false
		if state.has("storage_capacity") and (not state.storage_capacity is int or state.storage_capacity < 0): return false
		if state.has("stock") and not _counts(state.stock): return false
	elif building is Canteen:
		if state.has("stock") and not _counts(state.stock): return false
		if state.has("food_order"):
			if not state.food_order is Dictionary: return false
			for key in ["min", "max", "requested"]:
				if state.food_order.has(key) and not state.food_order[key] is int: return false
	elif building is Workplace:
		if not _amounts(state.get("output")) or not _counts(state.get("local_inputs", {})): return false
		for id in state.get("local_inputs", {}):
			if state.local_inputs[id] > building.local_input_capacity or not building.uses_local_inputs(): return false
			if not building.recipe.inputs.any(func(input: ResourceAmount) -> bool: return input.type.id == StringName(id)): return false
	elif building is CargoShip:
		if not _counts(state.get("manifest", {})) or not _counts(state.get("cargo_targets", {})): return false
		if state.has("accepting_cargo") and not state.accepting_cargo is bool: return false
	elif building is DefenseBuilding:
		if not _number(state.get("shot_timer")): return false
		if building is Gate and state.has("gate_open") and not state.gate_open is bool: return false
	return true

static func _valid_site(state: Variant, buildings: Array[Building], definitions: Dictionary) -> bool:
	if not state is Dictionary or not state.get("option") is String or not definitions.has(state.option): return false
	if not state.get("cell") is Vector2i or not LevelLayout.supports_cell(state.cell): return false
	if state.has("demolition_target"):
		if not _reference(state.demolition_target, buildings, true): return false
		var target := buildings[state.demolition_target]
		if not target.option is SceneBuildOption or target is Workplace or state.option != str(target.option.id):
			return false
		if not _number(state.get("demolition_duration")) or state.demolition_duration <= 0.0: return false
		if state.has("task_id") or state.has("variant_id"): return false
	if not _amounts(state.get("required")) or not _counts(state.get("delivered")) or not _counts(state.get("transit")) or not _number(state.get("progress")): return false
	if not state.get("crates") is Array: return false
	for row in state.crates:
		if not row is Array or row.size() != 2 or not _reference(row[0], buildings, false, StockDepot) or not _amounts(row[1]): return false
	for key in ["task_id", "variant_id"]:
		if state.has(key) and not _string(state[key]): return false
	return true

static func _valid_ant(state: Variant, buildings: Array[Building], site_count: int, resource_ids: Array[StringName]) -> bool:
	if not state is Dictionary: return false
	if state.get("role") == AntAgent.Role.SHIP:
		if state.get("home") != -1: return false
		for key in ["home_port", "berth", "meal_port", "pickup", "delivery", "order_target", "export_source"]:
			if not _reference(state.get(key, -1), buildings, false, Port): return false
		if state.get("meal", false) and state.get("meal_port", -1) == -1: return false
		if not state.get("reserved_pickup", 0) is int or state.get("reserved_pickup", 0) < 0: return false
		if state.get("reserved_pickup", 0) > 0:
			if state.get("pickup", -1) == -1 or state.get("order_target", -1) == -1: return false
			if not _string(state.get("order_type")) or not resource_ids.has(StringName(state.order_type)): return false
	elif state.has("reserved_pickup") or not _reference(state.get("home"), buildings, true, StockDepot): return false
	elif buildings[state.home] is Port and state.get("role") != AntAgent.Role.CARRIER: return false
	if not state.get("role") is int or state.role not in AntAgent.Role.values() or not state.get("status") is int or state.status < 0 or state.status >= AntAgent.Status.size(): return false
	if not _vector(state.get("position")) or not _vector(state.get("_last_direction")) or not _string(state.get("_destination")): return false
	for key in ["speed", "work_time", "capacity", "satiety"]:
		if not _number(state.get(key)): return false
	for key in ["carry_capacity", "max_health", "health", "attack_damage", "_waiting_reason"]:
		if not state.get(key) is int or state[key] < 0: return false
	if not _number(state.get("_timer"), -INF): return false
	for key in ["meal", "_carrying", "_shipment", "_waiting_for_work"]:
		if not state.get(key) is bool: return false
	if not _amounts(state.get("cargo")) or (state._shipment and state.cargo.is_empty()): return false
	for row in state.cargo:
		if not resource_ids.has(StringName(row[0])): return false
	if not _reference(state.get("workplace"), buildings, false, Workplace): return false
	var pickup: Variant = state.get("pickup")
	if not _reference(pickup, buildings, false, Warehouse):
		if not _reference(pickup, buildings, true, Workplace) or not buildings[pickup].uses_local_inputs(): return false
	if not _storage_reference(state.get("delivery"), buildings) or not _storage_reference(state.get("order_target", -1), buildings): return false
	for key in ["export_source", "tower"]:
		if state.has(key) and not _reference(state[key], buildings, false, Warehouse if key == "export_source" else DefenseBuilding): return false
	for key in ["_work_seconds", "combat_attack"]:
		if state.has(key) and not _number(state[key]): return false
	if state.has("foodless") and not state.foodless is bool: return false
	if state.has("order_type") and not _string(state.order_type): return false
	if state.has("route"):
		if not state.route is Array or not state.get("route_index") is int or state.route_index < 0 or state.route_index > state.route.size() or not state.get("finished") is bool: return false
		for cell in state.route:
			if not cell is Vector2i or not LevelLayout.supports_cell(cell): return false
	if state.has("job"):
		var job: Variant = state.job
		if not job is Dictionary or not job.get("site") is int or job.site < -1 or job.site >= site_count: return false
		if not _reference(job.get("source"), buildings, false, StockDepot) or not _amounts(job.get("materials")): return false
		if job.has("handoff"):
			if not _reference(job.handoff, buildings, true, Port) or job.handoff == job.source: return false
			if job.get("assembly", false) or job.materials.is_empty(): return false
		if not job.get("picked_up") is bool or not job.get("assembly") is bool: return false
	return true

static func _valid_tasks(state: Variant, deck: TaskDeck) -> bool:
	if not state is Dictionary or deck == null: return false
	for key in ["level", "closed", "completed_count", "skipped_count", "rng"]:
		if not state.get(key) is int: return false
	if state.level < 1 or state.closed < 0 or state.completed_count < 0 or state.skipped_count < 0: return false
	if not state.get("pending_reward") is bool or not _number(state.get("_speed")) or not state.get("message") is String: return false
	for key in ["slots", "pool"]:
		if not state.get(key) is Array: return false
		for id in state[key]:
			if not id is String: return false
	if not state.get("buffs") is Array: return false
	for buff in state.buffs:
		if not buff is int or buff < 0 or buff >= TaskDirector.Reward.size(): return false
	if state.has("construction_progress") and not _counts(state.construction_progress): return false
	for key in ["plank_order_offered", "plank_order_completed"]:
		if state.has(key) and not state[key] is bool: return false
	if state.get("plank_order_completed", false) and not state.get("plank_order_offered", false): return false
	if state.has("active_order_id") and not state.active_order_id is String: return false
	if state.has("active_order_diversion") and not state.active_order_diversion is bool: return false
	if not state.get("campaign_done", false) is bool: return false
	for flag in ["endless_tributes", "feast_permit"]:
		if not state.get(flag, false) is bool: return false
	for key in ["campaign_built", "campaign_unlocked"]:
		if not state.get(key, []) is Array: return false
		for id in state.get(key, []):
			if not id is String: return false
	return true

static func _valid_voyage(state: Variant) -> bool:
	if not state is Dictionary: return false
	for key in ["island", "seed_value", "score"]:
		if not state.get(key) is int: return false
	if state.island < 1 or not state.get("departed") is bool or not state.get("offers") is Array: return false
	if not state.get("authored", false) is bool: return false
	if state.get("authored", false):
		if not state.offers.is_empty() or state.island > LevelLayout.CAMPAIGN_ISLAND_IDS.size() + 1: return false
	elif state.departed and state.offers.size() != 3: return false
	for offer in state.offers:
		if not offer is Dictionary: return false
		for key in ["seed", "difficulty", "biome"]:
			if not offer.get(key) is int: return false
		if offer.difficulty < 0 or offer.biome < 0 or offer.biome > 2: return false
	if not _counts(state.get("manifest", {})) or not state.get("evacuation", false) is bool: return false
	if not state.get("characters", []) is Array: return false
	for character in state.get("characters", []):
		if not character is String: return false
	return true

static func _valid_combat(state: Variant) -> bool:
	if not state is Dictionary or not state.get("number") is int or state.number < 0: return false
	if state.has("next_wave_day"):
		if not state.next_wave_day is int or state.has("remaining") or state.has("interval"): return false
	elif not _number(state.get("remaining"), -INF) or not _number(state.get("interval")): return false
	if not state.get("spiders") is Array or not state.get("traps") is Array: return false
	for spider in state.spiders:
		if not spider is Dictionary or not _vector(spider.get("position")) or not spider.get("health") is int or spider.health < 0 or not _number(spider.get("_attack")): return false
		if spider.has("scene") and not spider.scene is String: return false
	for cell in state.traps:
		if not cell is Vector2i or not LevelLayout.supports_cell(cell): return false
	return true

static func _number(value: Variant, minimum := 0.0) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= minimum

static func _vector(value: Variant) -> bool:
	return value is Vector2 and value.is_finite()

static func _string(value: Variant) -> bool:
	return value is String or value is StringName

static func _counts(value: Variant, signed := false) -> bool:
	if not value is Dictionary: return false
	for id in value:
		if not _string(id) or not value[id] is int or (not signed and value[id] < 0): return false
	return true

static func _amounts(value: Variant) -> bool:
	if not value is Array: return false
	for row in value:
		if not row is Array or row.size() != 2 or not _string(row[0]) or not row[1] is int or row[1] < 0: return false
	return true

static func _storage_reference(value: Variant, buildings: Array[Building]) -> bool:
	if not _reference(value, buildings): return false
	return value == -1 or buildings[value] is Warehouse or buildings[value] is Canteen \
		or (buildings[value] is Workplace and buildings[value].uses_local_inputs())

static func _reference(value: Variant, buildings: Array[Building], required := false, target_type: Variant = null) -> bool:
	if not value is int: return false
	if value == -1: return not required
	return value >= 0 and value < buildings.size() and (target_type == null or is_instance_of(buildings[value], target_type))

static func capture(world: World) -> Dictionary:
	var buildings: Array[Building] = []
	for building in world.registry.all():
		if not building is ConstructionSite: buildings.append(building)
	for building: Building in buildings:
		if not building.has_meta(&"layout_kind"):
			building.set_meta(&"layout_kind", "build/" + str(building.option.id))
	var layout_buildings: Array[Node] = []
	layout_buildings.assign(buildings)
	var data := {"save_version": VERSION, "layout": LevelLayout.capture(world.map, layout_buildings), "buildings": [], "ants": [], "sites": []}
	if world.chapter != null:
		data["chapter"] = world.chapter.capture_state()
		data.layout["chapter"] = world.chapter.save_layout_id()
	if world.campaign_island != null:
		data["campaign"] = world.campaign_island.capture_state()
		data.layout["chapter"] = LevelLayout.CAMPAIGN_ISLAND_IDS[world.campaign_island.number - 1]
	data.layout["wave_mode"] = world.combat != null
	if world.endless:
		data.layout["endless"] = true
		if world.scattered_islands: data.layout["scattered_islands"] = true
		var controller := world.match_controller
		if controller.tribute_enabled:
			data.layout["queen_tribute"] = true
			data["tribute"] = {"paid": controller.tributes_paid, "amount": controller.tribute_amount,
				"due_day": controller.tribute_due_day}
		else:
			data.layout["queen_timer"] = controller.countdown_enabled
	data["stock"] = world.inventory.capture_stock()
	if world.progression != null:
		data["upgrades"] = world.progression.capture_state()
	data["time"] = world.match_controller.time_remaining
	data["day_cycle_time"] = world.day_night_cycle.capture_time()
	data["day_number"] = world.day_night_cycle.day_number
	data["finished"] = world.match_controller.is_finished()
	data["options"] = world.build_controller.options.map(func(option: BuildOption): return str(option.id))
	data["prices"] = world.prices.capture_state()
	for building: Building in buildings:
		var state := {}
		if building is Warehouse:
			# Incoming loads are rebuilt from carrier state.
			state = building.capture_storage_settings()
		if building is StockDepot:
			state["stock"] = world.inventory.capture_depot(building)
			if not building.pending_hires.is_empty(): state["pending_hires"] = building.pending_hires.duplicate()
		elif building is Canteen:
			state["stock"] = world.inventory.capture_depot(building)
			state["food_order"] = building.capture_delivery_settings()
		if building is Workplace:
			state = building.capture_production()
		if building is DefenseBuilding: state["shot_timer"] = building.shot_timer
		if building is Gate: state["gate_open"] = building.is_open()
		if building is CargoShip:
			state["manifest"] = building.manifest.duplicate()
			state["accepting_cargo"] = building.accepting_cargo
		if building.royal_order: state["royal_order"] = true
		if world.combat != null: state["health"] = world.combat.health(building)
		if building.option is SceneBuildOption and building.option.lifetime_seconds > 0.0:
			state["lifetime_remaining"] = building.remaining_lifetime()
		data.buildings.append(state)
	var sites: Array[ConstructionSite] = []
	if world.build_controller.construction != null:
		sites = world.build_controller.construction.sites
	for site in sites:
		var crates: Array = []
		for source in site.crates: crates.append([buildings.find(source), ResourceAmount.pack(site.crates[source])])
		var saved := {"option": str(site.option.id), "cell": site.cell, "required": ResourceAmount.pack(site.required), "delivered": site.delivered.duplicate(), "transit": site.transit.duplicate(), "progress": site.progress, "crates": crates}
		if site.demolition_target != null:
			saved["demolition_target"] = buildings.find(site.demolition_target)
			saved["demolition_duration"] = site.demolition_duration
		if site.order != null:
			saved["task_id"] = str(site.order.task.id)
			saved["variant_id"] = str(site.order.variant.id)
		data.sites.append(saved)
	for ant in world.population.agents():
		data.ants.append(ant.capture_state(buildings, sites))
	if world.tasks != null:
		data["tasks"] = world.tasks.capture_state()
	if world.voyage != null: data["voyage"] = world.voyage.capture_state()
	if world.combat != null:
		var spawner := world.combat.spawner
		data["combat"] = {"number": spawner.number, "spiders": [], "traps": world.combat.traps.keys()}
		if spawner.uses_calendar():
			data.combat["next_wave_day"] = spawner.next_wave_day
		else:
			data.combat["remaining"] = spawner.remaining
			data.combat["interval"] = spawner.interval_seconds
		for spider in world.combat.spiders:
			data.combat.spiders.append(spider.capture_state())
	return data

static func apply(world: World, data: Variant) -> bool:
	if world == null or not world.ready_for_play or not is_valid_snapshot(data, world): return false
	if data.has("tribute"):
		var controller := world.match_controller
		if not controller.tribute_enabled and not controller.configure_tribute(world.voyage_rules, world.day_night_cycle):
			return false
		controller.tributes_paid = data.tribute.paid
		controller.tribute_amount = data.tribute.amount
		controller.tribute_due_day = data.tribute.due_day
	if world.chapter_rules is ZeroChapterRules:
		data = ZeroChapter.migrate_statue_orders(world, data)
	# Restore into a fresh world before simulation begins. Old startup residents never consume saved stock.
	for ant in world.population.agents(): ant.free()
	var buildings: Array[Building] = world.registry.all()
	buildings.clear()
	var layout: LevelData = LevelLayout.decode(data.layout)
	for placement in layout.objects:
		buildings.append(world.registry.at(placement.cell))
	world.inventory.restore_stock(data.stock)
	for index in range(buildings.size()):
		var building: Building = buildings[index]
		var state: Dictionary = data.buildings[index]
		building.royal_order = state.get("royal_order", building.royal_order)
		if building is StockDepot:
			building.restore_storage_settings(state)
			world.inventory.restore_depot(building, state.get("stock", world.inventory.capture_depot(building)))
		elif building is Canteen:
			building.restore_delivery_settings(state.get("food_order", {}))
			world.inventory.restore_depot(building, state.get("stock", {}))
		elif building is CargoShip:
			building.manifest.assign(state.get("manifest", {}))
			building.restore_storage_settings(state)
			building.accepting_cargo = state.get("accepting_cargo", building.accepting_cargo)
			if world.chapter_rules != null:
				building.requirements = world.chapter_rules.minimum_cargo
			if not state.has("orders") and not state.has("cargo_targets"):
				building.fit_legacy_cargo(world.inventory)
		elif building is Workplace:
			building.restore_production(state, ResourceAmount.unpack(state.output, world.inventory.type_by_id))
		elif building is DefenseBuilding:
			building.shot_timer = state.shot_timer
			if building is Gate: building.set_open(state.get("gate_open", false))
		if state.has("health"):
			world.combat.restore_building_health(building, int(state.health))
		if building.option is SceneBuildOption and building.option.lifetime_seconds > 0.0:
			# Legacy version-one saves did not store expiry; restart their configured duration.
			world.build_controller._start_lifetime(building, state.get("lifetime_remaining", building.option.lifetime_seconds))
	var definitions := _definitions(world)
	var catalog_ids: Array[String] = []
	for option in world.build_controller.options:
		catalog_ids.append(str(option.id))
	if world.voyage_rules != null and world.voyage_rules.ship != null:
		catalog_ids.append(str(world.voyage_rules.ship.id))
	if world.tasks != null:
		var deck := world.tasks.deck
		if deck.unlocked_road != null:
			catalog_ids.append(str(deck.unlocked_road.id))
		for stage in deck.stages:
			for task in stage.tasks:
				for option in task.unlocks:
					catalog_ids.append(str(option.id))
	var options: Array[BuildOption] = []
	for id in data.options:
		if catalog_ids.has(id) and definitions.has(id):
			options.append(definitions[id])
	# Gates are a starting option, including for voyages saved before they were added.
	if catalog_ids.has("gate") and not data.options.has("gate"):
		options.append(definitions["gate"])
	if world.endless and world.build_controller.catalog != null:
		for option in world.build_controller.catalog.endless_options:
			if not options.has(option):
				options.append(option)
	if world.chapter_rules != null:
		for option in world.chapter_rules.wishes:
			if data.options.has(str(option.id)) and not options.has(option):
				options.append(option)
		if world.chapter_rules is ZeroChapterRules and data.options.has(str(world.chapter_rules.ship.id)):
			options.append(world.chapter_rules.ship)
	world.build_controller.set_available_options(options)
	if world.progression != null:
		if data.has("upgrades"):
			world.progression.restore_state(data.upgrades)
		else:
			world.progression.restore_legacy_options(data.options)
	world.prices.restore_state(data.prices)
	var legacy_order: TaskBuildOrder
	if data.has("tasks") and world.tasks != null:
		var legacy_id: String = data.tasks.get("active_order_id", "")
		var started_orders: Array[String] = []
		if not legacy_id.is_empty():
			started_orders.append(world.tasks.saved_task_id(legacy_id))
		for saved_site in data.sites:
			if saved_site.has("task_id"):
				started_orders.append(world.tasks.saved_task_id(saved_site.task_id))
		world.tasks.restore_state(data.tasks, started_orders)
		if not legacy_id.is_empty():
			legacy_order = _saved_order(world.tasks, legacy_id, &"diversion" if data.tasks.get("active_order_diversion", false) else &"build")
	var sites: Array[ConstructionSite] = []
	for state in data.sites:
		var option: BuildOption = definitions[state.option]
		var target: Building = buildings[state.demolition_target] if state.has("demolition_target") else null
		var order: TaskBuildOrder
		if target != null:
			option = target.option
		elif world.tasks != null and state.has("task_id"):
			order = _saved_order(world.tasks, state.task_id, state.get("variant_id", ""))
		elif legacy_order != null and legacy_order.variant.building.id == StringName(state.option):
			order = legacy_order
			legacy_order = null
		if order != null:
			if order.variant.building.id == StringName(state.option):
				option = order.variant.building
			else:
				order = null
		var candidate: Building
		if option is SceneBuildOption and target == null:
			candidate = option.scene.instantiate()
			candidate.colony_owned = true
			candidate.royal_order = option is TributeBuildOption and order != null
			candidate.setup(state.cell, option)
			if candidate is Port: candidate.shore = world.build_controller.construction_entries(option, state.cell)
		var site: ConstructionSite = world.build_controller.construction.instantiate_site()
		site.order = order
		site.candidate = candidate
		site.demolition_target = target
		site.demolition_duration = state.get("demolition_duration", 0.0)
		site.required = ResourceAmount.unpack(state.required, world.inventory.type_by_id)
		site.delivered.assign(state.delivered)
		site.transit.assign(state.transit)
		site.progress = state.progress
		site.setup(state.cell, option)
		for row in state.crates:
			if row[0] >= 0: site.crates[buildings[row[0]]] = ResourceAmount.unpack(row[1], world.inventory.type_by_id)
		world.build_controller.construction.register_site(site)
		sites.append(site)
	world.route_service.rebuild(world.registry.blocked_cells())
	var legacy_ships: Array[AntAgent] = []
	for state in data.ants:
		var ant: AntAgent
		if state.role == AntAgent.Role.SHIP:
			ant = world.population.restore_ship()
		else:
			ant = world.population.restore_resident(buildings[state.home], state.role)
		if ant != null:
			ant.restore_state(state, buildings, sites)
			if ant.role == AntAgent.Role.SHIP and not state.has("home_port"):
				legacy_ships.append(ant)
	# Earlier saves only tracked the current berth. Preserve surplus ships without a home.
	for vessel in legacy_ships:
		var cell := world.sea_routes.world_to_cell(vessel.global_position)
		vessel.home_port = world.logistics.nearest_port(cell, false, 0, null, true)
	if world.build_controller.construction != null:
		world.build_controller.construction.reconcile_restored_supply()
	if data.has("voyage"): world.voyage.restore_state(data.voyage)
	if data.has("campaign"):
		world.campaign_island.restore_state(data.campaign)
	if world.tribute_effects != null and world.tribute_effects.world != null:
		world.tribute_effects.refresh()
	if data.has("combat"):
		var spawner := world.combat.spawner
		spawner.number = data.combat.number
		spawner.next_wave_day = data.combat.get("next_wave_day", 0)
		if not spawner.uses_calendar():
			spawner.remaining = data.combat.remaining
			spawner.interval_seconds = data.combat.interval
		for state in data.combat.spiders:
			var spider: SpiderAgent = world.combat.spawn_spider(world.route_service.world_to_cell(world.combat.to_global(state.position)), state.get("scene", ""))
			if spider != null:
				spider.restore_state(state)
		for cell in data.combat.traps: world.combat.place_trap(cell)
	world.match_controller.start(world.inventory)
	world.match_controller.time_remaining = 0.0 if world.match_controller.tribute_enabled else data.time
	world.day_night_cycle.restore_time(data.get("day_cycle_time", 0.0), data.get("day_number", 1))
	# All homes, occupied beds, incoming cargo and ship holds must exist before
	# stock notifications can turn waiting orders into real units.
	for index in buildings.size():
		var home := buildings[index] as StockDepot
		if home == null: continue
		home.pending_hires.assign(data.buildings[index].get("pending_hires", {}))
		if home is Port:
			# Legacy queues were unlimited. Keep paid hulls and trim only unpaid orders.
			var free_slots: int = home.ship_capacity - home.occupied_ship_slots()
			home.pending_ships = mini(data.buildings[index].get("pending_ships", 0), free_slots)
	world.inventory.changed.emit()
	world.population.changed.emit()
	if data.get("finished", false):
		if world.campaign_island != null and world.campaign_island.won:
			world.match_controller.complete_campaign()
		else:
			world.match_controller.complete_objective()
	return true

static func _saved_order(director: TaskDirector, task_id: String, variant_id: StringName) -> TaskBuildOrder:
	return director.order_from_ids(director.saved_task_id(task_id), variant_id)

static func _definitions(world: World) -> Dictionary:
	var result := {}
	var options: Array[BuildOption] = world.build_controller.options
	options.append_array(world.build_controller.initial_options(world.endless))
	if world.chapter_rules != null:
		options.append_array(world.chapter_rules.wishes)
		options.append(world.chapter_rules.ship)
		options.append(world.chapter_rules.base_nest)
	if world.voyage_rules != null:
		options.append(world.voyage_rules.ship)
		for unlock in world.voyage_rules.upgrades:
			options.append(unlock.option)
	for deck in world.task_decks_for_save():
		options.append(deck.unlocked_road)
		options.append(deck.feast)
		for task in deck.requests:
			for variant in task.variants:
				if variant != null: options.append(variant.building)
			if task.refusal != null: options.append(task.refusal.building)
			options.append_array(task.unlocks)
		for stage in deck.stages:
			for task in stage.tasks:
				for variant in task.variants:
					if variant != null: options.append(variant.building)
				options.append_array(task.unlocks)
	for option in options:
		if option != null: result[str(option.id)] = option
	return result
