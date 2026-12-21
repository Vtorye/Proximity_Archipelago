class_name ArtCatalog
extends Resource
## Image resolution is independent of the world grid.
## Replace PNGs or assign a complete catalog on a World; no game logic changes.

@export var grass: Texture2D
@export var soil: Texture2D
@export var road: Texture2D
@export var water: Texture2D
@export var nest: Texture2D
@export var canteen: Texture2D
@export var berries: Texture2D
@export var timber: Texture2D
@export var stone: Texture2D
## Keys are footprint width and height in tiles. The base textures cover 1×1.
@export var timber_by_size: Dictionary[Vector2i, Texture2D] = {}
@export var stone_by_size: Dictionary[Vector2i, Texture2D] = {}

func validate() -> Array[String]:
	var errors: Array[String] = []
	for name in ["grass", "soil", "road", "water", "nest", "canteen", "berries", "timber", "stone"]:
		var texture: Texture2D = get(name) as Texture2D
		if texture == null or texture.get_width() <= 0 or texture.get_width() != texture.get_height():
			errors.append("%s must be a nonempty square texture" % name)
	return errors

func tile_resolution() -> int:
	var pixels := 16
	for texture in [grass, soil, road, water]:
		if texture != null:
			pixels = maxi(pixels, texture.get_width())
	return pixels


func source_texture_for_size(resource: ResourceType, size: Vector2i, authored: Texture2D) -> Texture2D:
	match resource.id:
		&"wood": return _sized_source_texture(timber_by_size, timber, size, authored)
		&"stone": return _sized_source_texture(stone_by_size, stone, size, authored)
	return authored


func _sized_source_texture(variants: Dictionary[Vector2i, Texture2D], base: Texture2D, size: Vector2i, authored: Texture2D) -> Texture2D:
	# A unique scene texture is an explicit art override.
	if authored != base and not variants.values().has(authored):
		return authored
	var sized: Texture2D = variants.get(size)
	return sized if sized != null else base


func build_icon(option: BuildOption) -> Texture2D:
	if option.icon != null:
		return option.icon
	match option.id:
		&"road": return road
		&"ground": return soil
		&"house", &"base_nest": return nest
		&"apple_tree", &"farm": return berries
		&"canteen": return canteen
		&"road_plus": return road
		&"sawmill": return timber
		&"quarry": return stone
		&"building": return nest
	return stone
