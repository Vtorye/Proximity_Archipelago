class_name MatchController
extends Node
## Owns the match rules: countdown, victory and defeat. Receives its inventory explicitly before start.
##
## Victory: every type in tracked_types has at least target_amount in the world inventory.
## Defeat: the timer reaches 0 without victory.
## Only one result is ever produced per match.

enum Result { WIN, LOSS }
enum Reason { TARGET_REACHED, TIME_UP, COLONY_DESTROYED, QUEEN_DEFEATED, UNPAID_COMMISSION }

## Emitted once per whole second left (and once at start).
signal time_changed(seconds_left: int)
signal completed(summary: MatchSummary)

@export var match_duration: float = 180.0
@export var target_amount: int = 100
@export var tracked_types: Array[ResourceType] = []

var task_mode := false
var countdown_enabled := true
var countdown_suspended := false
var countdown_rate := 1.0
var time_remaining: float = 0.0
var _finished := false
var _started := false
var _last_seconds := -1
var _inventory: WorldInventory
var _duration_override := 0.0

func configure_duration_reduction(reduction: float, minimum: float) -> void:
	_duration_override = maxf(minimum, match_duration - reduction)

func starting_duration() -> float:
	return _duration_override if _duration_override > 0.0 else match_duration


func _ready() -> void:
	set_process(false)
	# Parent World creates its inventory in its own _ready(), which runs after this one.
	# It calls start() explicitly after the complete world has been configured.


func _exit_tree() -> void:
	_started = false
	set_process(false)
	if is_instance_valid(_inventory) and _inventory.changed.is_connected(_on_inventory_changed):
		_inventory.changed.disconnect(_on_inventory_changed)
	_inventory = null


func is_finished() -> bool:
	return _finished


func start(stock: WorldInventory) -> bool:
	if _started or _finished or stock == null or tracked_types.is_empty():
		return false
	if starting_duration() <= 0.0 or target_amount <= 0:
		return false
	for type in tracked_types:
		if type == null or not stock.is_registered(type):
			return false
	_inventory = stock
	if not _inventory.changed.is_connected(_on_inventory_changed):
		_inventory.changed.connect(_on_inventory_changed)
	time_remaining = starting_duration()
	_started = true
	_last_seconds = ceili(time_remaining)
	time_changed.emit(_last_seconds)
	set_process(true)
	_evaluate.call_deferred()
	return true


func _process(delta: float) -> void:
	reduce_time(delta * countdown_rate)


func reduce_time(seconds: float) -> void:
	if not is_countdown_running():
		return
	if seconds <= 0.0 or not is_finite(seconds):
		return
	time_remaining = maxf(0.0, time_remaining - seconds)
	var remaining := ceili(time_remaining)
	if remaining != _last_seconds:
		_last_seconds = remaining
		time_changed.emit(remaining)
	if time_remaining <= 0.0:
		# Victory wins over timeout if both hold in the same frame.
		if _targets_met():
			_finish(Result.WIN, Reason.TARGET_REACHED)
		else:
			_finish(Result.LOSS, Reason.TIME_UP)


func _on_inventory_changed() -> void:
	if _finished or not _started:
		return
	# Deferred: the change may come from inside BuildController.try_build() or demolish_at(),
	# where a command may still be running. Recheck after the complete operation.
	_evaluate.call_deferred()

func _evaluate() -> void:
	# Recheck committed stock instead of latching an intermediate inventory value.
	if _started and not _finished and _targets_met():
		_finish(Result.WIN, Reason.TARGET_REACHED)

func stop() -> void:
	_started = false
	set_process(false)

func _targets_met() -> bool:
	if task_mode or _inventory == null or tracked_types.is_empty():
		return false
	for type in tracked_types:
		if _inventory.quantity(type) < target_amount:
			return false
	return true


func _finish(result: Result, reason: Reason) -> void:
	if _finished:
		return
	_finished = true
	_started = false
	set_process(false)
	var cause: StringName = &"colony_destroyed" if reason == Reason.COLONY_DESTROYED else (&"target_reached" if reason == Reason.TARGET_REACHED else &"time_up")
	if reason == Reason.QUEEN_DEFEATED:
		cause = &"queen_defeated"
	elif reason == Reason.UNPAID_COMMISSION:
		cause = &"unpaid_commission"
	var summary: MatchSummary = MatchSummary.capture(result == Result.WIN, cause, time_remaining, _inventory)
	completed.emit(summary)

func lose_colony() -> void:
	if _started and not _finished: _finish(Result.LOSS, Reason.COLONY_DESTROYED)

func lose_unpaid_commission() -> void:
	if is_active():
		_finish(Result.LOSS, Reason.UNPAID_COMMISSION)

func add_time(seconds: float) -> void:
	if _finished or not _started or seconds < 0 or not is_finite(seconds): return
	time_remaining += seconds
	_last_seconds = ceili(time_remaining)
	time_changed.emit(_last_seconds)

func reset_countdown(seconds: float) -> void:
	time_remaining = seconds
	_last_seconds = ceili(seconds)
	time_changed.emit(_last_seconds)

func complete_objective() -> void:
	if _started and not _finished: _finish(Result.WIN, Reason.TARGET_REACHED)

func complete_campaign() -> void:
	if _started and not _finished: _finish(Result.WIN, Reason.QUEEN_DEFEATED)

func is_active() -> bool:
	return _started and not _finished

func is_countdown_running() -> bool:
	return is_active() and countdown_enabled and not countdown_suspended
