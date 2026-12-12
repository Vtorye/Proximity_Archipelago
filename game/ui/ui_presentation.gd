class_name UiPresentation
extends Resource

@export var dock_clearance: float
@export_range(0.05, 0.2, 0.01) var task_strip_height_ratio := 0.2
@export var toast_duration: float
@export var low_food_threshold: int
@export var timer_warning_seconds: int
@export var ghost_hover_opacity: float
@export var ghost_opacity: float
@export var outline_inset: float
@export var outline_width: float
@export var removal_fill: Color
@export var navigation_refresh: float
@export var navigation_fallback_speed: float
@export var navigation_cell_brightness: float
@export var navigation_cell_opacity: float
## Map tint for the role coverage overlay.
@export_range(0.0, 1.0, 0.01) var navigation_zone_opacity := 0.64
@export var navigation_min_label_width: float
## Buildings and construction sites get labels at this camera zoom.
@export_range(0.25, 6.0, 0.05) var navigation_point_label_zoom := 1.0
@export var navigation_font_size: int
@export var navigation_baseline: float
## Screen-space width of worker trails in the reach overlay.
@export_range(0.5, 6.0, 0.1, "suffix:px") var navigation_trail_width := 1.5
@export var grid_color: Color
@export var grid_width: float
@export var selection_pulse_seconds: float
@export var selection_min_opacity: float
@export var selection_arm_pixels: float
@export var selection_max_arm: float

@export_group("Construction")
@export_range(32.0, 1000.0, 1.0, "or_greater", "suffix:px") var construction_details_width := 400.0
@export_range(0.0, 1.0, 0.01) var inactive_offer_opacity := 0.55
