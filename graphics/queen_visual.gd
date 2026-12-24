extends Node2D

@export var queen: QueenActor
@export var health_bar: ProgressBar
@export var ant_body: AntBody
@export_range(0.0, 60.0, 0.1, "or_greater") var stride_frequency := 22.0

var _animation_time := 0.0

func _ready() -> void:
	queen.health_changed.connect(_refresh_health)
	queen.presence_changed.connect(_refresh_presence)
	queen.movement_advanced.connect(_advance)
	queen.movement_stopped.connect(_stop)
	health_bar.max_value = queen.maximum_health
	_refresh_health()
	_refresh_presence()

func _refresh_health() -> void:
	health_bar.value = queen.health

func _refresh_presence() -> void:
	visible = queen.present

func _advance(direction: Vector2, delta: float) -> void:
	if ant_body != null:
		_animation_time += delta
		ant_body.rotation = direction.angle() + PI * 0.5
		ant_body.set_pose(Vector2.UP, sin(_animation_time * stride_frequency))

func _stop() -> void:
	if ant_body != null:
		ant_body.set_pose(Vector2.UP, 0.0)
