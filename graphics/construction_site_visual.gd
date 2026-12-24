class_name ConstructionSiteVisual
extends Node2D
## Draws the reserved footprint, preview and delivery or assembly progress.

@export var site: ConstructionSite

@export_group("Appearance")
@export_range(0.0, 1.0, 0.01) var preview_opacity := 0.38
@export_range(0.0, 1.0, 0.01) var delivery_progress_share := 0.5
@export var corner_inset := 2.0
@export var corner_length := 3.0
@export_range(1, 12) var progress_indicators := 3
@export var indicator_size := Vector2(2, 2)
@export var indicator_spacing := 1.0
@export var indicator_bottom_inset := 4.0


var _art: ArtCatalog
var _tile_size := 0.0

func _ready() -> void:
	site.progress_changed.connect(queue_redraw)

func configure(art: ArtCatalog, tile_size: float) -> void:
	_art = art
	_tile_size = tile_size
	if is_instance_valid(site.candidate):
		var visual := BuildingVisual.find_for(site.candidate)
		if visual != null:
			visual.configure(art, tile_size)
	queue_redraw()

func preview_texture() -> Texture2D:
	if is_instance_valid(site.candidate):
		var visual := BuildingVisual.find_for(site.candidate)
		if visual != null and visual.texture != null:
			return visual.texture
	return _art.build_icon(site.option) if _art != null and site.option != null else null

func _draw() -> void:
	if _tile_size <= 0.0:
		return
	var bounds := BuildingVisual.cell_bounds(site)
	var footprint_size := Vector2(bounds.size) * _tile_size
	var center_offset := (Vector2(bounds.position - site.cell) + Vector2(bounds.size - Vector2i.ONE) * 0.5) * _tile_size
	var rect := Rect2(center_offset - footprint_size * 0.5, footprint_size)
	var icon: Texture2D = preview_texture()
	if icon != null and site.demolition_target == null:
		draw_texture_rect(icon, rect, false, Color(Color.WHITE, preview_opacity))
	var marker_color := ColonyStyle.color(&"danger" if site.demolition_target != null else &"carried_goods")
	for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		var point: Vector2 = rect.get_center() + corner * (footprint_size * 0.5 - Vector2.ONE * corner_inset)
		draw_line(point, point - Vector2(corner.x * corner_length, 0), marker_color, 1)
		draw_line(point, point - Vector2(0, corner.y * corner_length), marker_color, 1)
	var fraction: float = site.progress / site.work_seconds() if site.supplied() else float(site.material_count()) / maxi(1, WorldInventory.cargo_size(site.required)) * delivery_progress_share
	var spacing := indicator_size.x + indicator_spacing
	var row_width := spacing * progress_indicators - indicator_spacing
	for index in range(progress_indicators):
		draw_rect(Rect2(Vector2(center_offset.x - row_width * 0.5 + index * spacing, rect.end.y - indicator_bottom_inset), indicator_size), marker_color if fraction >= float(index + 1) / progress_indicators else ColonyStyle.color(&"construction_tick_empty"))
