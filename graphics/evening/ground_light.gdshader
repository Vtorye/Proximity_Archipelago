shader_type canvas_item;
render_mode unshaded;

uniform sampler2D light_mask : repeat_disable, filter_linear;
uniform vec4 fill : source_color;
uniform vec4 ink : source_color;
uniform float stroke_px;

// Sample the union, not the individual circles. The inner stroke stays inside it.
float interior(vec2 uv, vec2 offset) {
	float coverage = 1.0;
	const int directions = 16;
	for (int i = 0; i < directions; i++) {
		float angle = TAU * float(i) / float(directions);
		coverage = min(coverage, texture(light_mask, uv + vec2(cos(angle), sin(angle)) * offset).a);
	}
	return coverage;
}

void fragment() {
	float coverage = texture(light_mask, SCREEN_UV).a;
	if (coverage <= 0.0) {
		discard;
	}
	float inside = stroke_px > 0.0 ? interior(SCREEN_UV, SCREEN_PIXEL_SIZE * stroke_px) : 1.0;
	vec4 paint = mix(ink, fill, inside);
	COLOR = vec4(paint.rgb, paint.a * coverage * COLOR.a);
}
