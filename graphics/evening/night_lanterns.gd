extends Node
## Updates ant colors and building lights during the night cycle.

signal ant_colors_changed(amount: float, body_color: Color)

const LANTERN_SCENE := preload("res://graphics/evening/lantern_glow.tscn")
const LIGHT_ARTWORK_SCENE := preload("res://graphics/evening/building_light_artwork.tscn")
const BuildingLightArtwork := preload("res://graphics/evening/building_light_artwork.gd")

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
var _building_artwork: Node2D
@onready var _ant_artwork: Node2D = $AntArtworkLayer/Ants

func configure(population: ColonyPopulation, registry: BuildingRegistry, building_artwork: Node2D) -> void:
	_building_artwork = building_artwork
	population.spawned.connect(_add_ant)
	registry.added.connect(_add_building)
	for ant in population.agents():
		_add_ant(ant)
	for building in registry.all():
		_add_building(building)

func set_night_amount(amount: float) -> void:
	_night_amount = amount
	_building_artwork.modulate.a = amount
	_building_artwork.visible = amount > 0.0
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
	var artwork := LIGHT_ARTWORK_SCENE.instantiate() as BuildingLightArtwork
	sprite.add_child(artwork)
	artwork.mount(sprite, _building_artwork)
	var update := _update_building_light.bind(building, sprite, lantern, artwork)
	sprite.visibility_changed.connect(update)
	sprite.texture_changed.connect(update, CONNECT_DEFERRED)
	if building is Workplace:
		building.improvement_changed.connect(update)
	update.call()

func _update_building_light(building: Building, sprite: BuildingVisual, lantern: MeshInstance2D, artwork: BuildingLightArtwork) -> void:
	if not is_instance_valid(artwork) or not is_instance_valid(lantern) or not is_instance_valid(sprite) or not is_instance_valid(building):
		return
	var natural_source := building is Workplace and not building.colony_owned and building.improvement == null
	var lit := sprite.is_visible_in_tree() and sprite.texture != null and not natural_source and building_opacity > 0
	if lit != lantern.visible:
		# Draw emitting sprites over every glow, including neighboring buildings' circles.
		sprite.z_index += 1 if lit else -1
	lantern.visible = lit
	artwork.set_lit(lit)
	if lit:
		var sprite_to_building := building.global_transform.affine_inverse() * sprite.global_transform
		var bounds: Rect2 = sprite_to_building * sprite.get_rect()
		var radius := maxf(bounds.size.x, bounds.size.y) * 0.5 + building_margin
		_fit_lantern(lantern, bounds.get_center(), radius)

func _attach_lantern(host: Node, color: Color) -> MeshInstance2D:
	var lantern := LANTERN_SCENE.instantiate() as MeshInstance2D
	if _material == null:
		_material = lantern.material.duplicate() as ShaderMaterial
		_material.set_shader_parameter(&"night_amount", _night_amount)
	lantern.material = _material
	lantern.self_modulate = color
	lantern.hide()
	host.add_child(lantern)
	return lantern

func _fit_lantern(lantern: MeshInstance2D, center: Vector2, radius: float) -> void:
	lantern.scale = Vector2.ONE * radius
	lantern.position = center
