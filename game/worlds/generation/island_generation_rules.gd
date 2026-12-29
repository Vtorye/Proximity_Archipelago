class_name IslandGenerationRules
extends Resource
## Shared settings for new games, editor generation and voyage destinations.
## Explicit water around large landmasses supports terrain and shore placement.
const MAINLAND_WATER_MARGIN := 1

@export_group("Map Size")
@export var default_extent := 80
@export var extent_limits := Vector2i(40, 160)
@export var editor_extents := PackedInt32Array([50, 80, 120, 160])
## These sizes describe the land bounds. Other sizes describe the full map, including water.
@export var mainland_extents := PackedInt32Array()

@export_group("Island Shape")
@export_range(0.001, 1.0, 0.001) var coast_noise_frequency := 0.1
@export_range(0.0, 1.0, 0.01) var coast_noise_strength := 0.28
@export_range(0.01, 0.5, 0.01) var central_radius_ratio := 0.24
@export_range(0.1, 3.0, 0.01) var vertical_scale := 1.12
@export_range(2, 64) var guaranteed_land_radius := 9
@export_range(1, 64) var canteen_distance := 3
## Profile exponent. Higher values produce a squarer mainland.
@export_range(2.0, 8.0, 0.1) var mainland_roundness := 4.0
## Maximum horizontal coast variation as a fraction of the mainland half-width.
@export_range(0.0, 0.15, 0.005) var mainland_coast_variation := 0.025

@export_group("Outer Islands")
## Additional islands around the starting colony. Zero keeps the single-island layout.
@export_range(0, 8) var outer_island_count := 0
## Radius range in tiles, limited by available ocean and the map edge.
@export var outer_island_radius := Vector2i(5, 7)
## Minimum number of water tiles separating land masses.
@export_range(1, 32) var channel_width := 3

@export_group("Scattered Islands")
## Includes the starting island. All islands use the outer island radius range.
@export_range(2, 20) var scattered_count := 7
## Solid land at each island's heart, including the nest and its canteen.
@export_range(1, 32) var scattered_core_radius := 4
## Minimum distance in tiles from the center of the map to the first nest.
@export_range(1, 64) var scattered_start_offset := 12
@export_range(0.001, 1.0, 0.001) var scattered_noise_frequency := 0.16
@export_range(0.0, 2.0, 0.01) var scattered_noise_strength := 0.85

@export_group("Deposits")
## The three budgets are wood, stone and berries, in that order.
@export var deposit_budgets := Vector3i(900, 900, 900)
@export_range(1, 8) var starter_deposits_per_resource := 2
@export var deposit_distance := Vector2i(7, 12)
## Optional distance band for the first berry site. Zero uses the regular deposit rules.
@export var first_berry_distance := Vector2i.ZERO
@export_range(1, 64) var favored_deposit_distance := 6
@export_range(0, 20) var max_distance_difficulty := 2
@export var starter_supply_range := Vector2i(130, 220)
@export_range(0, 100000) var minimum_starter_supply := 60
@export_range(0, 100000) var starter_supply_loss_per_island := 10
@export_range(0, 100000) var favored_supply_bonus := 55
@export_range(0.0, 1.0, 0.001) var extra_deposit_chance := 0.025
@export_range(0, 100000) var extra_deposit_supply := 140
@export_range(0, 100000) var minimum_extra_supply := 20
@export_range(0, 100000) var extra_supply_loss_per_island := 12

@export_group("Biome Bias")
@export_range(0.0, 1.0, 0.01) var fertile_bias := 0.06
@export_range(0.0, 1.0, 0.01) var dry_bias := 0.22
@export_range(0.0, 1.0, 0.01) var rocky_bias := 0.08
@export_enum("Wood", "Stone", "Berries") var fertile_favored_deposit := 2
@export_enum("Wood", "Stone", "Berries") var dry_favored_deposit := 0
@export_enum("Wood", "Stone", "Berries") var rocky_favored_deposit := 1
@export_range(0, 64) var biome_protection_radius := 6

@export_group("Soil Distribution")
@export var soil_seed := 814
@export_range(0.001, 1.0, 0.001) var soil_noise_frequency := 0.09
@export_range(1, 10) var soil_noise_octaves := 2
@export_range(1, 64) var wet_shore_depth := 2
@export_range(1, 64) var dry_inland_distance := 5
@export_range(1, 64) var dry_nest_distance := 4
@export_range(0.0, 10.0, 0.01) var quarry_soil_radius := sqrt(2.0)
@export_range(-1.0, 1.0, 0.01) var sand_threshold := 0.1
@export_range(-1.0, 1.0, 0.01) var dry_threshold := 0.08
@export_range(-1.0, 1.0, 0.01) var fertile_threshold := -0.45

func is_valid() -> bool:
	for extent in mainland_extents:
		if extent < extent_limits.x or extent > extent_limits.y:
			return false
		var painted_extent := extent + 2 * MAINLAND_WATER_MARGIN
		if painted_extent * painted_extent > LevelLayout.TILE_LIMIT:
			return false
	return (
		extent_limits.x > 0 and extent_limits.y >= extent_limits.x
		and extent_limits.y <= floori(sqrt(LevelLayout.TILE_LIMIT))
		and central_radius_ratio > 0.0
		and outer_island_count >= 0 and channel_width > 0
		and outer_island_radius.x > 0 and outer_island_radius.y >= outer_island_radius.x
		and guaranteed_land_radius > canteen_distance and canteen_distance > 0
		and deposit_budgets.x >= 0 and deposit_budgets.y >= 0 and deposit_budgets.z >= 0
		and starter_deposits_per_resource > 0
		and deposit_distance.x > 0 and deposit_distance.y >= deposit_distance.x
		and deposit_distance.y <= extent_limits.y
		and (first_berry_distance == Vector2i.ZERO or (
			first_berry_distance.x > 0 and first_berry_distance.x <= first_berry_distance.y
			and first_berry_distance.y <= deposit_distance.y))
		and starter_supply_range.x >= 0 and starter_supply_range.y >= starter_supply_range.x)
