class_name AntVisual
extends Node2D
## Poses the unit and draws status indicators from the current simulation state.
const FloatingFeedback := preload("res://game/economy/stock/feedback/stock_transfer.gd")

@export var ant: AntAgent
@export var sprite: Node2D
## Maximum fixed offset of the artwork along each axis, as a fraction of a tile.
@export_range(0.0, 0.25, 0.01) var tile_track_offset := 0.18
@export var cargo_marker := Rect2(-1, -6, 3, 3)
@export var health_bar := Rect2(-4, -10, 8, 1)
@export var satiety_bar := Rect2(-4, -8, 8, 1)
@export_range(0.0, 1.0, 0.01) var satiety_bar_threshold := 0.25
@export_range(0.0, 60.0, 0.1, "or_greater") var stride_frequency := 22.0
@export_group("Abdomen Appearance")
@export var worker_appearance: AntAppearance = preload("res://graphics/ants/worker_appearance.tres")
@export var carrier_appearance: AntAppearance = preload("res://graphics/ants/carrier_appearance.tres")
@export var warrior_appearance: AntAppearance = preload("res://graphics/ants/warrior_appearance.tres")
@export_group("No Work Feedback")
@export var no_work_origin: Marker2D
@export var no_work_feedback: PackedScene
@export var no_work_icon: Texture2D
@export_range(1.0, 60.0, 0.1, "suffix:s") var no_work_interval := 4.0

var elapsed := 0.0
var _next_no_work_feedback := 0.0
@onready var _artwork: Node2D = $CanvasAnchor/Artwork
@onready var _body: AntBody = $CanvasAnchor/Artwork/Body
@onready var _indicators: Node2D = $CanvasAnchor/Artwork/Indicators
@onready var _canvas_anchor: RemoteTransform2D = $CanvasAnchor

static func find_for(agent: AntAgent) -> AntVisual:
	for node in agent.find_children("*", "Node2D", true, false):
		var visual := node as AntVisual
		if visual != null and visual.ant == agent:
			return visual
	return null

## Mount the existing artwork in the canvas above the map grade.
func mount_artwork(host: Node2D) -> void:
	if _artwork.get_parent() != _canvas_anchor:
		return
	_artwork.reparent(host)
	_canvas_anchor.remote_path = _canvas_anchor.get_path_to(_artwork)
	visibility_changed.connect(_sync_artwork_visibility)
	tree_exiting.connect(_artwork.queue_free, CONNECT_ONE_SHOT)
	_sync_artwork_visibility()

func set_night_colors(amount: float, body_color: Color) -> void:
	_body.set_night_colors(amount, body_color)

func _ready() -> void:
	if ant == null:
		return
	var track_offset := tile_track_offset * ant.route_service.cell_size()
	if track_offset > 0.0:
		var random := RandomNumberGenerator.new()
		global_position += Vector2(
			random.randf_range(-track_offset, track_offset),
			random.randf_range(-track_offset, track_offset)
		)
	ant.simulation_advanced.connect(_advance)
	ant.status_changed.connect(_on_status_changed)
	ant.health_changed.connect(_indicators.queue_redraw)
	ant.state_restored.connect(_refresh)
	_refresh()

func _advance(delta: float) -> void:
	elapsed += delta
	_refresh()
	if ant.is_wandering_for_work():
		_show_no_work_feedback()

func _on_status_changed(_status: AntAgent.Status) -> void:
	_refresh()

func _refresh() -> void:
	var facing_angle := Vector2.UP.angle_to(ant.facing_direction)
	var active := ant.status not in [AntAgent.Status.HOME, AntAgent.Status.DEAD]
	if sprite != null:
		sprite.visible = active
		sprite.rotation = facing_angle
	_body.visible = active and sprite == null
	if _body.visible:
		_body.rotation = facing_angle
		var leg_phase := sin(elapsed * stride_frequency) if ant.status == AntAgent.Status.WALKING else 0.0
		var appearance := worker_appearance
		match ant.role:
			AntAgent.Role.WARRIOR: appearance = warrior_appearance
			AntAgent.Role.CARRIER: appearance = carrier_appearance
		_body.set_pose(leg_phase, appearance.abdomen_color, appearance.abdomen_glow_brightness)
	_indicators.queue_redraw()

func _sync_artwork_visibility() -> void:
	if is_instance_valid(_artwork):
		_artwork.visible = is_visible_in_tree()

func _show_no_work_feedback() -> void:
	if elapsed < _next_no_work_feedback or no_work_origin == null or no_work_feedback == null or no_work_icon == null:
		return
	var indicator := no_work_feedback.instantiate() as FloatingFeedback
	no_work_origin.add_child(indicator)
	indicator.play_icon(no_work_icon)
	_next_no_work_feedback = elapsed + no_work_interval

func _draw_indicators() -> void:
	if ant == null or ant.status in [AntAgent.Status.HOME, AntAgent.Status.DEAD]:
		return
	if ant.transport.carrying:
		_indicators.draw_rect(cargo_marker, ColonyStyle.color(&"carried_goods"))
	if ant.health < ant.max_health:
		_indicators.draw_rect(health_bar, ColonyStyle.color(&"ant_bar_background"))
		_indicators.draw_rect(Rect2(health_bar.position, Vector2(health_bar.size.x * ant.health / ant.max_health, health_bar.size.y)), ColonyStyle.color(&"health_fill"))
	if ant.needs.fraction() < satiety_bar_threshold:
		_indicators.draw_rect(satiety_bar, ColonyStyle.color(&"ant_bar_background"))
		_indicators.draw_rect(Rect2(satiety_bar.position, Vector2(satiety_bar.size.x * ant.needs.fraction(), satiety_bar.size.y)), ColonyStyle.color(&"satiety_fill"))
