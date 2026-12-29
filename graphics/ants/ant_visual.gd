class_name AntVisual
extends Node2D
## Poses the unit and draws status indicators from the current simulation state.
const FloatingFeedback := preload("res://game/economy/stock/feedback/stock_transfer.gd")

@export var ant: AntAgent
@export var sprite: Node2D
@export var settings: AntVisualSettings
@export var no_work_origin: Marker2D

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

func appearance() -> AntAppearance:
	match ant.role:
		AntAgent.Role.WARRIOR: return settings.warrior
		AntAgent.Role.CARRIER: return settings.carrier
		_: return settings.worker

## Mount the existing artwork in the canvas above the map grade.
func mount_artwork(host: Node2D, body_light: ShaderMaterial, abdomen_light: ShaderMaterial) -> void:
	if _artwork.get_parent() != _canvas_anchor:
		return
	_artwork.reparent(host)
	_body.set_light_materials(body_light, abdomen_light)
	_canvas_anchor.remote_path = _canvas_anchor.get_path_to(_artwork)
	visibility_changed.connect(_sync_artwork_visibility)
	tree_exiting.connect(_artwork.queue_free, CONNECT_ONE_SHOT)
	_sync_artwork_visibility()

func _ready() -> void:
	_body.thorax_color = settings.daytime_body_color
	if ant == null:
		return
	var track_offset := settings.tile_track_offset * ant.route_service.cell_size()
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
		var leg_phase := sin(elapsed * settings.stride_frequency) if ant.status == AntAgent.Status.WALKING else 0.0
		_body.set_pose(leg_phase, appearance().abdomen_color)
	_indicators.queue_redraw()

func _sync_artwork_visibility() -> void:
	if is_instance_valid(_artwork):
		_artwork.visible = is_visible_in_tree()

func _show_no_work_feedback() -> void:
	if elapsed < _next_no_work_feedback or no_work_origin == null or settings.no_work_feedback == null or settings.no_work_icon == null:
		return
	var indicator := settings.no_work_feedback.instantiate() as FloatingFeedback
	no_work_origin.add_child(indicator)
	indicator.play_icon(settings.no_work_icon)
	_next_no_work_feedback = elapsed + settings.no_work_interval

func _draw_indicators() -> void:
	if ant == null or ant.status in [AntAgent.Status.HOME, AntAgent.Status.DEAD]:
		return
	if ant.transport.carrying:
		_indicators.draw_rect(settings.cargo_marker, settings.cargo_color)
	if ant.health < ant.max_health:
		var bar := settings.health_bar
		_indicators.draw_rect(bar, settings.bar_background_color)
		bar.size.x *= ant.health / ant.max_health
		_indicators.draw_rect(bar, settings.health_fill_color)
	var satiety := ant.needs.fraction()
	if satiety < settings.satiety_bar_threshold:
		var bar := settings.satiety_bar
		_indicators.draw_rect(bar, settings.bar_background_color)
		bar.size.x *= satiety
		_indicators.draw_rect(bar, settings.satiety_fill_color)
