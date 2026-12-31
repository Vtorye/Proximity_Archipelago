extends Screen
## Owns presentation, input, and shell integration for exactly one world session.

## Manual check of the end-of-match overlay: enable in the Inspector and start the match.
@export var debug_show_result := false
@export_range(0.0, 600.0, 1.0, "or_greater", "suffix:s") var debug_result_time_left := 83.0
@export var initial_camera_offset := Vector2(0, -8)
var world: World
@onready var camera: WorldCamera = $ColonyCamera
@onready var navigation_overlay: NavigationOverlay = $Navigation
@onready var selection: TileSelection = $Selection
@onready var campaign_panel: CampaignPanel = $Interface/Campaign
@onready var island_objectives: IslandObjectives = $Interface/IslandObjectives
@onready var hud: MatchHud = $Interface/Hud
@onready var story: StoryOverlay = $StoryLayer/Story
@onready var chapter: FirstChapter = $Chapter
@onready var zero_chapter: ZeroChapter = $ZeroChapter
@onready var prologue: HonourPrologue = $Prologue
@onready var conversations: ConversationsMenu = $Interface/Conversations
const CONSTRUCTION_PANEL := preload("res://game/building/ui/construction_menu.tscn")
const NEST_POPUP := preload("res://game/colony/nests/ui/nest_menu.tscn")
const FIRST_ISLAND := preload("res://visual_novel/chapters/first/first_island.tscn")
const ZERO_ISLAND := preload("res://visual_novel/chapters/zero/zero_island.tscn")
const HONOUR_ISLAND := preload("res://visual_novel/chapters/honour/honour_island.tscn")
const DayNightLighting := preload("res://graphics/evening/day_night_lighting.gd")

@onready var _day_night_lighting: DayNightLighting = $DayNightLighting

var nest_popup: NestMenu
var _construction: ConstructionMenu
var _section: StringName
var _last_build_category := ConstructionMenu.ALL_CATEGORY
var _speed_after_dialogue := 1.0
var _active := false
var _pointer := Vector2(-1, -1)
var _camera_moved := false
var _tutorial_start := false
var _chapter_active := false
var _chapter_checkpoint: Dictionary = {}
## A retry belongs to this play session and never overwrites the player's save.
var _tribute_morning: Dictionary = {}
var _save_path := SessionSave.PATH
var _follow_actor: Node2D
var _snapshot_applied := true

func can_enter(next_payload: Variant) -> bool:
	return not next_payload is Dictionary or not next_payload.has("snapshot") or SessionSave.is_valid_snapshot(next_payload.snapshot)

func _ready() -> void:
	AppSettings.quit_requested.connect(_remember_played)
	_tutorial_start = payload is Dictionary and payload.get("tutorial", false) == true
	var snapshot: Dictionary = payload.get("snapshot", {}) if payload is Dictionary else {}
	# The validated snapshot owns its map and mode. Outer shell fields only select
	# the save slot; they must not substitute another world during restoration.
	var layout: Dictionary = snapshot.layout if not snapshot.is_empty() else payload if payload is Dictionary else {}
	var waves: bool = layout.get("wave_mode", false)
	if payload is Dictionary:
		_save_path = payload.get("save_path", SessionSave.PATH)
	_chapter_checkpoint = snapshot.get("chapter", {})
	if layout.has("tiles"):
		world = LevelLayout.create_world(layout)
	elif layout.has("campaign_island"):
		var island_scene := LevelLayout.campaign_scene(int(layout.campaign_island))
		if island_scene != null:
			world = island_scene.instantiate() as World
	elif _tutorial_start:
		if payload.get("honour_prologue", false):
			world = HONOUR_ISLAND.instantiate()
		else:
			world = (ZERO_ISLAND if payload.get("zero_tutorial", false) else FIRST_ISLAND).instantiate()
	else:
		var seed_generator := RandomNumberGenerator.new()
		seed_generator.randomize()
		var template := LevelLayout.DEFAULT_WORLD.instantiate() as World
		template.endless = layout.get("endless", false)
		template.scattered_islands = template.endless and layout.get("scattered_islands", true)
		var generated := IslandGenerator.generate_data(template, seed_generator.randi())
		if generated != null:
			world = LevelLayout.instantiate_world(generated, null, template.endless)
		if world == null:
			world = template
		else:
			template.free()
	if world == null:
		world = LevelLayout.DEFAULT_WORLD.instantiate()
	if world.chapter_rules is ZeroChapterRules:
		chapter = zero_chapter
		zero_chapter.skip_lessons = payload.get("skip_lessons", false)
		zero_chapter.delivery_started.connect(_dismiss_visible_nest_popup)
		zero_chapter.camera_follow_requested.connect(func(actor: Node2D): _follow_actor = actor)
	else:
		zero_chapter.set_process(false)
	_chapter_active = world.chapter_rules != null and (_tutorial_start or not _chapter_checkpoint.is_empty())
	if world.chapter_rules is HonourPrologueRules:
		chapter = prologue
	else:
		prologue.set_process(false)
	world.waves.enabled = waves or _chapter_active
	if chapter == prologue:
		world.waves.enabled = false
		world.match_controller.countdown_enabled = false
	if world.campaign_island != null:
		world.waves.enabled = world.campaign_island.hostile
		world.match_controller.countdown_enabled = world.campaign_island.timed
	world.endless = layout.get("endless", false)
	if world.endless:
		# A legacy save keeps its countdown until the player leaves this map.
		world.match_controller.countdown_enabled = layout.get("queen_timer", false)
		if layout.get("queen_tribute", false):
			if not world.match_controller.configure_tribute(world.voyage_rules, world.day_night_cycle):
				world.free()
				world = null
				_snapshot_applied = false
				return
			world.day_night_cycle.day_started.connect(_remember_tribute_morning)
	world.name = "World"
	world.auto_start = false
	if _chapter_active:
		world.opening_order = world.chapter_rules.opening_order
	add_child(world)
	if _tutorial_start and world.chapter_rules is ZeroChapterRules and world.voyage != null:
		world.voyage.authored = true
	move_child(world, 0)
	world.match_controller.completed.connect(_on_completed)
	var map_bounds := world.map_bounds()
	camera.bounds = map_bounds
	camera.position = camera.bounds.get_center() + initial_camera_offset
	if world.scattered_islands and world.logistics.main_nest != null:
		camera.position = world.logistics.main_nest.global_position + initial_camera_offset
	if chapter == prologue:
		camera.set_level((world.chapter_rules as HonourPrologueRules).initial_zoom_level)
	if world.campaign_island != null and world.logistics.main_nest != null:
		camera.set_level(world.campaign_island.initial_zoom_level)
		camera.position = world.logistics.main_nest.global_position + initial_camera_offset
	camera.make_current()
	navigation_overlay.configure(world)
	selection.map = world.map
	hud.configure(world, navigation_overlay, camera)
	hud.set_countdown_visible(world.match_controller.countdown_enabled)
	if _chapter_active:
		chapter.configure(world, story)
		chapter.focus_requested.connect(_focus_chapter_cell)
		chapter.checkpoint_requested.connect(_save_chapter_checkpoint)
		chapter.presentation_changed.connect(_refresh_chapter_ui)
		story.modal_changed.connect(_on_story_modal_changed)
		story.cue_reached.connect(_on_story_cue_reached)
		_refresh_chapter_ui()
	if world.voyage != null and snapshot.is_empty():
		if payload is Dictionary and payload.has("journey"): world.voyage.apply(payload.journey)
	if payload is Dictionary and payload.has("snapshot"):
		_snapshot_applied = SessionSave.apply(world, payload.snapshot)
	_day_night_lighting.configure(world)
	campaign_panel.configure(world)
	campaign_panel.save_requested.connect(save_game)
	campaign_panel.travel_requested.connect(_travel)
	if world.campaign_island != null:
		island_objectives.configure(world.campaign_island)
		island_objectives.ship_requested.connect(_open_nest_popup)
		island_objectives.focus_requested.connect(func(point: Vector2): _focus_chapter_cell(world.route_service.world_to_cell(point)))
	hud.nest_selected.connect(camera.focus_nest)
	hud.settings_requested.connect(_open_settings)
	hud.navigation_requested.connect(_toggle_navigation)
	hud.construction_requested.connect(_on_construction_requested)
	hud.construction_hovered.connect(_hover_build_catalog)
	hud.order_requested.connect(_begin_royal_order)
	hud.tribute_orders_requested.connect(_open_tribute_orders)
	hud.upgrade_construction_requested.connect(_begin_upgrade_construction)
	hud.section_requested.connect(_select_section)
	hud.construction_bounds_changed.connect(_update_construction_dock)
	hud.pause_requested.connect(PauseController.toggle_manual)
	hud.speed_requested.connect(_set_simulation_speed)
	story.modal_changed.connect(_apply_dialogue_speed)
	hud.zoom_in_requested.connect(func(): camera.set_level(camera.level + 1))
	hud.zoom_out_requested.connect(func(): camera.set_level(camera.level - 1))
	camera.zoom_changed.connect(hud.set_zoom)
	var definitions: FirstChapterRules = world.chapter_rules if _chapter_active else load("res://visual_novel/chapters/first/first_chapter_rules.tres")
	var characters := definitions.characters
	if not _chapter_active and story.dialogue_resource == null:
		story.dialogue_resource = definitions.dialogue
	var topic_filter := chapter.topic_available if _chapter_active else Callable()
	if world.campaign_island != null:
		var campaign_rules := load("res://visual_novel/chapters/zero/zero_chapter_rules.tres") as FirstChapterRules
		characters = campaign_rules.characters
		story.dialogue_resource = world.campaign_island.dialogue
		story.modal_changed.connect(_on_story_modal_changed)
		topic_filter = _campaign_topic_available
		if world.campaign_island.finale != null:
			world.campaign_island.finale.revelation_requested.connect(story.play.bind("revelation"))
	elif world.endless and not _chapter_active:
		characters = characters.duplicate()
		characters.append(preload("res://visual_novel/portraits/military/military.tres"))
	story.characters = characters
	conversations.configure(characters, topic_filter)
	conversations.character_selected.connect(_talk_character)
	if _chapter_active:
		camera.zoom_changed.connect(chapter.camera_zoomed)
		camera.panned_by_player.connect(chapter.camera_panned)

func on_focus() -> void:
	if not _snapshot_applied:
		push_warning("Cannot apply a game snapshot; returning to the main menu.")
		Router.goto(&"main_menu")
		return
	_active = true
	world.start()
	if world.match_controller.tribute_enabled and is_zero_approx(world.day_night_cycle.capture_time()):
		_remember_tribute_morning(world.day_night_cycle.day_number)
	if world.campaign_island != null:
		island_objectives.refresh()
		if world.campaign_island.won:
			_show_result(MatchSummary.capture(true, &"queen_defeated", world.match_controller.time_remaining, world.inventory))
			return
	if _chapter_active:
		chapter.start(_chapter_checkpoint)
	if payload is Dictionary and not payload.has("snapshot") and (payload.has("journey") or payload.get("save_on_start", false)):
		if world.campaign_island != null:
			SessionSave.write(world, SessionSave.island_checkpoint_path(_save_path, world.campaign_island.number))
		var error := save_game()
		if error != OK:
			push_warning("Could not save session: %s" % error_string(error))
	_remember_played()
	if world.campaign_island != null and not world.campaign_island.introduction_seen and world.match_controller.is_active():
		world.campaign_island.introduction_seen = true
		story.play("island_%d" % world.campaign_island.number)
	if debug_show_result:
		_on_completed(MatchSummary.capture(true, &"target_reached", debug_result_time_left, world.inventory))

func on_blur() -> void:
	story.finish()
	Engine.time_scale = 1.0
	_close_nest_popup()
	_remember_played()
	_active = false
	if world != null:
		world.stop()
	selection.clear()

func _remember_played() -> void:
	if not _active:
		return
	# A missed payment is terminal and cannot be loaded as a playable morning.
	if world.match_controller.tribute_enabled and world.day_night_cycle.day_number >= world.match_controller.tribute_due_day:
		return
	var error := SessionSave.remember_played(world)
	if error != OK:
		push_warning("Could not remember the last played island: %s" % error_string(error))

func _set_simulation_speed(multiplier: float) -> void:
	if story.is_modal:
		_speed_after_dialogue = multiplier
	else:
		Engine.time_scale = multiplier

func _apply_dialogue_speed(modal: bool) -> void:
	if modal:
		_speed_after_dialogue = Engine.time_scale
		Engine.time_scale = 1.0
	else:
		Engine.time_scale = _speed_after_dialogue

func _on_completed(summary: MatchSummary) -> void:
	if not _active or Router.is_navigating():
		return
	selection.clear()
	if summary.reason == &"unpaid_tribute" and not _tribute_morning.is_empty():
		summary.retry_day = _tribute_morning.day_number
	island_objectives.hide()
	story.finish()
	if world.voyage != null and world.voyage.departed: return
	if summary.reason == &"queen_defeated":
		var error := save_game()
		if error != OK:
			push_warning("Could not save campaign victory: %s" % error_string(error))
		story.scene_finished.connect(_show_result.bind(summary), CONNECT_ONE_SHOT)
		story.play("epilogue_assault" if world.campaign_island.finale.route == CampaignFinale.RouteKind.ASSAULT else "epilogue_plot")
		return
	_show_result(summary)

func _show_result(summary: MatchSummary) -> void:
	if world.campaign_island != null:
		summary.campaign_island = world.campaign_island.number
	if Router.push_overlay(&"match_result", summary) != null:
		PauseController.acquire(&"result")

func _input(event: InputEvent) -> void:
	if not _active or Router.is_navigating():
		return
	if event is InputEventMouseMotion: _pointer = event.position
	if story.is_modal or is_instance_valid(_follow_actor):
		camera.dragging = false
		return
	var top: MenuBase = Router.top_overlay()
	if top != null or _building_active():
		camera.dragging = false
	if top == null and not _building_active() and event.is_action_pressed(&"ui_cancel") and _dismiss_visible_nest_popup():
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
		if event.pressed:
			_camera_moved = false
		elif camera.dragging:
			camera.dragging = false
			if event.button_index == MOUSE_BUTTON_LEFT and not _camera_moved:
				_click_cell(_cell_at(event.position))
			get_viewport().set_input_as_handled()
			return
	if event is InputEventMouseMotion and camera.dragging:
		_camera_moved = _camera_moved or not event.relative.is_zero_approx()
		camera.pan(event.relative)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed(&"toggle_navigation") and _navigation_available():
		_toggle_navigation()
		get_viewport().set_input_as_handled()
		return
	if top == null and event is InputEventKey and event.physical_keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		get_viewport().set_input_as_handled()
		return

func _unhandled_input(event: InputEvent) -> void:
	if not _active or Router.is_navigating() or story.is_modal or is_instance_valid(_follow_actor): return
	var top: MenuBase = Router.top_overlay()
	if top == null and event.is_action_pressed(&"ui_cancel") and not _building_active() and not campaign_panel.visible:
		if navigation_overlay.mode != NavigationOverlay.Mode.HIDDEN:
			navigation_overlay.set_mode(NavigationOverlay.Mode.HIDDEN)
			hud.set_navigation_mode(navigation_overlay.mode)
			if _chapter_active:
				chapter.navigation_changed(navigation_overlay.mode)
		else:
			_open_settings()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and (top is PauseMenu or (top == null and not _building_active())):
		if event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
			_inspect_secondary_cell(_cell_at(event.position))
			get_viewport().set_input_as_handled()
			return
		if not event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_click_cell(_cell_at(event.position))
			get_viewport().set_input_as_handled()
			return
	if top == null:
		for section: StringName in [&"build", &"colony", &"tasks"]:
			if event.is_action_pressed("open_" + section) and (not _chapter_active or chapter.shows_control(section)):
				_select_section(section)
				get_viewport().set_input_as_handled()
				return

func _process(_delta: float) -> void:
	if camera == null:
		return
	var top: MenuBase = Router.top_overlay()
	if is_instance_valid(_follow_actor):
		camera.global_position = _follow_actor.global_position
		camera.force_update_scroll()
	var details_open := is_instance_valid(_construction) and _construction.is_showing_details()
	story.set_covered(top != null or campaign_panel.visible or (not story.is_modal and (is_instance_valid(nest_popup) or details_open)))
	var can_use_map: bool = top == null and not story.is_modal and not campaign_panel.visible
	if world.campaign_island != null:
		island_objectives.visible = can_use_map and world.match_controller.is_active() \
			and _section == &"" and not hud.colony_summary.is_expanded() and not is_instance_valid(nest_popup)
	if is_instance_valid(_construction):
		_construction.visible = can_use_map and (_section != &"talk" or _construction.is_picker_open())
	hud.set_construction_controls_visible(_building_active())
	hud.set_saved_plan_size(_construction.draft.size() if can_use_map and is_instance_valid(_construction) and not _construction.is_editing() else 0)
	conversations.visible = can_use_map and _section == &"talk"
	conversations.dock_above(hud.bottom_bar_height())
	camera.enabled_input = can_use_map and not _building_active() and not is_instance_valid(_follow_actor)
	if is_instance_valid(nest_popup):
		nest_popup.visible = (top == null or top is PauseMenu) and not story.is_modal and not campaign_panel.visible
		_refresh_ship_departure()
		if _chapter_active and chapter == zero_chapter:
			nest_popup.set_lesson_hint(story.lesson_hint())
		$PopupLayer.layer = 8
	hud.lock_zoom(top != null or story.is_modal)
	hud.highlight_control(chapter.highlighted_control() if _chapter_active and not story.is_modal else &"")
	var guides: Array[Vector2i] = []
	if _chapter_active:
		guides = chapter.guide_cells()
	if _chapter_active and (chapter != prologue or not guides.is_empty()):
		if can_use_map:
			var map_area := world.map.get_used_rect()
			var visible_guides: Array[Vector2i] = []
			visible_guides.assign(guides.filter(func(cell: Vector2i): return map_area.has_point(cell)))
			selection.show_guides(visible_guides)
		elif selection.selected:
			selection.clear()
	elif navigation_overlay.mode == NavigationOverlay.Mode.PRIORITY and _navigation_available():
		if not selection.selected or selection.cell != navigation_overlay.origin: selection.select(navigation_overlay.origin)
	elif navigation_overlay.mode == NavigationOverlay.Mode.REACH and navigation_overlay.reach_origin != TileGrid.NO_CELL and _navigation_available():
		if not selection.selected or selection.cell != navigation_overlay.reach_origin: selection.select(navigation_overlay.reach_origin)
	elif _navigation_available() and hud.navigation_panel.inspected_cell != null:
		var cell: Vector2i = hud.navigation_panel.inspected_cell
		if not selection.selected or selection.cell != cell: selection.select(cell)
	elif selection.selected: selection.clear()
	var hovered_control: Control = get_viewport().gui_get_hovered_control()
	var panel: NavigationPanel = hud.navigation_panel
	var pointer_on_map := hovered_control == null and get_viewport_rect().has_point(_pointer)
	panel.building_hover_active = _active and can_use_map and pointer_on_map and not camera.dragging \
		and not Router.is_navigating() and not is_instance_valid(_follow_actor)
	if hovered_control == null or (hovered_control != panel and not panel.is_ancestor_of(hovered_control)):
		navigation_overlay.hover_active = _navigation_available() and pointer_on_map
		if panel.building_hover_active or navigation_overlay.hover_active or not panel.is_visible_in_tree():
			navigation_overlay.hovered = _cell_at(_pointer)

func _refresh_chapter_ui() -> void:
	hud.set_tutorial_controls(chapter)
	if (chapter is ZeroChapter or chapter == prologue) and hud.task_panel != null:
		hud.task_panel.set_order_filter(chapter.allows_order)
	_close_nest_popup()
	hud.navigation_panel.inspect_cell(null)
	hud.set_countdown_visible(chapter.countdown_visible())
	hud.set_economy_visible(true)
	hud.get_node("%WaveTimer").hide()
	if chapter == prologue and prologue.keeps_construction_draft() and is_instance_valid(_construction):
		if _construction.draft.size() > 0:
			return
	if is_instance_valid(_construction):
		_close_construction_panel(_construction)
	hud.set_section(&"")
	_section = &""

func _frame_lesson_sites() -> void:
	if not _chapter_active:
		return
	# Wait for the HUD to reserve the plan bar before measuring the catalog.
	await get_tree().process_frame
	if not is_instance_valid(_construction) or not _construction.is_editing():
		return
	var sites := chapter.guide_cells()
	if not sites.is_empty():
		_focus_chapter_cell(sites.front(), true)

func _focus_chapter_cell(cell: Vector2i, frame_guides := false) -> void:
	# Let native containers settle before choosing a clear map point between windows.
	await get_tree().process_frame
	var viewport_size := get_viewport_rect().size
	camera.clear_nest_focus()
	var preferred := viewport_size * chapter.rules.camera_focus_ratio if _chapter_active else viewport_size * 0.5
	var bounds := _construction_obstacles()
	if is_instance_valid(_construction):
		bounds.append_array(_construction.visible_bounds())
	var clearance: float = world.route_service.cell_size() * camera.zoom.x * 0.5
	var view := Rect2(Vector2.ZERO, viewport_size).grow(-clearance)
	var origin := world.route_service.cell_to_world(cell)
	var offsets: Array[Vector2] = [Vector2.ZERO]
	if frame_guides:
		for guide in chapter.guide_cells():
			if guide != cell:
				offsets.append((world.route_service.cell_to_world(guide) - origin) * camera.zoom)
	var xs: Array[float] = [preferred.x, viewport_size.x * 0.5]
	var ys: Array[float] = [preferred.y, viewport_size.y * 0.5]
	for obstacle in bounds:
		for offset in offsets:
			xs.append(obstacle.position.x - clearance - offset.x)
			xs.append(obstacle.end.x + clearance - offset.x)
			ys.append(obstacle.position.y - clearance - offset.y)
	var target := preferred
	var closest := INF
	var visible_before := 0
	var most_visible := 0
	if frame_guides:
		var current := world.map.get_canvas_transform() * origin
		visible_before = _visible_focus_points(current, offsets, view, bounds, clearance)
		if visible_before == offsets.size():
			return
	for x in xs:
		for y in ys:
			var candidate := Vector2(x, y).round()
			var visible := _visible_focus_points(candidate, offsets, view, bounds, clearance)
			if visible == 0:
				continue
			var distance := candidate.distance_squared_to(preferred)
			if visible > most_visible or (visible == most_visible and distance < closest):
				most_visible = visible
				closest = distance
				target = candidate
	# Keep the current framing if moving would expose no extra placement sites.
	if visible_before > 0 and most_visible <= visible_before:
		return
	camera.position = origin + (viewport_size * 0.5 - target) / camera.zoom
	camera.force_update_scroll()

func _visible_focus_points(target: Vector2, offsets: Array[Vector2], view: Rect2, bounds: Array[Rect2], clearance: float) -> int:
	var visible := 0
	for offset in offsets:
		var point := target + offset
		if view.has_point(point) and not bounds.any(func(rect: Rect2) -> bool: return rect.grow(clearance * 0.5).has_point(point)):
			visible += 1
	return visible

func _talk_character(character: StoryCharacter) -> void:
	if story.is_modal or Router.has_overlay():
		return
	conversations.hide()
	_section = &""
	hud.set_section(&"")
	if _chapter_active:
		chapter.talk(character)
	elif world.campaign_island != null:
		var default_cue := StringName("%s_topic" % str(character.id).to_lower())
		story.play(str(world.campaign_island.conversation_cues.get(character.id, default_cue)))
	else:
		story.play(str(character.topic))

func _campaign_topic_available(character: StoryCharacter) -> bool:
	if character.id == &"Spider":
		return world.campaign_island.finale != null and world.campaign_island.finale.revealed
	if character.id == &"Military":
		return world.campaign_island.finale != null
	return character.id in [&"Queen", &"Courier", &"Worker"]

func _on_story_modal_changed(modal: bool) -> void:
	if modal:
		hud.navigation_panel.inspect_cell(null)
		_close_nest_popup()
		camera.dragging = false
		camera.enabled_input = false
		if is_instance_valid(_construction):
			_construction.hide()
		if is_instance_valid(nest_popup):
			nest_popup.hide()
	else:
		hud.set_colony_preview(false)

func _on_story_cue_reached(cue: StringName) -> void:
	if cue == &"show_colony":
		hud.set_colony_preview(true)

func _travel(layout: Dictionary) -> void:
	layout["save_path"] = _save_path
	Router.goto(&"match", layout)

func _checkpoint_path() -> String:
	return SessionSave.checkpoint_path(_save_path)

func _save_chapter_checkpoint(path: String) -> void:
	save_game(_checkpoint_path() if path == FirstChapter.CHECKPOINT else "")

func save_game(path := "") -> Error:
	return SessionSave.write(world, _save_path if path.is_empty() else path, {}, path.is_empty() and world.voyage != null)

func _remember_tribute_morning(day: int) -> void:
	if not world.match_controller.is_active():
		return
	_tribute_morning = {}
	if day + 1 == world.match_controller.tribute_due_day:
		var snapshot := SessionSave.capture(world)
		if SessionSave.is_valid_snapshot(snapshot, world):
			_tribute_morning = snapshot.duplicate(true)

func retry_game() -> void:
	var saved := SessionSave.read(_checkpoint_path()) if _chapter_active else {}
	if not _tribute_morning.is_empty() and world.match_controller.tribute_due_day == world.day_night_cycle.day_number:
		saved = _tribute_morning
	if world.campaign_island != null:
		saved = SessionSave.read(SessionSave.island_checkpoint_path(_save_path, world.campaign_island.number))
		if not saved.is_empty() and SessionSave.island_number(saved) != world.campaign_island.number:
			saved = {}
	if not saved.is_empty():
		var layout: Dictionary = saved.layout.duplicate()
		layout["snapshot"] = saved
		layout["save_path"] = _save_path
		Router.goto(&"match", layout)
	else:
		Router.restart_current()

func _cell_at(point: Vector2) -> Vector2i:
	var map: TileMapLayer = world.map
	return map.local_to_map(map.get_global_transform_with_canvas().affine_inverse() * point)

func _click_cell(cell: Vector2i) -> void:
	if chapter == zero_chapter and zero_chapter.try_repair(cell):
		return
	var gate := world.registry.at(cell) as Gate
	if gate == null or not gate.colony_owned or Router.has_overlay() or campaign_panel.visible:
		_inspect_building(cell)
		return
	if gate.is_open() and world.combat != null:
		var footprint := gate.footprint()
		for spider in world.combat.spiders:
			if footprint.has(world.route_service.world_to_cell(spider.global_position)):
				story.flash_warning("ui.defense.gate_blocked")
				return
	if world.build_controller.toggle_gate(gate):
		AppSettings.play_click()
	else:
		story.flash_warning("ui.defense.gate_blocked")

func _inspect_building(cell: Vector2i) -> void:
	if _chapter_active and not chapter.nest_available():
		story.flash_warning("ui.chapter.nest_secret")
		return
	var building: Building = world.registry.at(cell)
	hud.navigation_panel.inspect_cell(cell)
	if (building is Warehouse or building is Canteen) and world.logistics.owns(building):
		camera.dragging = false
		if Router.top_overlay() == null:
			_open_nest_popup(building)

func _open_nest_popup(building: Building) -> void:
	camera.clear_nest_focus()
	_close_nest_popup()
	var popup: NestMenu = NEST_POPUP.instantiate()
	popup.payload = {"world": world, "building": building}
	popup.close_requested.connect(func(_menu: MenuBase): _dismiss_visible_nest_popup())
	popup.departure_requested.connect(_depart_on_ship.bind(building as CargoShip))
	nest_popup = popup
	$PopupLayer/NestPopups.add_child(popup)
	_refresh_ship_departure()

func _refresh_ship_departure() -> void:
	if not is_instance_valid(nest_popup.ship):
		return
	if _chapter_active:
		var ready_to_board := chapter.can_evacuate()
		nest_popup.set_departure("ui.chapter.evacuate", ready_to_board, "" if ready_to_board else chapter.ship_unavailable_hint())
	elif world.campaign_island != null:
		var ready_to_sail := world.voyage.can_depart(nest_popup.ship)
		var hint := "" if ready_to_sail else world.campaign_island.departure_hint(nest_popup.ship)
		var message := tr(hint) if not hint.is_empty() else ""
		if not ready_to_sail and not nest_popup.ship.requirements.is_empty():
			message = island_objectives.loading_status(nest_popup.ship)
		nest_popup.set_lesson_hint(message)
		nest_popup.set_departure("ui.ship.depart", ready_to_sail, hint)
	elif world.endless and world.voyage != null:
		nest_popup.set_departure("ui.ship.depart", world.voyage.can_depart(nest_popup.ship), "ui.ship.loading")

func _depart_on_ship(ship: CargoShip) -> void:
	if _chapter_active and chapter.can_evacuate():
		_dismiss_visible_nest_popup()
		chapter.evacuate()
	elif world.voyage != null and world.voyage.can_depart(ship):
		_dismiss_visible_nest_popup()
		world.voyage.depart(ship)

func _dismiss_visible_nest_popup() -> bool:
	if not is_instance_valid(nest_popup) or not nest_popup.is_visible_in_tree():
		return false
	_close_nest_popup()
	hud.navigation_panel.inspect_cell(null)
	return true

func _close_nest_popup() -> void:
	if is_instance_valid(nest_popup):
		nest_popup.hide()
		nest_popup.queue_free()
	nest_popup = null

func _inspect_secondary_cell(cell: Vector2i) -> void:
	if navigation_overlay.mode == NavigationOverlay.Mode.REACH:
		var house := world.registry.at(cell) as House
		if house != null:
			navigation_overlay.select_reach_home(house)
			hud.navigation_panel.inspect_cell(null)
		return
	if navigation_overlay.mode == NavigationOverlay.Mode.PRIORITY:
		navigation_overlay.select_origin(cell)
	_inspect_building(cell)

func _open_settings() -> void:
	if story.is_modal or campaign_panel.visible or Router.has_overlay():
		return
	hud.navigation_panel.inspect_cell(null)
	selection.clear()
	if Router.push_overlay(&"pause") != null:
		PauseController.acquire(&"menu")

func _open_tribute_orders() -> void:
	if _section != &"tasks":
		_select_section(&"tasks")
	if _section == &"tasks" and hud.task_panel != null:
		hud.task_panel.show_basic_orders()

func _select_section(section: StringName) -> void:
	if story.is_modal or Router.has_overlay() or campaign_panel.visible:
		return
	if _chapter_active and not chapter.allows_section(section):
		hud.set_section(_section)
		chapter.reprimand()
		return
	if section == &"build":
		if not is_instance_valid(_construction):
			_create_construction_panel()
		_activate_build_catalog()
		_construction.show_catalog(_last_build_category, chapter.preferred_option() if _chapter_active else &"")
		_frame_lesson_sites()
		return
	var already_open := _section == section
	_section = &"" if already_open else section
	if _section in [&"build", &"tasks"]:
		hud.navigation_panel.inspect_cell(null)
	hud.set_section(_section)
	if is_instance_valid(_construction):
		_construction.suspend_editing()
		hud.set_task_selection(null)

func _hover_build_catalog() -> void:
	if not _active or Router.is_navigating() or story.is_modal or Router.has_overlay() or campaign_panel.visible or is_instance_valid(_follow_actor):
		return
	if _chapter_active and not chapter.allows_section(&"build"):
		return
	if not is_instance_valid(_construction):
		_create_construction_panel()
	_construction.toggle_picker()

func _on_construction_requested() -> void:
	if _chapter_active and chapter == zero_chapter and not _building_active():
		_select_section(&"build")
		return
	_dismiss_build_catalog()

func _dismiss_build_catalog() -> void:
	if story.is_modal or Router.has_overlay() or campaign_panel.visible:
		return
	if is_instance_valid(_construction):
		if _construction.draft.size() == 0:
			_close_construction_panel(_construction)
		else:
			_construction.suspend_editing()
	if _section in [&"build", &"tasks"]:
		_section = &""
	hud.set_section(_section)
	hud.set_construction_controls_visible(false)
	camera.enabled_input = not is_instance_valid(_follow_actor)

func _activate_build_catalog() -> void:
	_section = &"build"
	hud.navigation_panel.inspect_cell(null)
	hud.set_section(_section)
	camera.dragging = false
	camera.enabled_input = false
	selection.clear()

func _create_construction_panel() -> void:
	var context := ConstructionContext.new()
	context.controller = world.build_controller
	if world.tasks != null and world.uses_tribute_ladder() and world.tasks.presents_orders():
		context.tasks = world.tasks
	context.art = world.art
	context.camera = camera
	context.preview_mount = world.preview_mount
	context.catalog_button = hud.controls[&"build"]
	context.undo_button = hud.construction_undo_button()
	context.apply_button = hud.construction_apply_button()
	context.pan_button = hud.construction_pan_button()
	context.obstacles = _construction_obstacles
	if hud.task_panel != null:
		context.task_bounds = hud.task_panel.visible_bounds
	if _chapter_active:
		context.allow_tool = chapter.allows_tool
		context.demolition_unlocked = chapter.demolition_unlocked()
	_construction = CONSTRUCTION_PANEL.instantiate()
	_construction.payload = context
	_construction.map_inspection_requested.connect(_inspect_secondary_cell)
	_construction.catalog_chosen.connect(_activate_build_catalog)
	_construction.category_chosen.connect(func(category: String): _last_build_category = category)
	_construction.pan_mode_changed.connect(hud.set_task_pan_mode)
	if _chapter_active:
		_construction.restricted_action.connect(chapter.reprimand)
	if _chapter_active and chapter == prologue:
		_construction.demolition_rejected.connect(prologue.demolition_rejected)
	_construction.placement_drafted.connect(story.clear_reprimand)
	_construction.draft_pricing_changed.connect(hud.set_draft_prices)
	_construction.suspend_requested.connect(_dismiss_build_catalog)
	_construction.close_requested.connect(_close_construction_panel)
	$ConstructionLayer.add_child(_construction)
	_update_construction_dock()

func _begin_upgrade_construction(option: BuildOption) -> void:
	if story.is_modal or Router.has_overlay() or campaign_panel.visible:
		return
	if _chapter_active and not chapter.allows_section(&"build"):
		chapter.reprimand()
		return
	if not is_instance_valid(_construction):
		_create_construction_panel()
	_activate_build_catalog()
	_construction.show_catalog(_last_build_category, option.id, true)

func _begin_royal_order(task_id: StringName, variant_id: StringName) -> void:
	if story.is_modal:
		return
	if _chapter_active and not chapter.allows_order(task_id, variant_id):
		chapter.reprimand()
		return
	var order := world.tasks.start_order(task_id, variant_id)
	if order == null:
		return
	if not is_instance_valid(_construction):
		_create_construction_panel()
	_section = &"tasks"
	hud.set_section(_section)
	_construction.select_order(order)
	hud.set_task_selection(order)
	_frame_lesson_sites()
	camera.dragging = false
	camera.enabled_input = false
	selection.clear()

func _close_construction_panel(menu: MenuBase) -> void:
	if menu != _construction:
		return
	_construction.hide()
	_construction.detach_toolbar()
	_construction.queue_free()
	_construction = null
	hud.set_draft_prices({})
	hud.set_task_selection(null)
	hud.set_task_pan_mode(false)
	if _section != &"tasks":
		_section = &""
	hud.set_section(_section)

func _building_active() -> bool:
	return is_instance_valid(_construction) and _construction.visible and _construction.is_editing()

func _update_construction_dock() -> void:
	if is_instance_valid(_construction):
		_construction.dock_between(hud.bottom_bar_height(), hud.colony_panel_bottom())

func _construction_obstacles() -> Array[Rect2]:
	var obstacles: Array[Rect2] = hud.build_obstacles()
	if island_objectives.is_visible_in_tree():
		obstacles.append(island_objectives.get_global_rect())
	if conversations.is_visible_in_tree():
		obstacles.append(conversations.panel_bounds())
	var hint_bounds := story.hint_bounds()
	if hint_bounds.has_area():
		obstacles.append(hint_bounds)
	if is_instance_valid(nest_popup) and nest_popup.is_visible_in_tree():
		obstacles.append(nest_popup.panel_bounds())
	return obstacles

func _navigation_available() -> bool:
	var top: MenuBase = Router.top_overlay()
	return _active and not story.is_modal and not Router.is_navigating() and (top == null or top is PauseMenu) and (not _chapter_active or chapter.shows_control(&"routes"))

func _toggle_navigation() -> void:
	if not _navigation_available(): return
	if _chapter_active and not chapter.economy_visible():
		hud.set_navigation_mode(navigation_overlay.mode)
		chapter.reprimand()
		return
	navigation_overlay.cycle()
	if _chapter_active:
		chapter.navigation_changed(navigation_overlay.mode)
	hud.set_navigation_mode(navigation_overlay.mode)
	if Router.has_overlay(): return
	var messages: Array[String] = [
		tr("ui.nav.hidden"),
		tr("ui.nav.entry_help") % navigation_overlay.reference_speed,
		tr("ui.nav.routes_help"),
		tr("ui.nav.reach_help"),
		tr("ui.nav.zones"),
	]
	hud.toast(messages[navigation_overlay.mode])
