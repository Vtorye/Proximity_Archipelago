shader_type canvas_item;
render_mode unshaded;

// One texel per map cell. Linear filtering smooths the silhouette while the
// nearest texel decides the material, keeping channel boundaries crisp.
uniform vec4 wall_color : source_color = vec4(0.974, 0.672, 0.348, 1.0);
uniform vec4 tower_color : source_color = vec4(0.615, 0.545, 0.510, 1.0);
uniform vec4 construction_color : source_color = vec4(1.0, 1.0, 1.0, 0.35);
uniform float alpha_cutoff : hint_range(0.0, 1.0) = 0.37;
uniform float channel_cutoff : hint_range(0.0, 1.0) = 0.53;

void fragment() {
	vec4 coverage = texture(TEXTURE, UV);
	if (coverage.a <= alpha_cutoff) {
		discard;
	}
	ivec2 size = ivec2(1.0 / TEXTURE_PIXEL_SIZE);
	ivec2 texel = clamp(ivec2(UV / TEXTURE_PIXEL_SIZE), ivec2(0), size - 1);
	vec4 nearest = texelFetch(TEXTURE, texel, 0);
	vec4 color = wall_color;
	color.a = 0.;
	if (nearest.g > channel_cutoff) {
		color = tower_color;
	}
	if (nearest.b > channel_cutoff) {
		color = wall_color;
	}
	if (nearest.r > channel_cutoff) {
		color = construction_color;
	}
	COLOR = color;
}
