class_name CampaignFinale
extends Node
## Resolves the two endgame routes on the authored final island.

signal changed
signal revelation_requested
signal queen_defeated

enum RouteKind { UNDECIDED, ASSAULT, PLOT }

@export var assault: ProgressionUnlock
@export var plot: ProgressionUnlock
@export var rendezvous: Marker2D
@export var gate_marker: Marker2D
@export var guard_posts: Array[Marker2D] = []
@export_range(1, 20, 1) var required_warriors := 3
## The palace guard leaves its posts at the start of this raid.
@export_range(0, 20) var diversion_wave := 0

var revealed := false
var route := RouteKind.UNDECIDED
var _world: World

func configure(world: World) -> void:
	_world = world
	_world.queen.navigation = _world.route_service
	_world.queen.map = _world.map as TerrainMap
	_world.queen.died.connect(_on_queen_died)
	_world.queen.arrived.connect(_on_queen_arrived)
	_world.progression.changed.connect(changed.emit)
	_world.combat.spawner.wave_started.connect(changed.emit)
	_world.population.changed.connect(changed.emit)
	_world.build_controller.changed.connect(changed.emit)

func reveal() -> void:
	if revealed or not _world.match_controller.is_active():
		return
	revealed = true
	revelation_requested.emit()
	_world.progression.changed.emit()

func warrior_count() -> int:
	var living := 0
	for ant in _world.population.agents():
		if ant.role == AntAgent.Role.WARRIOR and ant.status != AntAgent.Status.DEAD:
			living += 1
	return living

func waves_remaining() -> int:
	return maxi(0, diversion_wave - _world.combat.spawner.number)

func can_assault() -> bool:
	return _ready_for(assault) and warrior_count() >= required_warriors

func can_plot() -> bool:
	return _ready_for(plot) and not _world.queen.route_to(_cell(rendezvous)).is_empty()

func launch_assault() -> void:
	if not can_assault():
		return
	route = RouteKind.ASSAULT
	var gate := _world.registry.at(_cell(gate_marker)) as Gate
	if gate != null and not gate.is_open():
		gate.set_open(true)
		_world.route_service.update_cells(gate.footprint(), _world.registry.blocked_cells())
	for post in guard_posts:
		_world.combat.spawn_spider(_cell(post))
	_world.combat.assault_target = _world.queen
	changed.emit()

func launch_plot() -> void:
	if not can_plot() or not _world.queen.depart(_cell(rendezvous)):
		return
	route = RouteKind.PLOT
	changed.emit()

func _ready_for(upgrade: ProgressionUnlock) -> bool:
	return _world.match_controller.is_active() and revealed and waves_remaining() == 0 and route == RouteKind.UNDECIDED and _world.progression.has_purchase(upgrade)

func _cell(marker: Marker2D) -> Vector2i:
	return _world.route_service.world_to_cell(marker.global_position)

func _on_queen_arrived() -> void:
	if route == RouteKind.PLOT and _world.match_controller.is_active():
		_world.queen.take_damage(_world.queen.health)

func _on_queen_died() -> void:
	if route != RouteKind.UNDECIDED and _world.match_controller.is_active():
		queen_defeated.emit()

func capture_state() -> Dictionary:
	return {"revealed": revealed, "route": int(route), "health": _world.queen.health, "position": _world.queen.position}

func restore_state(state: Dictionary) -> void:
	if state.is_empty():
		return
	revealed = state.revealed
	route = state.route as RouteKind
	_world.queen.health = state.health
	_world.queen.position = state.position
	if route == RouteKind.ASSAULT:
		_world.combat.assault_target = _world.queen
	elif route == RouteKind.PLOT and _world.queen.health > 0:
		_world.queen.depart(_cell(rendezvous))

## Allow a broken plot route to be reconnected if the player changes roads mid-move.
func can_cancel_plot() -> bool:
	return route == RouteKind.PLOT and _world.queen.route_to(_cell(rendezvous)).is_empty()

func cancel_plot() -> void:
	if can_cancel_plot():
		_world.queen.walking = false
		route = RouteKind.UNDECIDED
		changed.emit()
