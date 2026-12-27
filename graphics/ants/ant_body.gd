@tool
class_name AntBody
extends Node2D
## Draws the shared map ant from its facing and stride pose.

@export var abdomen_color := Color.WHITE:
	set(value):
		abdomen_color = value
		if is_node_ready():
			_update_abdomen_colors()
@export var thorax_color := ColonyStyle.color(&"map_ant_thorax"):
	set(value):
		thorax_color = value
		queue_redraw()
@export var head_color := ColonyStyle.color(&"map_ant_head"):
	set(value):
		head_color = value
		queue_redraw()
@export var legs_color := ColonyStyle.color(&"map_ant_legs"):
	set(value):
		legs_color = value
		queue_redraw()

var _forward := Vector2.UP
var _leg_phase := 0.0
var _abdomen_tint := Color.WHITE
var _night_view: AntBody
var _draw_as_night_view := false
@onready var _abdomen_pivot: Node2D = $AbdomenPivot
@onready var _abdomen_shape: Polygon2D = $AbdomenPivot/Abdomen/Fill
@onready var _night_view_anchor: RemoteTransform2D = $NightViewAnchor

func _ready() -> void:
	_update_abdomen_colors()

func set_pose(forward: Vector2, leg_phase: float, abdomen_tint := Color.WHITE) -> void:
	var facing_changed := _forward != forward
	_forward = forward
	_leg_phase = leg_phase
	_abdomen_pivot.rotation = Vector2.UP.angle_to(forward)
	if _abdomen_tint != abdomen_tint:
		_abdomen_tint = abdomen_tint
		_update_abdomen_colors()
	if facing_changed and is_instance_valid(_night_view):
		_night_view.set_pose(forward, 0.0)
	queue_redraw()

## Draw the sheen and abdomen in the camera-following canvas above the night grade.
func attach_night_view(host: Node2D, body_scene: PackedScene, sheen: Color) -> void:
	if is_instance_valid(_night_view):
		return
	_night_view = body_scene.instantiate() as AntBody
	_night_view._draw_as_night_view = true
	# Self modulation tints the head and thorax while preserving the child's abdomen color.
	_night_view.self_modulate = sheen
	host.add_child(_night_view)
	# Keep the pose local to each body so the project pixel-snaps both silhouettes alike.
	_night_view.global_transform = global_transform
	_night_view_anchor.remote_path = _night_view_anchor.get_path_to(_night_view)
	tree_exiting.connect(_night_view.queue_free, CONNECT_ONE_SHOT)
	_night_view.set_pose(_forward, 0.0)
	_update_abdomen_colors()
	_sync_night_view_visibility()

func _update_abdomen_colors() -> void:
	var color := abdomen_color * _abdomen_tint
	_abdomen_shape.color = color
	if is_instance_valid(_night_view):
		# Bring the strongest channel to full brightness while preserving the hue.
		var peak := color.v
		if peak > 0.0:
			color = Color(color.r / peak, color.g / peak, color.b / peak, color.a)
		_night_view.abdomen_color = color

func _sync_night_view_visibility() -> void:
	if is_instance_valid(_night_view):
		_night_view.visible = is_visible_in_tree()
		_night_view._abdomen_shape.visible = _abdomen_shape.is_visible_in_tree()

func _draw() -> void:
	if _draw_as_night_view:
		_draw_head_and_thorax(Color.WHITE, Color.WHITE)
		return
	var side := Vector2(-_forward.y, _forward.x)
	for pair in range(3):
		var origin := _forward * (pair - 1) * 2.0
		for sign_value in [-1.0, 1.0]:
			var foot: Vector2 = origin + side * sign_value * 3.5 + _forward * _leg_phase * sign_value
			draw_line(origin, foot.round(), legs_color, 1.0)
	_draw_head_and_thorax(head_color, thorax_color)
	for sign_value in [-1.0, 1.0]:
		draw_line(_forward * 4.0, (_forward * 6.0 + side * sign_value * 2.0).round(), thorax_color, 1.0)

func _draw_head_and_thorax(head: Color, thorax: Color) -> void:
	draw_circle(Vector2.ZERO, 1.5, thorax)
	draw_circle(_forward * 3.0, 1.7, head)
