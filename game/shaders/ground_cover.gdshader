shader_type spatial;
// Ground cover (v3.2 §2.4): grass blades, moss tufts, pebbles, shards and grit drawn as one
// MultiMesh per kind around the player. Vertex colour alpha = sway weight (0 at the base);
// instance colour tints. The wind (SkyWeather weather) bends the tips with travelling gusts;
// instances shrink to nothing over the last `fade` metres of `radius` (no popping at the edge).
render_mode cull_disabled, world_vertex_coords;

uniform float wind = 0.3;            // 0 calm .. 1 storm
uniform vec2 wind_dir = vec2(0.8, 0.6);
uniform float radius = 45.0;
uniform float fade = 12.0;
uniform float sway = 1.0;            // 0: rigid (pebbles, shards)
uniform float up_normal = 0.0;       // light blades like the ground under them
uniform float rough = 0.85;
uniform float metal = 0.0;
uniform float glow = 0.0;
uniform vec3 glow_color : source_color = vec3(1.0);

varying float tip;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = distance(origin.xz, CAMERA_POSITION_WORLD.xz);
	float s = 1.0 - smoothstep(radius - fade, radius, d);
	VERTEX = origin + (VERTEX - origin) * s;
	float w = COLOR.a * sway * s;
	float phase = dot(origin.xz, vec2(0.37, 0.23));
	float gust = 0.5 + 0.5 * sin(dot(origin.xz, wind_dir) * 0.09 - TIME * (1.2 + wind * 1.6));
	float bend = wind * (0.3 + 0.7 * gust) * 0.24 + sin(TIME * (1.7 + wind * 2.4) + phase) * 0.035 * (0.3 + wind);
	VERTEX.xz += wind_dir * bend * w;
	VERTEX.y -= abs(bend) * w * 0.35;
	tip = COLOR.a;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = 0.35;
	if (up_normal > 0.0) {
		NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, up_normal));
	}
	EMISSION = glow_color * glow * (0.5 + 0.5 * tip);
}
