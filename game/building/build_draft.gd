class_name BuildDraft
extends RefCounted
## A reversible plan. Painting never changes the world, stock, or active navigation.
signal changed
var controller: BuildController
var last_result := PlacementCheck.new()
var _commands: Array[BuildCommand] = []
var _occupied: Dictionary[Vector2i, BuildCommand] = {}
var _terrain: Dictionary[Vector2i, BuildCommand] = {}
var _removed: Array[Building] = []
var _history: Array[Array] = []
var _stroke: Array[BuildCommand] = []
var _painting := false

func commands() -> Array[BuildCommand]:
	return _commands.duplicate()

func size() -> int:
	return _commands.size()

func begin_stroke() -> void:
	if _painting: return
	_stroke = _commands.duplicate()
	_painting = true

func end_stroke() -> void:
	if not _painting: return
	if _commands != _stroke: _history.append(_stroke)
	_stroke = []
	_painting = false

func paint(option: BuildOption, cell: Vector2i, order: TaskBuildOrder = null) -> bool:
	last_result = controller.placement_check(option, cell, removals(), order)
	var previous: BuildCommand = _terrain.get(cell) if option is TileBuildOption else _occupied.get(cell)
	if last_result.code == PlacementCheck.Code.ALREADY_PLACED and previous != null and previous.order == null and order == null:
		_erase(previous)
		last_result = PlacementCheck.new()
		changed.emit()
		return true
	if not last_result.allowed(): return false
	var prior_order: BuildCommand
	if order != null and order.task.build_count > 1:
		if previous != null and previous.order != null and previous.order.task == order.task and previous.cell == cell:
			return true
		var count := 0
		for command in _commands:
			if command.order != null and command.order.task == order.task:
				count += 1
		if not controller.can_place_order.call(order, count):
			last_result = PlacementCheck.result(PlacementCheck.Code.INSTANCE_LIMIT)
			return false
	elif order != null:
		for command in _commands:
			if command.order != null and command.order.task == order.task:
				prior_order = command
				break
		if prior_order != null and prior_order.order.variant == order.variant:
			if prior_order.cell == cell: return true
			last_result = PlacementCheck.result(PlacementCheck.Code.INSTANCE_LIMIT)
			return false
	if previous != null and previous != prior_order and (previous.order != null or order != null):
		last_result = PlacementCheck.result(PlacementCheck.Code.OCCUPIED)
		return false
	if order == null and previous != null and previous.cell == cell and previous.option == option: return true
	if option is SceneBuildOption:
		var planned := 0
		for command in _commands:
			if command != previous and command != prior_order and command.option != null and command.option.id == option.id:
				planned += 1
		if not controller.allows_another(option, removals(), planned):
			last_result = PlacementCheck.result(PlacementCheck.Code.INSTANCE_LIMIT)
			return false
		for target in controller.footprint_at(option, cell):
			if _occupied.has(target) and _occupied[target] != previous and _occupied[target] != prior_order:
				last_result = PlacementCheck.result(PlacementCheck.Code.OCCUPIED)
				return false
		if previous != null and previous != prior_order and previous.cell != cell:
			last_result = PlacementCheck.result(PlacementCheck.Code.OCCUPIED)
			return false
	if previous != null: _erase(previous)
	if prior_order != null and prior_order != previous: _erase(prior_order)
	var command: BuildCommand = BuildCommand.create(cell, option, order)
	_commands.append(command)
	_index(command)
	changed.emit()
	return true

## Right click removes exactly the most recently added layer touching this cell.
func remove_last(cell: Vector2i) -> bool:
	for index in range(_commands.size() - 1, -1, -1):
		var command: BuildCommand = _commands[index]
		if footprint(command).has(cell):
			_erase(command)
			last_result = PlacementCheck.new()
			changed.emit()
			return true
	return false

func undo() -> void:
	end_stroke()
	if _history.is_empty(): return
	_commands.assign(_history.pop_back())
	_reindex()
	last_result = PlacementCheck.new()
	changed.emit()

func can_undo() -> bool:
	return not _history.is_empty() or _painting and _commands != _stroke

func clear() -> void:
	_commands.clear()
	_occupied.clear()
	_terrain.clear()
	_removed.clear()
	_history.clear()
	_stroke.clear()
	_painting = false
	last_result = PlacementCheck.new()
	changed.emit()

func costs() -> Array[ResourceAmount]:
	return controller.plan_costs(_commands)

func task_orders() -> Array[TaskBuildOrder]:
	var result: Array[TaskBuildOrder] = []
	var included: Dictionary[TaskSpec, bool] = {}
	for command in _commands:
		if command.order != null and not included.has(command.order.task):
			included[command.order.task] = true
			result.append(command.order)
	return result

func budget_check() -> PlacementCheck:
	return controller.funding_check(_commands, removals())

func commit() -> bool:
	end_stroke()
	if not controller.try_build_plan(_commands):
		last_result = controller.last_result
		changed.emit()
		return false
	clear()
	return true

func _reindex() -> void:
	_occupied.clear()
	_terrain.clear()
	_removed.clear()
	for command in _commands: _index(command)

func _index(command: BuildCommand) -> void:
	if command.is_removal():
		_removed.append(command.removed_building)
	elif command.option is TileBuildOption:
		_terrain[command.cell] = command
	else:
		for target in controller.footprint_at(command.option, command.cell):
			_occupied[target] = command

func _erase(command: BuildCommand) -> void:
	_commands.erase(command)
	if command.is_removal():
		_removed.erase(command.removed_building)
	elif command.option is TileBuildOption:
		_terrain.erase(command.cell)
	else:
		for target in controller.footprint_at(command.option, command.cell):
			_occupied.erase(target)

func removals() -> Array[Building]:
	return _removed.filter(func(building: Building) -> bool:
		return is_instance_valid(building) and not building.requires_courier_demolition())

func footprint(command: BuildCommand) -> Array[Vector2i]:
	if not command.is_removal():
		return controller.footprint_at(command.option, command.cell)
	if is_instance_valid(command.removed_building):
		return command.removed_building.footprint()
	return [command.cell]

func demolition_check(cell: Vector2i) -> PlacementCheck:
	var building: Building = controller.demolition_target(cell)
	if building != null:
		if _removed.has(building): return PlacementCheck.result(PlacementCheck.Code.ALREADY_PLACED)
		if controller.demolition_limit > 0 and _removed.size() >= controller.demolition_limit:
			return PlacementCheck.result(PlacementCheck.Code.INSTANCE_LIMIT)
		return controller.demolition_check(cell)
	if controller.map is TerrainMap:
		var surface: TerrainType = controller.map.surface_at(cell)
		if surface == null or surface.kind != TerrainType.Kind.ROAD:
			return PlacementCheck.result(PlacementCheck.Code.NO_BUILDING)
	for option in controller.options:
		if option.id == &"ground": return controller.placement_check(option, cell)
	return PlacementCheck.result(PlacementCheck.Code.NO_BUILDING)

func demolish(cell: Vector2i) -> bool:
	# Repeated brush visits must not peel layers or toggle demolition marks.
	var building: Building = controller.demolition_target(cell)
	if building != null and _removed.has(building): return true
	last_result = demolition_check(cell)
	if not last_result.allowed(): return false
	if building != null:
		var command: BuildCommand = BuildCommand.remove(building)
		_commands.append(command)
		_index(command)
		changed.emit()
		return true
	for option in controller.options:
		if option.id == &"ground": return paint(option, cell)
	return false

func forget_removal(building: Building) -> void:
	if not _removed.has(building):
		return
	for command in _commands.duplicate():
		if command.is_removal() and command.removed_building == building:
			_erase(command)
	for stroke in _history:
		for command: BuildCommand in stroke.duplicate():
			if command.is_removal() and command.removed_building == building:
				stroke.erase(command)
	for command in _stroke.duplicate():
		if command.is_removal() and command.removed_building == building:
			_stroke.erase(command)
	changed.emit()

func residents_to_demolish() -> int:
	var result := 0
	for building in removals():
		if is_instance_valid(building) and building is House:
			result += building.residents.size()
	return result
