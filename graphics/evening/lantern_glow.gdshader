shader_type canvas_item;
render_mode unshaded;

// Opaque coverage, so overlapping discs never increase light intensity.
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float distance_to_edge = 1.0 - length(p);
	COLOR = vec4(1.0, 1.0, 1.0, smoothstep(0.0, fwidth(distance_to_edge), distance_to_edge));
}
