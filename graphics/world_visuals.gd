extends Node
## Installs the authored 2D views as the world registers entities.

@export var world: World

func _ready() -> void:
	world.services_configured.connect(_connect_views)
	world.tasks_configured.connect(_connect_development)

func _connect_views() -> void:
	if world.art != null and not world.art.validate().is_empty():
		push_error("Invalid world art catalog")
	world.registry.added.connect(_configure_building)
	if world.build_controller.construction != null:
		world.build_controller.construction.site_added.connect(_configure_site)

func _configure_building(building: Building) -> void:
	var visual := BuildingVisual.find_for(building)
	if visual != null:
		visual.configure(world.art, world.route_service.cell_size())
		if building is House:
			_apply_development_tint(visual)

func _configure_site(site: ConstructionSite) -> void:
	for child in site.get_children():
		var visual := child as ConstructionSiteVisual
		if visual != null:
			visual.configure(world.art, world.route_service.cell_size())

func _connect_development(director: TaskDirector) -> void:
	director.level_changed.connect(_refresh_development)
	_refresh_development()

func _refresh_development() -> void:
	for building in world.registry.all():
		if building is House:
			var visual := BuildingVisual.find_for(building)
			if visual != null:
				_apply_development_tint(visual)

func _apply_development_tint(visual: BuildingVisual) -> void:
	if world.tasks != null and not world.tasks.deck.development_tints.is_empty():
		var colors := world.tasks.deck.development_tints
		visual.development_tint = colors[clampi(world.tasks.level - 1, 0, colors.size() - 1)]
