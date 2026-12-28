shader_type canvas_item;
render_mode unshaded;

uniform sampler2D light_mask : repeat_disable, filter_nearest;
uniform vec4 night_body_color : source_color;
uniform float night_amount;
uniform bool is_abdomen = false;
uniform float abdomen_brightness : hint_range(0.0, 1.0);

void fragment() {
	float darkness = night_amount * (1.0 - texture(light_mask, SCREEN_UV).a);
	vec3 night = night_body_color.rgb;
	if (is_abdomen) {
		float peak = max(COLOR.r, max(COLOR.g, COLOR.b));
		night = peak > 0.0 ? COLOR.rgb * (abdomen_brightness / peak) : COLOR.rgb;
	}
	COLOR.rgb = mix(COLOR.rgb, night, darkness);
}
