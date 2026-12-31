class_name SpiderAgent
extends Node2D
## Mobile predator; target selection and world damage are owned by CombatDirector.
var director: CombatDirector
var health: int
var motion := AntMotion.new()
var _target: Node2D
var _retarget := 0.0
var _attack := 0.0
var _last_target_cell := TileGrid.NO_CELL
var _revision := -1
signal simulation_advanced(delta: float)
signal health_changed

func _ready() -> void:
	motion.navigation = director.world.route_service
	health = director.rules.spider_health

func maximum_health() -> int:
	return director.rules.spider_health

func take_damage(amount: int) -> void:
	if health <= 0 or amount <= 0: return
	health = maxi(0, health - amount)
	health_changed.emit()
	if health == 0:
		director.remove_spider(self)
		queue_free()

func _physics_process(delta: float) -> void:
	if health <= 0 or not director.running(): return
	_attack = maxf(0.0, _attack - delta)
	var warrior := director.assault_opponent(global_position)
	if warrior != null:
		_strike(warrior)
		simulation_advanced.emit(delta)
		return
	var navigation: RouteService = director.world.route_service
	var cell: Vector2i = navigation.world_to_cell(global_position)
	_retarget -= delta
	if _retarget <= 0 or not director.is_spider_target(_target, global_position):
		var next_target := director.prey(cell, global_position)
		if next_target != _target: _last_target_cell = TileGrid.NO_CELL
		_target = next_target
		_retarget = director.rules.spider_retarget_seconds
	if _target == null: return
	if director.can_melee(global_position, _target):
		_strike(_target)
	else:
		var target_cell: Vector2i = navigation.world_to_cell(_target.global_position)
		if target_cell != _last_target_cell or _revision != navigation.revision:
			motion.follow(director.approach(_target, cell), global_position)
			_last_target_cell = target_cell
			_revision = navigation.revision
		if motion.route != null and motion.route.is_valid():
			global_position = motion.step(global_position, director.rules.spider_speed, delta)
	simulation_advanced.emit(delta)

func _strike(target: Node2D) -> void:
	if _attack <= 0:
		director.damage(target, director.rules.attack_damage)
		_attack = director.rules.attack_seconds

func capture_state() -> Dictionary:
	return {"scene": scene_file_path, "position": position, "health": health, "_attack": _attack}

func restore_state(state: Dictionary) -> void:
	position = state.position
	health = state.health
	_attack = state._attack
	health_changed.emit()
