extends ColorRect

func _ready() -> void:
	RenderingServer.frame_pre_draw.connect(_align_to_screen)

func set_night_amount(amount: float) -> void:
	self_modulate.a = amount

func _align_to_screen() -> void:
	# The grade and its sprite masks share a world-space canvas and the same screen copy.
	var screen_transform := get_canvas_transform().affine_inverse()
	position = screen_transform.origin
	rotation = screen_transform.get_rotation()
	scale = screen_transform.get_scale()
