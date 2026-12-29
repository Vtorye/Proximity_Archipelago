class_name AntVisualSettings
extends Resource
## Appearance of workers, carriers and warriors on the colony map.

@export_group("Body")
## Color of the head, thorax, legs and antennae in daylight and under lanterns.
@export_color_no_alpha var daytime_body_color: Color
## Body color in darkness at full night.
@export_color_no_alpha var nighttime_body_color: Color

@export_group("Abdomens")
@export var worker: AntAppearance
@export var carrier: AntAppearance
@export var warrior: AntAppearance

@export_group("Movement")
## Maximum fixed offset of the artwork along each axis, as a fraction of a tile.
@export_range(0.0, 0.25, 0.01) var tile_track_offset: float
@export_range(0.0, 60.0, 0.1, "or_greater") var stride_frequency: float

@export_group("Status Indicators")
@export var cargo_marker: Rect2
@export var cargo_color: Color
@export var health_bar: Rect2
@export var health_fill_color: Color
@export var satiety_bar: Rect2
@export var satiety_fill_color: Color
@export var bar_background_color: Color
@export_range(0.0, 1.0, 0.01) var satiety_bar_threshold: float

@export_group("No Work Feedback")
@export var no_work_feedback: PackedScene
@export var no_work_icon: Texture2D
@export_range(1.0, 60.0, 0.1, "suffix:s") var no_work_interval: float

@export_group("Lighting Material")
## Template duplicated by the lighting system for each match.
@export var light_material: ShaderMaterial
