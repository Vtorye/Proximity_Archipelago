class_name ZeroChapter
extends FirstChapter
## The new opening uses the same match and construction interfaces as saved first chapters.

signal camera_follow_requested(actor: Node2D)
signal delivery_started

## Snapshots preserve their authored map, including the original, intramural quarry.
const ORIGINAL_QUARRY_CELL := Vector2i(31, 19)
const ORIGINAL_QUARRY_ROADS: Array[Vector2i] = [
	Vector2i(32, 21), Vector2i(32, 20), Vector2i(31, 20), ORIGINAL_QUARRY_CELL]
const STATUE_ORDER_SAVE_VERSION := 7

enum Phase { INTRO, ORDERS = 2, WALL, STATUES, REMOVE_WALL, REMOVE_STATUE, REMOVE_SOURCE,
	QUARRY, BRIEFING, PREPARATION, MILITARY, BREACH, DEMAND, EVACUATION, ESCORT, FAREWELL, COMPLETE, EXECUTION, MIRACLE }

@onready var miracle: RoadMiracle = $RoadMiracle
var phase := Phase.INTRO
var skip_lessons := false
var _zero: ZeroChapterRules
var _stone: ResourceType
var _quarry_cell: Vector2i
var _quarry_roads: Array[Vector2i] = []
var _saw_priority := false
var _quarry_mined := 0
var _quarry_explained := false
var _delivery_shown := false
var _wall_ordered := false
# Short introductions already in progress keep their original sequence.
var _full_lessons := true
var _preparation_ready := false
var _held_depot: House
var _held_type: ResourceType
var _held_minimum := 0
var _execution_seen := false
var _breach_running := false
var _runner: Node2D
var _spider: SpiderAgent

func configure(colony: World, dialogue: StoryOverlay) -> void:
	super.configure(colony, dialogue)
	_zero = colony.chapter_rules as ZeroChapterRules
	miracle.healed.connect(func(): story.play("healed"))
	colony.match_controller.countdown_enabled = false
	_stone = colony.inventory.type_by_id(&"stone")
	_quarry_cell = _zero.finite_stone_cell
	_quarry_roads = _zero.quarry_roads
	var quarry := colony.registry.at(_quarry_cell) as Workplace
	if quarry == null:
		var original := colony.registry.at(ORIGINAL_QUARRY_CELL) as Workplace
		if original != null and original.output == _stone:
			_quarry_cell = ORIGINAL_QUARRY_CELL
			_quarry_roads = ORIGINAL_QUARRY_ROADS
			quarry = original
	if quarry != null:
		quarry.produced.connect(_on_quarry_produced)
	var old_source := colony.registry.at(_zero.stone_cell) as Workplace
	if old_source != null:
		old_source.improvement_changed.connect(_on_old_source_improvement_changed.bind(old_source))
	colony.logistics.stock_transferred.connect(_on_stock_transferred)
	var depot := _demonstration_depot()
	if depot != null:
		depot.stock_order_changed.connect(_resume_hint)
	colony.population.allow_warriors = false
	story.set_lesson_skip(false)
	story.lesson_skip_requested.connect(_skip_lessons)

func start(saved: Dictionary = {}) -> void:
	_starting = false
	set_process(true)
	if not saved.is_empty():
		restore_state(saved)
		_resume()
	elif skip_lessons:
		_skip_lessons()
	else:
		world.inventory.quantities_known = false
		story.play("intro")

func save_layout_id() -> String:
	return LevelLayout.ZERO_ISLAND_ID

func shows_control(control: StringName) -> bool:
	if stage == Stage.CAMERA_LESSON:
		return control in [&"pause", &"zoom"]
	match control:
		&"build", &"tasks": return allows_section(control)
		&"routes": return phase == Phase.ORDERS or phase >= Phase.QUARRY
	return super.shows_control(control) if phase == Phase.INTRO else true

func allows_section(section: StringName) -> bool:
	if phase == Phase.INTRO:
		return super.allows_section(section) or section == &"tasks" and _wall_ordered
	return section in [&"build", &"tasks", &"talk", &"colony"]

func demolition_unlocked() -> bool:
	if phase == Phase.INTRO:
		return stage == Stage.FREE_BUILD
	return phase != Phase.WALL

func allows_order(task_id: StringName, variant_id: StringName) -> bool:
	if phase == Phase.WALL:
		return task_id == _zero.wall_order.id and _zero.wall_order.variant_by_id(variant_id) != null
	if phase == Phase.STATUES:
		return _zero.statue_orders.any(func(task: TaskSpec): return task.id == task_id and task.variant_by_id(variant_id) != null)
	if phase == Phase.INTRO:
		if stage == Stage.SECOND_ORDER and task_id != _zero.followup_order.id:
			return false
		return super.allows_order(task_id, variant_id)
	return false

func allows_tool(option: BuildOption, order: TaskBuildOrder = null) -> bool:
	if _scripted:
		return true
	if phase in [Phase.WALL, Phase.STATUES]:
		return not story.is_modal and order != null and option == order.variant.building and allows_order(order.task.id, order.variant.id)
	if phase == Phase.INTRO:
		if stage == Stage.ROAD:
			return not story.is_modal and order == null and option != null
		if stage == Stage.FREE_BUILD:
			if story.is_modal or order != null:
				return false
			if option == null:
				return _can_remove_lesson_upgrade(_zero.timber_cell) or _can_remove_lesson_upgrade(_zero.stone_cell) or _can_remove_lesson_upgrade(_quarry_cell)
			return _is_taught_build_tool(option)
		return super.allows_tool(option, order)
	if story.is_modal or order != null:
		return false
	match phase:
		Phase.QUARRY: return option == _zero.road or option is NestBuildOption or option == _zero.wishes[2]
		Phase.ORDERS: return option is NestBuildOption
		Phase.REMOVE_WALL, Phase.REMOVE_STATUE, Phase.REMOVE_SOURCE: return option == null or _is_taught_build_tool(option)
		Phase.PREPARATION: return option == null or option is NestBuildOption or option in [
			_zero.road, _zero.ship, _zero.wishes[1], _zero.wishes[2], _zero.ground]
	return false

func allows_placement(option: BuildOption, cell: Vector2i, order: TaskBuildOrder = null) -> bool:
	if _scripted:
		return true
	if phase == Phase.INTRO:
		if stage == Stage.ROAD:
			return option == _zero.road and super.allows_placement(option, cell, order)
		if stage == Stage.ROYAL_ORDER:
			return allows_tool(option, order) and cell in [_zero.order_cell, _zero.followup_cell]
		if stage == Stage.FREE_BUILD and option == null:
			return not story.is_modal and _can_remove_lesson_upgrade(cell)
		return super.allows_placement(option, cell, order)
	if not allows_tool(option, order):
		return false
	match phase:
		Phase.QUARRY: return not option is WorkplaceUpgradeOption or cell == _quarry_cell
		Phase.ORDERS: return option is NestBuildOption
		Phase.WALL: return cell == _zero.wall_cell
		Phase.REMOVE_WALL: return option != null or _zero.demolition_wall_cells.has(cell)
		Phase.STATUES: return _zero.statue_cells.has(cell)
		Phase.REMOVE_STATUE: return option != null or _zero.statue_cells.has(cell)
		Phase.REMOVE_SOURCE: return option != null or cell == _zero.stone_cell
		Phase.PREPARATION:
			if option == _zero.ship:
				return cell == _zero.ship_cell
			var building := world.registry.at(cell)
			if option == null and building != null and not building is ConstructionSite:
				if building is DefenseBuilding and not _zero.protected_walls.grow(-1).has_point(cell):
					return false
				return not building is House and building != ship() and cell != _quarry_cell
			return true
	return false

func _can_remove_lesson_upgrade(cell: Vector2i) -> bool:
	if cell != _zero.timber_cell and cell != _zero.stone_cell and cell != _quarry_cell:
		return false
	var target := world.build_controller.demolition_target(cell)
	return (target is ConstructionSite and target.option is WorkplaceUpgradeOption) or (
		target is Workplace and target.improvement != null)

func _construction_pending(cell: Vector2i, option: BuildOption) -> bool:
	var site := world.construction_service.at(cell)
	return site != null and site.option == option

func _needs_sawmill() -> bool:
	return not _lesson_has_sawmill() and not _construction_pending(_zero.timber_cell, _zero.wishes[1])

func _needs_quarry() -> bool:
	return not _lesson_has_quarry() and not _construction_pending(_zero.stone_cell, _zero.wishes[2]) and not _construction_pending(_quarry_cell, _zero.wishes[2])

func _lesson_has_sawmill() -> bool:
	var source := world.registry.at(_zero.timber_cell) as Workplace
	return source != null and source.improvement == _zero.wishes[1]

func _lesson_has_quarry() -> bool:
	for cell in [_zero.stone_cell, _quarry_cell]:
		var source := world.registry.at(cell) as Workplace
		if source != null and source.improvement == _zero.wishes[2]:
			return true
	return false

func preferred_option() -> StringName:
	if phase == Phase.INTRO:
		if stage == Stage.ROAD:
			return &""
		if stage == Stage.FREE_BUILD:
			return _zero.wishes[1 if _needs_sawmill() else 2].id
		return super.preferred_option()
	match phase:
		Phase.REMOVE_WALL, Phase.REMOVE_STATUE, Phase.REMOVE_SOURCE: return &"demolish"
		Phase.QUARRY: return _zero.road.id
		Phase.PREPARATION: return _zero.ship.id if ship() == null else _zero.road.id
	return &""

func highlighted_control() -> StringName:
	if phase in [Phase.WALL, Phase.STATUES]:
		return &"tasks"
	if phase == Phase.INTRO:
		if stage == Stage.ROAD:
			return &"build"
		return super.highlighted_control()
	return &"routes" if phase == Phase.QUARRY and not _saw_priority else &""

func guide_cell() -> Vector2i:
	match phase:
		Phase.MIRACLE: return TileGrid.NO_CELL if miracle.healing else _zero.road_cell
		Phase.QUARRY: return _quarry_cell
		Phase.ORDERS: return _zero.delivery_cell
		Phase.WALL: return _zero.wall_cell
		Phase.REMOVE_WALL:
			for cell in _zero.demolition_wall_cells:
				if world.registry.at(cell) != null:
					return cell
		Phase.STATUES, Phase.REMOVE_STATUE:
			for cell in _zero.statue_cells:
				# Highlight the next placement or the statue opening the central path.
				if phase == Phase.STATUES and world.registry.at(cell) == null or phase == Phase.REMOVE_STATUE:
					return cell
		Phase.REMOVE_SOURCE: return _zero.stone_cell
		Phase.PREPARATION, Phase.EVACUATION:
			if ship() == null or phase == Phase.EVACUATION:
				return _zero.ship_cell
			for cell in _zero.route_cells:
				if not _is_road(cell):
					return cell
			return TileGrid.NO_CELL
	return super.guide_cell()

func guide_cells() -> Array[Vector2i]:
	match phase:
		Phase.ORDERS: return _delivery_guides()
		Phase.PREPARATION:
			if is_instance_valid(_held_depot):
				return [_held_depot.cell, guide_cell()]
		Phase.INTRO:
			if stage == Stage.ROYAL_ORDER:
				var choices: Array[Vector2i] = [_zero.order_cell, _zero.followup_cell]
				if world.tasks.placed_order(_zero.opening_order) != null:
					choices = choices.filter(func(cell: Vector2i): return world.construction_service.at(cell) != null)
				return choices
			if stage == Stage.FREE_BUILD:
				var targets: Array[Vector2i] = []
				if _needs_sawmill():
					targets.append(_zero.timber_cell)
				if _needs_quarry():
					targets.append(_zero.stone_cell)
				return targets
		Phase.QUARRY:
			var route := _quarry_roads.filter(func(cell: Vector2i): return cell != _quarry_cell and not _is_road(cell))
			if not route.is_empty():
				return route
		Phase.STATUES: return _zero.statue_cells.filter(func(cell: Vector2i): return world.registry.at(cell) == null)
		Phase.REMOVE_WALL: return _zero.demolition_wall_cells.filter(func(cell: Vector2i): return world.registry.at(cell) != null)
	return super.guide_cells()

func navigation_changed(mode: int) -> void:
	if mode == 2:
		_saw_priority = true
		_resume_hint()

func status_text() -> String:
	if stage == Stage.CAMERA_LESSON:
		return tr("ui.zero.camera_goal") % [
			"✓" if _camera_distance >= rules.camera_pan_distance else "·", "✓" if _zoom_tried else "·"]
	var request := _zero.wall_order if phase == Phase.WALL else null
	if phase == Phase.INTRO:
		if stage == Stage.ROAD:
			request = _zero.road_order
		elif stage == Stage.ROYAL_ORDER:
			request = _zero.opening_order
		elif stage == Stage.SECOND_ORDER:
			request = _zero.followup_order
	if request != null and world.tasks.placed_order(request) != null:
		return tr("ui.zero.plan_accepted")
	if phase == Phase.INTRO:
		if stage == Stage.ROYAL_ORDER:
			return tr("ui.zero.gift_goal")
		if stage == Stage.SECOND_ORDER:
			return tr("ui.zero.next_goal") % tr(_other_choice().display_name)
		if stage == Stage.ROAD:
			if _construction_pending(_zero.road_cell, _zero.road):
				return tr("ui.zero.plan_accepted")
			return tr("ui.zero.road_order_goal") if _full_lessons else tr("ui.zero.opening_road_hint")
		if stage == Stage.FREE_BUILD:
			if _needs_sawmill():
				return tr("ui.zero.upgrades_goal" if _needs_quarry() else "ui.zero.sawmill_upgrade_goal")
			if _needs_quarry():
				return tr("ui.zero.quarry_upgrade_goal")
			return tr("ui.zero.upgrades_building") % (int(_lesson_has_sawmill()) + int(_lesson_has_quarry()))
		return super.status_text()
	match phase:
		Phase.MIRACLE: return "" if miracle.healing else tr("ui.zero.repair")
		Phase.ORDERS: return _transfer_hint()
		Phase.WALL: return tr("ui.zero.wall_goal")
		Phase.STATUES:
			return tr("ui.zero.plan_accepted" if guide_cells().is_empty() else "ui.zero.statues_goal")
		Phase.REMOVE_WALL: return tr("ui.zero.remove_wall_goal")
		Phase.REMOVE_STATUE: return tr("ui.zero.remove_statue_goal")
		Phase.REMOVE_SOURCE: return tr("ui.zero.remove_source_goal")
		Phase.QUARRY:
			var paved := _quarry_paved()
			if not paved and _quarry_roads.all(func(cell: Vector2i) -> bool:
				return cell == _quarry_cell or _is_road(cell) or _construction_pending(cell, _zero.road)):
				return tr("ui.zero.plan_accepted")
			return tr("ui.zero.quarry_wait" if paved else "ui.zero.quarry_goal") % [_quarry_mined, _zero.quarry_target]
		Phase.PREPARATION:
			if _preparation_ready:
				return tr("ui.zero.preparation_ready")
			var boat := ship()
			var lines := PackedStringArray([
				_ship_status(boat),
				tr("ui.zero.road_done" if _queen_route_ready() else "ui.zero.escape_road_goal")])
			var cargo := PackedStringArray()
			for item in _zero.minimum_cargo:
				cargo.append("%s %d/%d" % [tr(item.type.display_name),
					boat.manifest.get(str(item.type.id), 0) if boat != null else 0, item.amount])
			lines.append(" · ".join(cargo))
			if is_instance_valid(_held_depot) and _held_type != null:
				lines.append(tr("ui.zero.cargo_reserve") % [tr(_held_type.display_name), tr(_held_depot.display_title()),
					_held_minimum])
			return "\n".join(lines)
		Phase.EVACUATION: return tr("ui.zero.board_goal")
		Phase.ESCORT: return tr("ui.chapter.escort_hint")
	return ""

func _ship_status(boat: CargoShip) -> String:
	if boat != null:
		return tr("ui.zero.ship_done")
	return tr("ui.zero.ship_building" if _construction_pending(_zero.ship_cell, _zero.ship) else "ui.zero.ship_goal")

func _order_set(depot: House) -> bool:
	var order := depot.order_of(str(_stone.id))
	return int(order.min) == _zero.depot_minimum and int(order.max) == _zero.depot_maximum

func _stock(depot: House, type: ResourceType) -> int:
	return world.inventory.stock_of(world.logistics.store_of(depot), type)

func _reserved_source(type: ResourceType, depot: House = null, preferred: House = null) -> House:
	var reserved: House
	for source in world.logistics.nests():
		if source == depot or _stock(source, type) == 0:
			continue
		if world.logistics.order_surplus(source, type) > 0:
			return null
		if reserved == null or source == preferred or (reserved != preferred and _stock(source, type) > _stock(reserved, type)):
			reserved = source
	return reserved

func _update_cargo_reserve() -> bool:
	var previous := _held_depot
	var previous_type := _held_type
	var previous_minimum := _held_minimum
	_held_depot = null
	_held_type = null
	var boat := ship()
	if boat != null and not boat.supplied():
		for item in _zero.minimum_cargo:
			if boat.required_need(item.type) == 0:
				continue
			# Retain a still relevant hint while the player edits its order.
			if _held_depot != null and item.type != previous_type:
				continue
			var source := _reserved_source(item.type, null, previous)
			if source != null:
				_held_depot = source
				_held_type = item.type
				_held_minimum = int(source.order_of(str(item.type.id)).min)
				if item.type == previous_type:
					break
	return previous != _held_depot or previous_type != _held_type or previous_minimum != _held_minimum

func _transfer_hint() -> String:
	var depot := _demonstration_depot()
	if depot == null:
		return ""
	var id := str(_stone.id)
	var order := depot.order_of(id)
	if int(order.max) != _zero.depot_maximum:
		return tr("ui.zero.set_max") % [_zero.depot_maximum, _zero.depot_minimum]
	if int(order.min) != _zero.depot_minimum:
		return tr("ui.zero.set_min") % _zero.depot_minimum
	var incoming := int(depot.incoming.get(id, 0))
	if incoming > 0:
		return tr("ui.zero.in_transit") % incoming
	if int(depot.requests.get(id, 0)) < 0:
		return tr("ui.zero.cancel_export")
	if world.inventory.free_space(world.logistics.store_of(depot)) <= 0:
		return tr("ui.zero.no_space")
	if _stock(depot, _stone) >= int(order.min) and int(depot.requests.get(id, 0)) == 0:
		return tr("ui.zero.stocked")
	var source := _reserved_source(_stone, depot)
	if source != null:
		return tr("ui.zero.lower_reserve") % [_stock(source, _stone), int(source.order_of(id).min)]
	if world.inventory.available(_stone) <= 0:
		return tr("ui.zero.no_stone")
	if not world.population.agents().any(func(ant: AntAgent): return ant.role == AntAgent.Role.CARRIER):
		return tr("ui.zero.no_carrier")
	return tr("ui.zero.wait_transfer")

func _delivery_guides() -> Array[Vector2i]:
	var depot := _demonstration_depot()
	if depot == null or not _order_set(depot):
		return [_zero.delivery_cell]
	var cells: Array[Vector2i] = [_zero.delivery_cell]
	if int(depot.incoming.get(str(_stone.id), 0)) > 0:
		for ant in world.population.agents():
			var transport := ant.transport
			if transport.shipment and transport.delivery_nest == depot and not transport.cargo.is_empty() and transport.cargo.front().type == _stone:
				cells.append(world.route_service.world_to_cell(ant.global_position))
	elif world.logistics.order_need(depot, _stone) > 0:
		var source := _reserved_source(_stone, depot)
		if source != null:
			return [source.cell]
	return cells

func _complete_building(cell: Vector2i, option: BuildOption) -> bool:
	var building := world.registry.at(cell)
	return building != null and not building is ConstructionSite and building.option == option

func _queen_route_ready() -> bool:
	return not world.queen.route_to(landing_cell()).is_empty()

func topic_available(character: StoryCharacter) -> bool:
	if character.id == &"Protagonist":
		return false
	if phase == Phase.INTRO:
		return super.topic_available(character)
	return phase in [Phase.ORDERS, Phase.QUARRY, Phase.PREPARATION] and character.id in [&"Courier", &"Worker"] or (
		phase in [Phase.QUARRY, Phase.PREPARATION] and character.id == &"Planner")

func talk(character: StoryCharacter) -> void:
	if phase == Phase.INTRO:
		super.talk(character)
		return
	if topic_available(character) and not story.is_modal:
		story.play(str(character.topic))

func reprimand(_reason: StringName = &"action") -> void:
	if not story.is_modal:
		story.flash_warning("ui.zero.check_goal")

func _on_action(action: StringName) -> void:
	match action:
		&"road":
			super._on_action(action)
			if _is_road(_zero.road_cell):
				_finish_road_lesson.call_deferred()
		&"orders": _enter(Phase.ORDERS)
		&"wall":
			_wall_ordered = true
			_enter(Phase.WALL)
		&"statues":
			_enter(Phase.STATUES)
		&"remove_wall": _enter(Phase.REMOVE_WALL)
		&"remove_statue": _enter(Phase.REMOVE_STATUE)
		&"remove_source": _enter(Phase.REMOVE_SOURCE)
		&"quarry": _enter(Phase.QUARRY)
		&"preparation": _begin_preparation()
		&"miracle":
			if phase == Phase.EXECUTION:
				_execution_seen = true
				_enter(Phase.MIRACLE)
			else:
				# Older evacuation saves already have a departure in progress.
				story.play.call_deferred("healed")
		&"execution_complete":
			_execution_seen = true
			if phase == Phase.MIRACLE:
				_enter(Phase.MILITARY, false)
				_run_military()
			else:
				_resume()
		&"free":
			super._on_action(action)
			focus_requested.emit(_zero.timber_cell)
		&"breach": _enter(Phase.BREACH)
		&"evacuation":
			if is_instance_valid(_spider):
				_spider.set_physics_process(true)
			_enter(Phase.EVACUATION)
		&"depart":
			_enter(Phase.COMPLETE)
			_depart()
		_: super._on_action(action)

func try_repair(cell: Vector2i) -> bool:
	if phase != Phase.MIRACLE or cell != _zero.road_cell:
		return false
	miracle.heal()
	_resume_hint()
	return true

func _enter(next: Phase, focus := true) -> void:
	phase = next
	if phase == Phase.MIRACLE:
		miracle.global_position = world.route_service.cell_to_world(_zero.road_cell)
		miracle.show()
	if phase == Phase.PREPARATION:
		_preparation_ready = _loaded_ship_connected()
		_update_cargo_reserve()
	world.build_controller.demolition_limit = 1 if phase == Phase.REMOVE_STATUE else 0
	# Saved phase IDs predate the current lesson order. The courier now follows the planner.
	world.inventory.quantities_known = phase not in [Phase.INTRO, Phase.WALL, Phase.STATUES]
	story.set_lesson_skip(not _full_lessons and phase < Phase.PREPARATION)
	presentation_changed.emit()
	_resume_hint()
	var target := guide_cell()
	if focus and world.map.get_used_rect().has_point(target):
		focus_requested.emit(target)

func _complete_lesson(next: Phase, scene: String) -> void:
	_enter(next, false)
	story.play(scene)

func _process(_delta: float) -> void:
	if _starting or story.is_modal or get_tree().paused or world.match_controller.is_finished():
		return
	# Observe committed world state. A plan can contain several builds/removals in one transaction.
	match phase:
		Phase.INTRO:
			if stage == Stage.FREE_BUILD and _lesson_has_sawmill() and _lesson_has_quarry():
				_complete_lesson(Phase.STATUES, "statues")
		Phase.ORDERS:
			var depot := _demonstration_depot()
			if depot != null and _transport_delivered > 0 and _order_set(depot):
				_complete_lesson(Phase.BRIEFING, "briefing")
			else:
				if not _delivery_shown and depot != null and _order_set(depot) and int(depot.incoming.get(str(_stone.id), 0)) > 0:
					_delivery_shown = true
					delivery_started.emit()
					focus_requested.emit(depot.cell)
				var hint := _transfer_hint()
				if hint != story.lesson_hint():
					story.show_hint(hint)
		Phase.WALL:
			if _complete_building(_zero.wall_cell, _zero.wall): _complete_lesson(Phase.INTRO, "early_requests")
		Phase.STATUES:
			if _zero.statue_cells.all(func(cell: Vector2i):
					var building := world.registry.at(cell)
					return building != null and not building is ConstructionSite):
				_complete_lesson(Phase.REMOVE_WALL, "planner")
		Phase.REMOVE_WALL:
			if _zero.demolition_wall_cells.all(func(cell: Vector2i): return world.registry.at(cell) == null):
				_complete_lesson(Phase.REMOVE_STATUE, "remove_statue")
		Phase.REMOVE_STATUE:
			if _zero.statue_cells.any(func(cell: Vector2i): return world.registry.at(cell) == null):
				_complete_lesson(Phase.REMOVE_SOURCE, "caught")
		Phase.REMOVE_SOURCE:
			if world.registry.at(_zero.stone_cell) == null:
				_complete_lesson(Phase.QUARRY, "mentor")
		Phase.QUARRY:
			if _quarry_mined >= _zero.quarry_target:
				_complete_lesson(Phase.ORDERS, "orders")
			elif not _quarry_explained and _quarry_paved():
				_quarry_explained = true
				story.play("quarry_ready")
		Phase.PREPARATION:
			var ready := _loaded_ship_connected()
			if _update_cargo_reserve() or ready != _preparation_ready:
				_preparation_ready = ready
				_resume_hint()
		Phase.BREACH:
			if not _breach_running: _run_breach()

func _quarry_paved() -> bool:
	return _quarry_roads.all(func(cell: Vector2i): return cell == _quarry_cell or _is_road(cell))

func _on_quarry_produced(type: ResourceType, amount: int) -> void:
	if type != _stone or _quarry_mined >= _zero.quarry_target:
		return
	_quarry_mined = mini(_quarry_mined + amount, _zero.quarry_target)
	if phase == Phase.QUARRY:
		_resume_hint()

func _on_stock_transferred(source: Warehouse, target: Building, type: ResourceType, amount: int) -> void:
	if phase == Phase.ORDERS and source != target and target == _demonstration_depot() and type == _stone:
		# A carrier may arrive while the player is still editing the second field.
		_transport_delivered += amount

func _on_built(option: BuildOption, _cell: Vector2i) -> void:
	if phase == Phase.INTRO:
		if stage == Stage.ROAD and option == _zero.road and _cell == _zero.road_cell:
			_finish_road_lesson.call_deferred()
		elif stage == Stage.FREE_BUILD:
			_resume_hint()
		else:
			super._on_built(option, _cell)
		return
	if option == _zero.ship:
		_configure_ship()
	_resume_hint()

func _finish_road_lesson() -> void:
	# Older sites already report their order when construction finishes.
	var task := _zero.road_order
	var order := world.tasks.order_from_ids(task.id, task.variants[0].id)
	if order != null:
		world.build_controller.order_completed.emit(order)
	story.play(_road_finished_scene())

func _road_finished_scene() -> String:
	return "after_road" if _full_lessons else "opening_order"

func _on_order_completed(order: TaskBuildOrder) -> void:
	if phase == Phase.INTRO and stage == Stage.ROYAL_ORDER and order.task == _zero.opening_order:
		_first_choice = order.variant.building.id
		if _full_lessons:
			var reaction := "ending_diversion" if order.variant.building is TributeBuildOption else "ending_" + str(order.variant.id)
			story.play(reaction)
		else:
			_play_opening_reaction()
	else:
		super._on_order_completed(order)

func _play_opening_reaction() -> void:
	story.play("opening_feast" if _first_choice == &"feast" else "opening_statue")

func _loaded_ship_connected() -> bool:
	var boat := ship()
	return boat != null and boat.supplied() and _queen_route_ready()

func camera_zoomed(level: int) -> void:
	if stage == Stage.CAMERA_LESSON and not story.is_modal:
		_zoom_tried = true
		_refresh_practice_button()
	else:
		super.camera_zoomed(level)

func _refresh_practice_button() -> void:
	if stage == Stage.CAMERA_LESSON:
		story.set_practice_done(true, _zoom_tried and _camera_distance >= rules.camera_pan_distance)
		var message := status_text()
		if message != story.lesson_hint():
			story.show_hint(message)
	elif phase == Phase.PREPARATION:
		story.set_practice_done(_preparation_ready, _preparation_ready, "ui.zero.call_planner")
	else:
		super._refresh_practice_button()

func _on_practice_done() -> void:
	if stage == Stage.CAMERA_LESSON:
		if story.is_modal or not _zoom_tried or _camera_distance < rules.camera_pan_distance:
			return
		stage = Stage.ZOOM_LESSON
	if phase != Phase.PREPARATION:
		super._on_practice_done()
	elif not story.is_modal and _loaded_ship_connected():
		_complete_lesson(Phase.EXECUTION, "execution")

func _on_shipment_delivered(_target: Building, _type: ResourceType, _amount: int) -> void:
	if phase == Phase.PREPARATION:
		_resume_hint()

func _on_construction_changed() -> void:
	_resume_hint()

func _on_old_source_improvement_changed(source: Workplace) -> void:
	if phase == Phase.REMOVE_SOURCE and source.improvement == null:
		# Wait until the player-confirmed demolition finishes its transaction.
		_demolish_old_source.call_deferred()

func _demolish_old_source() -> void:
	if world.registry.at(_zero.stone_cell) is Workplace:
		world.build_controller.demolish_at(_zero.stone_cell)
		if world.registry.at(_zero.stone_cell) is Workplace:
			world.build_controller.demolish_at(_zero.stone_cell)

func _configure_ship() -> void:
	super._configure_ship()
	var boat := ship()
	if boat != null:
		boat.accepting_cargo = phase == Phase.PREPARATION

func _begin_preparation() -> void:
	_scripted = true
	_demolish_old_source()
	_scripted = false
	_supply_preparation_stock()
	var depot := _quarry_depot()
	if depot != null:
		depot.set_order(str(_stone.id), "max", _zero.quarry_depot_reserve)
		depot.set_order(str(_stone.id), "min", _zero.quarry_depot_reserve)
	for option in [_zero.ship, _zero.wishes[1], _zero.wishes[2]]:
		world.build_controller.unlock_option(option)
	_enter(Phase.PREPARATION)
	_configure_ship()
	checkpoint_requested.emit(CHECKPOINT)

func _quarry_depot() -> House:
	return world.registry.at(_zero.quarry_depot_cell) as House

func _supply_preparation_stock() -> void:
	for budget in _zero.preparation_stock:
		var difference := budget.amount - world.inventory.available(budget.type)
		if difference > 0:
			world.inventory.add(budget.type, difference)

func _skip_lessons() -> void:
	if phase >= Phase.PREPARATION:
		return
	story.finish()
	_scripted = true
	world.build_controller.demolition_limit = 0
	var pending: Array[BuildCommand] = []
	for site in world.construction_service.sites:
		pending.append(BuildCommand.remove(site))
	world.build_controller.try_build_plan(pending)
	for cell in _zero.demolition_wall_cells:
		if _complete_building(cell, _zero.wall):
			world.build_controller.demolish_at(cell)
	var roads: Array[Vector2i] = [_zero.road_cell]
	roads.append_array(_quarry_roads)
	for cell in roads:
		if not _is_road(cell) and world.route_service.walkable(cell):
			world.build_controller.apply_surface(_zero.road, cell)
	world.route_service.rebuild(world.registry.blocked_cells())
	_scripted = false
	_begin_preparation()

func _run_military() -> void:
	var military := _zero.military_scene.instantiate() as Node2D
	world.add_child(military)
	_runner = military
	_runner.global_position = world.route_service.cell_to_world(_zero.military_entry)
	camera_follow_requested.emit(_runner)
	var route := world.route_service.request_route(_zero.military_entry, _zero.military_destination)
	var movement := _runner.create_tween()
	if route.is_valid():
		for index in range(1, route.cells.size()):
			movement.tween_property(_runner, "global_position", world.route_service.cell_to_world(route.cells[index]),
				world.route_service.cell_size() / _zero.military_speed)
	else:
		movement.tween_property(_runner, "global_position",
			world.route_service.cell_to_world(_zero.military_destination),
			_runner.global_position.distance_to(world.route_service.cell_to_world(_zero.military_destination)) / _zero.military_speed)
	await movement.finished
	camera_follow_requested.emit(null)
	story.play("military")

func _run_breach() -> void:
	_breach_running = true
	var wall := world.registry.at(_zero.breach_cell)
	_spider = world.combat.spiders.front() if not world.combat.spiders.is_empty() else world.combat.spawn_spider(_zero.spider_entry)
	if is_instance_valid(_spider) and is_instance_valid(wall):
		_spider.set_physics_process(false)
		var approach := world.combat.approach(wall, _zero.spider_entry)
		if approach.is_valid():
			var stride := _spider.create_tween()
			for index in range(1, approach.cells.size()):
				stride.tween_property(_spider, "global_position", world.route_service.cell_to_world(approach.cells[index]),
					world.route_service.cell_size() / _zero.approach_speed)
			focus_requested.emit(_zero.breach_cell)
			if approach.cells.size() > 1:
				await stride.finished
		await get_tree().create_timer(_zero.breach_delay, false).timeout
		if is_instance_valid(wall):
			world.combat.damage(wall, world.combat.maximum_health(wall))
	_enter(Phase.DEMAND, false)
	story.play("spider")

func ship_unavailable_hint() -> String:
	if phase == Phase.PREPARATION:
		return "ui.zero.preparation_ready" if _loaded_ship_connected() else "ui.zero.preparation_ship_hint"
	return super.ship_unavailable_hint()

func can_evacuate() -> bool:
	var boat := ship()
	return phase == Phase.EVACUATION and boat != null and boat.supplied() and _queen_route_ready()

func evacuate() -> void:
	if can_evacuate() and world.queen.depart(landing_cell()):
		world.queen.show()
		_enter(Phase.ESCORT, false)
		camera_follow_requested.emit(world.queen)

func _on_queen_arrived() -> void:
	camera_follow_requested.emit(null)
	_complete_lesson(Phase.FAREWELL, "farewell")

func travellers() -> Array[String]:
	return ["Queen", "Protagonist", "Courier", "Worker", "Military"]

## Old snapshots grouped all three statues under one task. Keep finished statues
## and preserve the materials and progress of every committed construction site.
static func migrate_statue_orders(colony: World, snapshot: Dictionary) -> Dictionary:
	const LEGACY_ORDER := "zero_statues"
	var tasks: Dictionary = snapshot.get("tasks", {})
	var chapter: Dictionary = snapshot.get("chapter", snapshot.get("tutorial", {}))
	if tasks.get("level", 0) != 1 or chapter.get("version", 0) >= STATUE_ORDER_SAVE_VERSION:
		return snapshot
	var offered: bool = LEGACY_ORDER in tasks.slots or LEGACY_ORDER in tasks.pool
	if not offered and chapter.is_empty():
		return snapshot

	var data := snapshot.duplicate(true)
	var state: Dictionary = data.tasks
	state.slots = state.slots.filter(func(id: String): return not id.is_empty() and id != LEGACY_ORDER)
	state.pool.erase(LEGACY_ORDER)
	var rules := colony.chapter_rules as ZeroChapterRules
	var finished := 0
	for index in range(rules.statue_orders.size()):
		var task := rules.statue_orders[index]
		var cell := rules.statue_cells[index]
		var building := colony.registry.at(cell)
		if building != null and building.option != null and building.option.id == &"statue":
			finished += 1
			continue
		state.slots.append(str(task.id))
		var variant := task.variants[0]
		for site: Dictionary in data.sites:
			if site.cell == cell and site.option == "statue" and not site.has("demolition_target"):
				site.option = str(variant.building.id)
				site.task_id = str(task.id)
				site.variant_id = str(variant.id)
	if finished == rules.statue_orders.size() and not offered:
		finished -= 1 # The old request already credited the complete set.
	state.closed += finished
	state.completed_count += finished
	return data

func capture_state() -> Dictionary:
	var state := super.capture_state()
	state.merge({"phase": phase, "seen_priority": _saw_priority,
		"quarry_explained": _quarry_explained, "quarry_mined": _quarry_mined, "wall_ordered": _wall_ordered,
		"legacy_lessons": _full_lessons, "execution_seen": _execution_seen})
	state["version"] = STATUE_ORDER_SAVE_VERSION
	return state

func restore_state(saved: Dictionary) -> void:
	super.restore_state(saved)
	phase = clampi(int(saved.get("phase", Phase.INTRO)), Phase.INTRO, Phase.MIRACLE) as Phase
	var version: int = saved.get("version", 2)
	_full_lessons = saved.get("legacy_lessons", version < 5)
	_execution_seen = saved.get("execution_seen", false)
	_saw_priority = saved.get("seen_priority", false)
	_quarry_explained = saved.get("quarry_explained", false)
	_quarry_mined = clampi(int(saved.get("quarry_mined", 0)), 0, _zero.quarry_target)
	_wall_ordered = saved.get("wall_ordered", false)
	if version == 2 and (
			int(phase) == 1 or phase == Phase.ORDERS and world.registry.at(_zero.stone_cell) != null):
		phase = Phase.INTRO
		stage = Stage.WORKER_ADVICE if not _first_choice.is_empty() else Stage.INTRO
	if version < 4:
		_restore_legacy_orders()
	if version < 6 and world.tasks.level == 1:
		_trim_old_requests()

func _trim_old_requests() -> void:
	# Keep a wall or a second gift already being played, including unfinished sites.
	var director := world.tasks
	var remaining: Array[String] = []
	for task in director.slots:
		if task == null:
			continue
		if task == _zero.wall_order and phase != Phase.WALL:
			continue
		if task == _zero.followup_order and stage != Stage.SECOND_ORDER:
			continue
		remaining.append(str(task.id))
	var state := director.capture_state()
	state.slots = remaining
	state.closed = director.stage().tasks.size() - remaining.size()
	director.restore_state(state)

func _restore_legacy_orders() -> void:
	var director := world.tasks
	if director.level != 1:
		return
	var state := director.capture_state()
	var pending: Array[TaskSpec] = [_zero.road_order, _zero.wall_order, _zero.opening_order, _zero.followup_order]
	for task in _zero.statue_orders:
		if director.slots.has(task):
			pending.append(task)
	# Older decks allowed either of two cards for the second order.
	if director.completed_count >= 1:
		pending.erase(_zero.opening_order)
	if director.completed_count >= 2:
		pending.erase(_zero.followup_order)
	state.slots = pending.map(func(task: TaskSpec): return str(task.id))
	state.pool = []
	director.restore_state(state)
	_restore_legacy_order(_zero.road_order, [_zero.road_cell], int(_is_road(_zero.road_cell)))
	_restore_legacy_order(_zero.wall_order, [_zero.wall_cell], int(_complete_building(_zero.wall_cell, _zero.wall)))

func _restore_legacy_order(task: TaskSpec, cells: Array[Vector2i], completed: int) -> void:
	var order := world.tasks.order_from_ids(task.id, task.variants[0].id)
	if order == null:
		return
	for cell in cells:
		var site := world.construction_service.at(cell, order.variant.building is TileBuildOption)
		if site != null and site.order == null and site.option == order.variant.building:
			site.order = order
	for index in range(completed):
		world.build_controller.order_completed.emit(order)

func _resume() -> void:
	world.match_controller.countdown_enabled = false
	world.match_controller.countdown_suspended = true
	_spider = world.combat.spiders.front() if not world.combat.spiders.is_empty() else null
	_enter(phase, phase == Phase.MIRACLE)
	_configure_ship()
	# Pre-execution snapshots can already be in the evacuation sequence.
	if not _execution_seen and phase > Phase.PREPARATION and not world.voyage.departed:
		story.play("execution")
		return
	match phase:
		Phase.INTRO:
			if stage == Stage.FREE_BUILD and _lesson_has_sawmill() and _lesson_has_quarry():
				_complete_lesson(Phase.STATUES, "statues")
			elif stage == Stage.ROAD and _is_road(_zero.road_cell):
				if _wall_ordered:
					story.play("early_requests")
				else:
					_finish_road_lesson()
			elif not _full_lessons and stage == Stage.INTRO:
				story.play("opening")
			elif not _full_lessons and stage == Stage.ROYAL_ORDER and not _first_choice.is_empty():
				_play_opening_reaction()
			else:
				super._resume()
		Phase.BRIEFING: story.play("briefing")
		Phase.MILITARY: _run_military()
		Phase.BREACH, Phase.DEMAND:
			if is_instance_valid(_spider): _spider.set_physics_process(false)
			if phase == Phase.DEMAND: story.play("spider")
		Phase.ESCORT:
			world.queen.show()
			world.queen.depart(landing_cell())
			camera_follow_requested.emit(world.queen)
		Phase.FAREWELL: story.play("farewell")
		Phase.COMPLETE:
			if not world.voyage.departed:
				_depart()
