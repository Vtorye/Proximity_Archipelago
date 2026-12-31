extends Screen

enum IslandLayout { SCATTERED, CENTRAL, CUSTOM }

const DayNightLighting := preload("res://graphics/evening/day_night_lighting.gd")

var _delete_path := ""
var controls: Dictionary[StringName, Button] = {}
@onready var _backdrop: Node2D = %Backdrop
@onready var _backdrop_camera: Camera2D = %BackdropCamera
@onready var _day_night_lighting: DayNightLighting = $Backdrop/DayNightLighting

func _ready() -> void:
	_start_backdrop()
	controls[&"play"] = %Play
	controls[&"maps"] = %Maps
	controls[&"settings"] = %Settings
	controls[&"credits"] = %Credits
	controls[&"language"] = %Language
	controls[&"quit"] = %Quit
	for button: Button in [%Play, %Maps, %Settings, %Credits, %Language, %Add, %Back, %Load, %Delete, %Start, %CancelNew, %LoadIsland]:
		button.pressed.connect(AppSettings.play_click)
	%Play.pressed.connect(_show_saves)
	%Maps.pressed.connect(func(): Router.goto(&"level_editor"))
	%Settings.pressed.connect(func(): Router.push_overlay(&"settings"))
	%Credits.pressed.connect(_show_credits)
	%Language.pressed.connect(_toggle_language)
	%Quit.pressed.connect(AppSettings.quit_game)
	%Back.pressed.connect(_show_actions)
	%Add.pressed.connect(_show_new_game)
	%CancelNew.pressed.connect(_close_new_game)
	%Start.pressed.connect(_start_game)
	%Mode.item_selected.connect(func(index: int):
		%EndlessOptions.visible = index == 1
		%SkipLessons.visible = index == 0)
	%WavesOption.toggled.connect(_update_starting_map)
	_update_starting_map(%WavesOption.button_pressed)
	%SaveList.item_activated.connect(_load_save)
	%Load.pressed.connect(_load_selected)
	%Delete.pressed.connect(_confirm_delete)
	%ConfirmDelete.confirmed.connect(_delete_save)
	%SaveList.item_selected.connect(_select_save)
	%IslandList.item_activated.connect(_load_island)
	%LoadIsland.pressed.connect(_load_selected_island)

func _start_backdrop() -> void:
	var snapshot := SessionSave.read_last_played()
	var world: World
	if not snapshot.is_empty():
		world = LevelLayout.create_world(snapshot.layout)
		if world != null:
			world.waves.enabled = snapshot.layout.get("wave_mode", false)
			world.endless = snapshot.layout.get("endless", false)
			_mount_backdrop(world)
			if not SessionSave.apply(world, snapshot):
				world.free()
				world = null
	if world == null:
		world = LevelLayout.DEFAULT_WORLD.instantiate()
		_mount_backdrop(world)
	_backdrop_camera.position = world.map_bounds().get_center()
	_backdrop_camera.make_current()
	world.day_night_cycle.process_mode = Node.PROCESS_MODE_DISABLED
	_day_night_lighting.configure(world)
	world.start()

func _mount_backdrop(world: World) -> void:
	world.name = "World"
	world.auto_start = false
	world.match_controller.countdown_enabled = false
	world.waves.automatic_waves = false
	_backdrop.add_child(world)

func _show_credits() -> void:
	if Router.push_overlay(&"credits") == null:
		return
	%Actions.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	Router.overlay_emptied.connect(func():
		%Actions.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
		%Credits.grab_focus(), CONNECT_ONE_SHOT)

func _show_actions() -> void:
	%IslandPane.hide()
	%SaveOverlay.hide()
	%Actions.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
	on_focus()

func _show_saves() -> void:
	%IslandPane.hide()
	%SaveList.clear()
	for path: String in SessionSave.paths():
		var saved := SessionSave.read(path)
		if saved.is_empty():
			continue
		var label := tr("ui.play.legacy")
		if path != SessionSave.PATH or saved.has("voyage"):
			var mode := "ui.play.endless" if saved.layout.get("endless", false) else "ui.play.campaign"
			var modified := FileAccess.get_modified_time(path if FileAccess.file_exists(path) else path + ".bak")
			label = "%s · %s" % [tr(mode), Time.get_datetime_string_from_unix_time(modified, true)]
		var index: int = %SaveList.add_item(label)
		%SaveList.set_item_metadata(index, {"path": path, "campaign": saved.has("voyage")})
	%Load.disabled = %SaveList.item_count == 0
	%Load.hide()
	%Delete.hide()
	%Actions.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	%SaveOverlay.show()
	%Add.grab_focus()

func _show_new_game() -> void:
	%Saves.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	%IslandLayout.select(%IslandLayout.get_item_index(IslandLayout.SCATTERED))
	%NewGameOverlay.show()
	%Mode.grab_focus()

func _close_new_game() -> void:
	%NewGameOverlay.hide()
	%Saves.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
	%Add.grab_focus()

func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_cancel"):
		return
	if %NewGameOverlay.visible:
		_close_new_game()
	elif %SaveOverlay.visible:
		_show_actions()
	else:
		return
	get_viewport().set_input_as_handled()

func _update_starting_map(waves: bool) -> void:
	var choice: OptionButton = %IslandLayout
	var custom := choice.get_item_index(IslandLayout.CUSTOM)
	var file := LevelStore.starting_level(waves)
	if not file.is_empty() and not LevelStore.load_level(file).is_empty():
		if custom < 0:
			choice.add_item("ui.play.custom_map", IslandLayout.CUSTOM)
	elif custom >= 0:
		if choice.selected == custom:
			choice.select(choice.get_item_index(IslandLayout.SCATTERED))
		choice.remove_item(custom)

func _start_game() -> void:
	var layout: Dictionary
	if %Mode.selected == 1:
		var waves: bool = %WavesOption.button_pressed
		var selection: int = %IslandLayout.get_selected_id()
		if selection == IslandLayout.CUSTOM:
			layout = LevelStore.load_level(LevelStore.starting_level(waves))
		else:
			layout = {"scattered_islands": selection == IslandLayout.SCATTERED}
		layout["endless"] = true
		layout["wave_mode"] = waves
		layout["queen_tribute"] = %TributeOption.button_pressed
	else:
		layout = {"campaign_island": 1} if %SkipLessons.button_pressed else {"tutorial": true, "zero_tutorial": true}
	layout["save_path"] = SessionSave.new_path()
	layout["save_on_start"] = true
	Router.goto(&"match", layout)

func _load_selected() -> void:
	var selected: PackedInt32Array = %SaveList.get_selected_items()
	if not selected.is_empty():
		_load_save(selected[0])

func _select_save(index: int) -> void:
	var entry: Dictionary = %SaveList.get_item_metadata(index)
	%Load.visible = not entry.campaign
	%Delete.show()
	if entry.campaign:
		_show_islands(entry.path)
	else:
		%IslandPane.hide()

func _confirm_delete() -> void:
	var selected: PackedInt32Array = %SaveList.get_selected_items()
	if selected.is_empty():
		return
	_delete_path = %SaveList.get_item_metadata(selected[0]).path
	%ConfirmDelete.popup_centered()

func _delete_save() -> void:
	var error := SessionSave.delete_slot(_delete_path)
	_delete_path = ""
	_show_saves()
	if error != OK:
		%DeleteError.dialog_text = tr("ui.play.delete_failed") % error_string(error)
		%DeleteError.popup_centered()

func _show_islands(path: String) -> void:
	var latest := SessionSave.read(path)
	if latest.is_empty():
		_show_saves()
		return
	var islands := SessionSave.island_paths(path)
	islands[SessionSave.island_number(latest)] = path
	var numbers := islands.keys()
	numbers.sort()
	%IslandList.clear()
	for number: int in numbers:
		var index: int = %IslandList.add_item(tr("ui.play.island_number") % number)
		%IslandList.set_item_metadata(index, {"path": islands[number], "campaign_path": path})
		if islands[number] == path:
			%IslandList.select(index)
	%IslandPane.show()

func _load_selected_island() -> void:
	var selected: PackedInt32Array = %IslandList.get_selected_items()
	if not selected.is_empty():
		_load_island(selected[0])

func _load_island(index: int) -> void:
	var entry: Dictionary = %IslandList.get_item_metadata(index)
	_restore_save(entry.path, entry.campaign_path)

func _load_save(index: int) -> void:
	var entry: Dictionary = %SaveList.get_item_metadata(index)
	if entry.campaign:
		_select_save(index)
	else:
		_restore_save(entry.path, entry.path)

func _restore_save(path: String, slot: String) -> void:
	var saved := SessionSave.read(path)
	if saved.is_empty():
		_show_saves()
		return
	var layout: Dictionary = saved.layout.duplicate()
	layout["snapshot"] = saved
	layout["save_path"] = slot
	Router.goto(&"match", layout)

func on_focus() -> void:
	%Play.grab_focus()

func _toggle_language() -> void:
	AppSettings.language = "en" if TranslationServer.get_locale().begins_with("ru") else "ru"
	var error := AppSettings.save()
	if error != OK:
		push_warning("Could not save language preference: %s" % error_string(error))
