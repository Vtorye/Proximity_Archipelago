class_name House
extends StockDepot

signal nest_role_changed

@export var base_footprint_offsets: Array[Vector2i] = [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]
@export var capacity: int = 5
@export var is_main_nest := false:
	set(value):
		if is_main_nest != value:
			is_main_nest = value
			nest_role_changed.emit()
## Population limit used only by the main nest.
@export_range(1, 1000) var main_resident_limit := 20
@export var human_scene: PackedScene
@export_range(1.0, 4.0, 0.05) var carrier_speed_multiplier := 1.5
@export_range(1, 100) var carrier_capacity := 6
var terrain_capacity_multiplier := 1.0

func footprint() -> Array[Vector2i]:
	if not is_main_nest or option is SceneBuildOption:
		return super.footprint()
	var cells: Array[Vector2i] = []
	for offset in base_footprint_offsets:
		cells.append(cell + offset)
	return cells

func display_title() -> String:
	return "ui.storage.main" if is_main_nest else "ui.storage.local"

func resident_limit() -> int:
	return floori((main_resident_limit if is_main_nest else capacity) * terrain_capacity_multiplier + 0.000001)

func _default_order(_id: String) -> Dictionary:
	var defaults: NestDefaults = NestDefaults.load_defaults()
	var maximum := defaults.stock_max_for(defaults.base_capacity if is_main_nest else storage_capacity)
	var minimum := defaults.base_min if is_main_nest else defaults.barracks_min
	return {"min": mini(minimum, maximum), "max": maximum}

func validate_definition() -> Array[String]:
	var errors: Array[String] = []
	if capacity < 1 or human_scene == null:
		errors.append("Nest needs a positive capacity and an ant scene")
	elif human_scene != null:
		var probe: Node = human_scene.instantiate()
		if not probe is AntAgent:
			errors.append("Nest resident scene must have an AntAgent root")
		probe.free()
	return errors

func _on_setup() -> bool:
	if option is NestBuildOption:
		if is_main_nest:
			main_resident_limit = option.resident_capacity
		else:
			capacity = option.resident_capacity
			storage_capacity = option.stock_capacity()
	elif option is SceneBuildOption and option.spawn_count > 0:
		capacity = option.spawn_count
	return true

func capture_storage_settings() -> Dictionary:
	var state := super.capture_storage_settings()
	state["funds_construction"] = funds_construction
	state["storage_capacity"] = storage_capacity
	return state

func restore_storage_settings(state: Dictionary) -> void:
	# Older saves omit storage settings. Keep the values from the loaded scene.
	super.restore_storage_settings(state)
	funds_construction = state.get("funds_construction", funds_construction)
	storage_capacity = state.get("storage_capacity", storage_capacity)
