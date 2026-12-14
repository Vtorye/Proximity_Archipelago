class_name IslandObjectives
extends PanelContainer

var _island: CampaignIsland

func _ready() -> void:
	%First.pressed.connect(_first)
	%Second.pressed.connect(_second)

func configure(island: CampaignIsland) -> void:
	_island = island
	_island.changed.connect(refresh)
	refresh()

func refresh() -> void:
	var active := _island.world.match_controller.is_active()
	visible = active
	%Title.text = _island.title
	%Objective.text = tr(_island.objective)
	%First.visible = _island.left_cargo != null
	%Second.visible = _island.right_cargo != null
	if %First.visible:
		_show_cargo(%First, _island.left_cargo)
	if %Second.visible:
		_show_cargo(%Second, _island.right_cargo)

func _show_cargo(button: Button, cargo: ResourceAmount) -> void:
	button.text = tr("ui.campaign.load") % [cargo.amount, tr(cargo.type.display_name)]
	button.disabled = not _island.can_depart(cargo)

func _first() -> void:
	AppSettings.play_click()
	_island.depart(_island.left_cargo)

func _second() -> void:
	AppSettings.play_click()
	_island.depart(_island.right_cargo)
