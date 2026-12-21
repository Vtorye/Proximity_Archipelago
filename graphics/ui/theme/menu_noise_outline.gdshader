shader_type canvas_item;
render_mode unshaded;

uniform sampler2D outline_noise_tex : repeat_enable, filter_linear;
uniform vec4 outline_color : source_color = vec4(0.95, 0.77, 0.45, 0.8);
uniform float outline_width : hint_range(1.0, 16.0, 0.5) = 5.0;
uniform float corner_radius : hint_range(0.0, 24.0, 0.5) = 6.0;
uniform float scissor_value : hint_range(0.0, 1.0, 0.01) = 0.45;
uniform float noise_tile_size : hint_range(32.0, 1024.0, 1.0) = 384.0;
uniform float noise_speed : hint_range(-1.0, 1.0, 0.01) = 0.08;
uniform float fps : hint_range(1.0, 30.0, 1.0) = 5.0;

void fragment() {
	// Measure the rounded rectangle in screen pixels so its stroke stays even on all sides.
	vec2 pixel_size = fwidth(UV);
	vec2 half_size = 0.5 / pixel_size;
	vec2 position = (UV - 0.5) / pixel_size;
	float radius = min(corner_radius, min(half_size.x, half_size.y));
	vec2 corner = abs(position) - half_size + radius;
	float distance_to_edge = length(max(corner, vec2(0.0)))
		+ min(max(corner.x, corner.y), 0.0) - radius;

	float stepped_time = floor(TIME * fps) / fps;
	vec2 noise_uv = (position + half_size) / noise_tile_size;
	float noise = texture(outline_noise_tex, noise_uv + vec2(0.0, stepped_time * noise_speed)).r;
	float falloff = 1.0 - smoothstep(0.0, outline_width, -distance_to_edge);
	float stroke = step(scissor_value, noise * falloff) * falloff;
	float inside = 1.0 - smoothstep(-0.5, 0.5, distance_to_edge);
	COLOR = vec4(outline_color.rgb, outline_color.a * stroke * inside * COLOR.a);
}
