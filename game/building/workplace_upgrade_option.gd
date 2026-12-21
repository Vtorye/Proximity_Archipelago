class_name WorkplaceUpgradeOption
extends BuildOption
## An extra construction layer on an existing raw resource workplace.
@export var source_type: ResourceType
@export_range(1, 100) var added_slots := 2
## Applied once to the remaining stock of a finite source when construction finishes.
@export_range(1.0, 10.0, 0.01) var supply_multiplier := 1.0
## Multiplies the output per worker while the facility is installed.
@export_range(1.0, 10.0, 0.01) var output_rate_multiplier := 1.0

func valid() -> bool:
	return source_type != null and added_slots > 0 and icon != null \
		and is_finite(supply_multiplier) and supply_multiplier >= 1.0 \
		and is_finite(output_rate_multiplier) and output_rate_multiplier >= 1.0
