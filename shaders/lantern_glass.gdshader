shader_type spatial;

uniform sampler2D palette : source_color, filter_nearest, repeat_disable;
instance uniform float flame_intensity = 1.0;

varying vec3 local_position;

void vertex() {
	local_position = VERTEX;
}

void fragment() {
	vec3 palette_color = texture(palette, UV).rgb;
	ALBEDO = palette_color;
	ROUGHNESS = 0.86;

	// The glass and brass cap share the palette's gold region. Only the panes sit below the cap.
	float glass = step(0.9, UV.x) * (1.0 - step(1.125, local_position.y));
	float flame_distance = distance(local_position, vec3(0.125, 0.625, -0.125));
	float glow = 1.0 - smoothstep(0.25, 0.6, flame_distance);
	EMISSION = palette_color * glass * mix(0.65, 1.65, glow) * flame_intensity;
}
