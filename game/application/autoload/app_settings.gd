extends Node
## Persists working settings. Presentation reads this boundary; gameplay has no dependency.
signal text_size_changed
signal language_changed
signal grid_visibility_changed
signal dialogue_text_shake_changed
signal quit_requested
const PATH := "user://settings.cfg"
@export var defaults: AppDefaults = preload("res://game/application/app_defaults.tres")
@export var sounds: SoundCatalog = preload("res://game/application/audio/sound_catalog.tres")

@export_group("Music")
## Optional menu track. Enable looping in its import settings.
@export_file("*.ogg") var menu_music_path: String
## Optional gameplay tracks. Disable individual loops so the shuffled playlist can advance.
@export_file("*.ogg") var background_music_paths: Array[String] = []
## Time for the menu and gameplay tracks to crossfade when switching screens.
@export_range(0.0, 3.0, 0.01, "suffix:s") var music_crossfade_duration := 0.65
## Playback speed during a player-initiated pause, relative to normal speed.
@export_range(0.1, 1.0, 0.01) var paused_music_speed := 0.75
@export_range(0.0, 2.0, 0.01, "suffix:s") var music_speed_transition := 0.35

var master_volume: float
var music_volume: float
var fullscreen: bool
var show_grid: bool
var dialogue_text_shake: bool
## Empty keeps the system locale until the player chooses a language.
var language := ""
const TYPOGRAPHY: UiTypography = ColonyStyle.TYPOGRAPHY
var text_size: int = clampi(TYPOGRAPHY.default_index, 0, TYPOGRAPHY.minimum_sizes.size() - 1):
	set(value):
		text_size = clampi(value, 0, TYPOGRAPHY.minimum_sizes.size() - 1)
@onready var _click: AudioStreamPlayer = $Click
@onready var _hover: AudioStreamPlayer = $Hover
@onready var _popup: AudioStreamPlayer = $Popup
@onready var _menu_music: AudioStreamPlayer = $MenuMusic
@onready var _gameplay_music: AudioStreamPlayer = $GameplayMusic
var _applied_text_size := text_size
var _applied_show_grid := show_grid
var _applied_dialogue_text_shake := dialogue_text_shake
var _music_in_menu := false
var _music_crossfade: Tween
var _gameplay_tracks: Array[AudioStreamOggVorbis] = []
var _gameplay_track_index := -1
var _music_speed_target := 1.0
var _music_speed_tween: Tween

func _ready() -> void:
	_click.stream = sounds.ui_click
	_click.volume_db = sounds.ui_click_volume_db
	_hover.stream = sounds.ui_hover
	_hover.volume_db = sounds.ui_hover_volume_db
	_popup.stream = sounds.popup_open
	_popup.volume_db = sounds.popup_volume_db
	_tree_bind_hover_feedback()
	get_tree().node_added.connect(_bind_hover_feedback)
	get_window().close_requested.connect(quit_game)
	master_volume = defaults.master_volume
	music_volume = defaults.music_volume
	fullscreen = defaults.fullscreen
	show_grid = defaults.show_grid
	dialogue_text_shake = defaults.dialogue_text_shake
	var config := ConfigFile.new()
	if config.load(PATH) == OK:
		language = str(config.get_value("interface", "language", ""))
		if language not in ["en", "ru"]:
			language = ""
		master_volume = clampf(float(config.get_value("audio", "master", defaults.master_volume)), 0.0, 100.0)
		music_volume = clampf(float(config.get_value("audio", "music", defaults.music_volume)), 0.0, 100.0)
		fullscreen = bool(config.get_value("video", "fullscreen", defaults.fullscreen))
		show_grid = bool(config.get_value("interface", "grid", defaults.show_grid))
		dialogue_text_shake = bool(config.get_value("interface", "dialogue_text_shake", defaults.dialogue_text_shake))
		var migrated: int = TYPOGRAPHY.default_index
		if config.has_section_key("interface", "scale"):
			var legacy: float = float(config.get_value("interface", "scale"))
			migrated = roundi((legacy - 0.5) / 0.25)
		text_size = int(config.get_value("interface", "text_size", migrated))
	apply()

func play_background_music(in_menu: bool) -> void:
	var incoming := _menu_music if in_menu else _gameplay_music
	var outgoing := _gameplay_music if in_menu else _menu_music
	if quitting or (_music_in_menu == in_menu and incoming.playing):
		return
	_music_in_menu = in_menu
	if _music_crossfade != null:
		_music_crossfade.kill()
	if not incoming.playing:
		incoming.volume_linear = 0.0
		if in_menu:
			_menu_music.stream = _load_music_track(menu_music_path)
			if _menu_music.stream != null:
				_menu_music.play()
		else:
			_start_gameplay_music()

	_music_crossfade = create_tween().set_ignore_time_scale(true).set_parallel()
	_music_crossfade.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_music_crossfade.tween_property(incoming, "volume_linear", 1.0, music_crossfade_duration)
	_music_crossfade.tween_property(outgoing, "volume_linear", 0.0, music_crossfade_duration)
	_music_crossfade.chain().tween_callback(_stop_faded_music.bind(outgoing))

func _stop_faded_music(player: AudioStreamPlayer) -> void:
	player.stop()
	player.stream = null
	if player == _gameplay_music:
		_gameplay_tracks.clear()

func _start_gameplay_music() -> void:
	# AudioStreamPlaylist mixes at a fixed speed. Play each track directly so pitch_scale works.
	_gameplay_tracks.clear()
	for path in background_music_paths:
		var track := _load_music_track(path)
		if track != null and not _gameplay_tracks.has(track):
			_gameplay_tracks.append(track)
	_gameplay_track_index = -1
	_play_next_gameplay_track()

func _play_next_gameplay_track() -> void:
	if quitting or _gameplay_tracks.is_empty():
		return
	_gameplay_track_index = (_gameplay_track_index + 1) % _gameplay_tracks.size()
	if _gameplay_track_index == 0:
		_gameplay_tracks.shuffle()
		if _gameplay_tracks.size() > 1 and _gameplay_tracks[0] == _gameplay_music.stream:
			var repeated_track: AudioStreamOggVorbis = _gameplay_tracks.pop_front()
			_gameplay_tracks.insert(randi_range(1, _gameplay_tracks.size()), repeated_track)
	_gameplay_music.stream = _gameplay_tracks[_gameplay_track_index]
	_gameplay_music.play()

func set_music_paused(paused: bool) -> void:
	var target := paused_music_speed if paused else 1.0
	if quitting or is_equal_approx(target, _music_speed_target):
		return
	_music_speed_target = target
	if _music_speed_tween != null:
		_music_speed_tween.kill()
	_music_speed_tween = create_tween().set_ignore_time_scale(true)
	_music_speed_tween.tween_property(_gameplay_music, "pitch_scale", target, music_speed_transition)

func _load_music_track(path: String) -> AudioStreamOggVorbis:
	# In an editor checkout the .import file may exist without the optional OGG.
	if path.is_empty() or (OS.has_feature("editor") and not FileAccess.file_exists(path)):
		return null
	if not ResourceLoader.exists(path, "AudioStream"):
		return null
	return load(path) as AudioStreamOggVorbis

func minimum_text_size() -> int:
	return TYPOGRAPHY.minimum_sizes[text_size]

func apply() -> void:
	var locale_changed := not language.is_empty() and TranslationServer.get_locale() != language
	if locale_changed:
		TranslationServer.set_locale(language)
	_apply_bus_volume(0, master_volume)
	var music_bus := AudioServer.get_bus_index(_gameplay_music.bus)
	if music_bus > 0:
		_apply_bus_volume(music_bus, music_volume)
	if DisplayServer.get_name() != "headless":
		var mode: DisplayServer.WindowMode = DisplayServer.window_get_mode()
		var was_fullscreen: bool = mode in [DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]
		if fullscreen != was_fullscreen:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	if _applied_text_size != text_size:
		_applied_text_size = text_size
		text_size_changed.emit()
	if _applied_show_grid != show_grid:
		_applied_show_grid = show_grid
		grid_visibility_changed.emit()
	if _applied_dialogue_text_shake != dialogue_text_shake:
		_applied_dialogue_text_shake = dialogue_text_shake
		dialogue_text_shake_changed.emit()
	if locale_changed:
		language_changed.emit()

func _apply_bus_volume(bus: int, volume: float) -> void:
	var volume_db := linear_to_db(maxf(volume / 100.0, 0.0001))
	if not is_equal_approx(AudioServer.get_bus_volume_db(bus), volume_db):
		AudioServer.set_bus_volume_db(bus, volume_db)
	var mute := volume <= 0.0
	if AudioServer.is_bus_mute(bus) != mute:
		AudioServer.set_bus_mute(bus, mute)

func save() -> Error:
	var config := ConfigFile.new()
	config.set_value("audio", "master", master_volume)
	config.set_value("audio", "music", music_volume)
	config.set_value("video", "fullscreen", fullscreen)
	config.set_value("interface", "grid", show_grid)
	config.set_value("interface", "dialogue_text_shake", dialogue_text_shake)
	config.set_value("interface", "text_size", text_size)
	config.set_value("interface", "language", language)
	apply()
	return config.save(PATH)

func reset_defaults() -> Error:
	master_volume = defaults.master_volume
	music_volume = defaults.music_volume
	fullscreen = defaults.fullscreen
	show_grid = defaults.show_grid
	dialogue_text_shake = defaults.dialogue_text_shake
	text_size = TYPOGRAPHY.default_index
	return save()

func play_click() -> void:
	if _click != null and master_volume > 0.0:
		_click.play()

func play_hover() -> void:
	if _hover != null and master_volume > 0.0:
		_hover.play()

func play_popup_open() -> void:
	if _popup != null and master_volume > 0.0:
		_popup.stream = sounds.popup_open
		_popup.play()

func play_popup_close() -> void:
	if _popup != null and master_volume > 0.0:
		_popup.stream = sounds.popup_close
		_popup.play()

func _tree_bind_hover_feedback() -> void:
	for node in get_tree().root.find_children("*", "BaseButton", true, false):
		_bind_hover_feedback(node)

func _bind_hover_feedback(node: Node) -> void:
	if node is BaseButton and not node.mouse_entered.is_connected(play_hover):
		node.mouse_entered.connect(play_hover)

var quitting := false

func stop_audio() -> void:
	if _music_crossfade != null:
		_music_crossfade.kill()
	if _music_speed_tween != null:
		_music_speed_tween.kill()
	for player: AudioStreamPlayer in [_click, _hover, _popup, _menu_music, _gameplay_music]:
		if is_instance_valid(player):
			player.stop()
			player.stream = null

func quit_game(exit_code: int = 0) -> void:
	if quitting:
		return
	quitting = true
	quit_requested.emit()
	stop_audio()
	# stop() queues a fade on the audio thread, then native cleanup runs on a frame.
	# Cover an in-flight mix block and the following fade block using real time:
	# fixed-FPS runs and accelerated matches can advance scene timers before a mix.
	var mix_period := AudioServer.get_time_since_last_mix() + AudioServer.get_time_to_next_mix()
	var drain_until := Time.get_ticks_usec() + ceili(mix_period * 2.0 * 1_000_000.0)
	while Time.get_ticks_usec() < drain_until:
		await get_tree().process_frame
	await get_tree().process_frame
	get_tree().quit(exit_code)

func _exit_tree() -> void:
	stop_audio()
