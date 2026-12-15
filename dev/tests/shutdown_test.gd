extends Node
## Checks actual mixer retirement and failure-code propagation at application shutdown.
# A nonzero sentinel proves the application boundary preserves test failure codes.
const EXIT_CODE := 7
var _playback: WeakRef
@onready var _voice: AudioStreamPlayer = $Voice

func _ready() -> void:
	Engine.time_scale = float(OS.get_cmdline_user_args()[0])
	_voice.play()
	_playback = weakref(_voice.get_stream_playback())
	AppSettings.play_click()
	AppSettings.play_hover()
	AppSettings.play_popup_open()
	_voice.stop()
	AppSettings.quit_game(EXIT_CODE)

func _exit_tree() -> void:
	assert(_playback.get_ref() == null, "shutdown retires native audio playback before quitting")
	print("AUDIO SHUTDOWN PASS at ", Engine.time_scale, "x")
