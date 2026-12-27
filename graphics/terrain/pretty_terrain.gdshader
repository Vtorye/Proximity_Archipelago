shader_type canvas_item;

const float defoult_viewport_side = 50.; // for stuff to not change size when stretched
uniform int viewport_side = 50;

uniform sampler2D world_curr_col : filter_linear, repeat_disable;
uniform sampler2D terrain_tint : filter_nearest, repeat_disable;
uniform bool tile_mask = false;
instance uniform vec2 patch_origin;
instance uniform vec4 water_color : source_color;
instance uniform bool sea_fill = false;

group_uniforms SeaClouds;
uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;
uniform vec4 cloud_color : source_color = vec4(0.66, 0.75, 0.88, 1.0);
uniform float cloud_opacity : hint_range(0.0, 1.0, 0.01) = 0.52;
/** Fraction of the screen radius left clear at the center. */
uniform float cloud_open_center : hint_range(0.0, 0.95, 0.01) = 0.34;
uniform vec2 cloud_pattern_scale = vec2(0.85, 1.35);
/** Horizontal and vertical drift in whole cloud texture repeats per game hour. */
uniform ivec2 cloud_drift_per_hour = ivec2(0);
/** Radii at which the white corner transition starts and finishes. */
uniform vec2 cloud_white_corner_range = vec2(1.0, 1.25);
uniform float cloud_white_corner_opacity : hint_range(0.0, 1.0, 0.01) = 0.0;
group_uniforms;

// Godot's TIME wraps each hour. Whole texture repeats keep the wrap seamless.
const float SHADER_TIME_ROLLOVER_SECONDS = 3600.0;

uniform float alfa_cutoff = 0.6;
uniform float land_types_cutoff = 0.53;

uniform vec3 dirt_color : source_color;
uniform vec3 grass_color : source_color;
uniform vec3 mountains_color : source_color;

uniform vec3 mountain_pieck_color : source_color;
uniform sampler2D mountains_noise : source_color;
uniform float mountain_size : hint_range(0.000001, 0.1) = 0.03;
uniform float mountain_density : hint_range(0.0, 1.0) = 0.6;
uniform vec2 mountain_peak_x_range = vec2(0.25, 0.75);
uniform vec2 mountain_peak_y_range = vec2(0.0, 0.5);
uniform float mountain_height_variation : hint_range(0.0, 1.0) = 0.5; // random height scale is 1.0 +/- this
uniform bool mountains_do_discard_outside_region;
uniform float mountains_discard_outside_region_margin : hint_range(0.0, 0.5, 0.05) = 0.1;

uniform bool draw_coast = true;
/** Offset in reference UVs. On tile maps, 0.003 shifts the shadow by 0.15 cells. */
uniform vec2 coast_offset = vec2(0.003);
uniform vec3 coast_color : source_color;
uniform vec3 coast_shadow_color : source_color = vec3(0.22, 0.28, 0.39);

uniform vec3 waveline_color : source_color;
uniform float waveline_wave_scale = 33.0;
uniform float waveline_wave_speed = 3.0;
uniform float waveline_wave_amplitude = 2.0;
//uniform float waveline_wave_threshold = 0.5;
uniform float waveline_alpha_power = 2.0;
uniform float waveline_cutoff = 0.00000001;


varying float scale_change;

// In the game the reference mask uses a 50-cell coordinate system. Patches
// keep the same texel density and provide neighboring cells for subsampling.
vec4 sample_mask(vec2 uv) {
	if (tile_mask) {
		vec2 sample_uv = (uv * defoult_viewport_side - patch_origin) / vec2(textureSize(world_curr_col, 0));
		return texture(world_curr_col, sample_uv);
	}
	return texture(world_curr_col, uv);
}


vec2 get_aspect_correct_uv(vec2 uv) {
	vec2 size = vec2(textureSize(world_curr_col, 0));
	vec2 max_dim = vec2(max(size.x, size.y));
	return (uv * size - size * 0.5) / max_dim + 0.5;
}

float island_alpha(vec2 uv) {
	return sample_mask(uv).a;
}


float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

#include "grass.gdshaderinc"

vec3 mountain_color(vec2 uv) {
	// arbitrary constants that keep the different random rolls independent of each other
	const vec2 peak_x_salt = vec2(13.5, 71.3);
	const vec2 peak_y_salt = vec2(39.1, 5.7);
	const vec2 height_salt = vec2(3.3, 9.9);

	vec3 col = mountains_color;

	float adjusted_mountain_size = mountain_size * scale_change;
	vec2 grid_pos = uv / adjusted_mountain_size;
	vec2 cell_id = floor(grid_pos);

	// check the 3x3 neighbourhood to let neighbouring mountains overlap
	for (int row = -1; row <= 1; row++) {
		for (int column = -1; column <= 1; column++) {
			vec2 neighbor_cell = cell_id + vec2(float(column), float(row));

			if (hash12(neighbor_cell) > mountain_density) {
				continue; // randomly discard this mountain
			}

			// random peak position within the cell
			vec2 peak_pos = vec2(
				mix(mountain_peak_x_range.x, mountain_peak_x_range.y, hash12(neighbor_cell + peak_x_salt)),
				mix(mountain_peak_y_range.x, mountain_peak_y_range.y, hash12(neighbor_cell + peak_y_salt))
			);

			// discard the mountain if corners fall outside the mountain region
			if (mountains_do_discard_outside_region) {
				float m = mountains_discard_outside_region_margin;
				vec2 down_left_corner_uv = (neighbor_cell + peak_pos + vec2(-0.5 + m, 1.0 - m)) * adjusted_mountain_size;
				vec2 down_right_corner_uv = (neighbor_cell + peak_pos + vec2(0.5 - m, 1.0 - m)) * adjusted_mountain_size;
				vec2 up_left_corner_uv = (neighbor_cell + peak_pos + vec2(-0.5 + m, m)) * adjusted_mountain_size;
				vec2 up_right_corner_uv = (neighbor_cell + peak_pos + vec2(0.5 - m, m)) * adjusted_mountain_size;
				if (
						sample_mask(down_left_corner_uv).b <= land_types_cutoff ||
						sample_mask(down_right_corner_uv).b <= land_types_cutoff ||
						sample_mask(up_left_corner_uv).b <= land_types_cutoff ||
						sample_mask(up_right_corner_uv).b <= land_types_cutoff
						) {
					continue;
				}
			}

			// fragment position within the cell, relative to the peak
			vec2 peak_local_pos = grid_pos - neighbor_cell - peak_pos;

			float height_scale = 1.0 + (hash12(neighbor_cell + height_salt) * 2.0 - 1.0) * mountain_height_variation;
			// Mirror the original noise beyond its unit square on larger maps.
			vec2 noise_uv = tile_mask ? 1.0 - abs(mod(uv, 2.0) - 1.0) : uv;
			float hight = texture(mountains_noise, noise_uv).x * 2. * height_scale;
			float mountain_hight = hight / 2. - pow(peak_local_pos.x, 2.) * 2. * hight;

			float gradient_value = 1. - peak_local_pos.y; // 1 at the cell bottom, 0 at the cell top
			if (gradient_value >= 0. && gradient_value < mountain_hight) {
				col = mix(mountains_color, mountain_pieck_color, gradient_value);
			}
		}
	}
	return col;
}

// A single signed distance controls both material selection and the stroke.
// Missing or artist-drawn tiles have zero weight on both sides.
float region_distance(vec4 inside, vec4 valid, vec2 f, vec4 weights, mat2 jacobian) {
	if (dot(inside, weights) == 0.0) return -1.0;
	if (dot(valid - inside, weights) == 0.0) return 1.0;
	vec3 field = turf_field(inside, valid, f, weights);
	return outline_distance(field.x, field.yz, jacobian);
}

vec3 blend_edge(vec3 outside, vec3 inside, vec3 ink, float d, float aa) {
	float top = smoothstep(-aa, aa, d - 0.5 * outline_width);
	float line = outline_coverage(d, aa);
	return outside * (1.0 - top - line) + ink * line + inside * top;
}

vec3 tile_land(vec2 uv, ivec2 cell, vec2 f, mat2 jacobian, vec2 p, float pixel) {
	vec4 weights = weights_at(f);
	vec4 cover = cover_at(cell);
	vec4 tints[4];
	for (int i = 0; i < 4; i++) {
		tints[i] = texelFetch(terrain_tint, cell + ivec2(i % 2, i / 2), 0);
	}
	float aa = 0.6 * pixel;
	float band = 0.5 * outline_width + aa;
	if (all(equal(cover, vec4(1.0)))) {
		return blades(turf_color(tints, cover, weights, f, jacobian, aa, 1.0), p, pixel);
	}

	vec4 land = vec4(0.0);
	vec4 rock = vec4(0.0);
	vec3 colors[4];
	for (int i = 0; i < 4; i++) {
		vec3 blend = texelFetch(world_curr_col, cell + ivec2(i % 2, i / 2), 0).rgb;
		if (any(greaterThan(blend, vec3(0.0)))) land[i] = 1.0;
		if (blend.b > land_types_cutoff && cover[i] == 0.0) rock[i] = 1.0;
		vec3 base = blend.r > land_types_cutoff ? dirt_color : grass_color;
		colors[i] = mix(base, tints[i].rgb, tints[i].a);
	}

	// A shore next to atlas artwork alone has no ground to extend into the water.
	if (dot(land, weights) == 0.0) discard;
	float turf_d = region_distance(cover, land, f, weights, jacobian);
	vec3 ground = vec3(0.0);
	if (turf_d < aa - 0.5 * outline_width) {
		// Keep the rock cutoff and procedural peaks separate from the soil palette.
		vec4 bare = land - cover;
		vec4 soil = bare - rock;
		float soil_d = region_distance(soil, bare, f, weights, jacobian);
		vec3 stone = vec3(0.0);
		if (soil_d < band) stone = mountain_color(uv);
		if (soil_d > -band) {
			ground = region_color(colors, soil, weights, f, jacobian, aa, soil_outline_color, 1.0);
		}
		ground = blend_edge(stone, ground, rock_outline_color, soil_d, aa);
		if (turf_d <= -band) return ground;
	}

	float inner = smoothstep(0.5 * outline_width, band, turf_d);
	vec3 turf = turf_color(tints, cover, weights, f, jacobian, aa, inner);
	return blend_edge(ground, blades(turf, p, pixel), outline_color, turf_d, aa);
}

vec4 waveline(float alpha) {
	float wave = sin(alpha * waveline_wave_scale + sin(TIME * waveline_wave_speed) * waveline_wave_amplitude);
	if (wave < 0.5) {
		wave = 0.;
	} else {
		wave = 1.;
	}
	float edge_alpha = clamp(pow(alpha / alfa_cutoff, waveline_alpha_power), 0.0, 1.0) * wave;

	return vec4(waveline_color * wave, edge_alpha);
}

vec3 sea_color(vec3 base_color, vec2 screen_uv) {
	// Use viewport coordinates so open ocean and water inside patches meet seamlessly.
	float radius = length(screen_uv * 2.0 - 1.0);
	float rim = smoothstep(cloud_open_center, 1.0, radius);
	vec2 drift = vec2(cloud_drift_per_hour) * (TIME / SHADER_TIME_ROLLOVER_SECONDS);
	float density = texture(cloud_noise, screen_uv * cloud_pattern_scale - drift).r;
	vec3 mist = mix(base_color, cloud_color.rgb, rim * density * cloud_opacity * cloud_color.a);
	float white_radius = max(cloud_white_corner_range.y, cloud_white_corner_range.x + 0.001);
	float white_corner = smoothstep(cloud_white_corner_range.x, white_radius, radius);
	return mix(mist, vec3(1.0), white_corner * cloud_white_corner_opacity);
}

float shore_distance(ivec2 cell, vec2 f, mat2 jacobian) {
	vec4 shore;
	for (int i = 0; i < 4; i++) {
		shore[i] = texelFetch(world_curr_col, cell + ivec2(i % 2, i / 2), 0).a;
	}
	return outline_distance(dot(weights_at(f), shore) - alfa_cutoff, weight_gradient(shore, f), jacobian);
}

// The shore uses the same wave profile as inland boundaries. Water retains
// its animated crests outside the outline, even at subpixel zoom levels.
vec4 tile_surface(vec2 uv, vec2 p, vec2 texel, float pixel, float alpha) {
	if (alpha <= waveline_cutoff) return vec4(0.0);
	ivec2 cell = ivec2(floor(texel - 0.5));
	mat2 jacobian;
	vec2 f = outline_coords(fract(texel - 0.5), p, pixel, jacobian);
	float aa = 0.6 * pixel;
	float band = 0.5 * outline_width + aa;
	float d = band;
	if (draw_coast && alpha < 1.0) {
		d = shore_distance(cell, f, jacobian);
	} else if (alpha <= alfa_cutoff) {
		return waveline(alpha);
	}
	vec3 land = vec3(0.0);
	if (d > -band) land = tile_land(uv, cell, f, jacobian, p, pixel);
	if (d >= band) return vec4(land, 1.0);
	float top = smoothstep(-aa, aa, d - 0.5 * outline_width);
	float line = outline_coverage(d, aa);

	// Translate the complete silhouette, including its wave phase. Only the
	// part beyond the original stroke is visible over the water.
	vec2 offset = coast_offset * defoult_viewport_side;
	vec2 source = texel - offset - 0.5;
	mat2 shadow_jacobian;
	vec2 shadow_f = outline_coords(fract(source), p - offset, pixel, shadow_jacobian);
	float shadow_d = shore_distance(ivec2(floor(source)), shadow_f, shadow_jacobian);
	float shadow = max(0.0, smoothstep(-aa, aa, shadow_d + 0.5 * outline_width) - top - line);
	vec4 waves = waveline(alpha);
	float foam = (1.0 - top - line - shadow) * waves.a;
	float opacity = top + line + shadow + foam;
	vec3 rgb = land * top + coast_color * line + coast_shadow_color * shadow + waves.rgb * foam;
	return vec4(rgb / max(opacity, 0.00001), opacity);
}

vec4 terrain_surface(vec2 texture_uv) {
	if (tile_mask) {
		vec2 texel = texture_uv * vec2(textureSize(world_curr_col, 0));
		vec2 p = texel + patch_origin;
		float pixel = max(fwidth(p).x, fwidth(p).y);
		vec4 cell = texelFetch(world_curr_col, ivec2(texel), 0);
		// Opaque black reserves an atlas tile for its own artwork.
		if (cell.a == 1.0 && dot(cell.rgb, vec3(1.0)) == 0.0) discard;
		return tile_surface(p / defoult_viewport_side, p, texel, pixel, texture(world_curr_col, texture_uv).a);
	}

	vec2 uv = get_aspect_correct_uv(texture_uv);
	vec4 curr_col = sample_mask(uv);
	if (curr_col.a <= alfa_cutoff) {
		return curr_col.a > waveline_cutoff ? waveline(curr_col.a) : vec4(0.0);
	}
	if (draw_coast && island_alpha(uv + coast_offset) < alfa_cutoff) return vec4(coast_color, 1.0);
	if (curr_col.b > land_types_cutoff) return vec4(mountain_color(uv), 1.0);
	return vec4(curr_col.r > land_types_cutoff ? dirt_color : grass_color, 1.0);
}

void fragment() {
	if (sea_fill) {
		COLOR.rgb = sea_color(COLOR.rgb, SCREEN_UV);
	} else {
		scale_change = defoult_viewport_side / float(viewport_side);
		vec4 surface = terrain_surface(UV);
		if (tile_mask && surface.a < 1.0) {
			vec3 water = sea_color(water_color.rgb, SCREEN_UV);
			surface = vec4(mix(water, surface.rgb, surface.a), 1.0);
		}
		COLOR = surface;
	}
}
