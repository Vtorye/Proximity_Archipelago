extends "res://dev/tests/ui_runner.gd"
## Native/Xvfb regression: a minimized test window must not strand capture().
@onready var _swatch: ColorRect = %Swatch
var _minimized_during_wait := false

func _run() -> void:
	await frames(20)
	var red := await capture("01-red", 1)
	expect(_center(red).is_equal_approx(Color.RED), "the initial capture contains the authored red swatch")
	get_window().mode = Window.MODE_MAXIMIZED
	await frames(20)
	var mode := get_window().mode
	expect(mode == Window.MODE_MAXIMIZED, "the native fixture establishes a non-default drawable window mode")
	_swatch.color = Color.BLUE
	get_window().mode = Window.MODE_MINIMIZED
	await frames(20)
	expect(get_window().mode == Window.MODE_MINIMIZED and not DisplayServer.window_can_draw(), "the native window is actually minimized before requesting capture")
	var blue := await capture("02-restored-blue", 1)
	expect(get_window().mode == mode, "capture restores the last drawable native window mode")
	expect(_center(blue).is_equal_approx(Color.BLUE), "restoring for capture renders fresh blue pixels instead of the earlier red frame")
	_swatch.color = Color.GREEN
	_minimize_pending.call_deferred()
	var green := await capture("03-pending-green", 1)
	expect(_minimized_during_wait and _center(green).is_equal_approx(Color.GREEN), "minimizing after capture starts still completes with fresh green pixels")
	expect(get_window().mode == mode, "the after-await minimize race also preserves the last drawable mode")
	_finish()
	AppSettings.quit_game(0 if failures.is_empty() else 1)

func _minimize_pending() -> void:
	_minimized_during_wait = _capture_pending
	get_window().mode = Window.MODE_MINIMIZED
	_trace("minimized_during_capture")

func _center(image: Image) -> Color:
	return image.get_pixel(image.get_width() / 2, image.get_height() / 2)
