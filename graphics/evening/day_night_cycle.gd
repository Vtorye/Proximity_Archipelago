class_name DayNightCycle
extends Node
## The lighting animation is the world clock. Its markers set the phase boundaries.

enum Phase { MORNING, NOON, EVENING, NIGHT, PREDAWN }

signal night_amount_changed(amount: float)
## Also emitted after a seek, unlike the gameplay events below.
signal calendar_changed
signal day_started(day: int)
signal night_started(day: int)

var day_number := 1
var phase: Phase = Phase.MORNING

## Current night intensity driven by the AnimationPlayer.
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var night_amount := 0.0:
	set(value):
		if value == night_amount:
			return
		night_amount = value
		night_amount_changed.emit(night_amount)

var _boundaries: PackedFloat64Array
@onready var _timeline: AnimationPlayer = $Timeline

func _ready() -> void:
	var cycle := _timeline.get_animation(&"day_cycle")
	for marker: StringName in [&"Noon", &"Evening", &"Night", &"Predawn"]:
		var time := cycle.get_marker_time(marker)
		if time <= 0.0 or time >= cycle.length or (not _boundaries.is_empty() and time <= _boundaries[-1]):
			push_error("Day cycle needs ordered markers inside the animation: " + marker)
			set_process(false)
			return
		_boundaries.append(time)
	_boundaries.append(cycle.length)

func _process(delta: float) -> void:
	advance_time(delta)

## Visit every boundary even if fast-forward crosses several in one frame.
func advance_time(seconds: float) -> void:
	if seconds <= 0.0 or not is_finite(seconds):
		return
	var target := capture_time() + seconds
	while target >= _boundaries[phase]:
		if phase == Phase.PREDAWN:
			target -= _timeline.current_animation_length
			day_number += 1
			phase = Phase.MORNING
			_timeline.seek(0.0, true)
		else:
			var boundary := _boundaries[phase]
			phase = (phase + 1) as Phase
			_timeline.seek(boundary, true)
		calendar_changed.emit()
		if phase == Phase.MORNING:
			day_started.emit(day_number)
			# A missed payment can end the match in the middle of fast-forward.
			if not is_processing():
				return
		elif phase == Phase.NIGHT:
			night_started.emit(day_number)
	# Manual playback lets event listeners observe the exact marker before the
	# remainder of the frame advances the same animation that drives lighting.
	_timeline.advance(target - capture_time())

func capture_time() -> float:
	return _timeline.current_animation_position

func day_duration() -> float:
	return _timeline.current_animation_length

## Save preflight also uses the authored marker on a world outside the tree.
func night_start_time() -> float:
	return $Timeline.get_animation(&"day_cycle").get_marker_time(&"Night")

func restore_time(seconds: float, day: int = 1) -> void:
	var position := fposmod(seconds, _timeline.current_animation_length)
	day_number = day
	phase = _boundaries.bsearch(position, false) as Phase
	_timeline.seek(position, true)
	calendar_changed.emit()
