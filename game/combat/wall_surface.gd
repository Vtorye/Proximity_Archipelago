class_name WallSurface
extends Node2D
## Rasterizes walls, towers and their construction sites into a one-pixel-per-cell
## mask TileMapLayer inside a SubViewport; a sprite upscales it onto the map.

const CONSTRUCTION_TILE := Vector2i(0, 0)
const TOWER_TILE := Vector2i(0, 1)
const WALL_TILE := Vector2i(0, 2)
const NO_TILE := Vector2i(-1, -1)
const SOURCE_ID := 0

@export var map: TileMapLayer
@export var registry: BuildingRegistry

@onready var _sprite: Sprite2D = $Sprite
@onready var _viewport: SubViewport = $SpriteSubViewport
@onready var _mask: TileMapLayer = $SpriteSubViewport/MaskMap

var _origin := Vector2i.ZERO
var _painted: Dictionary = {}

func _ready() -> void:
	if map == null or registry == null:
		return
	var bounds := map.get_used_rect()
	if bounds.size.x <= 0 or bounds.size.y <= 0:
		hide()
		return
	var cell_size := Vector2(map.tile_set.tile_size) if map.tile_set != null else Vector2(16, 16)
	_origin = bounds.position
	_viewport.size = bounds.size
	_sprite.set_instance_shader_parameter(&"mask_origin", Vector2(bounds.position))
	_sprite.position = Vector2(bounds.position) * cell_size + Vector2(bounds.size) * cell_size * 0.5
	_sprite.scale = cell_size
	for building in registry.all():
		_paint(building)
	registry.added.connect(_paint)
	registry.removed.connect(_erase)

func _paint(building: Building) -> void:
	var tile := _tile_for(building)
	if tile == NO_TILE:
		return
	var cells: Array[Vector2i] = []
	for cell in building.footprint():
		_mask.set_cell(cell - _origin, SOURCE_ID, tile)
		cells.append(cell)
	_painted[building] = cells

func _erase(building: Building) -> void:
	var cells: Array = _painted.get(building, [])
	for cell in cells:
		_mask.erase_cell(cell - _origin)
	_painted.erase(building)

func _tile_for(building: Building) -> Vector2i:
	if building is DefenseBuilding:
		return TOWER_TILE if building.kind == DefenseBuilding.Kind.TOWER else WALL_TILE
	if building is ConstructionSite:
		var candidate: Building = building.candidate
		if is_instance_valid(candidate) and candidate is DefenseBuilding:
			return CONSTRUCTION_TILE
	return NO_TILE
