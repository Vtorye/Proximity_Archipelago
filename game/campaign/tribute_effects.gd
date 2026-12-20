class_name TributeEffects
extends Node
## Applies colony-wide effects from standing royal commissions.

var world: World

func configure(colony: World) -> void:
	world = colony
	world.registry.changed.connect(refresh)
	refresh()

func refresh() -> void:
	var pressure := 0.0
	var speed_multiplier := 1.0
	var energy_multiplier := 1.0
	for building in world.registry.all():
		if building.royal_order and building.option is TributeBuildOption:
			var tribute := building.option as TributeBuildOption
			pressure += tribute.countdown_pressure
			speed_multiplier = minf(speed_multiplier, 1.0 - tribute.ant_slowdown)
			energy_multiplier = minf(energy_multiplier, 1.0 - tribute.ant_walk_energy_saving)
	world.match_controller.countdown_rate = 1.0 + pressure
	world.planner.set_walking_modifiers(speed_multiplier, energy_multiplier)

func destroyed(building: Building) -> void:
	if not building.royal_order or not building.option is TributeBuildOption:
		return
	var tribute := building.option as TributeBuildOption
	world.match_controller.reduce_time(tribute.lost_time)
	var crowns := world.inventory.type_by_id(&"royal")
	var amount := mini(tribute.lost_crowns, world.inventory.available(crowns))
	if amount <= 0:
		return
	var cost := ResourceAmount.new()
	cost.type = crowns
	cost.amount = amount
	world.inventory.try_spend(cost)
