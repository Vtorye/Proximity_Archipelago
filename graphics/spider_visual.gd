extends Node2D
## Draws a spider and its current health.

@export var spider: SpiderAgent

@export_group("Appearance")
@export var body_shape := Rect2(-3, -4, 6, 7)
@export var marking_shape := Rect2(-2, -3, 4, 3)
@export var head_shape := Rect2(-2, 3, 4, 3)
@export var eyes: Array[Rect2] = [Rect2(-2, 5, 1, 1), Rect2(1, 5, 1, 1)]
@export var health_bar := Rect2(-5, -8, 10, 1)
@export_range(0.0, 32.0, 0.1, "or_greater") var stride_frequency := 12.0
@export_range(0.0, 8.0, 0.1, "or_greater") var stride_amplitude := 1.5

var _animation := 0.0

func _ready() -> void:
	spider.simulation_advanced.connect(_advance)
	spider.health_changed.connect(queue_redraw)

func _advance(delta: float) -> void:
	_animation += delta
	queue_redraw()

func _draw() -> void:
	for side in [-1, 1]:
		for index in range(4):
			var stride: int = roundi(sin(_animation * stride_frequency + index) * stride_amplitude)
			draw_line(Vector2(side * 2, index * 2 - 3), Vector2(side * 6, index * 3 - 5 + stride), ColonyStyle.color(&"spider_legs"), 1)
	draw_rect(body_shape, ColonyStyle.color(&"spider_body"))
	draw_rect(marking_shape, ColonyStyle.color(&"spider_marking"))
	draw_rect(head_shape, ColonyStyle.color(&"spider_head"))
	for eye in eyes:
		draw_rect(eye, ColonyStyle.color(&"spider_eyes"))
	if spider.health >= spider.maximum_health(): return
	draw_rect(health_bar, ColonyStyle.color(&"enemy_bar_background"))
	draw_rect(Rect2(health_bar.position, Vector2(health_bar.size.x * spider.health / maxi(1, spider.maximum_health()), health_bar.size.y)), ColonyStyle.color(&"health_fill"))
