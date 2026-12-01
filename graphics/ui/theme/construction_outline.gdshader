shader_type canvas_item;
render_mode unshaded;

uniform vec4 outline_color : source_color = vec4(1.0, 0.86, 0.54, 1.0);
uniform float outline_width : hint_range(0.5, 3.0, 0.1) = 0.8;
instance uniform float outline_strength = 0.0;

varying vec4 tint;
varying vec2 card_position;

void vertex() {
	tint = COLOR;
	card_position = VERTEX;
}

float bounded_alpha(vec2 uv, float alpha) {
	vec2 inside = step(vec2(0.0), uv) * step(uv, vec2(1.0));
	return alpha * inside.x * inside.y;
}

void fragment() {
	vec4 sprite = texture(TEXTURE, UV);
	if (outline_strength > 0.0) {
		// Convert logical card pixels to UVs independently of the window scale.
		vec2 uv_per_pixel = fwidth(UV) / max(fwidth(card_position), vec2(0.0001));
		vec2 offset = uv_per_pixel * outline_width;
		vec2 left = UV - vec2(offset.x, 0.0);
		vec2 right = UV + vec2(offset.x, 0.0);
		vec2 top = UV - vec2(0.0, offset.y);
		vec2 bottom = UV + vec2(0.0, offset.y);
		float horizontal_alpha = min(bounded_alpha(left, texture(TEXTURE, left).a), bounded_alpha(right, texture(TEXTURE, right).a));
		float vertical_alpha = min(bounded_alpha(top, texture(TEXTURE, top).a), bounded_alpha(bottom, texture(TEXTURE, bottom).a));
		float edge = 1.0 - min(horizontal_alpha, vertical_alpha);
		sprite.rgb = mix(sprite.rgb, outline_color.rgb, edge * outline_color.a * outline_strength);
	}
	COLOR = sprite * tint;
}
