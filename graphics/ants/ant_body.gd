@tool
class_name AntBody
extends Node2D
## Draws a stride frame in local space so the body turns as one piece.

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

var _leg_phase := 0.0
var _abdomen_tint := Color.WHITE
var _abdomen_glow_brightness := 1.0
var _night_amount := 0.0
var _night_body_color := Color.WHITE
@onready var _abdomen_shape: Polygon2D = $Abdomen/Fill

func _ready() -> void:
	_update_abdomen_colors()

func set_pose(leg_phase: float, abdomen_tint := Color.WHITE, glow_brightness := 1.0) -> void:
	_leg_phase = leg_phase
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
	for pair in range(3):
		var origin := Vector2.UP * (pair - 1) * 2.0
		for sign_value in [-1.0, 1.0]:
			var foot: Vector2 = origin + Vector2(3.5, -_leg_phase) * sign_value
			draw_line(origin, foot.round(), legs, 1.0)
	draw_circle(Vector2.ZERO, 1.5, body)
	draw_circle(Vector2(0, -3), 1.7, head)
	for sign_value in [-1.0, 1.0]:
		draw_line(Vector2(0, -4), Vector2(sign_value * 2.0, -6.0), body, 1.0)
