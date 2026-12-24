extends Node2D
## Displays shots and damaged building health from combat state.

@export var combat: CombatDirector
@export var health_bar_offset := Vector2(-6, -10)
@export var health_bar_size := Vector2(12, 2)
@export_range(0.01, 2.0, 0.01, "suffix:s") var bolt_lifetime := 0.12
@export_range(0.1, 8.0, 0.1) var bolt_width := 1.0

class Bolt:
	var origin: Vector2
	var target: Vector2
	var remaining: float

var _bolts: Array[Bolt] = []

func _ready() -> void:
	combat.tower_fired.connect(_show_shot)
	combat.changed.connect(queue_redraw)

func _show_shot(origin: Vector2, target: Vector2) -> void:
	var bolt := Bolt.new()
	bolt.origin = to_local(origin)
	bolt.target = to_local(target)
	bolt.remaining = bolt_lifetime
	_bolts.append(bolt)

func _physics_process(delta: float) -> void:
	if not combat.running() or _bolts.is_empty():
		return
	for index in range(_bolts.size() - 1, -1, -1):
		var bolt := _bolts[index]
		bolt.remaining -= delta
		if bolt.remaining <= 0.0:
			_bolts.remove_at(index)
	queue_redraw()

func _draw() -> void:
	if combat.world == null:
		return
	for building in combat.world.registry.all():
		var current := combat.health(building)
		var maximum := combat.maximum_health(building)
		if current <= 0 or current >= maximum:
			continue
		var point := to_local(building.global_position) + health_bar_offset
		draw_rect(Rect2(point, health_bar_size), ColonyStyle.color(&"enemy_bar_background"))
		draw_rect(Rect2(point, Vector2(health_bar_size.x * current / maximum, health_bar_size.y)), ColonyStyle.color(&"health_fill"))
	for bolt in _bolts:
		draw_line(bolt.origin, bolt.target, ColonyStyle.color(&"tower_bolt"), bolt_width)
