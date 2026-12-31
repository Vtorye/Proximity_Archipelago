@tool
class_name VoyageRules
extends Resource

@export var ship: SceneBuildOption
@export var starting_stock: StartingStock
@export var island_generation: IslandGenerationRules
@export var waves: WaveRules
## How many of the main nest's existing starting residents are carriers.
@export_range(1, 20, 1) var starting_carriers := 1
## Walking speed of workers relative to their authored profile.
@export_range(0.25, 4.0, 0.05) var worker_speed_multiplier := 1.0
@export_group("Progression")
@export var upgrades: Array[ProgressionUnlock] = []
## Recipe products registered with zero stock unless the level supplies a starting amount.
@export var additional_products: Array[ResourceType] = []
@export var plank_mill: SceneBuildOption
@export var plank_delivery: ResourceAmount
@export var plank_reward: ResourceAmount
@export_range(0.0, 300.0, 1.0, "or_greater") var plank_reward_seconds := 25.0
@export_group("")
@export_range(1, 100, 1, "or_greater") var ship_unlock_level := 5

@export_group("Island Generation")
@export_range(1, 2147483647) var random_seed_max := 1000000000

@export_group("Scoring")
@export_range(0, 1000, 1, "or_greater") var points_per_task := 100
@export_range(0, 1000, 1, "or_greater") var points_per_island := 500

@export_group("Queen Tribute")
## Dawn of the first payment on each new map. The arrival day is day one.
@export_range(2, 365, 1, "or_greater") var first_tribute_day := 4
## Full game days between payments.
@export_range(1, 365, 1, "or_greater") var tribute_interval_days := 3
## Crowns per payment. Repeat the final amount indefinitely.
@export var tribute_amounts: Array[int] = []

@export_group("Difficulty")
## Base construction and commission prices, before terrain and local modifiers.
@export_range(0.1, 2.0, 0.01) var construction_price_multiplier := 1.0
## Additive increase in blueprint prices per completed island.
@export_range(0.0, 1.0, 0.005) var blueprint_price_growth := 0.0
## Keep blueprint prices within the production capacity of later islands.
@export_range(1.0, 5.0, 0.05) var blueprint_price_limit := 1.0
## Zero uses the duration configured on MatchController.
@export_range(0.0, 1800.0, 1.0, "suffix:s") var match_time_override := 0.0
@export_range(0.0, 60.0, 0.1, "or_greater") var match_time_reduction := 10.0
@export_range(1.0, 600.0, 0.1, "or_greater") var minimum_match_time := 90.0
@export_range(0.0, 60.0, 0.1, "or_greater") var wave_interval_reduction := 5.0
@export_range(1.0, 600.0, 0.1, "or_greater") var minimum_wave_interval := 20.0

func valid_tribute_schedule() -> bool:
	if first_tribute_day < 2 or tribute_interval_days < 1 or tribute_amounts.is_empty():
		return false
	var previous := 0
	for amount in tribute_amounts:
		if amount < 1 or amount < previous:
			return false
		previous = amount
	return true

func tribute_after(payments: int) -> int:
	return tribute_amounts[mini(payments, tribute_amounts.size() - 1)]
