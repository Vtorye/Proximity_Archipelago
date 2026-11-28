@tool
extends RefCounted
## Runs only in an isolated editor copy prepared by check_editor_ui.sh.
var failures: Array[String] = []
var assertions := 0
func expect(value: bool, description: String) -> void:
	assertions += 1
	if not value:
		failures.append(description)
		print("EDITOR FAIL ", description)
func frames(plugin: EditorPlugin, count: int = 20) -> void:
	for index in range(count): await plugin.get_tree().process_frame
func run(plugin: EditorPlugin) -> void:
	await frames(plugin, 40)
	plugin._show_dock()
	await frames(plugin)
	expect(plugin._dock.is_visible_in_tree(), "level tools are visible when opened from the Tools menu")
	plugin.controls[&"map"].pressed.emit()
	await frames(plugin, 80)
	var root: Node = EditorInterface.get_edited_scene_root()
	expect(root != null and root.has_node("Map"), "map button opens the authored level")
	expect(EditorInterface.get_selection().get_selected_nodes().has(root.get_node("Map")), "map button selects the paintable TileMapLayer")
	await capture(plugin, "01-map-painting")
	var map: TileMapLayer = root.get_node("Map")
	map.set_cell(Vector2i(-1, 0), 3, Vector2i(1, 0))
	EditorInterface.mark_scene_as_unsaved()
	expect(EditorInterface.save_scene() == OK, "painted tiles save through the editor")
	var saved: Node = ResourceLoader.load(root.scene_file_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP).instantiate()
	expect(saved.get_node("Map").get_used_rect().position.x == -1, "saved maps preserve newly painted cells outside the original bounds")
	saved.free()
	map.erase_cell(Vector2i(-1, 0))
	EditorInterface.mark_scene_as_unsaved()
	EditorInterface.save_scene()
	plugin.controls[&"catalog"].pressed.emit()
	await frames(plugin)
	var catalog: Object = EditorInterface.get_inspector().get_edited_object()
	expect(catalog is Resource and catalog.get("options").size() > 0, "catalog button opens editable construction definitions")
	await capture(plugin, "02-construction-catalog")
	plugin.controls[&"resources"].pressed.emit()
	await frames(plugin)
	expect(EditorInterface.get_inspector().get_edited_object() == root, "resources button selects the world that owns starting resources")
	await capture(plugin, "02a-starting-resources")
	var preset: StartingStock = root.starting_stock
	EditorInterface.edit_resource(preset)
	await frames(plugin)
	expect(preset != null and EditorInterface.get_inspector().get_edited_object() == preset, "the shared starting-stock preset opens in the native Inspector")
	await capture(plugin, "02b-shared-starting-stock")
	var previous_amount: int = preset.entries[0].amount
	preset.entries[0].amount += 1
	expect(ResourceSaver.save(preset) == OK, "designer startup quantities save as an ordinary Resource")
	var updated: World = ResourceLoader.load(root.scene_file_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP).instantiate()
	# World is a non-tool script: the editor exposes its authored properties,
	# while the runtime resolver is exercised by island_regressions.gd.
	expect(updated.starting_stock.entries[0].amount == previous_amount + 1, "freshly loaded scenes use the saved external starting-stock configuration")
	updated.free()
	preset.entries[0].amount = previous_amount
	expect(ResourceSaver.save(preset) == OK, "the isolated editor fixture restores its starting-stock preset")
	for item in [[&"waves", "Waves"], [&"ants", "Ants"], [&"construction", "Construction"]]:
		plugin.controls[item[0]].pressed.emit()
		await frames(plugin)
		expect(EditorInterface.get_inspector().get_edited_object() == root.get_node(item[1]), "system shortcut selects " + item[1])
		await capture(plugin, "settings-" + item[1].to_lower())
	plugin.controls[&"tasks"].pressed.emit()
	await frames(plugin)
	var deck: Object = EditorInterface.get_inspector().get_edited_object()
	expect(deck is TaskDeck and deck == root.task_deck, "tasks button opens the world's authored task deck")
	await capture(plugin, "03-task-deck")
	plugin.controls[&"validate"].pressed.emit()
	expect(plugin._output.text.begins_with("Уровень корректен"), "saved level validation is visible in the dock")
	plugin._dock.ensure_control_visible(plugin._output)
	await capture(plugin, "04-level-validation")
	var path := "res://game/colony/nests/barracks.tres"
	var original: String = FileAccess.get_file_as_string(path)
	var invalid: BuildOption = load(path).duplicate(true)
	invalid.costs[0].amount = -1
	expect(ResourceSaver.save(invalid, path) == OK, "invalid price fixture saves")
	plugin.controls[&"validate"].pressed.emit()
	expect(plugin._output.text.begins_with("Найдены ошибки") and plugin._output.text.contains("barracks.tres"), "bad prices are reported with the resource path")
	FileAccess.open(path, FileAccess.WRITE).store_string(original)
	await capture(plugin, "05-invalid-price-path")
	var report := {"assertions": assertions, "failures": failures}
	FileAccess.open(OS.get_environment("COLONY_CAPTURE_DIR").path_join("editor-report.json"), FileAccess.WRITE).store_string(JSON.stringify(report, "  "))
	print("EDITOR REPORT ", JSON.stringify(report))
	print("EDITOR TESTS PASS" if failures.is_empty() else "EDITOR TESTS FAIL")
	plugin.get_tree().quit(0 if failures.is_empty() else 1)
func capture(plugin: EditorPlugin, label: String) -> void:
	await frames(plugin, 15)
	RenderingServer.force_draw()
	plugin.get_viewport().get_texture().get_image().save_png(OS.get_environment("COLONY_CAPTURE_DIR").path_join(label + ".png"))
