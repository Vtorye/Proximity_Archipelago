class_name RoadMiracle
extends Node2D
## The crack sits over the original path. Repair leaves its real terrain and traffic intact.

signal healed
signal offered
signal healing_started(duration: float)

@export var healing_timer: Timer
var healing := false

func offer_at(point: Vector2) -> void:
	global_position = point
	offered.emit()

func heal() -> void:
	if healing:
		return
	healing = true
	healing_started.emit(healing_timer.wait_time)
	healing_timer.start()

func _on_healing_timeout() -> void:
	healed.emit()
