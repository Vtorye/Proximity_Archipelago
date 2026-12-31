extends TextureProgressBar
## Read the lighting timeline directly so pause, speed and restored time stay in sync.

@export var sun: Texture2D
@export var moon: Texture2D
@export var daylight_color: Color
@export var night_color: Color

var _cycle: DayNightCycle

func configure(cycle: DayNightCycle) -> void:
	_cycle = cycle
	_cycle.calendar_changed.connect(_refresh_phase)
	_refresh_phase()

func _refresh_phase() -> void:
	var night := _cycle.phase in [DayNightCycle.Phase.NIGHT, DayNightCycle.Phase.PREDAWN]
	texture_over = moon if night else sun
	tint_progress = night_color if night else daylight_color
	ratio = _cycle.capture_time() / _cycle.day_duration()

func _process(_delta: float) -> void:
	if is_instance_valid(_cycle):
		ratio = _cycle.capture_time() / _cycle.day_duration()
