@tool
class_name AntBody
extends Node2D
## Draws the shared map ant from its facing and stride pose.

@export var abdomen_color := Color.WHITE:
	set(value):
		abdomen_color = value
		queue_redraw()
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

func set_pose(forward: Vector2, leg_phase: float, abdomen_tint := Color.WHITE) -> void:
	_forward = forward
	_leg_phase = leg_phase
	_abdomen_tint = abdomen_tint
	queue_redraw()

func _draw() -> void:
	var side := Vector2(-_forward.y, _forward.x)
	for pair in range(3):
		var origin := _forward * (pair - 1) * 2.0
		for sign_value in [-1.0, 1.0]:
			var foot: Vector2 = origin + side * sign_value * 3.5 + _forward * _leg_phase * sign_value
			draw_line(origin, foot.round(), legs_color, 1.0)
	draw_circle(-_forward * 3.0, 2.0, abdomen_color * _abdomen_tint)
	draw_circle(Vector2.ZERO, 1.5, thorax_color)
	draw_circle(_forward * 3.0, 1.7, head_color)
	for sign_value in [-1.0, 1.0]:
		draw_line(_forward * 4.0, (_forward * 6.0 + side * sign_value * 2.0).round(), thorax_color, 1.0)
