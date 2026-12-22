extends Node

@export
var manifest : Manifest

func _ready() -> void:
	Router.navigation_started.connect(_on_navigation_started)
	PauseController.pause_changed.connect(_on_pause_changed)
	if not Router.boot(manifest, %ScreenLayer, %MenuStack, %Fade):
		push_error("Boot: shell configuration failed")

func _on_navigation_started(key: StringName) -> void:
	AppSettings.play_background_music(key == &"main_menu")

func _on_pause_changed(_paused: bool) -> void:
	AppSettings.set_music_paused(PauseController.is_player_paused())
