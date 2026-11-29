extends RefCounted
## Presentation consumers use Building's texture contract, independent of child names.
func run(test: Node) -> void:
	var building: Building = preload("res://dev/tests/building_visual_fixture.tscn").instantiate()
	var visual: Sprite2D = building.get_node("Visuals/Artwork")
	var art: ArtCatalog = preload("res://graphics/catalog/colony_art.tres")
	var option := SceneBuildOption.new()
	option.icon = preload("res://graphics/sprites/picnic/picnic_red_marker.svg")
	building.option = option
	building.configure_appearance(art, 16.0)
	test.expect(building.get("appearance_sprite") == visual, "an authored nested visual is explicitly assigned in the Inspector")
	test.expect(visual.texture == option.icon, "appearance configuration works when the sprite is renamed and reparented")
	test.expect(building.has_method("preview_texture"), "Building exposes a typed preview texture contract")
	if not building.has_method("preview_texture"):
		building.free()
		return
	test.expect(building.call("preview_texture") == visual.texture and visual.scale * visual.texture.get_size() == Vector2(16, 16), "the preview uses the configured appearance fitted to the world cell")
	var variants := SpriteVariantSet.new()
	variants.textures = [preload("res://graphics/sprites/resources/stone_cutout_1x1.svg")]
	option.appearance_variants = variants
	building.configure_appearance(art, 16.0)
	test.expect(building.call("preview_texture") == variants.textures[0], "a selected appearance variant is returned instead of the generic option icon")
	var site: ConstructionSite = preload("res://game/building/construction/construction_site.tscn").instantiate()
	var service := ConstructionService.new()
	service.art = art
	site.service = service
	site.option = option
	site.candidate = building
	test.expect(site.call("preview_texture") == building.call("preview_texture"), "a construction reservation reads the candidate's public visual contract")
	site.candidate = null
	test.expect(site.call("preview_texture") == option.icon, "a reservation without a visual candidate uses the catalog fallback")
	var invisible := Building.new()
	test.expect(invisible.call("preview_texture") == null, "nonvisual Building fixtures remain supported")
	invisible.free()
	site.free()
	service.free()
	building.free()
	for path in ["res://game/building/options/feast.tscn", "res://game/building/options/queen_statue.tscn", "res://game/building/options/placeholder_building.tscn", "res://game/colony/nests/nest.tscn", "res://game/colony/food/canteen.tscn", "res://game/colony/workplaces/resource_source.tscn", "res://game/colony/workplaces/berry_bush.tscn", "res://game/campaign/ship.tscn", "res://game/combat/defenses/wall.tscn", "res://game/combat/defenses/tower.tscn"]:
		var authored: Building = load(path).instantiate()
		test.expect(authored.get("appearance_sprite") != null, path + " exposes its authored visual reference")
		authored.free()
