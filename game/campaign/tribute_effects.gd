class_name TributeEffects
extends Node
## Applies colony-wide effects from standing commissions and figurines.

var world: World
var _apply_commission_effects := false

func configure(colony: World, apply_commission_effects := true) -> void:
	world = colony
	_apply_commission_effects = apply_commission_effects
	world.registry.changed.connect(refresh)
	refresh()

func commission_for(building: Building) -> TributeBuildOption:
	if _apply_commission_effects and building.royal_order and not building is ConstructionSite:
		return building.option as TributeBuildOption
	return null

func refresh() -> void:
	var pressure := 0.0
	var speed_multiplier := 1.0
	var energy_multiplier := 1.0
	var figurine_speed := 1.0
	var figurine_satiety := 1.0
	for building in world.registry.all():
		if building is ConstructionSite:
			continue
		if building.option is FigurineBuildOption:
			figurine_speed += building.option.speed_bonus
			figurine_satiety += building.option.satiety_bonus
		else:
			var tribute := commission_for(building)
			if tribute == null:
				continue
			if world.match_controller.countdown_enabled:
				pressure += tribute.countdown_pressure
			speed_multiplier = minf(speed_multiplier, 1.0 - tribute.ant_slowdown)
			energy_multiplier = minf(energy_multiplier, 1.0 - tribute.ant_walk_energy_saving)
	world.match_controller.countdown_rate = 1.0 + pressure
	world.planner.set_walking_modifiers(speed_multiplier * figurine_speed, energy_multiplier)
	world.population.set_satiety_multiplier(figurine_satiety)

func destroyed(building: Building) -> void:
	var tribute := commission_for(building)
	if tribute == null or not world.match_controller.is_active():
		return
	if tribute.lost_crowns > 0:
		var cost := ResourceAmount.new()
		cost.type = world.inventory.type_by_id(&"royal")
		cost.amount = tribute.lost_crowns
		if not world.inventory.try_spend(cost):
			world.match_controller.lose_unpaid_commission()
			return
	world.match_controller.reduce_time(tribute.lost_time)
