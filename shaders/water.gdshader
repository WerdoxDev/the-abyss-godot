shader_type spatial;
// Wave crests must also occlude geometry when seen from below.
// Screen-space GI can project opaque geometry behind the water onto its surface.
render_mode world_vertex_coords, depth_draw_always, cull_disabled, ambient_light_disabled;

// Each band alternates between two maps of height, XZ gradient and convergence.
uniform sampler2D swell_map : hint_default_black, filter_linear, repeat_enable;
uniform sampler2D swell_alt_map : hint_default_black, filter_linear, repeat_enable;
uniform sampler2D wind_wave_map : hint_default_black, filter_linear, repeat_enable;
uniform sampler2D wind_wave_alt_map : hint_default_black, filter_linear, repeat_enable;
uniform vec2 swell_uv;
uniform vec2 wind_wave_uv;
uniform float wave_blend = 0.0;
uniform float water_time = 0.0; // Wrap this on the CPU (e.g. fmod(t, 3600.0)) to avoid float precision loss.
uniform vec2 wave_slope_variances;
uniform float wave_height_scale;
uniform float wave_choppiness = 1.25;
uniform vec2 wave_chop_lengths;
uniform int wave_zone_count = 0;
// Zone shape stores center XZ, inner radius and outer radius.
uniform vec4 wave_zone_shapes[16];
uniform float wave_zone_strengths[16];

uniform bool hold_mask_enabled = false;
uniform sampler2D hold_mask : filter_nearest, repeat_disable;
uniform vec4 hold_mask_bounds;
uniform mat4 world_to_hold;

uniform sampler2DArray foam_profiles : filter_nearest, repeat_disable;
uniform int foam_source_count = 0;
uniform mat4 world_to_foam[16];
uniform vec4 foam_profile_bounds[16];
uniform vec4 foam_spans[16];
uniform vec2 foam_styles[16];

uniform int wake_segment_count = 0;
uniform vec4 wake_bounds;
uniform vec4 wake_paths[64];
// Birth time, initial half-width, strength and lifetime.
uniform vec4 wake_styles[64];

uniform sampler2D refraction_screen : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D refraction_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform bool screen_reflections_enabled = false;

group_uniforms Transparency;
/** Controls how much submerged detail shows through the water. Set to 0 for opaque water. */
uniform float transparency_strength : hint_range(0.0, 1.0, 0.01) = 1.0;
/** Camera distances to submerged geometry in metres. X starts the fade, and Y ends it. */
uniform vec2 see_through_distance = vec2(20.0, 45.0);
/** Controls the strength and distortion of the image seen through the water. */
uniform float refraction_strength : hint_range(0.0, 1.0, 0.01) = 0.65;
/** How quickly visibility drops per metre travelled through the water. */
uniform float water_absorption : hint_range(0.05, 2.0, 0.01) = 0.5;
/** Maximum distance in metres that the camera can see through the water itself. */
uniform float max_see_through : hint_range(1.0, 40.0, 0.1) = 12.0;
group_uniforms;

uniform int debug_view : hint_enum("Off", "Transmission") = 0;

// ---- Sea of Thieves palette -------------------------------------------------
uniform vec3 deep_color : source_color = vec3(0.015, 0.16, 0.32);     // troughs / open ocean
uniform vec3 crest_color : source_color = vec3(0.05, 0.50, 0.60);     // lit wave faces
uniform vec3 shallow_color : source_color = vec3(0.20, 0.84, 0.76);   // vivid turquoise shallows
uniform vec3 grazing_color : source_color = vec3(0.55, 0.80, 0.88);   // horizon haze / fresnel tint
uniform vec3 sss_color : source_color = vec3(0.22, 0.92, 0.66);       // glowing translucent crests
uniform float shallow_falloff : hint_range(0.05, 3.0, 0.01) = 0.45;   // higher = shallows end sooner
uniform float shallow_strength : hint_range(0.0, 1.0, 0.01) = 0.85;
uniform float sss_strength : hint_range(0.0, 3.0, 0.01) = 0.8;
uniform float sss_power : hint_range(1.0, 12.0, 0.1) = 3.5;
uniform float ambient_fill : hint_range(0.0, 1.0, 0.01) = 0.40;
uniform float surface_roughness : hint_range(0.1, 0.45, 0.01) = 0.20;
uniform float glint_intensity : hint_range(0.0, 4.0, 0.01) = 1.4;

// ---- Foam -------------------------------------------------------------------
uniform vec3 foam_color : source_color = vec3(0.94, 0.99, 0.98);
uniform float crest_foam_strength : hint_range(0.0, 1.0, 0.01) = 0.78;
uniform float foam_edge_softness : hint_range(0.01, 0.4, 0.01) = 0.10;
// Depth-based foam where water meets beaches, rocks and hulls. Set to 0 if foam sources already cover it.
uniform float shore_foam_strength : hint_range(0.0, 1.0, 0.01) = 0.8;
uniform float shore_foam_width : hint_range(0.05, 3.0, 0.01) = 0.7;

// ---- Seabed caustics (drive from your sun: 0 at night / overcast) -----------
uniform float caustic_strength : hint_range(0.0, 1.0, 0.01) = 0.4;

instance uniform float lod_near_radius = 0.0;

const float WATER_F0 = 0.02;
const int FOAM_ROW_SAMPLES = 9;

varying vec2 wave_xz;
varying vec3 surface_position;
varying vec3 wave_scale;
varying vec3 hold_position;
varying flat vec2 lod_camera_xz;
// Written once at the end of fragment() and only read in light().
varying vec3 glint_normal;
varying float water_coverage;
varying float glint_strength;
varying float crest_scatter;

// Return the scale and its gradient in world XZ.
vec3 wave_scale_at(vec2 position) {
	vec3 scale = vec3(wave_height_scale, 0.0, 0.0);
	for (int index = 0; index < min(wave_zone_count, 16); index++) {
		vec4 shape = wave_zone_shapes[index];
		vec2 offset = position - shape.xy;
		float distance_squared = dot(offset, offset);
		if (distance_squared >= shape.w * shape.w) {
			continue;
		}
		float strength = wave_zone_strengths[index];
		if (distance_squared <= shape.z * shape.z) {
			scale *= strength;
			continue;
		}

		float distance_to_center = sqrt(distance_squared);
		float blend_width = shape.w - shape.z;
		float t = (distance_to_center - shape.z) / blend_width;
		float factor = mix(strength, 1.0, t * t * (3.0 - 2.0 * t));
		vec2 gradient = (1.0 - strength) * (6.0 * t * (1.0 - t) / blend_width) * (offset / distance_to_center);
		scale.yz = scale.yz * factor + scale.x * gradient;
		scale.x *= factor;
	}
	return scale;
}

// The three weights fade swell, wind waves and ripples as the grid gets coarser.
vec3 wave_detail_at(vec2 position, vec2 camera_xz) {
	if (lod_near_radius <= 0.0) {
		return vec3(1.0);
	}
	vec2 offset = abs(position - camera_xz);
	float distance_in_patches = max(offset.x, offset.y) / lod_near_radius;
	return 1.0 - smoothstep(vec3(2.0, 1.5, 1.0), vec3(6.0, 3.0, 2.0), vec3(distance_in_patches));
}

vec4 sample_wave_band(sampler2D first_map, sampler2D second_map, vec2 uv) {
	return mix(textureLod(first_map, uv, 0.0), textureLod(second_map, uv, 0.0), wave_blend);
}

void sample_waves(vec2 position, vec2 detail, out vec4 swell, out vec4 wind_wave) {
	swell = vec4(0.0);
	wind_wave = vec4(0.0);
	if (detail.x > 0.0) {
		swell = detail.x * sample_wave_band(swell_map, swell_alt_map, position * swell_uv.x + swell_uv.y);
	}
	if (detail.y > 0.0) {
		wind_wave = detail.y * sample_wave_band(wind_wave_map, wind_wave_alt_map, position * wind_wave_uv.x + wind_wave_uv.y);
	}
}

void vertex() {
	wave_xz = VERTEX.xz;
	lod_camera_xz = MAIN_CAM_INV_VIEW_MATRIX[3].xz;
	vec3 detail = wave_detail_at(wave_xz, lod_camera_xz);
	wave_scale = wave_scale_at(wave_xz);
	vec4 swell;
	vec4 wind_wave;
	sample_waves(wave_xz, detail.xy, swell, wind_wave);

	vec2 offset = (wave_chop_lengths.x * swell.gb + wave_chop_lengths.y * wind_wave.gb) * (wave_choppiness * wave_scale.x);
	// Limit the shift smoothly in the roughest wave zones.
	VERTEX.xz += offset / (1.0 + length(offset));
	VERTEX.y += (swell.r + wind_wave.r) * wave_scale.x;
	surface_position = VERTEX;
	hold_position = (world_to_hold * vec4(VERTEX, 1.0)).xyz;
}

vec2 ripple_offset_at_corner(vec2 corner) {
	vec3 hash = fract(vec3(corner.xyx) * vec3(0.1031, 0.1030, 0.0973));
	hash += dot(hash, hash.yzx + 33.33);
	return fract((hash.xx + hash.yz) * hash.zy) * 2.0 - 1.0;
}

vec2 ripple_offset(vec2 position) {
	vec2 corner = floor(position);
	vec2 fraction = fract(position);
	vec2 weight = fraction * fraction * (3.0 - 2.0 * fraction);

	vec2 bottom = mix(ripple_offset_at_corner(corner),
		ripple_offset_at_corner(corner + vec2(1.0, 0.0)), weight.x);
	vec2 top = mix(ripple_offset_at_corner(corner + vec2(0.0, 1.0)),
		ripple_offset_at_corner(corner + vec2(1.0, 1.0)), weight.x);
	return mix(bottom, top, weight.y);
}

vec2 ripple_slope(vec2 position, mat2 footprint, vec2 wave_vector, float amplitude, inout float slope_variance) {
	float wave_number = length(wave_vector);
	float phase = dot(position, wave_vector) - sqrt(9.81 * wave_number) * water_time;

	// Project the pixel footprint onto the wave vector to get the phase width.
	vec2 phase_gradient = abs(wave_vector * footprint);
	float resolved = 1.0 - smoothstep(0.65, PI, phase_gradient.x + phase_gradient.y);
	slope_variance += 0.5 * amplitude * amplitude * (1.0 - resolved * resolved);
	return (wave_vector / wave_number) * (amplitude * resolved * cos(phase));
}

// Animated cellular noise. Returns the distances to the nearest and second nearest feature point.
vec2 worley(vec2 position, float animate) {
	vec2 cell = floor(position);
	vec2 local = fract(position);
	float nearest = 8.0;
	float second = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 neighbor = vec2(float(x), float(y));
			vec2 random = ripple_offset_at_corner(cell + neighbor);
			vec2 point = neighbor + 0.5 + 0.4 * sin(animate + 6.2831853 * random);
			vec2 delta = point - local;
			float distance_squared = dot(delta, delta);
			if (distance_squared < nearest) {
				second = nearest;
				nearest = distance_squared;
			} else if (distance_squared < second) {
				second = distance_squared;
			}
		}
	}
	return sqrt(vec2(nearest, second));
}

// Stylised lacy foam: bright blobs that break into specks as the foam amount drops.
float foam_pattern(vec2 position, float distance_to_camera) {
	float far_fade = 1.0 - smoothstep(60.0, 140.0, distance_to_camera);
	float fine_fade = 1.0 - smoothstep(25.0, 60.0, distance_to_camera);
	vec2 large_cells = worley(position * 1.7 + vec2(0.28, -0.19) * water_time, water_time * 0.5);
	float pattern = 1.0 - large_cells.x;
	if (fine_fade > 0.0) {
		vec2 fine_cells = worley(position * 6.5 - vec2(0.43, 0.31) * water_time, water_time * 0.9);
		pattern = mix(pattern, 0.62 * pattern + 0.38 * (1.0 - fine_cells.x), fine_fade);
	}
	// Fade to the mean so distant foam doesn't shimmer.
	return mix(0.55, pattern, far_fade);
}

// Two drifting cell webs give the bright wobbling lines you see on a sunlit seabed.
float caustic_pattern(vec2 position) {
	mat2 turn = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	vec2 first = worley(position * 0.9 + vec2(0.05, 0.03) * water_time, water_time * 0.35);
	vec2 second = worley(turn * position * 1.25 - vec2(0.04, 0.06) * water_time, -water_time * 0.30);
	float web_a = 1.0 - smoothstep(0.0, 0.30, first.y - first.x);
	float web_b = 1.0 - smoothstep(0.0, 0.30, second.y - second.x);
	float combined = clamp(0.65 * (web_a + web_b), 0.0, 1.0);
	return combined * combined;
}

float foam_at_source(vec3 world_position, int index) {
	vec3 local = (world_to_foam[index] * vec4(world_position, 1.0)).xyz;
	vec4 bounds = foam_profile_bounds[index];
	vec4 span = foam_spans[index];
	vec2 style = foam_styles[index];
	float width = style.x;
	float x_gap = max(span.x - local.x, local.x - span.y) * span.z;
	float z_gap = max(bounds.y - local.z, local.z - (bounds.y + bounds.w)) * span.w;
	vec2 uv = (local.yz - bounds.xy) / bounds.zw;
	if (uv.x <= 0.0 || uv.x >= 1.0 || x_gap >= width || z_gap >= width) {
		return 0.0;
	}

	// Each row represents a strip at the current height. Include neighboring strips
	// so foam follows the ends of the mesh and wraps around corners.
	ivec2 size = textureSize(foam_profiles, 0).xy;
	int column = int(uv.x * float(size.x));
	float row_position = uv.y * float(size.y);
	float row_width = bounds.w * span.w / float(size.y);
	float row_radius = width / row_width;
	int center_row = clamp(int(floor(row_position)), 0, size.y - 1);
	int first_row = int(max(0.0, floor(row_position - row_radius)));
	int last_row = int(min(float(size.y - 1), floor(row_position + row_radius)));
	// Anchor the stride to the profile so strips don't shift as a pixel moves.
	int stride = int(ceil(min(2.0 * row_radius + 1.0, float(size.y)) / float(FOAM_ROW_SAMPLES - 1)));
	int first_sample = ((first_row + stride - 1) / stride) * stride;

	float nearest = width;
	for (int sample_index = 0; sample_index < FOAM_ROW_SAMPLES; sample_index++) {
		int row = sample_index == 0 ? center_row : first_sample + (sample_index - 1) * stride;
		if (row > last_row) {
			break;
		}
		if (sample_index > 0 && row == center_row) {
			continue;
		}

		vec2 limits = texelFetch(foam_profiles, ivec3(column, row, index), 0).rg;
		if (limits.x >= limits.y) {
			continue;
		}
		if (row == center_row && uv.y >= 0.0 && uv.y <= 1.0 && local.x > limits.x && local.x < limits.y) {
			return 0.0;
		}

		vec2 gap = vec2(max(limits.x - local.x, local.x - limits.y) * span.z,
			(abs(float(row) + 0.5 - row_position) - 0.5) * row_width);
		nearest = min(nearest, length(max(gap, vec2(0.0))));
	}
	float vertical_fade = smoothstep(0.0, 0.025, min(uv.x, 1.0 - uv.x));
	return (1.0 - smoothstep(width * 0.12, width, nearest)) * style.y * vertical_fade;
}

float wake_foam_at(vec2 position) {
	if (wake_segment_count == 0 || any(lessThan(position, wake_bounds.xy)) || any(greaterThan(position, wake_bounds.zw))) {
		return 0.0;
	}
	float visibility = 1.0 - smoothstep(120.0, 160.0, distance(position, lod_camera_xz));
	if (visibility <= 0.0) {
		return 0.0;
	}

	float foam = 0.0;
	for (int index = 0; index < min(wake_segment_count, 64); index++) {
		vec4 path = wake_paths[index];
		vec4 style = wake_styles[index];
		float age = clamp((water_time - style.x) / max(style.w, 0.001), 0.0, 1.0);
		float width = style.y * mix(1.0, 1.75, age);
		vec2 gap = max(max(min(path.xy, path.zw) - position, position - max(path.xy, path.zw)), vec2(0.0));
		if (any(greaterThanEqual(gap, vec2(width))) || age >= 1.0) {
			continue;
		}

		vec2 line = path.zw - path.xy;
		vec2 offset = position - path.xy;
		// Guard zero-length segments (e.g. a boat that hasn't moved) against a divide by zero.
		float along = clamp(dot(offset, line) / max(dot(line, line), 1e-6), 0.0, 1.0);
		float across = length(offset - along * line) / width;
		float center = 1.0 - smoothstep(0.08, 0.59, across);
		float edges = smoothstep(0.28, 0.58, across) * (1.0 - smoothstep(0.62, 1.0, across));
		float trail = max(center * mix(0.95, 0.28, age), edges * 0.65);
		foam = max(foam, trail * style.z * (1.0 - smoothstep(0.05, 1.0, age)));
	}
	return foam * visibility;
}

// Reversed-Z renderers store 0 for "nothing here"; the Compatibility renderer stores 1.
bool has_scene_depth(float depth) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	return depth < 1.0;
#else
	return depth > 0.0;
#endif
}

vec3 view_position_at(vec2 uv, float depth, mat4 inverse_projection) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	depth = depth * 2.0 - 1.0;
#endif
	vec4 position = inverse_projection * vec4(uv * 2.0 - 1.0, depth, 1.0);
	return position.xyz / position.w;
}

vec4 screen_reflection(vec3 origin, vec3 ray, vec3 view_up, mat4 projection, mat4 inverse_projection) {
	if (dot(ray, view_up) <= 0.0) {
		return vec4(0.0);
	}

	// Trace nearby opaque geometry using the screen buffers available to refractive water.
	float travel = 0.18;
	for (int index = 0; index < 8; index++) {
		float step_size = 0.32 + 0.5 * travel;
		vec3 point = origin + ray * travel;
		if (point.z >= -0.02) {
			break;
		}
		vec4 clip = projection * vec4(point, 1.0);
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		vec2 edge = min(uv, 1.0 - uv);
		float edge_distance = min(edge.x, edge.y);
		if (edge_distance <= 0.0) {
			break;
		}

		float depth = textureLod(refraction_depth, uv, 0.0).r;
		if (has_scene_depth(depth)) {
			vec3 hit = view_position_at(uv, depth, inverse_projection);
			float gap = hit.z - point.z;
			if (gap >= 0.0 && gap < 0.18 + step_size && dot(hit - origin, view_up) > 0.03) {
				float fade = smoothstep(0.0, 0.075, edge_distance) * (1.0 - smoothstep(6.0, 18.0, travel));
				return vec4(textureLod(refraction_screen, uv, 0.0).rgb, fade);
			}
		}
		travel += step_size;
	}
	return vec4(0.0);
}

void fragment() {
	vec3 detail = wave_detail_at(wave_xz, lod_camera_xz);
	vec4 swell;
	vec4 wind_wave;
	sample_waves(wave_xz, detail.xy, swell, wind_wave);
	vec4 waves = swell + wind_wave;
	// Evaluated per pixel so crests and foam stay sharp on coarse LOD grids.
	float height = waves.r * wave_scale.x;
	float convergence = wave_scale.x * dot(wave_chop_lengths, vec2(swell.a, wind_wave.a));
	vec2 slope = wave_scale.x * waves.gb + waves.r * wave_scale.yz;
	slope /= clamp(1.0 - wave_choppiness * convergence, 0.6, 1.4);

	mat3 view_rotation = mat3(VIEW_MATRIX);
	vec3 view_up = view_rotation * vec3(0.0, 1.0, 0.0);
	float face_direction = FRONT_FACING ? 1.0 : -1.0;
	vec3 wave_normal = normalize(view_rotation * vec3(-slope.x, 1.0, -slope.y)) * face_direction;
	float view_distance = length(VERTEX);
	float crest = smoothstep(-0.06, 0.28, height / max(wave_scale.x, 1.0));
	float fresnel = pow(1.0 - clamp(dot(wave_normal, VIEW), 0.0, 1.0), 5.0);

	// A nearby wave can sit in front of distant geometry at a grazing angle.
	float fade_start = max(see_through_distance.x, 0.0);
	float fade_end = max(see_through_distance.y, fade_start + 0.01);
	float transparency = clamp(transparency_strength, 0.0, 1.0);
	vec3 behind = vec3(0.0);
	float water_depth = 0.0;
	float water_path = 0.0;
	float subsurface_visibility = 0.0;
	if (FRONT_FACING && transparency > 0.0 && view_distance < fade_end) {
		float scene_depth = textureLod(refraction_depth, SCREEN_UV, 0.0).r;
		if (has_scene_depth(scene_depth)) {
			behind = view_position_at(SCREEN_UV, scene_depth, INV_PROJECTION_MATRIX);
			water_depth = dot(VERTEX - behind, view_up);
			if (water_depth > 0.0 && behind.z < VERTEX.z) {
				water_path = length(behind - VERTEX);
				subsurface_visibility = transparency * (1.0 - smoothstep(fade_start, fade_end, length(behind)));
			}
		}
	}

	// Deep blue troughs, turquoise faces, vivid aqua shallows, pale horizon haze.
	float shallow_mix = exp(-water_path * shallow_falloff) * subsurface_visibility;
	vec3 body_color = mix(deep_color, crest_color, crest);
	body_color = mix(body_color, shallow_color, shallow_mix * shallow_strength);
	ALBEDO = mix(body_color, grazing_color, fresnel * 0.65);
	NORMAL = wave_normal;

	vec2 slope_dx = dFdx(slope);
	vec2 slope_dy = dFdy(slope);
	float slope_variance = (dot(slope_dx, slope_dx) + dot(slope_dy, slope_dy)) / 12.0;
	// Variance follows squared amplitude. Keep the missing variance when LOD fades a band.
	vec2 unresolved = vec2(1.0) - detail.xy * detail.xy;
	slope_variance += wave_scale.x * wave_scale.x * dot(unresolved, wave_slope_variances);

	// Keep fine ripples out of the normal used for screen-space reflections.
	vec2 flow = ripple_offset(wave_xz * 0.92 - vec2(0.21, 0.11) * water_time);
	vec2 ripple_position = wave_xz + vec2(-slope.y, slope.x) + 0.42 * flow;
	mat2 ripple_footprint = mat2(dFdx(ripple_position), dFdy(ripple_position));
	vec3 glint_n = wave_normal;
	float glint_amount = 1.0;
	if (detail.z > 0.0) {
		float amplitude = min(wave_scale.x, 1.5) * detail.z * mix(0.35, 1.0, smoothstep(-0.7, 0.7, flow.y));
		slope += ripple_slope(ripple_position, ripple_footprint, vec2(8.5, 2.4), 0.036 * amplitude, slope_variance);
		slope += ripple_slope(ripple_position, ripple_footprint, vec2(12.0, -8.0), 0.026 * amplitude, slope_variance);
		slope += ripple_slope(ripple_position, ripple_footprint, vec2(17.0, 9.5), 0.019 * amplitude, slope_variance);
		slope += ripple_slope(ripple_position, ripple_footprint, vec2(6.2, 13.8), 0.018 * amplitude, slope_variance);
		slope += ripple_slope(ripple_position, ripple_footprint, vec2(-7.1, 15.3), 0.013 * amplitude, slope_variance);
		glint_n = normalize(view_rotation * vec3(-slope.x, 1.0, -slope.y)) * face_direction;
		glint_amount = mix(1.0, 0.65 + 0.65 * smoothstep(-0.6, 0.6, flow.x), detail.z);
	}

	float roughness_squared = surface_roughness * surface_roughness;
	ROUGHNESS = min(pow(roughness_squared * roughness_squared + slope_variance, 0.25), 0.55);
	// Godot converts dielectric SPECULAR to F0 by multiplying by 0.08.
	SPECULAR = WATER_F0 / 0.08;
	float coverage = 1.0;
	float scatter = crest;

	// Discard only after every dFdx/dFdy above, so neighbouring pixels keep valid derivatives.
	if (hold_mask_enabled) {
		vec2 hold_uv = (hold_position.yz - hold_mask_bounds.xy) / hold_mask_bounds.zw;
		if (all(greaterThanEqual(hold_uv, vec2(0.0))) && all(lessThan(hold_uv, vec2(1.0)))) {
			vec2 limits = textureLod(hold_mask, hold_uv, 0.0).rg;
			if (hold_position.x > limits.x && hold_position.x < limits.y) {
				discard;
			}
		}
	}

	float crest_foam = smoothstep(0.28, 0.75, height) * smoothstep(0.16, 0.42, convergence);
	float foam = max(crest_foam * crest_foam_strength, wake_foam_at(surface_position.xz));
	for (int index = 0; index < min(foam_source_count, 16); index++) {
		foam = max(foam, foam_at_source(surface_position, index));
	}
	// Foam line that pulses in and out where the water meets anything solid.
	if (shore_foam_strength > 0.0 && subsurface_visibility > 0.0) {
		float pulse = 0.5 + 0.5 * sin(water_time * 1.2 + dot(surface_position.xz, vec2(0.11, 0.07)));
		float band = shore_foam_width * mix(0.55, 1.2, pulse);
		float shore_foam = 1.0 - smoothstep(band * 0.25, band, water_depth);
		foam = max(foam, shore_foam * shore_foam_strength * subsurface_visibility * exp(-water_absorption * water_path));
	}
	if (foam > 0.0) {
		float cut = 1.0 - 1.05 * foam;
		float pattern = foam_pattern(surface_position.xz, view_distance);
		float mask = smoothstep(cut - foam_edge_softness, cut + foam_edge_softness, pattern);
		foam = clamp(max(mask, foam * foam * 0.3), 0.0, 1.0);
		ALBEDO = mix(ALBEDO, foam_color, foam);
		ROUGHNESS = mix(ROUGHNESS, 0.78, foam);
		SPECULAR = mix(SPECULAR, 0.18, foam);
		coverage = 1.0 - foam;
		scatter *= coverage;
	}

	vec3 screen_light = vec3(0.0);
	float debug_transmission = 0.0;
	if (FRONT_FACING && screen_reflections_enabled && coverage > 0.0 && fresnel > 0.06 && view_distance < 70.0) {
		vec4 reflection = screen_reflection(VERTEX, reflect(-VIEW, wave_normal), view_up, PROJECTION_MATRIX, INV_PROJECTION_MATRIX);
		float reflectance = mix(WATER_F0, 1.0, fresnel) * smoothstep(0.06, 0.22, fresnel);
		float fade = 1.0 - smoothstep(45.0, 70.0, view_distance);
		screen_light = reflection.rgb * (reflection.a * coverage * reflectance * fade);
	}

	if (refraction_strength > 0.0 && subsurface_visibility > 0.0 && coverage > 0.0 && fresnel < 0.98) {
		vec3 ray = refract(-VIEW, glint_n, 0.75);
		float travel = min(VERTEX.z - behind.z, 4.0) / max(-ray.z, 0.1);
		vec4 projected = PROJECTION_MATRIX * vec4(VERTEX + ray * travel, 1.0);
		vec2 offset = projected.xy / projected.w * 0.5 + 0.5 - SCREEN_UV;
		vec2 edge = min(SCREEN_UV, vec2(1.0) - SCREEN_UV);
		float edge_fade = smoothstep(0.0, 0.045, min(edge.x, edge.y));
		vec2 uv = SCREEN_UV + clamp(offset, vec2(-0.035), vec2(0.035)) * (edge_fade * refraction_strength);

		// Reject samples that bend across the waterline or onto foreground geometry.
		vec3 seen = behind;
		float shifted_depth = textureLod(refraction_depth, uv, 0.0).r;
		if (has_scene_depth(shifted_depth)) {
			vec3 shifted = view_position_at(uv, shifted_depth, INV_PROJECTION_MATRIX);
			if (shifted.z < VERTEX.z && dot(VERTEX - shifted, view_up) > 0.0) {
				seen = shifted;
			} else {
				uv = SCREEN_UV;
			}
		} else {
			uv = SCREEN_UV;
		}

		// The refracted sample may land on a hull part much closer to the surface than whatever is
		// really behind this pixel. Absorb along the longer of the two paths so it can't leak through.
		float distance_in_water = max(length(seen - VERTEX), water_path);
		float cutoff = 1.0 - smoothstep(0.6 * max_see_through, max_see_through, distance_in_water);
		float refracted_visibility = transparency * (1.0 - smoothstep(fade_start, fade_end, length(seen)));
		float transmission = refraction_strength * coverage * (1.0 - fresnel)
			* exp(-water_absorption * distance_in_water) * cutoff * min(subsurface_visibility, refracted_visibility);
		debug_transmission = transmission;
		vec3 tint = exp(-vec3(0.42, 0.14, 0.065) * distance_in_water);
		vec3 floor_color = textureLod(refraction_screen, uv, 0.0).rgb;

		// Sunlit caustics dancing on the seabed in the shallows.
		float floor_depth = dot(VERTEX - seen, view_up);
		if (caustic_strength > 0.0 && floor_depth < 7.0 && view_distance < 90.0) {
			vec3 floor_world = (INV_VIEW_MATRIX * vec4(seen, 1.0)).xyz;
			float caustic_fade = smoothstep(0.0, 0.25, floor_depth) * (1.0 - smoothstep(2.0, 7.0, floor_depth));
			caustic_fade *= 1.0 - smoothstep(50.0, 90.0, view_distance);
			floor_color *= 1.0 + caustic_pattern(floor_world.xz) * caustic_strength * caustic_fade * 2.5;
		}

		ALBEDO *= 1.0 - transmission;
		screen_light += floor_color * tint * transmission;
	}
	// Provide ambient fill without reading the opaque scene's GI buffers.
	EMISSION = ALBEDO * (ambient_fill * ambient_fill) + screen_light;

	if (debug_view == 1) {
		// White = fully see-through, black = opaque water.
		ALBEDO = vec3(0.0);
		EMISSION = vec3(debug_transmission);
		coverage = 0.0;
	}

	glint_normal = glint_n;
	glint_strength = glint_amount;
	water_coverage = coverage;
	crest_scatter = scatter;
}

void light() {
	vec3 irradiance = LIGHT_COLOR * (ATTENUATION / PI);
	float facing_light = max(dot(NORMAL, LIGHT), 0.0);
	float diffuse = mix(facing_light, max(dot(glint_normal, LIGHT), 0.0), 0.14);
	DIFFUSE_LIGHT += diffuse * irradiance;

	if (LIGHT_IS_DIRECTIONAL) {
		// Sun shining through the wave towards the camera. Added to SPECULAR_LIGHT so it keeps its own
		// aqua-green colour instead of being multiplied by the albedo.
		float through = clamp(dot(VIEW, -normalize(LIGHT + NORMAL * 0.4)), 0.0, 1.0);
		float sss = pow(through, sss_power) * mix(0.3, 1.0, 1.0 - facing_light);
		sss *= mix(0.25, 1.0, crest_scatter) * water_coverage;
		SPECULAR_LIGHT += sss_color * irradiance * (sss * sss_strength);
	}

	float visible = smoothstep(0.0, 0.12, min(facing_light, dot(NORMAL, VIEW)));
	if (visible > 0.0) {
		vec3 half_direction = normalize(LIGHT + VIEW);
		float fresnel = mix(WATER_F0, 1.0, pow(1.0 - clamp(dot(LIGHT, half_direction), 0.0, 1.0), 5.0));

		// An angular spread softens each glint. The broader lobe follows the larger waves.
		float roughness_squared = ROUGHNESS * ROUGHNESS;
		float spread = roughness_squared * roughness_squared + 0.0007;
		float glint_error = max(1.0 - dot(glint_normal, half_direction), 0.0);
		float swell_error = max(1.0 - dot(NORMAL, half_direction), 0.0);
		float glint = (0.015 * glint_strength / spread) * exp(-glint_error / spread);
		float sheen = (0.0015 / spread) * exp(-swell_error / (4.0 * spread));
		SPECULAR_LIGHT += irradiance * (visible * fresnel * water_coverage * SPECULAR_AMOUNT) * (glint * glint_intensity + sheen);
	}
}
