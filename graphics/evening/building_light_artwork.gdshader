shader_type canvas_item;
render_mode unshaded;

uniform sampler2D world_canvas : hint_screen_texture, repeat_disable, filter_nearest;

void fragment() {
	// The grade already captured the world before applying its night palette.
	COLOR.rgb = textureLod(world_canvas, SCREEN_UV, 0.0).rgb;
}
