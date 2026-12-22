class_name TaskDirector
extends RefCounted
## Royal orders without replacement; completion is tied to finished construction.
signal changed
signal order_replaced(task: TaskSpec)
enum Reward { ROAD, DISCOUNT, SPEED, SATIETY }
var world: World
var deck: TaskDeck
var pending_reward := false
var plank_order_offered := false
var plank_order_completed := false
var buffs: Array[int] = []
var level := 0
var closed := 0
var completed_count := 0
var skipped_count := 0
var slots: Array[TaskSpec] = []
var _pool: Array[TaskSpec] = []
var _rng := RandomNumberGenerator.new()
var _speed := 1.0
var message := ""
var _upgrade_message := ""
var campaign_done := false
var feast_permit := false
var _completed_tributes: Array[String] = []
var _unlocked_tributes: Array[String] = []

func configure(colony: World, definitions: TaskDeck, random_seed: int = 0, opening_order: TaskSpec = null) -> void:
	world = colony
	deck = definitions
	_rng.seed = random_seed
	world.population.spawned.connect(func(ant: AntAgent): apply_ant_buffs(ant))
	world.registry.added.connect(func(building: Building): _skin(building))
	world.build_controller.can_place_order = can_place
	if deck.feast != null:
		world.build_controller.built.connect(_on_built)
	world.build_controller.order_placed.connect(changed.emit)
	world.build_controller.order_completed.connect(_on_order_completed)
	world.construction_service.order_cancelled.connect(changed.emit)
	world.construction_service.order_cancelled.connect(_check_tribute_stage.call_deferred)
	if world.progression != null and not world.uses_tribute_ladder():
		world.registry.added.connect(_check_plank_mill)
		for building in world.registry.all():
			_check_plank_mill(building)
	_next_level(opening_order)

func stage() -> TaskStage:
	return deck.stages[mini(level - 1, deck.stages.size() - 1)]

func placed_order(task: TaskSpec) -> TaskBuildOrder:
	return world.construction_service.active_order_for(task)

func required_completions() -> int:
	return stage().completed_to_advance if stage().completed_to_advance > 0 else stage().tasks.size()

func presents_orders() -> bool:
	return world.campaign_island == null or world.campaign_island.royal_orders_enabled

func has_parallel_orders() -> bool:
	return world.endless and not deck.endless_basic_orders.is_empty() and not deck.endless_advanced_orders.is_empty()

func is_advanced_order(task: TaskSpec) -> bool:
	return has_parallel_orders() and task in deck.endless_advanced_orders

func advanced_orders_unlocked() -> bool:
	return has_parallel_orders() and level >= 2

func make_order(task: TaskSpec, variant: TaskVariant) -> TaskBuildOrder:
	var multiplier := deck.endless_advanced_reward_multiplier if is_advanced_order(task) else 1.0
	return TaskBuildOrder.new(task, variant, multiplier)

func time_reward(order: TaskBuildOrder) -> float:
	if not world.match_controller.countdown_enabled:
		return 0.0
	var island := world.campaign_island
	if island != null and island.order_time_cap > 0:
		return minf(order.time_reward(), island.order_time_cap)
	return order.time_reward()

func can_build_feast() -> bool:
	return deck.feast != null and presents_orders() and (feast_permit or level >= deck.feast_unlock_tier)

func _unlock_feast() -> void:
	if can_build_feast():
		world.build_controller.unlock_option(deck.feast)

func _on_built(option: BuildOption, _cell: Vector2i) -> void:
	if option == deck.feast:
		world.inventory.add(deck.feast_reward.type, deck.feast_reward.amount)

func can_replace_order(task: TaskSpec) -> bool:
	if task == null or not slots.has(task) or not can_build_feast() or campaign_done \
			or pending_reward or not world.match_controller.is_active() \
			or (not has_parallel_orders() and closed >= required_completions()) \
			or placed_order(task) != null or not world.inventory.can_afford(deck.replacement_cost):
		return false
	if has_parallel_orders():
		var advanced := is_advanced_order(task)
		return (not advanced or advanced_orders_unlocked()) and not _replacement_offers(advanced, task).is_empty()
	# Previously paid refusal sites can still complete when loading an older save.
	var reserved := 0
	for site in world.construction_service.sites:
		if site.active and site.order != null and site.order.is_refusal():
			reserved += 1
	return _pool.size() > reserved

func replace_order(task: TaskSpec) -> bool:
	if not can_replace_order(task):
		return false
	world.inventory.begin_update()
	if not world.inventory.try_spend(deck.replacement_cost):
		world.inventory.end_update()
		return false
	var index := slots.find(task)
	_replace_slot(index)
	# Keep enough commissions in circulation to finish the tier.
	if not has_parallel_orders() and _pool.size() + slots.size() - slots.count(null) < required_completions() - closed:
		_pool.push_front(task)
	skipped_count += 1
	message = "ui.campaign.order_refused"
	world.inventory.end_update()
	order_replaced.emit(task)
	changed.emit()
	return true

func can_place(order: TaskBuildOrder) -> bool:
	if order == null or order.task == null or not slots.has(order.task) or order.variant == null \
			or order.variant.building == null \
		or pending_reward or not world.match_controller.is_active() or placed_order(order.task) != null:
		return false
	if order.is_refusal() or (is_advanced_order(order.task) and not advanced_orders_unlocked()):
		return false
	if world.uses_tribute_ladder() and (not presents_orders() or campaign_done \
			or (not has_parallel_orders() and closed >= required_completions())):
		return false
	return order.task.variants.has(order.variant)

## Selecting an offer only prepares placement. A committed site locks its task.
func start_order(task_id: StringName, variant_id: StringName) -> TaskBuildOrder:
	var order := order_from_ids(task_id, variant_id)
	return order if can_place(order) and not order.variant.legacy_only else null

func order_from_ids(task_id: StringName, variant_id: StringName) -> TaskBuildOrder:
	for task in slots:
		if task != null and task.id == task_id:
			var variant := task.variant_by_id(variant_id)
			if variant != null and variant.building != null:
				return make_order(task, variant)
	return null

func _on_order_completed(order: TaskBuildOrder) -> void:
	if order == null:
		return
	var index := slots.find(order.task)
	if index < 0:
		return
	if order.is_refusal():
		skipped_count += 1
		_replace_slot(index)
		message = "ui.campaign.order_refused"
		changed.emit()
		return
	var reward_seconds := time_reward(order)
	_replace_slot(index)
	# A previously paid advanced order can finish after loading an old tier-I save.
	if not is_advanced_order(order.task) or advanced_orders_unlocked():
		closed += 1
	_complete_task(order.task, reward_seconds, order.resources())
	message = "ui.task.time_reward:%d" % reward_seconds if reward_seconds > 0.0 else ""
	if world.uses_tribute_ladder():
		var id := str(order.variant.building.id)
		if not _completed_tributes.has(id):
			_completed_tributes.append(id)
		_check_tribute_stage()
		changed.emit()
		return
	if closed == required_completions():
		if world.progression != null:
			advance()
		elif deck.choose_upgrades:
			pending_reward = true
		else:
			_apply_upgrade()
			advance()
	changed.emit()

func _complete_task(task: TaskSpec, reward_seconds: float, rewards: Array[ResourceAmount]) -> void:
	completed_count += 1
	world.inventory.begin_update()
	world.match_controller.add_time(reward_seconds)
	for entry in rewards: world.inventory.add(entry.type, entry.amount)
	if world.progression == null:
		for option in task.unlocks:
			world.build_controller.unlock_option(option)
	world.prices.record(GameEvents.Kind.TASK_COMPLETED, task.id)
	world.inventory.end_update()

func _check_plank_mill(building: Building) -> void:
	if not plank_order_offered and building is Workplace and building.option == world.progression.rules.plank_mill:
		plank_order_offered = true
		changed.emit()

func can_deliver_planks() -> bool:
	return plank_order_offered and not plank_order_completed and world.match_controller.is_active() \
		and world.inventory.can_afford(world.progression.rules.plank_delivery)

func deliver_planks() -> bool:
	if not can_deliver_planks():
		return false
	var rules := world.progression.rules
	world.inventory.begin_update()
	if not world.inventory.try_spend(rules.plank_delivery):
		world.inventory.end_update()
		return false
	plank_order_completed = true
	completed_count += 1
	world.match_controller.add_time(rules.plank_reward_seconds)
	world.inventory.add(rules.plank_reward.type, rules.plank_reward.amount)
	world.prices.record(GameEvents.Kind.TASK_COMPLETED, &"deliver_planks")
	world.inventory.end_update()
	changed.emit()
	return true

func advance() -> void:
	if level == deck.stages.size() and not deck.loop_last_stage and not world.endless:
		world.match_controller.complete_objective()
	else: _next_level()

func _check_tribute_stage() -> void:
	if not world.uses_tribute_ladder() or campaign_done or closed < required_completions() or not world.match_controller.is_active():
		return
	if not has_parallel_orders():
		for task in slots:
			if task != null and placed_order(task) != null:
				return
	for id in _completed_tributes:
		if not _unlocked_tributes.has(id):
			_unlocked_tributes.append(id)
	_completed_tributes.clear()
	restore_tribute_options(_unlocked_tributes)
	if level < deck.stages.size() or world.endless:
		_next_level()
	else:
		campaign_done = true
		slots.clear()
		_pool.clear()
		changed.emit()

func restore_tribute_options(ids: Array) -> void:
	for definition in deck.requests:
		for variant in definition.variants:
			var id := str(variant.building.id)
			if id in ids:
				if not _unlocked_tributes.has(id):
					_unlocked_tributes.append(id)
				world.build_controller.unlock_option(variant.building)

func tribute_options() -> Array[String]:
	return _unlocked_tributes.duplicate()

func reward_choices() -> Array[int]:
	return [Reward.SATIETY if buffs.has(Reward.ROAD) else Reward.ROAD, Reward.DISCOUNT, Reward.SPEED]

func reward_factor(kind: int) -> float:
	match kind:
		Reward.DISCOUNT: return deck.discount_reward_factor
		Reward.SPEED: return deck.speed_reward_factor
		Reward.SATIETY: return deck.satiety_reward_factor
	return 1.0

func choose_reward(index: int) -> bool:
	var choices := reward_choices()
	if not pending_reward or index < 0 or index >= choices.size() or not world.match_controller.is_active(): return false
	grant_buff(choices[index])
	pending_reward = false
	advance()
	changed.emit()
	return true

func apply_ant_buffs(ant: AntAgent) -> void:
	ant.speed *= _speed
	for buff in buffs:
		if buff == Reward.SATIETY:
			ant.needs.scale_capacity(reward_factor(buff))

func grant_buff(kind: int) -> void:
	buffs.append(kind)
	var factor := reward_factor(kind)
	match kind:
		Reward.ROAD: _unlock_road()
		Reward.DISCOUNT: world.prices.apply_multiplier(factor)
		Reward.SPEED: _increase_speed(factor)
		Reward.SATIETY:
			for ant in world.population.agents():
				ant.needs.scale_capacity(factor)

func _unlock_road() -> void:
	var road_deck := deck if deck.unlocked_road != null else world.task_deck
	if road_deck != null:
		world.build_controller.unlock_option(road_deck.unlocked_road, road_deck.replaced_road)

func _increase_speed(factor: float) -> void:
	_speed *= factor
	for ant in world.population.agents(): ant.speed *= factor
	world.planner.queue_workplace_refresh()

func _next_level(opening_order: TaskSpec = null) -> void:
	if level > 0: message = _upgrade_message
	level += 1
	if world.endless and world.uses_tribute_ladder():
		if level >= deck.feast_unlock_tier:
			feast_permit = true
		if world.progression != null:
			world.progression.grant_blueprints(stage().endless_blueprints)
	_unlock_feast()
	closed = 0
	if has_parallel_orders():
		_fill_parallel_orders()
	else:
		_refresh_stage_pool(opening_order)
	for building in world.registry.all(): _skin(building)
	if level > 1: world.prices.record(GameEvents.Kind.LEVEL_ADVANCED, StringName(str(level)))
	changed.emit()

func _refresh_stage_pool(opening_order: TaskSpec) -> void:
	_pool = stage().tasks.duplicate()
	if world.campaign_island != null:
		_pool.reverse()
	else:
		for index in range(_pool.size() - 1, 0, -1):
			var other: int = _rng.randi_range(0, index)
			var temporary: TaskSpec = _pool[index]
			_pool[index] = _pool[other]
			_pool[other] = temporary
	if opening_order != null and _pool.has(opening_order):
		_pool.erase(opening_order)
		_pool.append(opening_order)
	slots.clear()
	if not presents_orders():
		_pool.clear()
	else:
		_fill_order_slots()

func _board_orders(advanced: bool) -> Array[TaskSpec]:
	return deck.endless_advanced_orders if advanced else deck.endless_basic_orders

func _replacement_offers(advanced: bool, replacing: TaskSpec = null) -> Array[TaskSpec]:
	var available := _board_orders(advanced).filter(func(task: TaskSpec): return not slots.has(task))
	if not advanced:
		# Keep a cheap opening commission available even after the advanced board unlocks.
		var opening_orders: Array[TaskSpec] = deck.stages.front().tasks
		if not slots.any(func(task: TaskSpec): return task != replacing and task in opening_orders):
			var starter_offers := available.filter(func(task: TaskSpec): return task in opening_orders)
			if not starter_offers.is_empty():
				return starter_offers
	return available

func _fill_parallel_orders() -> void:
	for advanced in [false, true]:
		var active := _board_orders(advanced).filter(slots.has).size()
		for index in range(active, deck.endless_orders_per_board):
			var available := _replacement_offers(advanced)
			slots.append(available[_rng.randi_range(0, available.size() - 1)])

func _replace_slot(index: int) -> void:
	if not has_parallel_orders():
		slots[index] = _pool.pop_back() if not _pool.is_empty() else null
		return
	var previous := slots[index]
	var advanced := is_advanced_order(previous)
	if previous not in _board_orders(advanced):
		# A paid order from a save made before the two boards already had replacements.
		slots.remove_at(index)
		return
	var available := _replacement_offers(advanced, previous)
	if not available.is_empty():
		slots[index] = available[_rng.randi_range(0, available.size() - 1)]

func _fill_order_slots() -> void:
	var slot_count := stage().visible_orders if stage().visible_orders > 0 else deck.visible_order_count
	while slots.size() < slot_count:
		slots.append(_pool.pop_back() if not _pool.is_empty() else null)

func _apply_upgrade() -> void:
	_upgrade_message = ["ui.task.trail_upgrade", "ui.task.cheap_building", "ui.task.faster_ants"][stage().upgrade]
	match stage().upgrade:
		0:
			_unlock_road()
		1: world.prices.apply_multiplier(stage().upgrade_factor)
		2: _increase_speed(stage().upgrade_factor)

func _skin(building: Building) -> void:
	if not building is House or deck.development_tints.is_empty(): return
	building.development_tint = deck.development_tints[mini(level - 1, deck.development_tints.size() - 1)]
	building.refresh_appearance()

func capture_state() -> Dictionary:
	return {
		"level": level, "closed": closed, "completed_count": completed_count,
		"skipped_count": skipped_count, "pending_reward": pending_reward,
		"buffs": buffs.duplicate(), "_speed": _speed,
		"message": message, "rng": _rng.state,
		"slots": slots.map(func(task: TaskSpec): return str(task.id) if task != null else ""),
		"pool": _pool.map(func(task: TaskSpec): return str(task.id)),
		"plank_order_offered": plank_order_offered, "plank_order_completed": plank_order_completed,
		"campaign_done": campaign_done, "campaign_built": _completed_tributes.duplicate(),
		"campaign_unlocked": tribute_options(),
		"endless_tributes": world.endless and world.uses_tribute_ladder(),
		"feast_permit": feast_permit,
	}

func saved_task_id(id: String) -> String:
	var original := id if world.task_deck == null else str(world.task_deck.legacy_task_ids.get(id, id))
	return deck.legacy_task_ids.get(id, original)

func restore_state(state: Dictionary, started_orders: Array[String] = []) -> void:
	var definitions: Dictionary[String, TaskSpec] = {}
	for saved_deck in world.task_decks_for_save():
		for task in saved_deck.requests: definitions[str(task.id)] = task
		for stage_definition in saved_deck.stages:
			for task in stage_definition.tasks:
				definitions[str(task.id)] = task
	_rng.state = state.rng
	level = state.level
	closed = state.closed
	slots.clear()
	for id: String in state.slots:
		slots.append(definitions.get(saved_task_id(id)))
	_pool.clear()
	for id: String in state.pool:
		var task: TaskSpec = definitions.get(saved_task_id(id))
		if task != null:
			_pool.append(task)
	if not world.uses_tribute_ladder():
		_restore_missing_offers()
	else:
		campaign_done = state.get("campaign_done", false)
		_completed_tributes.assign(state.get("campaign_built", []))
		restore_tribute_options(state.get("campaign_unlocked", []))
		# Older saves from islands without requests have no slots or pool.
		if world.campaign_island != null and presents_orders() and not campaign_done \
				and level == 1 and closed == 0 and state.slots.is_empty() and state.pool.is_empty():
			_pool = stage().tasks.duplicate()
			_pool.reverse()
			_fill_order_slots()
	if world.endless and world.uses_tribute_ladder():
		feast_permit = state.get("feast_permit", false) or level >= deck.feast_unlock_tier
		if world.progression != null:
			for tier in range(mini(level, deck.stages.size())):
				world.progression.grant_blueprints(deck.stages[tier].endless_blueprints)
		if has_parallel_orders():
			_restore_parallel_orders(started_orders)
		elif not state.get("endless_tributes", false):
			_migrate_endless_orders(started_orders)
	completed_count = state.completed_count
	skipped_count = state.skipped_count
	pending_reward = state.pending_reward
	buffs.assign(state.buffs)
	_speed = state._speed
	message = state.message
	plank_order_offered = state.get("plank_order_offered", plank_order_offered)
	plank_order_completed = state.get("plank_order_completed", false)
	if world.uses_tribute_ladder() and not plank_order_completed:
		plank_order_offered = false
	if pending_reward and world.progression != null:
		pending_reward = false
		advance()
	_unlock_feast()
	changed.emit()

func _restore_parallel_orders(started_orders: Array[String]) -> void:
	_pool.clear()
	slots = slots.filter(func(task: TaskSpec): return task != null and (
		task in deck.endless_basic_orders or task in deck.endless_advanced_orders or str(task.id) in started_orders))
	_fill_parallel_orders()

func _migrate_endless_orders(started_orders: Array[String]) -> void:
	# Keep paid construction attached to its original commission.
	var old_slots := slots.duplicate()
	slots.clear()
	for task in old_slots:
		if task != null and str(task.id) in started_orders:
			slots.append(task)
	_pool = stage().tasks.duplicate()
	_pool.reverse()
	_fill_order_slots()
	_check_tribute_stage.call_deferred()

## If a task was removed without a replacement, keep the saved progress and
## offer unused tasks from the current stage until the player can finish it.
func _restore_missing_offers() -> void:
	var remaining := stage().tasks.size() - closed
	var available := _pool.size()
	for task in slots:
		if task != null:
			available += 1
	if available >= remaining:
		return
	for task in stage().tasks:
		if task == null or slots.has(task) or _pool.has(task):
			continue
		_pool.append(task)
		available += 1
		if available >= remaining:
			break
	for index in range(slots.size()):
		if slots[index] == null and not _pool.is_empty():
			slots[index] = _pool.pop_back()

func display_message() -> String:
	if message.begins_with("ui.task.time_reward:"):
		return tr("ui.task.time_reward") % int(message.get_slice(":", 1))
	return tr(message)
