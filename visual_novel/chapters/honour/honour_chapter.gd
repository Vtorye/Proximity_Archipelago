class_name HonourPrologue
extends FirstChapter
## The prologue advances on the result of ordinary colony actions.

enum Phase { INTRO, CAMERA, RECRUIT, STATUE, STOCK, CLEARANCE, MIRACLE, ORDERS, FEAST, DEPARTURE, LOADING, BOARDING, AT_SEA, ARRIVED }

var phase := Phase.INTRO
var _prologue: HonourPrologueRules

func configure(colony: World, dialogue: StoryOverlay) -> void:
	world = colony
	world.chapter = self
	story = dialogue
	rules = world.chapter_rules
	_prologue = rules as HonourPrologueRules
	story.dialogue_resource = rules.dialogue
	story.scene_finished.connect(_finish_dialogue)
	story.cue_reached.connect(_on_cue)
	story.practice_done_requested.connect(_skip_practice)
	world.population.spawned.connect(_on_spawned)
	world.build_controller.placement_allowed = allows_placement
	world.tasks.changed.connect(_check_orders.call_deferred)
	world.inventory.changed.connect(_refresh_loading)
	world.build_controller.changed.connect(_refresh_loading.call_deferred)
	world.queen.navigation = world.route_service
	world.queen.map = world.map as TerrainMap
	world.queen.arrived.connect(_on_queen_arrived)
	world.voyage.requires_evacuation = true
	world.voyage.authored = true
	set_process(false)

func start(saved: Dictionary = {}) -> void:
	restore_state(saved)
	world.inventory.quantities_known = phase >= Phase.STOCK
	_configure_ship()
	_resume()
	_check_orders()

func save_layout_id() -> String:
	return LevelLayout.HONOUR_ISLAND_ID

func countdown_visible() -> bool:
	return false

func economy_visible() -> bool:
	return true

func nest_available() -> bool:
	return true

func shows_control(control: StringName) -> bool:
	return control != &"talk"

func allows_section(section: StringName) -> bool:
	return shows_control(section)

func topic_available(_character: StoryCharacter) -> bool:
	return false

func allows_order(task_id: StringName, variant_id: StringName) -> bool:
	if variant_id != &"build":
		return false
	return (phase == Phase.STATUE and task_id == rules.opening_order.id) or phase == Phase.ORDERS

func allows_tool(_option: BuildOption, order: TaskBuildOrder = null) -> bool:
	return order == null or allows_order(order.task.id, order.variant.id)

func allows_placement(option: BuildOption, cell: Vector2i, order: TaskBuildOrder = null) -> bool:
	if order != null and not allows_order(order.task.id, order.variant.id):
		return false
	if order != null and order.task == rules.opening_order:
		return cell == rules.order_cell
	var footprint: Array[Vector2i] = [cell]
	if option != null:
		footprint = world.build_controller.footprint_at(option, cell)
	for tile in footprint:
		if phase <= Phase.STATUE and tile == rules.order_cell and option != null:
			return false
		if phase < Phase.ORDERS and tile in [_prologue.deposit_origin, _prologue.deposit_destination]:
			return false
	return true

func preferred_option() -> StringName:
	return &""

func highlighted_control() -> StringName:
	if phase == Phase.STATUE:
		return &"tasks"
	if phase == Phase.CLEARANCE:
		return &"build"
	return &""

func guide_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if phase == Phase.RECRUIT:
		cells.append(world.logistics.main_nest.cell)
	elif phase in [Phase.STATUE, Phase.CLEARANCE]:
		cells.append(rules.order_cell)
	elif phase == Phase.LOADING:
		if not world.queen.route_to(landing_cell()).is_empty():
			cells.append(ship().cell)
		else:
			var terrain := world.map as TerrainMap
			for cell in _prologue.quay_repairs:
				var surface := terrain.surface_at(cell)
				if surface == null or surface.kind != TerrainType.Kind.ROAD or not world.route_service.walkable(cell):
					cells.append(cell)
	return cells

func guide_cell() -> Vector2i:
	return rules.order_cell if phase == Phase.STATUE else TileGrid.NO_CELL

func camera_zoomed(_level: int) -> void:
	if phase == Phase.CAMERA:
		_zoom_tried = true
		_check_camera()
	elif phase in [Phase.RECRUIT, Phase.STATUE, Phase.CLEARANCE]:
		focus_requested.emit(guide_cells().front())

func camera_panned(distance: float) -> void:
	if phase == Phase.CAMERA:
		_camera_distance += distance
		_check_camera()

func _check_camera() -> void:
	if _zoom_tried and _camera_distance >= rules.camera_pan_distance:
		_enter(Phase.RECRUIT)

func _skip_practice() -> void:
	if phase == Phase.CAMERA:
		_enter(Phase.RECRUIT)
	elif phase == Phase.RECRUIT:
		_enter(Phase.STATUE)

func _on_spawned(ant: AntAgent) -> void:
	if phase == Phase.RECRUIT and ant.home == world.logistics.main_nest:
		# Save only after recruitment has settled payment and resident counts.
		_enter.call_deferred(Phase.STATUE)

func reprimand(_reason: StringName = &"action") -> void:
	pass

func demolition_rejected(cell: Vector2i, code: PlacementCheck.Code) -> void:
	if phase == Phase.CLEARANCE and cell == rules.order_cell and code == PlacementCheck.Code.ROYAL_PROTECTED:
		_enter.call_deferred(Phase.MIRACLE)

func keeps_construction_draft() -> bool:
	return phase in [Phase.MIRACLE, Phase.ORDERS]

func _check_orders() -> void:
	if phase == Phase.STATUE and world.tasks.level >= 2:
		_enter(Phase.STOCK)
	elif phase == Phase.ORDERS and world.tasks.campaign_done:
		_enter(Phase.FEAST)

func _enter(next: Phase) -> void:
	if next <= phase:
		return
	phase = next
	if phase == Phase.STOCK:
		world.inventory.quantities_known = true
	if phase == Phase.LOADING:
		_configure_ship()
	if phase in [Phase.STATUE, Phase.CLEARANCE, Phase.ORDERS, Phase.LOADING]:
		checkpoint_requested.emit(CHECKPOINT)
	presentation_changed.emit()
	_resume()

func _resume() -> void:
	var practice := phase in [Phase.CAMERA, Phase.RECRUIT]
	story.set_practice_done(practice, practice, "ui.story.skip")
	match phase:
		Phase.INTRO: story.play("intro")
		Phase.CAMERA:
			story.show_hint("ui.honour.camera")
		Phase.RECRUIT:
			story.show_hint("ui.honour.recruit")
			focus_requested.emit(world.logistics.main_nest.cell)
		Phase.STATUE:
			story.show_hint("ui.honour.statue")
			focus_requested.emit(rules.order_cell)
		Phase.STOCK: story.play("stocks")
		Phase.CLEARANCE:
			story.show_hint("ui.honour.clearance")
			focus_requested.emit(rules.order_cell)
		Phase.MIRACLE: story.play("miracle")
		Phase.ORDERS: story.show_hint("ui.honour.orders")
		Phase.FEAST: story.play("feast")
		Phase.DEPARTURE: story.play("boarding")
		Phase.LOADING: _refresh_loading()
		Phase.BOARDING:
			if not world.queen.depart(landing_cell()):
				phase = Phase.LOADING
				_refresh_loading()
		Phase.AT_SEA: story.play("at_sea")

func _finish_dialogue() -> void:
	match phase:
		Phase.INTRO: _enter(Phase.CAMERA)
		Phase.STOCK: _enter(Phase.CLEARANCE)
		Phase.MIRACLE:
			if world.registry.at(_prologue.deposit_destination) is Workplace:
				_enter(Phase.ORDERS)
				focus_requested.emit(_prologue.deposit_destination)
			else:
				push_error("Prologue deposit could not be moved to its authored location.")
		Phase.FEAST: _enter(Phase.DEPARTURE)
		Phase.DEPARTURE:
			_enter(Phase.LOADING)
			var repairs := guide_cells()
			focus_requested.emit(repairs.front() if not repairs.is_empty() else landing_cell())
		Phase.AT_SEA:
			phase = Phase.ARRIVED
			var boat := ship()
			world.voyage.departure_manifest = boat.manifest.duplicate()
			world.voyage.travelling_characters = travellers()
			world.voyage.complete_departure()

func _on_cue(cue: StringName) -> void:
	if phase == Phase.MIRACLE and cue == &"move_deposit":
		var source := world.registry.at(_prologue.deposit_origin) as Workplace
		if source != null and world.move_resource_source(source, _prologue.deposit_destination):
			focus_requested.emit(_prologue.deposit_destination)

func _configure_ship() -> void:
	var boat := ship()
	if boat == null:
		return
	boat.requirements = rules.minimum_cargo
	boat.capacity_per_resource = rules.cargo_capacity
	boat.accepting_cargo = phase == Phase.LOADING
	world.logistics.cargo_receiver = boat

func landing_cell() -> Vector2i:
	return _prologue.landing

func can_evacuate() -> bool:
	var boat := ship()
	return phase == Phase.LOADING and boat != null and boat.supplied() and not world.queen.route_to(landing_cell()).is_empty()

func evacuate() -> void:
	if can_evacuate():
		_enter(Phase.BOARDING)
		_configure_ship()
		story.show_hint("ui.honour.boarding")

func _on_queen_arrived() -> void:
	_enter(Phase.AT_SEA)

func travellers() -> Array[String]:
	return ["Queen", "Protagonist", "Courier", "Worker", "Military"]

func ship_unavailable_hint() -> String:
	if phase < Phase.LOADING:
		return "ui.honour.boat_wait"
	return _loading_hint()

func _loading_hint() -> String:
	var boat := ship()
	if boat == null:
		return ""
	var rows: PackedStringArray = []
	for cargo in boat.requirements:
		rows.append("%s %d/%d" % [tr(cargo.type.display_name), boat.manifest.get(str(cargo.type.id), 0), cargo.amount])
	var prompt := "ui.honour.load"
	if boat.supplied():
		prompt = "ui.honour.sail" if can_evacuate() else "ui.honour.road"
	return "%s\n%s" % [tr(prompt), " · ".join(rows)]

func _refresh_loading() -> void:
	if phase == Phase.LOADING and not story.is_modal:
		story.show_hint(_loading_hint())

func capture_state() -> Dictionary:
	return {"version": 2, "phase": phase, "queen_position": world.queen.position,
		"camera_distance": _camera_distance, "zoom_tried": _zoom_tried}

func restore_state(saved: Dictionary) -> void:
	var saved_phase := int(saved.get("phase", Phase.INTRO))
	# Unversioned prologue saves predate the two practice steps after INTRO.
	if not saved.has("version") and saved_phase > Phase.INTRO:
		saved_phase += Phase.STATUE - Phase.INTRO - 1
	phase = clampi(saved_phase, Phase.INTRO, Phase.ARRIVED) as Phase
	_camera_distance = saved.get("camera_distance", 0.0)
	_zoom_tried = saved.get("zoom_tried", false)
	if saved.has("queen_position"):
		world.queen.position = saved.queen_position
