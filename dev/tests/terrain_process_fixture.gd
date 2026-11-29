extends Node
## Failure injection for the terrain launcher's evidence boundary; no game content.
var mode: String
var trace: FileAccess

func _ready() -> void:
	mode = OS.get_cmdline_user_args()[0]
	trace = FileAccess.open(OS.get_environment("COLONY_RUN_TRACE"), FileAccess.WRITE)
	get_window().close_requested.connect(func():
		_record("window_close")
		get_tree().quit())
	_record("start")
	match mode:
		"complete", "exit_error", "missing_terminal", "incomplete_report", "assertion_failure":
			var file := FileAccess.open(OS.get_environment("COLONY_CAPTURE_DIR").path_join("ui-report.json"), FileAccess.WRITE)
			file.store_string(JSON.stringify({"completed": mode != "incomplete_report", "assertions": 1, "failures": ["injected assertion"] if mode == "assertion_failure" else []}))
			file.close()
			if mode == "assertion_failure": print("UI FAIL injected assertion")
			elif mode != "missing_terminal": print("UI TESTS PASS")
			get_tree().quit(1 if mode in ["exit_error", "assertion_failure"] else 0)
		"early", "stale_report": get_tree().quit()
		"window_close": get_window().close_requested.emit()
		"signal": OS.kill(OS.get_process_id())
		"script_error": assert(false, "Injected terrain runner script failure")

func _exit_tree() -> void:
	_record("tree_exit")
	trace.close()

func _record(event: String) -> void:
	trace.store_line(JSON.stringify({"event": event, "frame": Engine.get_process_frames(), "stage": mode}))
	trace.flush()
