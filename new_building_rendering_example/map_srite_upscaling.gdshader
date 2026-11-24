shader_type canvas_item;

const float defoult_viewport_side = 50.; // for stuff to not change size when stretched
uniform int viewport_side = 50;

uniform sampler2D world_curr_col : filter_linear, repeat_disable;

uniform float alfa_cutoff = 0.6;
uniform float land_types_cutoff = 0.53;

uniform vec3 color1 : source_color = vec3(1, 0, 0);
uniform vec3 color2 : source_color = vec3(0, 1, 0);
uniform vec3 color3 : source_color = vec3(0, 0, 1);

varying float scale_change;

vec2 get_aspect_correct_uv(vec2 uv) {
	vec2 size = vec2(textureSize(world_curr_col, 0));
	vec2 max_dim = vec2(max(size.x, size.y));
	return (uv * size - size * 0.5) / max_dim + 0.5;
}

float cutted_alpha(vec2 uv) {
	return texture(world_curr_col, uv).a;
}

vec3 map_color(vec3 curr_col, vec2 uv) {
	vec3 col = color1;
	
	if (curr_col.r > land_types_cutoff) { // dirt
		col = color2;
	}

	
	if (curr_col.b > land_types_cutoff) { // mountains
		col = color3;
	}
	return col;
}

void fragment() {
	scale_change = defoult_viewport_side / float(viewport_side);
	
	vec2 uv = get_aspect_correct_uv(UV);
	vec4 curr_col = texture(world_curr_col, uv);
	vec4 res_col = vec4(0.);

	if (curr_col.a > alfa_cutoff) {
		res_col = vec4(map_color(curr_col.xyz, uv), 1.0);
	}

	COLOR = res_col;
}