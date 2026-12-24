class_name BuildingVisual
extends Sprite2D
## Displays a building using its authored sprite, footprint and current state.

@export var building: Building
@export var open_texture: Texture2D

static var _variant_random := RandomNumberGenerator.new()

var development_tint := Color.WHITE:
	set(value):
		development_tint = value
		_refresh_nest()

var _art: ArtCatalog
var _tile_size := 0.0
var _variant: Texture2D
var _source_texture: Texture2D
var _closed_texture: Texture2D

static func find_for(entity: Building) -> BuildingVisual:
	for node in entity.find_children("*", "Sprite2D", true, false):
		var visual := node as BuildingVisual
		if visual != null and visual.building == entity:
			return visual
	return null

static func cell_bounds(entity: Building) -> Rect2i:
	var bounds := Rect2i(entity.cell, Vector2i.ONE)
	for occupied in entity.footprint():
		bounds = bounds.merge(Rect2i(occupied, Vector2i.ONE))
	return bounds

func _ready() -> void:
	if building is Workplace:
		building.deposit_changed.connect(_refresh_source)
		building.improvement_changed.connect(_refresh_source)
		_refresh_source()
	elif building is Gate:
		if _closed_texture == null:
			_closed_texture = texture
		building.open_changed.connect(_refresh_gate)
		_refresh_gate()
	elif building is House:
		building.nest_role_changed.connect(_refresh_nest)
		_refresh_nest()

func configure(art: ArtCatalog, tile_size: float) -> void:
	_art = art
	_tile_size = tile_size
	var option := building.option
	if option is SceneBuildOption and option.appearance_variants != null and not option.appearance_variants.textures.is_empty():
		if _variant == null:
			var variants: Array[Texture2D] = option.appearance_variants.textures
			_variant = variants[_variant_random.randi_range(0, variants.size() - 1)]
		texture = _variant
	elif option != null and option.icon != null:
		texture = option.icon
	elif art != null:
		_apply_catalog_default()
	if building is Workplace:
		if texture != null:
			_source_texture = texture
		_refresh_source()
	elif building is Gate:
		_closed_texture = texture
		_refresh_gate()
	else:
		_fit()

func _apply_catalog_default() -> void:
	if building is House:
		texture = _art.nest
	elif building is Canteen:
		texture = _art.canteen
		modulate = Color.WHITE
	elif building is Workplace:
		if _source_texture != null:
			texture = _source_texture
		elif texture == null or (building.improvement != null and texture == building.improvement.icon):
			var product: ResourceType = building.output
			if product == null and building.recipe != null and not building.recipe.outputs.is_empty():
				product = building.recipe.outputs[0].type
			match product.id if product != null else &"":
				&"food": texture = _art.berries
				&"wood": texture = _art.timber
				_: texture = _art.stone

func _refresh_source() -> void:
	var source := building as Workplace
	if _source_texture == null:
		_source_texture = texture
	if source.improvement != null:
		texture = source.improvement.icon
	elif _art != null and source.recipe == null and source.output != null:
		texture = _art.source_texture_for_size(source.output, cell_bounds(source).size, _source_texture)
	else:
		texture = _source_texture
	visible = source.improvement != null or not source.finite_supply or source.remaining_supply > 0
	_fit()

func _refresh_gate() -> void:
	texture = open_texture if building.is_open() else _closed_texture
	_fit()

func _refresh_nest() -> void:
	modulate = development_tint * (Color.WHITE if building.is_main_nest else ColonyStyle.color(&"barracks_tint"))

func _fit() -> void:
	if texture == null or _tile_size <= 0.0:
		return
	var bounds := cell_bounds(building)
	var center := Vector2(bounds.position - building.cell) + Vector2(bounds.size - Vector2i.ONE) * 0.5
	position = center * _tile_size
	scale = Vector2(bounds.size) * _tile_size / texture.get_size()
