extends MenuBase

func _ready() -> void:
	%Back.pressed.connect(AppSettings.play_click)
	%Back.pressed.connect(func(): close_requested.emit(self))
