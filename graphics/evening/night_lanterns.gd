extends Node
## Attaches scene-authored lights to the visible ants and buildings in this match.

const LANTERN_SCENE := preload("res://graphics/evening/lantern_glow.tscn")
const LANTERN_ANCHOR := preload("res://graphics/evening/lantern_anchor.tscn")

@export_range(1.0, 64.0, 0.5, "suffix:px") var ant_radius := 13.0
## Distance the building glow extends beyond the artwork's largest half-size.
@export_range(1.0, 64.0, 0.5, "suffix:px") var building_margin := 19.0
@export var ant_color := Color(1.0, 0.73, 0.32, 0.54)
@export var building_color := Color(1.0, 0.87, 0.65, 0.64)

var _night_amount := 0.0
var _material: ShaderMaterial
@onready var _ant_lantern_layer: CanvasLayer = $AntLanternLayer

func configure(population: ColonyPopulation, registry: BuildingRegistry) -> void:
	population.spawned.connect(_add_ant)
	registry.added.connect(_add_building)
	for ant in population.agents():
		_add_ant(ant)
	for building in registry.all():
		_add_building(building)

func set_night_amount(amount: float) -> void:
	_night_amount = amount
	if _material != null:
		_material.set_shader_parameter(&"night_amount", amount)

func _add_ant(ant: AntAgent) -> void:
	# The camera-following canvas draws after the night filter to preserve the warm light.
	var lantern := _attach_lantern(_ant_lantern_layer, ant_color)
	_fit_lantern(lantern, ant.global_position, ant_radius)
	var anchor := LANTERN_ANCHOR.instantiate() as RemoteTransform2D
	ant.add_child(anchor)
	anchor.remote_path = anchor.get_path_to(lantern)
	ant.status_changed.connect(func(_status: AntAgent.Status): _update_ant_visibility(ant, lantern))
	ant.visibility_changed.connect(_update_ant_visibility.bind(ant, lantern))
	ant.tree_exiting.connect(lantern.queue_free, CONNECT_ONE_SHOT)
	_update_ant_visibility(ant, lantern)

func _update_ant_visibility(ant: AntAgent, lantern: MeshInstance2D) -> void:
	if is_instance_valid(lantern):
		lantern.visible = ant.is_visible_in_tree() and ant.status != AntAgent.Status.HOME and ant.status != AntAgent.Status.DEAD

func _add_building(building: Building) -> void:
	var sprite := BuildingVisual.find_for(building)
	if sprite == null:
		return
	var lantern := _attach_lantern(building, building_color)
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
