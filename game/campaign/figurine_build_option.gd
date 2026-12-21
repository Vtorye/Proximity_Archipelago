class_name FigurineBuildOption
extends SceneBuildOption

## Fraction of base movement speed added by each completed copy.
@export_range(0.0, 1.0, 0.01) var speed_bonus := 0.0
## Fraction of base satiety capacity added by each completed copy.
@export_range(0.0, 1.0, 0.01) var satiety_bonus := 0.0
