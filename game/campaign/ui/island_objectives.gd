class_name IslandObjectives
extends PanelContainer

signal ship_requested(ship: CargoShip)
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
	var ship := _island.ship
	var choosing := _island.left_cargo != null and _island.selected_cargo == null
	%First.visible = ship != null
	%Second.visible = choosing
	%First.disabled = false
	%First.text = "ui.voyage.ship"
	if choosing:
		%First.text = _cargo_label(_island.left_cargo)
		%Second.text = _cargo_label(_island.right_cargo)
		return
	if _island.timed:
		var orders := _island.world.tasks
		if orders.campaign_done:
			%Objective.text = "ui.campaign.tribute.fulfilled" if ship == null else "ui.campaign.load_freely"
		else:
			%Objective.text += "\n" + tr("ui.campaign.tribute.stage") % [
				orders.level, orders.deck.stages.size(), orders.closed, orders.required_completions()]
	if ship == null:
		return
	if _island.world.voyage.can_depart(ship):
		%Objective.text = "ui.campaign.ready_to_sail"
	elif _island.selected_cargo != null:
		%Objective.text = loading_status(ship)

func loading_status(ship: CargoShip) -> String:
	var amounts := PackedStringArray()
	for item in ship.requirements:
		var loaded: int = ship.manifest.get(str(item.type.id), 0)
		amounts.append(tr("ui.campaign.supplies") % [tr(item.type.display_name), loaded, item.amount])
	return tr("ui.campaign.loading") + "\n" + " · ".join(amounts)

func _cargo_label(cargo: ResourceAmount) -> String:
	return tr("ui.campaign.load") % [tr(cargo.type.display_name), cargo.amount]

func _show_ship() -> void:
	if _island.ship != null:
		ship_requested.emit(_island.ship)

func _first() -> void:
	AppSettings.play_click()
	if _island.finale != null:
		if not _island.finale.revealed:
			_island.finale.reveal()
		elif _island.finale.can_cancel_plot():
			_island.finale.cancel_plot()
		else:
			_island.finale.launch_assault()
			if _island.finale.route == CampaignFinale.RouteKind.ASSAULT:
				focus_requested.emit(_island.world.queen.global_position)
		return
	if _island.selected_cargo == null:
		_island.select_cargo(_island.left_cargo)
	_show_ship()

func _second() -> void:
	AppSettings.play_click()
	if _island.finale != null:
		_island.finale.launch_plot()
		return
	_island.select_cargo(_island.right_cargo)
	_show_ship()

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
			%Objective.text = tr("ui.campaign.assault_active") % finale.warrior_count()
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
