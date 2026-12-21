shader_type canvas_item;
render_mode unshaded;

uniform sampler2D noise : repeat_enable, filter_linear;
uniform float strength : hint_range(0.0, 1.0, 0.05) = 0.35;
uniform float fps : hint_range(2.0, 12.0, 1.0) = 6.0;
uniform float noise_scale : hint_range(0.5, 16.0, 0.5) = 4.0;

void vertex() {
	// Squigglevision by tentabrobpy (CC0): https://godotshaders.com/shader/squigglevision/
	// Warp the glyph quads so Godot can still sample and shade the font normally.
	vec2 frame_offset = floor(TIME * fps) * vec2(PI, E);
	vec2 noise_uv = VERTEX / (vec2(textureSize(noise, 0)) * noise_scale) + frame_offset;
	float angle = textureLod(noise, noise_uv, 0.0).r * 4.0 * PI;
	VERTEX += vec2(cos(angle), sin(angle)) * strength;
}
