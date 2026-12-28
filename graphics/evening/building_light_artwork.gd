extends RemoteTransform2D
## Masks the night grade to the shape of the building that emits the light.

var _source: BuildingVisual
@onready var _artwork: Sprite2D = $Sprite

func mount(source: BuildingVisual, host: Node2D) -> void:
	_source = source
	_artwork.reparent(host)
	remote_path = get_path_to(_artwork)
	source.item_rect_changed.connect(_sync_sprite)
	source.texture_changed.connect(_sync_sprite)
	source.frame_changed.connect(_sync_sprite)
	tree_exiting.connect(_artwork.queue_free, CONNECT_ONE_SHOT)
	_sync_sprite()

func set_lit(lit: bool) -> void:
	_artwork.visible = lit

func _sync_sprite() -> void:
	_artwork.texture = _source.texture
	_artwork.texture_filter = _source.texture_filter
	_artwork.centered = _source.centered
	_artwork.offset = _source.offset
	_artwork.flip_h = _source.flip_h
	_artwork.flip_v = _source.flip_v
	_artwork.hframes = _source.hframes
	_artwork.vframes = _source.vframes
	_artwork.frame = _source.frame
	_artwork.region_enabled = _source.region_enabled
	_artwork.region_rect = _source.region_rect
	_artwork.region_filter_clip_enabled = _source.region_filter_clip_enabled
