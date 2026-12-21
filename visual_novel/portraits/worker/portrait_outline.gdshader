shader_type canvas_item;
render_mode unshaded;

uniform sampler2D silhouette : hint_screen_texture, repeat_disable, filter_linear;
uniform vec4 outline_color : source_color = vec4(0.98, 0.84, 0.63, 0.9);
uniform float outline_width : hint_range(0.0, 12.0, 0.25) = 5.5;
uniform float outline_shake : hint_range(0.0, 4.0, 0.25) = 1.75;
uniform float outline_phase = 0.0;

varying float artwork_scale;

void vertex() {
	artwork_scale = length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy);
}

void fragment() {
	// CanvasGroup draws its children into the backbuffer as premultiplied color.
	vec4 sprite = textureLod(silhouette, SCREEN_UV, 0.0);
	float opacity = sprite.a;
	vec3 premultiplied = sprite.rgb;
	if (opacity < 0.999 && outline_width > 0.0) {
		vec2 art_pixel = SCREEN_PIXEL_SIZE * artwork_scale;
		float frame = floor(outline_phase);
		vec2 shake = vec2(sin(frame * 2.4), cos(frame * 1.7)) * outline_shake;
		vec2 center = SCREEN_UV + shake * art_pixel;
		float edge = 0.0;
		const int samples = 8;
		for (int index = 0; index < samples; index++) {
			float angle = float(index) * TAU / float(samples);
			vec2 direction = vec2(cos(angle), sin(angle));
			float sample_alpha = textureLod(silhouette, center + direction * outline_width * art_pixel, 0.0).a;
			edge = max(edge, sample_alpha);
		}
		float edge_opacity = edge * outline_color.a * (1.0 - opacity);
		premultiplied += outline_color.rgb * edge_opacity;
		opacity += edge_opacity;
	}
	COLOR *= vec4(premultiplied / max(opacity, 0.0001), opacity);
}
