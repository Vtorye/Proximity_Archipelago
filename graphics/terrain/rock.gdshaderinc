group_uniforms Rock.Surface;
uniform bool draw_rock_slabs = true;
uniform vec3 rock_base_color : source_color = vec3(0.678431, 0.607843, 0.733333);

group_uniforms Rock.Slabs;
uniform int rock_seed : hint_range(0, 1024, 1) = 0;
/** Nominal distance between slab centers, in map cells. */
uniform float rock_step : hint_range(0.5, 6.0, 0.05) = 2.1;
uniform float rock_stretch : hint_range(0.65, 2.5, 0.05) = 1.3;
/** Rotation in degrees from the map's X axis, positive clockwise. */
uniform float rock_angle : hint_range(-180.0, 180.0, 1.0) = -15.0;
/** Center displacement along each axis as a fraction of the lattice step. */
uniform float rock_jitter : hint_range(0.0, 0.25, 0.01) = 0.25;
/** Distance between deformation samples, in map cells. */
uniform float rock_warp_step : hint_range(0.2, 1.5, 0.01) = 0.45;
/** Displacement in map cells, capped at one fifth of the deformation step. */
uniform float rock_warp_amount : hint_range(0.0, 0.2, 0.005) = 0.06;

group_uniforms Rock.Cracks;
uniform vec3 rock_crack_color : source_color = vec3(0.549020, 0.490196, 0.607843);
/** Full width of a crack, in map cells. */
uniform float rock_crack_width : hint_range(0.0, 0.15, 0.005) = 0.04;

group_uniforms Rock.Distance;
/** Fade start and end, measured by detail width in rendered pixels. */
uniform vec2 rock_crack_fade = vec2(0.7, 0.25);
group_uniforms;

vec2 rock_random(vec2 id) {
	return vec2(hash12(id), hash12(id + vec2(31.7, 17.9)));
}

vec2 rock_center(vec2 id, vec2 seed, float jitter) {
	return id + 0.5 + (2.0 * rock_random(id + seed) - 1.0) * jitter;
}

// Interpolate the offsets on a triangle so that each straight crack stays
// straight inside the triangle. Only its direction changes at triangle edges.
vec2 rock_warp(vec2 p, vec2 seed, out mat2 gradient) {
	gradient = mat2(1.0);
	float step = max(rock_warp_step, 0.2);
	// Each row of the displacement gradient is bounded by 4 * amount / step.
	float amount = clamp(rock_warp_amount, 0.0, step * 0.2);
	if (amount == 0.0) return p;
	vec2 grid = p / step;
	vec2 id = floor(grid) + seed + vec2(67.0, 101.0);
	vec2 f = fract(grid);
	vec2 mid = rock_random(id + vec2(1.0));
	vec2 end = rock_random(id);
	vec2 dx;
	vec2 dy;
	if (f.x >= f.y) {
		vec2 side = rock_random(id + vec2(1.0, 0.0));
		dx = side - end;
		dy = mid - side;
	} else {
		vec2 side = rock_random(id + vec2(0.0, 1.0));
		dx = mid - side;
		dy = side - end;
	}
	gradient += mat2(dx, dy) * (2.0 * amount / step);
	return p + (2.0 * (end + f.x * dx + f.y * dy) - 1.0) * amount;
}

float rock_fade(float width, float pixel, vec2 thresholds) {
	float end = max(thresholds.y, 0.0);
	return smoothstep(end, max(thresholds.x, end + 0.001), width / pixel);
}

vec3 rock_color(vec2 p, float pixel) {
	if (!draw_rock_slabs || rock_crack_width <= 0.0) return rock_base_color;
	float crack_fade = rock_fade(rock_crack_width, pixel, rock_crack_fade);
	if (crack_fade == 0.0) return rock_base_color;

	vec2 seed = float(rock_seed) * vec2(7.0, 13.0);
	float angle = radians(rock_angle);
	float step = max(rock_step, 0.5);
	float stretch = clamp(rock_stretch, 0.65, 2.5);
	vec2 stretch_scale = vec2(1.0 / stretch, 1.0) / step;
	mat2 rotation = mat2(vec2(cos(angle), -sin(angle)), vec2(sin(angle), cos(angle)));
	mat2 transform = mat2(vec2(stretch_scale.x, 0.0), vec2(0.0, stretch_scale.y)) * rotation;
	mat2 gradient;
	vec2 q = transform * rock_warp(p, seed, gradient);
	mat2 jacobian = transform * gradient;
	vec2 grid = floor(q);
	float jitter = clamp(rock_jitter, 0.0, 0.25);
	float nearest = 4.0;
	vec2 slab = grid;
	vec2 to_center = vec2(0.0);
	// With centers displaced at most 1/4 of a step, the query is at most
	// sqrt(2) * 0.75 from its own center and at least 1.25 from any omitted site.
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 id = grid + vec2(float(x), float(y));
			vec2 v = rock_center(id, seed, jitter) - q;
			float d = dot(v, v);
			if (d < nearest) {
				nearest = d;
				slab = id;
				to_center = v;
			}
		}
	}

	float aa = 0.6 * pixel;
	float half_width = 0.5 * rock_crack_width;
	float reach = half_width + aa;
	float edge_squared = reach * reach;
	// Sites three lattice steps apart cannot share a facet. Their separation
	// exceeds twice the covering radius of the jittered lattice.
	for (int y = -2; y <= 2; y++) {
		for (int x = -2; x <= 2; x++) {
			if (x == 0 && y == 0) continue;
			vec2 id = slab + vec2(float(x), float(y));
			vec2 v = rock_center(id, seed, jitter) - q;
			vec2 map_gradient = (v - to_center) * jacobian;
			float delta = max(dot(v, v) - nearest, 0.0);
			float gradient_squared = dot(map_gradient, map_gradient);
			// Compare squared distances and take a single square root at the end.
			edge_squared = min(edge_squared, 0.25 * delta * delta / gradient_squared);
		}
	}
	if (edge_squared >= reach * reach) return rock_base_color;
	float edge = sqrt(edge_squared);
	float line = smoothstep(-aa, aa, edge + half_width) - smoothstep(-aa, aa, edge - half_width);
	return mix(rock_base_color, rock_crack_color, line * crack_fade);
}
