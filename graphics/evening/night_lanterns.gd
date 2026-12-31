extends Node
## One mask stores ordinary building coverage in red and all light coverage in alpha.

const LANTERN_SCENE := preload("res://graphics/evening/lantern_glow.tscn")

@export_group("Light sources")
## Toggle local lighting without changing the current night palette.
@export var enabled := true:
	set(value):
		enabled = value
		if is_node_ready():
			_lights.visible = enabled
			_mask.render_target_update_mode = SubViewport.UPDATE_ONCE
## The default covers the half-diagonal of a 2×2 or 3×1 gap between lights.
## Zero disables this class of light.
@export_range(0.0, 12.0, 0.05, "suffix:tiles") var building_radius := 1.6
@export_range(0.0, 12.0, 0.05, "suffix:tiles") var nest_radius := 1.65
@export_group("Ground")
@export_color_no_alpha var building_color := Color("#ffae58")
## Towers illuminate their firing range beneath the brighter building lights.
@export_color_no_alpha var tower_color := Color("#4775ff")
@export_range(0, 100, 1, "suffix:%") var building_opacity := 32
@export_color_no_alpha var outline_color := Color("#4c2b1d")
## Inner stroke, with a one-pixel minimum at overview zoom.
@export_range(0.0, 0.25, 0.005, "suffix:tiles") var outline_width := 0.055
@export_group("Objects")
## How much of the warm daytime palette to recover inside the light at full night.
@export_range(0.0, 1.0, 0.01) var object_strength := 0.78
@export var ant_visual_settings: AntVisualSettings

var ant_light: ShaderMaterial
var _night_amount := 0.0
# Share brightness settings to stay within Compatibility's instance uniform budget.
var _abdomen_lights: Dictionary[float, ShaderMaterial] = {}
var _grid: RouteService
var _wave_rules: WaveRules
var _sources: Dictionary[Building, MeshInstance2D] = {}
var _positions_dirty := false
@onready var _mask: SubViewport = $LightMask
@onready var _lights: Node2D = $LightMask/Sources
@onready var _ground: ColorRect = $GroundLight
@onready var _ant_artwork: Node2D = $AntArtworkLayer/Ants

func configure(population: ColonyPopulation, registry: BuildingRegistry, grid: RouteService, grade: ShaderMaterial, wave_rules: WaveRules) -> void:
	_grid = grid
	_wave_rules = wave_rules
	_lights.visible = enabled
	var ground := _ground.material as ShaderMaterial
	ground.set_shader_parameter(&"fill_opacity", building_opacity / 100.0)
	ground.set_shader_parameter(&"ink", outline_color)
	ant_light = ant_visual_settings.light_material.duplicate() as ShaderMaterial
	for surface: ShaderMaterial in [ground, grade, ant_light]:
		surface.set_shader_parameter(&"light_mask", _mask.get_texture())
	for surface: ShaderMaterial in [ground, grade]:
		surface.set_shader_parameter(&"building_color", building_color)
		surface.set_shader_parameter(&"tower_color", tower_color)
	grade.set_shader_parameter(&"object_strength", object_strength)
	ant_light.set_shader_parameter(&"night_body_color", ant_visual_settings.nighttime_body_color)
	population.spawned.connect(_add_ant)
	registry.added.connect(_add_building)
	registry.removed.connect(_remove_building)
	registry.changed.connect(func(): _positions_dirty = true)
	for ant in population.agents():
		_add_ant(ant)
	for building in registry.all():
		_add_building(building)
	RenderingServer.frame_pre_draw.connect(_sync_camera)

func set_night_amount(amount: float) -> void:
	_night_amount = amount
	_ground.visible = amount > 0.0
	_ground.self_modulate.a = amount
	ant_light.set_shader_parameter(&"night_amount", amount)
	for light: ShaderMaterial in _abdomen_lights.values():
		light.set_shader_parameter(&"night_amount", amount)

func _sync_camera() -> void:
	if _night_amount <= 0.0:
		return
	if _positions_dirty:
		_refresh_positions()
		_positions_dirty = false
	var viewport := get_viewport()
	var stretch := viewport.get_stretch_transform()
	var pixels := Vector2i((viewport.get_visible_rect().size * stretch.get_scale()).round())
	var camera := stretch * viewport.canvas_transform
	if _mask.size == pixels and _mask.canvas_transform == camera:
		return
	_mask.size = pixels
	_mask.canvas_transform = camera
	_ground.position = camera.affine_inverse() * Vector2.ZERO
	_ground.size = Vector2(pixels) / camera.get_scale()
	var width := outline_width * _grid.cell_size() * camera.x.length()
	_ground.material.set_shader_parameter(&"stroke_px", maxf(1.0, width) if width > 0.0 else 0.0)
	_mask.render_target_update_mode = SubViewport.UPDATE_ONCE

func _add_ant(ant: AntAgent) -> void:
	var visual := AntVisual.find_for(ant)
	if visual == null:
		return
	var brightness := visual.appearance().abdomen_glow_brightness
	if not _abdomen_lights.has(brightness):
		var light := ant_light.duplicate() as ShaderMaterial
		light.set_shader_parameter(&"is_abdomen", true)
		light.set_shader_parameter(&"abdomen_brightness", brightness)
		_abdomen_lights[brightness] = light
	visual.mount_artwork(_ant_artwork, ant_light, _abdomen_lights[brightness])

func _add_building(building: Building) -> void:
	var sprite := BuildingVisual.find_for(building)
	if sprite == null:
		return
	var update := _update_source.bind(sprite)
	sprite.visibility_changed.connect(update)
	sprite.texture_changed.connect(update)
	if building is Workplace:
		building.improvement_changed.connect(update)
		building.deposit_changed.connect(update)
	elif building is House:
		building.nest_role_changed.connect(update)
	_sources[building] = null
	_update_source(sprite)

func _remove_building(building: Building) -> void:
	if not _sources.has(building):
		return
	var source := _sources[building]
	_sources.erase(building)
	if source != null:
		source.hide()
		source.queue_free()
		_mask.render_target_update_mode = SubViewport.UPDATE_ONCE

func _refresh_positions() -> void:
	# Single-cell relocations change registry occupancy without removing the building.
	for building in _sources:
		var source := _sources[building]
		if source != null and source.visible:
			_position_source(building, source)

func _update_source(sprite: BuildingVisual) -> void:
	var building := sprite.building
	if not _sources.has(building):
		return
	var natural := building is Workplace and not building.colony_owned and building.improvement == null
	var is_tower: bool = building is DefenseBuilding and building.kind == DefenseBuilding.Kind.TOWER
	var radius := nest_radius if building is House and building.is_main_nest else building_radius
	if is_tower and _wave_rules != null:
		radius = _wave_rules.tower_range_cells
	var source := _sources[building]
	if natural or radius <= 0.0 or sprite.texture == null or not sprite.is_visible_in_tree():
		if source != null and source.visible:
			source.hide()
			_mask.render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	var extent := Vector2.ONE * radius * _grid.cell_size()
	if source == null:
		source = LANTERN_SCENE.instantiate()
		source.self_modulate = Color.BLACK if is_tower else Color.WHITE
		source.z_index = -1 if is_tower else 0
		_lights.add_child(source)
		_sources[building] = source
	if not source.visible or source.scale != extent:
		source.scale = extent
		source.show()
		_mask.render_target_update_mode = SubViewport.UPDATE_ONCE
	_position_source(building, source)

func _position_source(building: Building, source: MeshInstance2D) -> void:
	var cells := building.footprint()
	var center := Vector2.ZERO
	for cell in cells:
		center += _grid.cell_to_world(cell)
	center /= cells.size()
	if source.position != center:
		source.position = center
		_mask.render_target_update_mode = SubViewport.UPDATE_ONCE
