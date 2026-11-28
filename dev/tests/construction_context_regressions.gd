extends RefCounted
## A construction view consumes explicit mounting dependencies, not map ancestry.
func run(test: Node) -> void:
	var fixture: Node2D = preload("res://dev/tests/construction_context_fixture.tscn").instantiate()
	test.add_child(fixture)
	var world: World = LevelLayout.DEFAULT_WORLD.instantiate()
	world.auto_start = false
	world.task_deck = null
	fixture.add_child(world)
	var context := ConstructionContext.new()
	context.controller = world.build_controller
	context.art = world.art
	context.camera = fixture.get_node("Camera")
	context.preview_mount = fixture.get_node("PreviewMount")
	context.undo_button = fixture.get_node("Undo")
	context.apply_button = fixture.get_node("Apply")
	context.pan_button = fixture.get_node("Pan")
	var menu: ConstructionMenu = preload("res://game/building/ui/construction_menu.tscn").instantiate()
	menu.payload = context
	test.add_child(menu)
	test.expect(menu._preview.get_parent() == context.preview_mount, "construction previews use the supplied world-space layer even outside map ancestry")
	test.expect(not menu._preview.scene_file_path.is_empty(), "the reusable construction preview has an authored scene")
	var preview: WeakRef = weakref(menu._preview)
	menu.queue_free()
	await test.get_tree().process_frame
	await test.get_tree().process_frame
	test.expect(preview.get_ref() == null and is_instance_valid(context.preview_mount), "closing construction frees its preview and keeps the owner's layer")
	fixture.free()
