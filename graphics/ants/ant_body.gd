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
## Use the thorax color for the entire body outside the role-colored abdomen.
@export var unified_body_color := false:
	set(value):
		unified_body_color = value
		queue_redraw()

var _forward := Vector2.UP
var _leg_phase := 0.0
var _abdomen_tint := Color.WHITE
var _abdomen_glow_brightness := 1.0
var _night_amount := 0.0
var _night_body_color := Color.WHITE
@onready var _abdomen_pivot: Node2D = $AbdomenPivot
@onready var _abdomen_shape: Polygon2D = $AbdomenPivot/Abdomen/Fill

func _ready() -> void:
	_update_abdomen_colors()

func set_pose(forward: Vector2, leg_phase: float, abdomen_tint := Color.WHITE, glow_brightness := 1.0) -> void:
	_forward = forward
	_leg_phase = leg_phase
	_abdomen_pivot.rotation = Vector2.UP.angle_to(forward)
	if _abdomen_tint != abdomen_tint or _abdomen_glow_brightness != glow_brightness:
		_abdomen_tint = abdomen_tint
		_abdomen_glow_brightness = glow_brightness
		_update_abdomen_colors()
	queue_redraw()

func set_night_colors(amount: float, body_color: Color) -> void:
	_night_amount = amount
	_night_body_color = body_color
	_update_abdomen_colors()
	queue_redraw()

func _update_abdomen_colors() -> void:
	var color := abdomen_color * _abdomen_tint
	var peak := color.v
	if peak > 0.0 and _night_amount > 0.0:
		# Scale the role color to its configured night brightness while preserving its hue.
		var glow_scale := _abdomen_glow_brightness / peak
		var lit := Color(color.r * glow_scale, color.g * glow_scale, color.b * glow_scale, color.a)
		color = color.lerp(lit, _night_amount)
	_abdomen_shape.color = color

func _draw() -> void:
	var body := thorax_color.lerp(_night_body_color, _night_amount)
	var head := body if unified_body_color else head_color
	var legs := body if unified_body_color else legs_color
	var side := Vector2(-_forward.y, _forward.x)
	for pair in range(3):
		var origin := _forward * (pair - 1) * 2.0
		for sign_value in [-1.0, 1.0]:
			var foot: Vector2 = origin + side * sign_value * 3.5 + _forward * _leg_phase * sign_value
			draw_line(origin, foot.round(), legs, 1.0)
	draw_circle(Vector2.ZERO, 1.5, body)
	draw_circle(_forward * 3.0, 1.7, head)
	for sign_value in [-1.0, 1.0]:
		draw_line(_forward * 4.0, (_forward * 6.0 + side * sign_value * 2.0).round(), body, 1.0)
