shader_type canvas_item;
render_mode unshaded;

uniform sampler2D light_mask : repeat_disable, filter_linear;
uniform vec4 building_color : source_color;
uniform vec4 tower_color : source_color;
uniform float fill_opacity;
uniform vec4 ink : source_color;
uniform float stroke_px;

// Trace the two unions in one pass so lights of the same kind share an outline.
float interior(vec2 uv, vec2 offset, float building) {
	vec2 coverage = vec2(1.0);
	const int directions = 16;
	for (int i = 0; i < directions; i++) {
		float angle = TAU * float(i) / float(directions);
		coverage = min(coverage, texture(light_mask, uv + vec2(cos(angle), sin(angle)) * offset).ra);
	}
	// Keep the building stroke on its own side of the boundary with tower light.
	return min(coverage.y, 1.0 - building + coverage.x);
}

void fragment() {
	vec4 light = texture(light_mask, SCREEN_UV);
	if (light.a <= 0.0) {
		discard;
	}
	float inside = stroke_px > 0.0 ? interior(SCREEN_UV, SCREEN_PIXEL_SIZE * stroke_px, light.r) : 1.0;
	vec4 fill = vec4(mix(tower_color.rgb, building_color.rgb, light.r / light.a), fill_opacity);
	vec4 paint = mix(ink, fill, inside);
	COLOR = vec4(paint.rgb, paint.a * light.a * COLOR.a);
}
