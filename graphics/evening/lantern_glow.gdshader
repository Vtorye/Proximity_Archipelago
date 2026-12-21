shader_type canvas_item;
render_mode unshaded, blend_add;

uniform float night_amount : hint_range(0.0, 1.0, 0.01) = 1.0;
uniform float hotspot_radius : hint_range(0.01, 0.5, 0.01) = 0.22;
uniform float hotspot_strength : hint_range(0.0, 1.0, 0.01) = 0.36;

void fragment() {
	float radius = length(UV * 2.0 - 1.0);
	float halo = 1.0 - smoothstep(0.0, 1.0, radius);
	float hotspot = 1.0 - smoothstep(0.0, hotspot_radius, radius);
	float light = mix(halo * halo, hotspot, hotspot_strength);
	COLOR.a *= light * night_amount;
}
