class_name SoundCatalog
extends Resource
## Sounds used by the application's interface and dialogue presentation.

@export_group("Clicks")
@export var ui_click: AudioStream
@export_range(-80.0, 0.0, 0.5, "suffix:dB") var ui_click_volume_db := -14.0

@export_group("Hovers")
@export var ui_hover: AudioStream
@export_range(-80.0, 0.0, 0.5, "suffix:dB") var ui_hover_volume_db := -18.0
@export_range(-80.0, 0.0, 0.5, "suffix:dB") var popup_volume_db := -12.0

@export_group("Panels and popups")
@export var popup_open: AudioStream
@export var popup_close: AudioStream
@export var modal_open: AudioStream
@export var panel_open: AudioStream
@export var panel_close: AudioStream

@export_group("Other interface sounds")
@export var notification: AudioStream
@export var toggle_on: AudioStream
@export var toggle_off: AudioStream
@export var keyboard_key: AudioStream
@export var picker_ticks: AudioStream
@export var bubble_pop: AudioStream
@export var click_soft_tap: AudioStream
@export var click_crisp: AudioStream
@export var click_wooden: AudioStream
@export var click_deep: AudioStream
@export var hover_soft_tone: AudioStream
@export var hover_glass_ping: AudioStream
@export var hover_micro_swish: AudioStream
@export var hover_digital_blip: AudioStream

@export_group("Dialogue")
@export var dialogue_blip: AudioStream
@export_range(-80.0, 0.0, 0.5, "suffix:dB") var dialogue_blip_volume_db := -12.0
