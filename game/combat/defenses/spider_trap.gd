class_name SpiderTrap
extends Node2D
## Persistent enemy hazard. Stepping on it never consumes the trap.
var cell: Vector2i
var director: CombatDirector
@export var sprite: Sprite2D

func configure(combat: CombatDirector, origin: Vector2i) -> void:
	director = combat
	cell = origin
	# Preserve the scene's authored scale while fitting the source texture to a cell.
	var size := Vector2.ONE * director.world.route_service.cell_size()
	sprite.scale *= size / sprite.texture.get_size()

func trigger(ant: AntAgent) -> void:
	if ant.status == AntAgent.Status.DEAD: return
	ant.take_damage(director.rules.attack_damage if ant.role == AntAgent.Role.WARRIOR else ant.health, AntAgent.DeathCause.TRAP)
