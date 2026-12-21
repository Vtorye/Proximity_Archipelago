class_name IslandObjectives
extends PanelContainer

signal focus_requested(position: Vector2)

var _island: CampaignIsland
@onready var _header: WindowHeader = %Header

func _ready() -> void:
	%First.pressed.connect(_first)
	%Second.pressed.connect(_second)
	%Rendezvous.pressed.connect(func():
		AppSettings.play_click()
		focus_requested.emit(_island.finale.rendezvous.global_position))

func configure(island: CampaignIsland) -> void:
	_island = island
	_header.set_title(island.title)
	_island.changed.connect(refresh)
	refresh()

func refresh() -> void:
	%Objective.text = tr(_island.objective)
	if _island.finale != null:
		_show_finale(_island.finale)
		return
	%First.visible = _island.left_cargo != null
	%Second.visible = _island.right_cargo != null
	if _island.timed:
		var orders := _island.world.tasks
		if orders.campaign_done:
			%Objective.text = "ui.campaign.tribute.fulfilled"
		else:
			%Objective.text += "\n" + tr("ui.campaign.tribute.stage") % [
				orders.level, orders.deck.stages.size(), orders.closed, orders.required_completions()]
		%First.visible = _island.can_depart()
		%First.text = "ui.campaign.sail"
		%First.disabled = false
		return
	var lines := PackedStringArray([tr(_island.objective)])
	for requirement in _island.departure_requirements:
		var stock := _island.world.inventory.available(requirement.type)
		lines.append(tr("ui.campaign.supplies") % [tr(requirement.type.display_name), mini(stock, requirement.amount), requirement.amount])
	%Objective.text = "\n".join(lines)
	if %First.visible:
		_show_cargo(%First, _island.left_cargo)
	if %Second.visible:
		_show_cargo(%Second, _island.right_cargo)

func _show_cargo(button: Button, cargo: ResourceAmount) -> void:
	var stock := _island.world.inventory.available(cargo.type)
	button.text = tr("ui.campaign.load") % [tr(cargo.type.display_name), mini(stock, cargo.amount), cargo.amount]
	button.disabled = not _island.can_depart(cargo)

func _first() -> void:
	AppSettings.play_click()
	if _island.finale != null:
		if not _island.finale.revealed:
			_island.finale.reveal()
		elif _island.finale.can_cancel_plot():
			_island.finale.cancel_plot()
		else:
			_island.finale.launch_assault()
		return
	_island.depart(_island.left_cargo)

func _second() -> void:
	AppSettings.play_click()
	if _island.finale != null:
		_island.finale.launch_plot()
		return
	_island.depart(_island.right_cargo)

func _show_finale(finale: CampaignFinale) -> void:
	%First.visible = true
	%Second.visible = false
	%Rendezvous.visible = false
	if not finale.revealed:
		%First.text = "ui.campaign.reveal"
		%First.disabled = false
		return
	match finale.route:
		CampaignFinale.RouteKind.ASSAULT:
			%Objective.text = "ui.campaign.assault_active"
			%First.hide()
		CampaignFinale.RouteKind.PLOT:
			%Objective.text = "ui.campaign.plot_active"
			%First.text = "ui.campaign.regroup"
			%First.visible = finale.can_cancel_plot()
			%First.disabled = false
		_:
			%Objective.text = tr("ui.campaign.final_routes") % [finale.warrior_count(), finale.required_warriors]
			if finale.waves_remaining() > 0:
				%Objective.text += "\n" + tr("ui.campaign.diversion") % finale.waves_remaining()
			%First.text = "ui.campaign.assault_action"
			%First.disabled = not finale.can_assault()
			%Second.show()
			%Second.text = "ui.campaign.plot_action"
			%Second.disabled = not finale.can_plot()
			%Rendezvous.show()
