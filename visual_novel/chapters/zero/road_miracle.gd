class_name RoadMiracle
extends Node2D
## The crack sits over the original path. Repair leaves its real terrain and traffic intact.

signal healed

@export_range(0.1, 3.0, 0.05, "suffix:s") var seal_seconds := 0.65
@export_range(0.1, 3.0, 0.05, "suffix:s") var fade_seconds := 0.8
@export var glow_color := Color("#fff1a1")
@export var burst_scale := Vector2(1.6, 1.6)
var healing := false

func heal() -> void:
	if healing:
		return
	healing = true
	var tween := create_tween().set_trans(Tween.TRANS_SINE)
	tween.tween_property($Crack, "modulate", glow_color, seal_seconds)
	tween.parallel().tween_property($Spark, "modulate:a", 1.0, seal_seconds)
	tween.parallel().tween_property($Spark, "scale", Vector2.ONE, seal_seconds)
	tween.tween_property($Crack, "scale", Vector2.ZERO, fade_seconds)
	tween.parallel().tween_property($Spark, "scale", burst_scale, fade_seconds)
	tween.parallel().tween_property($Spark, "modulate:a", 0.0, fade_seconds)
	await tween.finished
	hide()
	healed.emit()
