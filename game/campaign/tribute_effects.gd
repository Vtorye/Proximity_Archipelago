class_name TributeEffects
extends Timer
## Applies the penalties attached to commissioned buildings.

var world: World
var _interval: float

func configure(colony: World) -> void:
	world = colony
	_interval = wait_time
	timeout.connect(_collect_upkeep)
	world.registry.changed.connect(refresh)
	refresh()
	start()

func refresh() -> void:
	var pressure := 0.0
	for building in world.registry.all():
		if building.royal_order and building.option is TributeBuildOption:
			pressure += (building.option as TributeBuildOption).countdown_pressure
	world.match_controller.countdown_rate = 1.0 + pressure

func _collect_upkeep() -> void:
	start(_interval)
	if not world.match_controller.is_active():
		return
	var food := 0
	for building in world.registry.all():
		if building.royal_order and building.option is TributeBuildOption:
			food += (building.option as TributeBuildOption).upkeep_food
	_spend_up_to(&"food", food)

func destroyed(building: Building) -> void:
	if not building.royal_order or not building.option is TributeBuildOption:
		return
	var tribute := building.option as TributeBuildOption
	world.match_controller.reduce_time(tribute.lost_time)
	_spend_up_to(&"royal", tribute.lost_crowns)

func restore_remaining(seconds: float) -> void:
	start(maxf(0.01, seconds))

func _spend_up_to(id: StringName, amount: int) -> void:
	var type := world.inventory.type_by_id(id)
	if type == null or amount <= 0:
		return
	var cost := ResourceAmount.new()
	cost.type = type
	cost.amount = mini(amount, world.inventory.available(type))
	if cost.amount > 0:
		world.inventory.try_spend(cost)
