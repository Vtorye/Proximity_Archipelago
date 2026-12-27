class_name AntAppearance
extends Resource

## Daytime abdomen color. Its hue is also used for the night glow.
@export var abdomen_color: Color
## Brightness the abdomen reaches at full night, from dark to full intensity.
@export_range(0.0, 1.0, 0.01) var abdomen_glow_brightness := 1.0
