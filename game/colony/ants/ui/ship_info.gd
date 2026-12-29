extends VBoxContainer
## Read-only row in a port's fleet list. Work is always selected by the agent.
var ship: AntAgent
var number: int
var _shown_route: Route
var _range_warning: bool

func configure(agent: AntAgent, index: int) -> void:
	ship = agent
	number = index
	ship.tree_exiting.connect(queue_free)
	ship.status_changed.connect(_refresh)
	ship.simulation_advanced.connect(_update_energy)
	_refresh(ship.status)
	_update_energy(0)

func _update_energy(_delta: float) -> void:
	if ship.motion.route != _shown_route or ship.needs_longer_range != _range_warning:
		_refresh(ship.status)
	%Energy.max_value = ship.needs.capacity
	%Energy.value = ship.needs.satiety
	%Meal.text = tr("ui.port.satiety") % [ceili(ship.needs.satiety), ceili(ship.needs.capacity)]

func _refresh(status: AntAgent.Status) -> void:
	_shown_route = ship.motion.route
	_range_warning = ship.needs_longer_range
	var action := "ui.port.idle"
	match status:
		AntAgent.Status.EATING: action = "ui.port.eating"
		AntAgent.Status.WAITING_FOR_FOOD: action = "ui.port.hungry"
		AntAgent.Status.CONSTRUCTING: action = "ui.port.assembly"
		AntAgent.Status.WALKING: action = "ui.port.sailing"
		_:
			if ship.waiting_reason == WorkPlan.WaitReason.STORAGE_FULL: action = "ui.port.full"
			elif ship.needs_longer_range: action = "ui.port.range"
	%State.text = tr("ui.port.number") % number + " · " + tr(action)
	var start := ship.route_service.world_to_cell(ship.global_position)
	var route := ship.motion.route
	if status == AntAgent.Status.WALKING and route != null and route.is_valid():
		%Route.text = "%s → %s" % [route.cells.front(), route.cells.back()]
	else:
		%Route.text = str(start)
	var cargo := ship.transport.cargo
	if ship.construction != null and ship.construction.has_cargo():
		cargo = ship.construction.job.materials
	%Cargo.clear()
	%Cargo.add_text(tr("ui.port.hold") % [WorldInventory.cargo_size(cargo), ship.carry_capacity])
	for entry in cargo:
		%Cargo.add_text("  ")
		BuildCostText.append_resource(%Cargo, entry.type, str(entry.amount))
