@tool
class_name SkillTreeView
extends Control

## External state providers handle purchase requests through this signal.
signal skill_pressed(id: StringName)
## Allows the game to present an authored button using its own card scene.
signal button_display_requested(button: Button, skill: SkillDefinition, state: SkillManager.SkillState)

const DEFAULT_ICON = preload("res://addons/skill_tree/skill_icon.tscn")
const DEFAULT_THEME = preload("res://addons/skill_tree/skill_tree_theme.tres")

## Assign the same resource here and on the manager to preview the tree in 2D.
@export var definition: SkillTreeDefinition:
	set(value):
		definition = value
		if is_node_ready():
			_refresh_view.call_deferred()

@export var skill_icon_scene: PackedScene = DEFAULT_ICON:
	set(value):
		skill_icon_scene = value
		if is_node_ready():
			_remount_icons.call_deferred()

## New slots use this scene when assigned. Its root must be a SkillSlot.
@export var slot_scene: PackedScene
## Size of new slots when no slot scene is assigned.
@export var default_slot_size := Vector2(72, 72)
@export var slot_spacing := Vector2(43, 46)
@export var layout_margin := Vector2(36, 34)
@export_tool_button("Update Layout") var _layout_button = sync_layout

var _manager: SkillManager
var _state_provider: Callable
var _display_definition: SkillTreeDefinition
var _slots: Dictionary[StringName, SkillSlot] = {}
var _icons: Dictionary[StringName, Button] = {}


func _ready() -> void:
	theme_changed.connect(queue_redraw)
	_refresh_view()


func bind(manager: SkillManager) -> void:
	if is_instance_valid(_manager) and _manager.state_changed.is_connected(_refresh_view):
		_manager.state_changed.disconnect(_refresh_view)
	_manager = manager
	_state_provider = Callable()
	if is_instance_valid(_manager):
		_manager.state_changed.connect(_refresh_view)
	if is_node_ready():
		_refresh_view()


## The provider accepts a skill ID and returns a SkillManager.SkillState.
## Call refresh when external state changes.
func bind_state_provider(provider: Callable) -> void:
	bind(null)
	_state_provider = provider
	refresh()

## Shows a definition derived from another resource without saving a scene override.
func show_definition(source: SkillTreeDefinition) -> void:
	_display_definition = source
	refresh()

func refresh() -> void:
	if is_node_ready():
		_refresh_view()

func get_skill_icon(id: StringName) -> Button:
	return _icons.get(id) as Button

func _get_minimum_size() -> Vector2:
	var extent := Vector2.ZERO
	for slot: SkillSlot in _slots.values():
		if is_instance_valid(slot) and slot.visible:
			extent = extent.max(slot.position + slot.size)
	return extent + layout_margin

## Synchronizes editable scene children. Existing slots keep their positions.
func sync_layout() -> bool:
	var current := _current_definition()
	if current == null:
		push_warning("Assign a SkillTreeDefinition before updating the layout.")
		return false
	var errors := current.validate()
	if not errors.is_empty():
		push_warning("\n".join(errors))
		return false

	var kept: Dictionary[StringName, SkillSlot] = {}
	var removed: Array[SkillSlot] = []
	var occupied: Array[Rect2] = []
	for child in get_children():
		if child is SkillSlot:
			if current.get_skill(child.skill_id) == null or kept.has(child.skill_id):
				removed.append(child)
			else:
				kept[child.skill_id] = child
				occupied.append(Rect2(child.position, child.size))

	var added: Array[SkillSlot] = []
	var depths := current.get_depths()
	for skill in current.skills:
		if kept.has(skill.id):
			continue
		var slot := _new_slot()
		if slot == null:
			return false
		slot.name = "Slot_" + String(skill.id).validate_node_name()
		slot.skill_id = skill.id
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.position = _find_open_position(depths[skill.id], slot.size, occupied)
		occupied.append(Rect2(slot.position, slot.size))
		added.append(slot)

	if added.is_empty() and removed.is_empty():
		_refresh_view()
	elif Engine.is_editor_hint():
		_record_layout_change(added, removed)
	else:
		for slot in removed:
			remove_child(slot)
			slot.queue_free()
		for slot in added:
			_attach_slot(slot, owner if owner != null else self)
		_refresh_view()
	return true


func _new_slot() -> SkillSlot:
	if slot_scene == null:
		var slot := SkillSlot.new()
		slot.size = default_slot_size
		return slot
	var instance := slot_scene.instantiate()
	if instance is SkillSlot:
		return instance
	if instance != null:
		instance.free()
	push_warning("The slot scene root must extend SkillSlot.")
	return null

func _find_open_position(row: int, slot_size: Vector2, occupied: Array[Rect2]) -> Vector2:
	var step := (slot_size + slot_spacing).max(Vector2.ONE)
	var candidate := layout_margin + Vector2(0, row * step.y)
	while _overlaps_slot(Rect2(candidate, slot_size), occupied):
		candidate.x += step.x
	return candidate


func _overlaps_slot(candidate: Rect2, occupied: Array[Rect2]) -> bool:
	for area in occupied:
		if candidate.intersects(area):
			return true
	return false


func _record_layout_change(added: Array[SkillSlot], removed: Array[SkillSlot]) -> void:
	var scene_root := get_tree().edited_scene_root
	# Look up the editor singleton by name so export builds can parse this script.
	var undo: Object = Engine.get_singleton(&"EditorInterface").get_editor_undo_redo()
	undo.create_action("Update skill tree layout", UndoRedo.MERGE_DISABLE, self)
	for slot in removed:
		undo.add_do_method(self, &"remove_child", slot)
		undo.add_undo_method(self, &"_attach_slot", slot, slot.owner)
		undo.add_undo_reference(slot)
	for slot in added:
		undo.add_do_method(self, &"_attach_slot", slot, scene_root)
		undo.add_undo_method(self, &"remove_child", slot)
		undo.add_do_reference(slot)
	undo.add_do_method(self, &"_refresh_view")
	undo.add_undo_method(self, &"_refresh_view")
	undo.commit_action()


func _attach_slot(slot: SkillSlot, slot_owner: Node) -> void:
	add_child(slot, true)
	slot.owner = slot_owner


func _current_definition() -> SkillTreeDefinition:
	if is_instance_valid(_manager):
		return _manager.definition
	return _display_definition if _display_definition != null else definition


func _refresh_view() -> void:
	var current := _current_definition()
	_slots.clear()
	_icons.clear()
	for child in get_children():
		if child is SkillSlot:
			_refresh_slot(child, current)
	_layout_changed()

func _layout_changed() -> void:
	update_minimum_size()
	queue_redraw()


func _refresh_slot(slot: SkillSlot, current: SkillTreeDefinition) -> void:
	var skill := current.get_skill(slot.skill_id) if current != null else null
	if skill == null or _slots.has(slot.skill_id):
		slot.hide()
		return

	var preview := Engine.is_editor_hint()
	var state := SkillManager.SkillState.AVAILABLE if preview else SkillManager.SkillState.LOCKED
	if is_instance_valid(_manager):
		state = _manager.get_skill_state(skill.id)
	elif not preview and _state_provider.is_valid():
		state = _state_provider.call(skill.id)
	slot.visible = state != SkillManager.SkillState.HIDDEN
	_slots[skill.id] = slot
	if not slot.item_rect_changed.is_connected(_layout_changed):
		slot.item_rect_changed.connect(_layout_changed)
	var icon := _get_or_mount_icon(slot)
	if icon != null:
		var handler := _on_icon_pressed.bind(slot.skill_id)
		if not preview and not icon.pressed.is_connected(handler):
			icon.pressed.connect(handler)
		_icons[skill.id] = icon
		if icon is SkillIcon:
			icon.display(skill, state, preview)
		else:
			icon.disabled = state != SkillManager.SkillState.AVAILABLE
			button_display_requested.emit(icon, skill, state)


func _get_or_mount_icon(slot: SkillSlot) -> Button:
	if slot.button != null:
		return slot.button
	for child in slot.get_children():
		if child is SkillIcon:
			return child

	var packed := skill_icon_scene if skill_icon_scene != null else DEFAULT_ICON
	var instance := packed.instantiate() if packed.can_instantiate() else null
	var icon := instance as SkillIcon
	if icon == null:
		if instance != null:
			instance.free()
		push_warning("The skill icon scene root must extend SkillIcon.")
		return null
	slot.add_child(icon)
	return icon


func _remount_icons() -> void:
	for icon in _icons.values():
		if is_instance_valid(icon) and icon.owner == null and icon.get_parent() != null:
			icon.get_parent().remove_child(icon)
			icon.queue_free()
	_refresh_view()


func _on_icon_pressed(id: StringName) -> void:
	if is_instance_valid(_manager):
		_manager.request_unlock(id)
	else:
		skill_pressed.emit(id)


func _draw() -> void:
	var panel := DEFAULT_THEME.get_stylebox(&"panel", &"SkillTreeView")
	if has_theme_stylebox(&"panel", &"SkillTreeView"):
		panel = get_theme_stylebox(&"panel", &"SkillTreeView")
	draw_style_box(panel, Rect2(Vector2.ZERO, size))

	var current := _current_definition()
	if current == null:
		return
	var color := DEFAULT_THEME.get_color(&"connection_color", &"SkillTreeView")
	if has_theme_color(&"connection_color", &"SkillTreeView"):
		color = get_theme_color(&"connection_color", &"SkillTreeView")
	var width := DEFAULT_THEME.get_constant(&"connection_width", &"SkillTreeView")
	if has_theme_constant(&"connection_width", &"SkillTreeView"):
		width = get_theme_constant(&"connection_width", &"SkillTreeView")
	for skill in current.skills:
		if skill == null:
			continue
		var target := _slots.get(skill.id) as SkillSlot
		if not is_instance_valid(target) or not target.visible:
			continue
		var groups: Array[PackedVector2Array] = []
		for parents in skill.get_parent_groups():
			groups.append(_visible_parent_centers(parents))
		var segments := _connection_segments(Rect2(target.position, target.size), groups)
		if not segments.is_empty():
			draw_multiline(segments, color, width, true)


func _visible_parent_centers(parents: PackedStringArray) -> PackedVector2Array:
	var centers := PackedVector2Array()
	for parent in parents:
		var source := _slots.get(StringName(parent)) as SkillSlot
		if is_instance_valid(source) and source.visible:
			var center := source.position + source.size / 2
			if not centers.has(center):
				centers.append(center)
	return centers


func _connection_segments(target: Rect2, groups: Array[PackedVector2Array]) -> PackedVector2Array:
	var segments := PackedVector2Array()
	for index in groups.size():
		var sources := groups[index]
		if sources.is_empty():
			continue
		# Spread alternative paths along the icon so separate trunks never share a junction.
		var spread := 0.72 * (float(index + 1) / (groups.size() + 1) - 0.5)
		segments.append_array(_group_segments(target, sources, spread))
	return segments


func _group_segments(target: Rect2, sources: PackedVector2Array, spread: float) -> PackedVector2Array:
	var average := Vector2.ZERO
	for source in sources:
		average += source
	average /= sources.size()

	var incoming := average - target.get_center()
	var axis := Vector2.DOWN if incoming.y > 0 else Vector2.UP
	if absf(incoming.x) > absf(incoming.y):
		axis = Vector2.RIGHT if incoming.x > 0 else Vector2.LEFT
	var lateral := axis.orthogonal()
	var endpoint := target.get_center() + lateral * target.size.dot(lateral.abs()) * spread
	var destination := endpoint
	var segments := PackedVector2Array()
	if sources.size() > 1:
		var half_extent := target.size.dot(axis.abs()) / 2
		var gap := absf(incoming.dot(axis)) - half_extent
		var trunk_length := clampf(gap * 0.45, 10.0, 30.0)
		destination += axis * (half_extent + trunk_length)
		segments.append(destination)
		segments.append(endpoint)
	for source in sources:
		segments.append(source)
		segments.append(destination)
	return segments
