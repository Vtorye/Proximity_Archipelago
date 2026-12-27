extends Node
## Updates ant colors and building lights during the night cycle.

signal ant_colors_changed(amount: float, body_color: Color)

const LANTERN_SCENE := preload("res://graphics/evening/lantern_glow.tscn")

@export_group("Building Lights", "building_")
## Tint of the light around anthills and buildings.
@export_color_no_alpha var building_color := Color(1.0, 0.48, 0.08)
## Opacity at full night. 0% hides the light and 100% gives the strongest glow.
@export_range(0, 100, 1, "suffix:%") var building_opacity := 32
## How far the light extends beyond the widest half of the building sprite.
@export_range(1.0, 64.0, 0.5, "suffix:px") var building_margin := 19.0

@export_group("Ants at Night", "ant_body_night_")
## Body color when the night reaches full intensity.
@export_color_no_alpha var ant_body_night_color := Color(0.580004, 0.8, 0.52)

var _night_amount := 0.0
var _material: ShaderMaterial
@onready var _ant_artwork: Node2D = $AntArtworkLayer/Ants

func configure(population: ColonyPopulation, registry: BuildingRegistry) -> void:
	population.spawned.connect(_add_ant)
	registry.added.connect(_add_building)
	for ant in population.agents():
		_add_ant(ant)
	for building in registry.all():
		_add_building(building)

func set_night_amount(amount: float) -> void:
	_night_amount = amount
	ant_colors_changed.emit(amount, ant_body_night_color)
	if _material != null:
		_material.set_shader_parameter(&"night_amount", amount)

func _add_ant(ant: AntAgent) -> void:
	var visual := AntVisual.find_for(ant)
	if visual != null:
		visual.mount_artwork(_ant_artwork)
		ant_colors_changed.connect(visual.set_night_colors)
		visual.set_night_colors(_night_amount, ant_body_night_color)

func _add_building(building: Building) -> void:
	var sprite := BuildingVisual.find_for(building)
	if sprite == null:
		return
	var light_color := Color(building_color, building_opacity / 100.0)
	var lantern := _attach_lantern(building, light_color)
	sprite.visibility_changed.connect(_update_building_lantern.bind(building, sprite, lantern))
	sprite.texture_changed.connect(_update_building_lantern.bind(building, sprite, lantern), CONNECT_DEFERRED)
	if building is Workplace:
		building.improvement_changed.connect(_update_building_lantern.bind(building, sprite, lantern))
	_update_building_lantern(building, sprite, lantern)

func _update_building_lantern(building: Building, sprite: BuildingVisual, lantern: MeshInstance2D) -> void:
	if not is_instance_valid(lantern) or not is_instance_valid(sprite) or not is_instance_valid(building):
		return
	var natural_source := building is Workplace and not building.colony_owned and building.improvement == null
	lantern.visible = sprite.visible and sprite.texture != null and not natural_source
	if lantern.visible:
		var sprite_to_building := building.global_transform.affine_inverse() * sprite.global_transform
		var artwork: Rect2 = sprite_to_building * sprite.get_rect()
		var radius := maxf(artwork.size.x, artwork.size.y) * 0.5 + building_margin
		_fit_lantern(lantern, artwork.get_center(), radius)

func _attach_lantern(host: Node, color: Color) -> MeshInstance2D:
	var lantern := LANTERN_SCENE.instantiate() as MeshInstance2D
	if _material == null:
		_material = lantern.material.duplicate() as ShaderMaterial
		_material.set_shader_parameter(&"night_amount", _night_amount)
	lantern.material = _material
	lantern.self_modulate = color
	host.add_child(lantern)
	return lantern

func _fit_lantern(lantern: MeshInstance2D, center: Vector2, radius: float) -> void:
	lantern.scale = Vector2.ONE * radius
	lantern.position = center
