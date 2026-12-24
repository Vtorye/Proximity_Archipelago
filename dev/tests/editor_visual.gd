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
	var world_path: String = root.scene_file_path
	EditorInterface.open_scene_from_path("res://game/building/options/feast.tscn")
	await frames(plugin, 80)
	var feast: Node = EditorInterface.get_edited_scene_root()
	var lifetime: Timer = feast.get_node("Lifetime")
	expect(_assigned_node(feast.get_node("Sprite"), &"building") == feast, "the building visual is assigned through the native Inspector")
	expect(_assigned_node(feast, &"lifetime_timer") == lifetime and lifetime.one_shot and lifetime.process_mode == Node.PROCESS_MODE_INHERIT, "the feast exposes its authored one-shot child Timer with inherited processing")
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(lifetime)
	EditorInterface.edit_node(lifetime)
	await frames(plugin)
	expect(EditorInterface.get_inspector().get_edited_object() == lifetime and EditorInterface.get_selection().get_selected_nodes().has(lifetime), "the feast lifetime is selectable in the native SceneTree and Inspector")
	await capture(plugin, "02c-feast-lifetime-timer")
	EditorInterface.open_scene_from_path("res://game/combat/defenses/spider_trap.tscn")
	await frames(plugin, 80)
	var trap: Node = EditorInterface.get_edited_scene_root()
	var sprite: Sprite2D = trap.get_node("Sprite")
	expect(_assigned_node(sprite, &"trap") == trap and sprite.texture != null, "the trap visual references its actor through the native Inspector")
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(sprite)
	EditorInterface.edit_node(sprite)
	await frames(plugin)
	expect(EditorInterface.get_inspector().get_edited_object() == sprite and EditorInterface.get_selection().get_selected_nodes().has(sprite), "the trap visual is selectable in the native SceneTree and Inspector")
	await capture(plugin, "02d-trap-authored-sprite")
	EditorInterface.open_scene_from_path(world_path)
	await frames(plugin, 80)
	root = EditorInterface.get_edited_scene_root()
	var preview_mount: Node2D = root.get_node("BuildPreviewLayer")
	expect(_assigned_node(root, &"preview_mount") == preview_mount, "the world assigns its authored preview layer through an explicit Inspector reference")
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(preview_mount)
	EditorInterface.edit_node(preview_mount)
	await frames(plugin)
	expect(EditorInterface.get_inspector().get_edited_object() == preview_mount and EditorInterface.get_selection().get_selected_nodes().has(preview_mount), "the construction preview layer is selectable in the native SceneTree and Inspector")
	await capture(plugin, "02e-world-preview-layer")
	for entry in [
		["res://game/match/hud/hud_resource_goal.tscn", [&"icon", &"gauge"], "02f-goal-contract"],
		["res://game/colony/nests/ui/nest_order_row.tscn", [&"resource_label", &"minimum_input", &"maximum_input", &"owed_input"], "02g-order-contract"],
		["res://game/colony/nests/ui/nest_resident_row.tscn", [&"count_label", &"price_label", &"buy_button", &"kill_button"], "02h-resident-contract"],
	]:
		EditorInterface.open_scene_from_path(entry[0])
		await frames(plugin, 80)
		var component: Node = EditorInterface.get_edited_scene_root()
		for property: StringName in entry[1]:
			var assigned: Node = _assigned_node(component, property)
			expect(assigned != null and component.is_ancestor_of(assigned), entry[0] + " owns its Inspector-assigned " + property)
		EditorInterface.get_selection().clear()
		EditorInterface.get_selection().add_node(component)
		EditorInterface.edit_node(component)
		await frames(plugin)
		expect(EditorInterface.get_inspector().get_edited_object() == component, entry[0] + " exposes its contract in the native Inspector")
		await capture(plugin, entry[2])
	EditorInterface.open_scene_from_path("res://dev/tests/building_visual_fixture.tscn")
	await frames(plugin, 80)
	var nested_building := EditorInterface.get_edited_scene_root()
	var nested_sprite := nested_building.get_node("Visuals/Artwork")
	expect(_assigned_node(nested_sprite, &"building") == nested_building, "the nested sprite references its actor through the native Inspector")
	EditorInterface.edit_node(nested_sprite)
	await capture(plugin, "02i-nested-building-visual")
	EditorInterface.open_scene_from_path(world_path)
	await frames(plugin, 80)
	root = EditorInterface.get_edited_scene_root()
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

func _assigned_node(root: Node, property: StringName) -> Node:
	# Non-tool script placeholders can expose the serialized NodePath in the editor.
	var value: Variant = root.get(property)
	return root.get_node_or_null(value) if value is NodePath else value as Node

func capture(plugin: EditorPlugin, label: String) -> void:
	await frames(plugin, 15)
	RenderingServer.force_draw()
	plugin.get_viewport().get_texture().get_image().save_png(OS.get_environment("COLONY_CAPTURE_DIR").path_join(label + ".png"))
