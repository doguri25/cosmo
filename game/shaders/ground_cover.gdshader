shader_type spatial;
// Ground cover (v3.2 §2.4): grass blades, moss tufts, pebbles, shards and grit drawn as one
// MultiMesh per kind around the player. Vertex colour alpha = sway weight (0 at the base);
// instance colour tints. The wind (SkyWeather weather) bends the tips with travelling gusts;
// instances shrink to nothing over the last `fade` metres of `radius` (no popping at the edge).
// v4.8: each plant reads the terrain's patch noise where it stands: its foot takes the ground's colour,
// it grows lower and paler on dry patches, taller and darker on damp ones; UV.x 1 = a bud, borne by
// `bud_share` of the plants.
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

uniform sampler2D detail_noise : filter_linear, repeat_enable;
uniform vec3 ground_col : source_color = vec3(0.25, 0.3, 0.2);
uniform vec3 patch_a : source_color = vec3(0.5, 0.5, 0.35);
uniform vec3 patch_b : source_color = vec3(0.1, 0.2, 0.15);
uniform float blend_in = 0.75;       // how far the foot takes the ground's colour
uniform vec3 bud_color : source_color = vec3(1.0);
uniform float bud_share = 0.0;
uniform float bud_glow = 0.0;

varying float tip;
varying vec3 foot;
varying float bud;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = distance(origin.xz, CAMERA_POSITION_WORLD.xz);
	float s = 1.0 - smoothstep(radius - fade, radius, d);
	// the terrain's patches (terrain.gdshader: nm, n2), once per plant
	float nm = textureLod(detail_noise, vec2(origin.x * 0.00173 + origin.z * 0.00077, origin.z * 0.00173 - origin.x * 0.00077), 0.0).r;
	float pm = nm + (textureLod(detail_noise, origin.xz * 0.006, 0.0).r - 0.5) * 0.45;
	float dry = smoothstep(0.54, 0.66, pm);
	float damp = 1.0 - smoothstep(0.35, 0.47, pm);
	foot = mix(mix(ground_col, patch_b, damp * 0.8), patch_a, dry * 0.8);
	s *= 1.0 + (damp * 0.25 - dry * 0.3) * step(0.01, sway);
	float h = fract(sin(dot(origin.xz, vec2(12.9898, 78.233))) * 43758.5453);
	bud = UV.x;
	s *= 1.0 - UV.x * step(bud_share, h);                 // most plants bear none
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
	vec3 c = mix(foot * (0.75 + 0.35 * tip), COLOR.rgb, clamp(1.0 - blend_in + tip * 1.1, 0.0, 1.0));
	ALBEDO = mix(c, bud_color, bud * tip);
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = 0.35 * (1.0 - up_normal);   // (leaves lit like the ground would shine white against the sun)
	if (up_normal > 0.0) {
		NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, up_normal));
	}
	EMISSION = glow_color * glow * (0.5 + 0.5 * tip) + bud_color * (bud * tip * bud_glow);
}
