shader_type canvas_item;
render_mode unshaded, blend_add;

uniform float night_amount : hint_range(0.0, 1.0, 0.01) = 1.0;

void fragment() {
	vec2 from_center = UV * 2.0 - 1.0;
	float inside_circle = 1.0 - step(1.0, dot(from_center, from_center));
	COLOR.a *= inside_circle * night_amount;
}
