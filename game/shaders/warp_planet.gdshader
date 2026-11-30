shader_type spatial;
// Destination (and departure) world in the warp scene (spec v4.1 §6.2), lit in the shader: noise
// continents in the planet's ground colours over its sea, ice caps, a domain-warped cloud layer
// turning at its own speed, a soft day / night terminator with a sunset band, ocean glint, glowing
// seas on the night side and haze toward the limb. detail = 0 (low quality): fewer octaves.
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;

uniform vec4 col_deep : source_color = vec4(0.02, 0.1, 0.2, 1.0);
uniform vec4 col_sea : source_color = vec4(0.05, 0.3, 0.5, 1.0);
uniform vec4 col_sand : source_color = vec4(0.7, 0.65, 0.5, 1.0);
uniform vec4 col_low : source_color = vec4(0.25, 0.45, 0.3, 1.0);
uniform vec4 col_mid : source_color = vec4(0.35, 0.5, 0.35, 1.0);
uniform vec4 col_high : source_color = vec4(0.55, 0.6, 0.55, 1.0);
uniform vec4 col_glow : source_color = vec4(0.0, 0.2, 0.3, 1.0);
uniform vec4 col_atmo : source_color = vec4(0.5, 0.75, 1.0, 1.0);
uniform vec4 col_cloud : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec3 sun_dir = vec3(0.0, 0.3, 1.0);   // world space, toward the sun
uniform float spin = 0.0;
uniform float cloud_spin = 0.0;
uniform float sea_level = 0.5;
uniform float clouds = 0.5;
uniform float detail = 1.0;
uniform float seed = 0.0;
uniform float exposure = 1.0;
uniform float haze_k = 0.55;    // how much the limb haze covers the ground (less from low orbit)

varying vec3 obj_n;
varying vec3 world_n;

void vertex() {
	obj_n = normalize(VERTEX);
	world_n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float hash3(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise3(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p, int oct) {
	float s = 0.0;
	float a = 0.5;
	float norm = 0.0;
	for (int i = 0; i < 6; i++) {
		if (i >= oct) {
			break;
		}
		s += vnoise3(p) * a;
		norm += a;
		p = p * 2.03 + vec3(1.7, 9.2, 4.1);
		a *= 0.5;
	}
	return s / norm;
}

vec3 rot_y(vec3 p, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z);
}

void fragment() {
	int oct = detail > 0.5 ? 6 : 4;
	vec3 p = rot_y(obj_n, spin);
	vec3 sp = p * 1.7 + vec3(seed, seed * 0.7, seed * 1.3);
	float warp_n = fbm(sp * 0.8 + 11.0, 2);
	float h = fbm(sp + warp_n * 0.6, oct);
	float land = smoothstep(sea_level - 0.008, sea_level + 0.008, h);
	float hl = clamp((h - sea_level) / (1.0 - sea_level) * 2.2, 0.0, 1.0);
	vec3 ground = mix(col_low.rgb, col_mid.rgb, smoothstep(0.0, 0.35, hl));
	ground = mix(ground, col_high.rgb, smoothstep(0.35, 0.85, hl));
	ground = mix(col_sand.rgb, ground, smoothstep(0.0, 0.07, hl));
	float depth = clamp((sea_level - h) / max(sea_level, 0.01) * 3.0, 0.0, 1.0);
	vec3 sea = mix(col_sea.rgb, col_deep.rgb, smoothstep(0.0, 0.6, depth));
	vec3 surf = mix(sea, ground, land);
	float ice = smoothstep(0.8, 0.9, abs(p.y) + (h - 0.5) * 0.35);
	surf = mix(surf, vec3(0.88, 0.92, 0.96), ice);
	// clouds: warped bands with their own rotation
	vec3 cp = rot_y(obj_n, cloud_spin) * vec3(1.0, 1.6, 1.0);
	float w = fbm(cp * 2.2 + 7.0 + seed, 2);
	float c = fbm(cp * 3.6 + vec3(w * 2.2, w, -w) + seed * 2.0, oct - 1);
	float cl = smoothstep(1.0 - clouds, 1.0 - clouds + 0.22, c);
	// lighting
	vec3 n = normalize(world_n);
	vec3 L = normalize(sun_dir);
	vec3 V = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float ndl = dot(n, L);
	float day = smoothstep(-0.1, 0.28, ndl);
	float dusk = smoothstep(-0.18, 0.0, ndl) * (1.0 - smoothstep(0.0, 0.22, ndl));
	vec3 sunset = vec3(1.0, 0.5, 0.25) * dusk;
	vec3 lit = surf * (day * (0.18 + 1.0 * max(ndl, 0.0)) + sunset * 0.5);
	vec3 H = normalize(L + V);
	lit += vec3(1.0, 0.94, 0.82) * pow(max(dot(n, H), 0.0), 70.0) * (1.0 - land) * (1.0 - cl) * day * 0.9;
	vec3 ccol = col_cloud.rgb * (day * (0.15 + 1.05 * max(ndl, 0.0)) + sunset * 0.9);
	lit = mix(lit, ccol, cl * 0.94);
	float night = 1.0 - smoothstep(-0.25, 0.02, ndl);
	lit += col_glow.rgb * (1.0 - land) * (1.0 - cl * 0.85) * night * 0.8;
	float nv = clamp(dot(n, V), 0.0, 1.0);
	float haze = pow(1.0 - nv, 3.4);
	lit = mix(lit, col_atmo.rgb * (day * 1.0 + dusk * 0.5), haze * haze_k * (0.15 + 0.85 * day));
	ALBEDO = lit * exposure;
}
