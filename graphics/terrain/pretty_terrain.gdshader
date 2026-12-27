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
uniform vec2 coast_offset = vec2(0.003);
uniform vec3 coast_color : source_color;

//uniform vec2 shadow_offset = vec2(-0.015, -0.02);
//uniform vec3 shadow_color : source_color = vec3(0.0);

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

vec4 sample_soil_color(vec4 colors[4], vec4 weights) {
	if (all(equal(colors[0], colors[1])) && all(equal(colors[0], colors[2])) &&
			all(equal(colors[0], colors[3]))) {
		return colors[0];
	}
	float strongest = land_types_cutoff;
	vec4 soil_color = vec4(0.0);
	for (int i = 0; i < 4; i++) {
		if (colors[i].a == 0.0) {
			continue;
		}
		float coverage = 0.0;
		for (int j = 0; j < 4; j++) {
			if (all(equal(colors[i], colors[j]))) {
				coverage += weights[j];
			}
		}
		if (coverage > strongest) {
			strongest = coverage;
			soil_color = colors[i];
		}
	}
	return soil_color;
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

vec3 terrain_color(vec3 curr_col, vec2 uv, vec4 soil_color) {
	vec3 col = curr_col.r > land_types_cutoff ? dirt_color : grass_color;
	if (tile_mask && curr_col.b <= land_types_cutoff) {
		col = mix(col, soil_color.rgb, soil_color.a);
	}
	
	if (curr_col.b > land_types_cutoff) { // mountains
		
		// arbitrary constants that keep the different random rolls independent of each other
		const vec2 peak_x_salt = vec2(13.5, 71.3);
		const vec2 peak_y_salt = vec2(39.1, 5.7);
		const vec2 height_salt = vec2(3.3, 9.9);
		
		col = mountains_color;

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
	}
	return col;
}

vec3 tile_land(vec2 uv, vec3 base, vec2 p, float pixel) {
	vec2 texel = p - patch_origin - 0.5;
	ivec2 cell = ivec2(floor(texel));
	vec2 f = fract(texel);
	vec4 weights = weights_at(f);
	vec4 cover = cover_at(cell);
	vec4 tints[4];
	for (int i = 0; i < 4; i++) {
		tints[i] = texelFetch(terrain_tint, cell + ivec2(i % 2, i / 2), 0);
	}
	if (all(equal(cover, vec4(0.0)))) {
		return terrain_color(base, uv, sample_soil_color(tints, weights));
	}
	if (all(equal(cover, vec4(1.0)))) {
		return blades(turf_color(tints, cover, weights, f, p, pixel, 1.0), p, pixel);
	}

	vec4 valid;
	vec3 open_blend = vec3(0.0);
	for (int i = 0; i < 4; i++) {
		vec3 blend = texelFetch(world_curr_col, cell + ivec2(i % 2, i / 2), 0).rgb;
		valid[i] = any(greaterThan(blend, vec3(0.0))) ? 1.0 : 0.0;
		open_blend += blend * weights[i] * (1.0 - cover[i]);
	}
	vec4 open_weights = weights * (valid - cover);
	float open_sum = dot(open_weights, vec4(1.0));
	if (open_sum == 0.0) {
		return blades(turf_color(tints, cover, weights, f, p, pixel, 1.0), p, pixel);
	}
	vec4 field = turf_field(cover, valid, f, weights);
	float slope = length(field.yz);
	vec2 outward = -field.yz / max(slope, 0.00001);
	float d = field.x / max(slope, 0.00001);
	bool directed = slope > 0.00001;
	if (directed) d += teeth(p, outward, pixel) * field.w;
	float facing = max(dot(outward, direction_degrees(turf_shadow_angle)), 0.0);
	float side = directed ? turf_side_width * mix(0.34, 1.0, facing) : 0.0;
	float shadow = directed ? turf_shadow_width : 0.0;
	float aa = 0.6 * pixel;
	vec3 ground = vec3(0.0);
	if (d < aa) {
		ground = terrain_color(open_blend / open_sum, uv, sample_soil_color(tints, open_weights / open_sum));
		float shade = 1.0 - smoothstep(side, side + shadow + aa, -d);
		ground *= 1.0 - shade * min(shadow / pixel, 1.0) * turf_shadow * mix(0.5, 1.0, facing);
		ground = mix(ground, turf_side_color, smoothstep(-side - aa, -side + aa, d) * min(side / pixel, 1.0));
		if (d <= -aa) return ground;
	}
	float inner = smoothstep(aa, aa + pixel + side + shadow, d);
	vec3 turf = turf_color(tints, cover, weights, f, p, pixel, inner);
	return mix(ground, blades(turf, p, pixel), smoothstep(-aa, aa, d));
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

vec4 terrain_surface(vec2 texture_uv) {
	vec2 uv = get_aspect_correct_uv(texture_uv);
	vec2 p = texture_uv * vec2(textureSize(world_curr_col, 0)) + patch_origin;
	float pixel = max(fwidth(p).x, fwidth(p).y);
	if (tile_mask) {
		vec2 texel = texture_uv * vec2(textureSize(world_curr_col, 0));
		vec4 cell = texelFetch(world_curr_col, ivec2(texel), 0);
		// Opaque black reserves a cell for the TileMapLayer's own road or custom tile.
		if (cell.a == 1.0 && dot(cell.rgb, vec3(1.0)) == 0.0) {
			discard;
		}
		uv = p / defoult_viewport_side;
	}
	vec4 curr_col = sample_mask(uv);
	vec4 res_col;

	if (curr_col.a > alfa_cutoff) {
		if (draw_coast && island_alpha(uv + coast_offset) < alfa_cutoff) {
			res_col = vec4(coast_color, 1.0);
		} else if (tile_mask) {
			res_col = vec4(tile_land(uv, curr_col.rgb, p, pixel), 1.0);
		} else {
			res_col = vec4(terrain_color(curr_col.rgb, uv, vec4(0.0)), 1.0);
		}
	} else {
		res_col.a = 0.0;
		
		vec4 wave_col = vec4(0.);
		if (curr_col.a > waveline_cutoff) {
			wave_col = waveline(curr_col.a); // wave line
		}
		
		//if (island_alpha(uv + shadow_offset) > alfa_cutoff) { // shadow
			//res_col = vec4(shadow_color, 1.);
		//}
		
		res_col = wave_col;
		
	}

	return res_col;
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
