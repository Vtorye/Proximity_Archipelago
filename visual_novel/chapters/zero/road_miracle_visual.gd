extends Node2D

@export var miracle: RoadMiracle
@export_range(0.05, 0.95, 0.01) var seal_fraction := 0.65 / 1.45
@export var glow_color := Color("#fff1a1")
@export var burst_scale := Vector2(1.6, 1.6)

func _ready() -> void:
	miracle.offered.connect(show)
	miracle.healing_started.connect(_animate)
	miracle.healed.connect(hide)

func _animate(duration: float) -> void:
	var seal_seconds := duration * seal_fraction
	var fade_seconds := duration - seal_seconds
	var tween := create_tween().set_trans(Tween.TRANS_SINE)
	tween.tween_property($Crack, "modulate", glow_color, seal_seconds)
	tween.parallel().tween_property($Spark, "modulate:a", 1.0, seal_seconds)
	tween.parallel().tween_property($Spark, "scale", Vector2.ONE, seal_seconds)
	tween.tween_property($Crack, "scale", Vector2.ZERO, fade_seconds)
	tween.parallel().tween_property($Spark, "scale", burst_scale, fade_seconds)
	tween.parallel().tween_property($Spark, "modulate:a", 0.0, fade_seconds)
