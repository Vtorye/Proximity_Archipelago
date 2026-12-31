class_name WaveRules
extends Resource
## All experimental combat numbers are editable without changing agent logic.
@export_group("Endless Calendar")
## The first raid starts at the Night marker of this day on each new map.
@export_range(1, 365, 1, "or_greater") var first_wave_day := 2
@export_range(1, 365, 1, "or_greater") var wave_interval_days := 3
@export_group("Timed Waves")
@export_range(1.0, 600.0, 1.0, "suffix:s") var first_wave_seconds := 300.0
@export_range(1.0, 600.0) var wave_interval_seconds := 60.0
@export_range(0.05, 60.0, 0.05, "suffix:s") var spawn_retry_seconds := 1.0
@export_group("")
@export_range(1.0, 100.0) var minimum_shore_distance_cells := 8.0
@export_range(1.0, 300.0) var maximum_shore_approach_seconds := 30.0
@export_range(1, 50) var initial_spiders := 2
@export_range(0, 10) var spiders_per_wave := 1
@export_range(1, 100) var maximum_spiders := 20
@export_range(1, 100) var warrior_health := 4
@export_range(1, 100) var spider_health := 6
@export_range(1, 100) var attack_damage := 1
@export_range(0.0, 100.0, 0.5, "or_greater") var minimum_fallback_distance_cells := 3.0
@export_group("Targeting")
@export_range(1.0, 2.0, 0.01) var melee_reach_cells := 1.15
@export_range(0.0, 10.0, 0.05, "suffix:s") var cornered_flee_wait_seconds := 0.3
@export_range(0.1, 10.0, 0.05) var warrior_rethink_seconds := 0.5
@export_range(0.1, 10.0, 0.05) var flee_rethink_seconds := 0.4
@export_range(0.1, 10.0, 0.05) var spider_retarget_seconds := 1.0
## Sight range shared by fleeing civilians and hunting spiders. Walls and closed gates block sight.
@export_range(1.0, 20.0) var detection_cells := 3.0
@export_group("")
@export_range(0.1, 10.0) var attack_seconds := 1.0
@export_range(1.0, 128.0) var spider_speed := 18.0
@export_range(1, 1000) var wall_health := 20
@export_range(1, 1000) var tower_health := 12
@export_range(1, 1000) var nest_health := 30
@export_range(1, 1000) var building_health := 8
## Zero uses the ordinary building health.
@export_range(0, 1000, 1) var ship_health := 0
@export_range(1.0, 20.0) var tower_range_cells := 6.0
@export_range(0.1, 10.0) var tower_shot_seconds := 0.8
@export var trap_removal_costs: Array[ResourceAmount] = []
@export var defenses: BuildCatalog

func validate() -> Array[String]:
	var errors: Array[String] = []
	for field in ["first_wave_seconds", "wave_interval_seconds", "minimum_shore_distance_cells", "maximum_shore_approach_seconds", "initial_spiders", "maximum_spiders", "warrior_health", "spider_health", "attack_damage", "spawn_retry_seconds", "melee_reach_cells", "warrior_rethink_seconds", "flee_rethink_seconds", "spider_retarget_seconds", "attack_seconds", "spider_speed", "detection_cells", "wall_health", "tower_health", "nest_health", "building_health", "tower_range_cells", "tower_shot_seconds"]:
		var value: float = float(get(field))
		if not is_finite(value) or value <= 0: errors.append("%s must be finite and positive" % field)
	if first_wave_day < 1 or wave_interval_days < 1:
		errors.append("The first wave day and wave interval must be positive.")
	if ship_health < 0:
		errors.append("ship_health must be non-negative")
	if spiders_per_wave < 0 or maximum_spiders < initial_spiders: errors.append("invalid wave population limits")
	if defenses == null or defenses.options.is_empty(): errors.append("missing defense catalog")
	for item in trap_removal_costs:
		if item == null or item.type == null or item.amount < 0: errors.append("invalid trap-removal price")
	return errors
