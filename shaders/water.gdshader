shader_type spatial;
render_mode world_vertex_coords, specular_schlick_ggx;

// Each map stores height and the XZ height gradient from this physics tick.
uniform sampler2D swell_map : hint_default_black, filter_linear, repeat_enable;
uniform sampler2D wind_wave_map : hint_default_black, filter_linear, repeat_enable;
uniform vec2 swell_uv;
uniform vec2 wind_wave_uv;
uniform float wave_height_scale;

uniform vec3 deep_color : source_color = vec3(0.025, 0.19, 0.26);
uniform vec3 crest_color : source_color = vec3(0.11, 0.48, 0.50);
uniform vec3 grazing_color : source_color = vec3(0.48, 0.66, 0.72);

varying vec2 world_xz;
varying float wave_height;

void vertex() {
	world_xz = VERTEX.xz;
	float swell = textureLod(swell_map, world_xz * swell_uv.x + swell_uv.y, 0.0).r;
	float wind_wave = textureLod(wind_wave_map, world_xz * wind_wave_uv.x + wind_wave_uv.y, 0.0).r;

	wave_height = (swell + wind_wave) * wave_height_scale;
	VERTEX.y += wave_height;
}

void fragment() {
	vec2 slope = texture(swell_map, world_xz * swell_uv.x + swell_uv.y).gb;
	slope += texture(wind_wave_map, world_xz * wind_wave_uv.x + wind_wave_uv.y).gb;
	slope *= wave_height_scale;
	NORMAL = normalize(mat3(VIEW_MATRIX) * vec3(-slope.x, 1.0, -slope.y));

	float crest = smoothstep(-0.06, 0.28, wave_height / max(wave_height_scale, 1.0));
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 5.0);
	ALBEDO = mix(mix(deep_color, crest_color, crest), grazing_color, fresnel * 0.65);

	ROUGHNESS = 0.26;
	SPECULAR = 0.65;
}
