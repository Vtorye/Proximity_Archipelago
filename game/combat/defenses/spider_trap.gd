class_name SpiderTrap
extends Node2D
## Persistent enemy hazard. Stepping on it never consumes the trap.
var cell: Vector2i
var director: CombatDirector

func configure(combat: CombatDirector, origin: Vector2i) -> void:
	director = combat
	cell = origin

func trigger(ant: AntAgent) -> void:
	if ant.status == AntAgent.Status.DEAD: return
	ant.take_damage(director.rules.attack_damage if ant.role == AntAgent.Role.WARRIOR else ant.health, AntAgent.DeathCause.TRAP)
