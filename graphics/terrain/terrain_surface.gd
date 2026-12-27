@tool
extends Node2D

const TIMING := preload("res://game/navigation/navigation_timing.gd")
## Rasterizes the map's visual data at one texel per cell. The TileMapLayer owns all gameplay data.

const PATCH := preload("res://graphics/terrain/terrain_surface_patch.tscn")
# Bound texture allocations even when authored islands are far apart.
const PATCH_SIDE := 128
# The reference mountain shader can sample two mountain widths away, up to
# five cells per width. Include the remaining peak offset and linear filter.
const SAMPLE_MARGIN := 16

@export var map: TerrainMap
@export var road_texture: Texture2D
@export var upgraded_road_tint := Color.WHITE
@onready var _water: ColorRect = $Sea/Water
@onready var _roads: Node2D = $Roads
var _patches: Dictionary[Vector2i, Sprite2D] = {}
var _road_cells: Dictionary[Vector2i, Color] = {}
var _queued := false
var _source_material: ShaderMaterial
var _surface_settings: Dictionary[StringName, Variant] = {}

func _ready() -> void:
	set_process(false)
	if map == null:
		return
	map.changed.connect(_queue_rebuild)
	map.catalog_updated.connect(_queue_rebuild)
	map.cells_updated.connect(_queue_rebuild)
	_queue_rebuild()

# ShaderMaterial parameter edits do not emit Resource.changed. Watch only
# authored surface uniforms in the editor, never the per-patch data textures.
func _cache_surface_settings() -> void:
	_surface_settings.clear()
	var authored := false
	for uniform in _source_material.shader.get_shader_uniform_list(true):
		var key := StringName(uniform.name)
		if uniform.usage & PROPERTY_USAGE_GROUP:
			var group := String(key).get_slice("/", 0)
			authored = group == "Grass" or group == "Rock"
		elif authored:
			_surface_settings[key] = _source_material.get_shader_parameter(key)
	for patch in _patches.values():
		for key in _surface_settings:
			(patch.material as ShaderMaterial).set_shader_parameter(key, _surface_settings[key])

func _process(_delta: float) -> void:
	for key in _surface_settings:
		var value: Variant = _source_material.get_shader_parameter(key)
		if value == _surface_settings[key]: continue
		_surface_settings[key] = value
		for patch in _patches.values():
			(patch.material as ShaderMaterial).set_shader_parameter(key, value)

func _queue_rebuild() -> void:
	if _queued:
		return
	_queued = true
	_rebuild.call_deferred()

func _rebuild() -> void:
	if not TIMING.enabled:
		_rebuild_surface()
		return
	TIMING.begin(&"terrain_surface")
	_rebuild_surface()
	TIMING.end()

func _rebuild_surface() -> void:
	_queued = false
	if not is_inside_tree():
		return
	var samples: Dictionary[Vector2i, Color] = {}
	var tints: Dictionary[Vector2i, Color] = {}
	var turf: Dictionary[Vector2i, bool] = {}
	var regions: Dictionary[Vector2i, Rect2i] = {}
	_road_cells.clear()
	_roads.queue_redraw()
	if map.tile_set != null and map.catalog != null and map.tile_set.tile_shape == TileSet.TILE_SHAPE_SQUARE:
		for cell in map.get_used_cells():
			var surface := map.surface_at(cell)
			if surface != null and surface.kind == TerrainType.Kind.WATER:
				_include_region(Rect2i(cell, Vector2i.ONE), regions)
				continue
			var ground := map.ground_at(cell) if surface != null else null
			if surface != null and surface.kind == TerrainType.Kind.ROAD:
				_road_cells[cell] = upgraded_road_tint if surface.id == &"road_plus" else Color.WHITE
			# Opaque black reserves unmapped atlas tiles.
			var blend := ground.surface_blend if ground != null and ground.kind == TerrainType.Kind.LAND else Color.BLACK
			samples[cell] = Color(blend.r, blend.g, blend.b, 1.0)
			if blend.r > 0.0 or blend.g > 0.0 or blend.b > 0.0:
				if ground.grass_cover:
					turf[cell] = true
				if ground.surface_tint.a > 0.0:
					tints[cell] = ground.surface_tint
				_include_region(Rect2i(cell, Vector2i.ONE).grow(1), regions)
	for key in _patches.keys():
		if not regions.has(key):
			_patches[key].hide()
			_patches[key].queue_free()
			_patches.erase(key)
	set_process(Engine.is_editor_hint() and not regions.is_empty())
	if regions.is_empty():
		return
	var tile_size := Vector2(map.tile_set.tile_size)
	position = map.map_to_local(Vector2i.ZERO) - tile_size * 0.5
	scale = tile_size
	for key in regions:
		_update_patch(key, regions[key], samples, tints, turf)
		move_child(_roads, -1)

func _draw_roads() -> void:
	if road_texture == null:
		return
	for cell in _road_cells:
		_roads.draw_texture_rect(road_texture, Rect2(Vector2(cell), Vector2.ONE), false, _road_cells[cell])

func _include_region(area: Rect2i, regions: Dictionary[Vector2i, Rect2i]) -> void:
	var first := Vector2i((Vector2(area.position) / PATCH_SIDE).floor())
	var last := Vector2i((Vector2(area.end - Vector2i.ONE) / PATCH_SIDE).floor())
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var key := Vector2i(x, y)
			var grid := Rect2i(key * PATCH_SIDE, Vector2i(PATCH_SIDE, PATCH_SIDE))
			var region := area.intersection(grid)
			regions[key] = regions[key].merge(region) if regions.has(key) else region

func _update_patch(key: Vector2i, bounds: Rect2i, samples: Dictionary[Vector2i, Color],
		tints: Dictionary[Vector2i, Color], turf: Dictionary[Vector2i, bool]) -> void:
	var padded := bounds.grow(SAMPLE_MARGIN)
	var image := Image.create_empty(padded.size.x, padded.size.y, false, Image.FORMAT_RGBA8)
	var tint_image := Image.create_empty(padded.size.x, padded.size.y, false, Image.FORMAT_RGBA8)
	var grass_image := Image.create_empty(padded.size.x, padded.size.y, false, Image.FORMAT_R8)
	for y in range(padded.size.y):
		for x in range(padded.size.x):
			var pixel := Vector2i(x, y)
			var cell := padded.position + pixel
			if samples.has(cell):
				image.set_pixelv(pixel, samples[cell])
			if tints.has(cell):
				tint_image.set_pixelv(pixel, tints[cell])
			if turf.has(cell):
				grass_image.set_pixelv(pixel, Color.WHITE)
	var patch := _patches.get(key) as Sprite2D
	if patch == null:
		patch = PATCH.instantiate() as Sprite2D
		if Engine.is_editor_hint() and _source_material == null:
			_source_material = patch.material as ShaderMaterial
			_source_material.shader.changed.connect(_cache_surface_settings)
			_cache_surface_settings()
		patch.material = patch.material.duplicate()
		add_child(patch)
		_patches[key] = patch
	patch.offset = Vector2(bounds.position)
	patch.region_enabled = true
	patch.region_rect = Rect2(Vector2.ONE * SAMPLE_MARGIN, Vector2(bounds.size))
	patch.set_instance_shader_parameter(&"patch_origin", Vector2(padded.position))
	patch.set_instance_shader_parameter(&"water_color", _water.color)
	var existing := patch.texture as ImageTexture
	var material := patch.material as ShaderMaterial
	if existing != null and Vector2i(existing.get_size()) == padded.size:
		existing.update(image)
	else:
		var texture := ImageTexture.create_from_image(image)
		patch.texture = texture
		material.set_shader_parameter(&"world_curr_col", texture)
	_update_mask(material, &"terrain_tint", tint_image)
	_update_mask(material, &"grass_mask", grass_image)

func _update_mask(material: ShaderMaterial, key: StringName, image: Image) -> void:
	var texture := material.get_shader_parameter(key) as ImageTexture
	if texture != null and Vector2i(texture.get_size()) == image.get_size():
		texture.update(image)
	else:
		material.set_shader_parameter(key, ImageTexture.create_from_image(image))
