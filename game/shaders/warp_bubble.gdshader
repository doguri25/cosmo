shader_type spatial;
// Warp bubble (spec v4.1 §6.2): a shimmering shell of folded space around the ship. No screen
// texture: the refraction is faked with a fresnel rim broken up by moving noise, interference bands
// running from the drive (+Z, the ship's tail) toward the nose, and a brighter compressed front
// while jumping. Object space: a unit sphere, the nose toward -Z.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(0.35, 0.8, 1.0, 1.0);
uniform vec4 color2 : source_color = vec4(0.72, 0.5, 1.0, 1.0);
uniform float intensity = 1.0;
uniform float t = 0.0;          // seconds (the warp's own clock)
uniform float front = 0.0;      // 0..1: space piling up ahead of the nose (jump)
uniform float form = 1.0;       // 0..1: the shell grows out of the drive

varying vec3 lp;

void vertex() {
	lp = VERTEX;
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

void fragment() {
	vec3 p = normalize(lp);
	float nv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float rim = pow(1.0 - nv, 3.4);
	float n = vnoise3(p * 3.2 + vec3(0.0, t * 0.7, t * 1.7)) * 0.6 + vnoise3(p * 7.5 - vec3(t * 1.2, 0.0, t * 2.6)) * 0.4;
	// interference bands travelling from the drive to the nose, bent by the noise
	float bands = 0.5 + 0.5 * sin(p.z * 17.0 + t * 10.0 + n * 7.0);
	bands = pow(bands, 6.0);
	// hexagonal-ish cells of folded space (two crossed band sets)
	float cells = pow(abs(sin(p.x * 14.0 + n * 3.0) * sin(p.y * 14.0 - n * 3.0)), 8.0);
	float k = rim * (0.35 + 1.2 * n) + bands * (0.03 + 0.35 * rim) + cells * 0.1 * rim;
	k += front * smoothstep(0.1, 0.95, -p.z) * (0.35 + rim * 1.6);
	// the forming edge: a bright seam where the shell is growing toward the nose
	float edge = 1.0 - smoothstep(0.0, 0.12, abs((0.5 - 0.5 * p.z) - form));
	k += edge * (1.0 - step(0.999, form)) * 1.6;
	k *= 1.0 - smoothstep(form - 0.05, form + 0.05, 0.5 - 0.5 * p.z);
	vec3 c = mix(color.rgb, color2.rgb, smoothstep(0.35, 0.8, n));
	ALBEDO = c * k * intensity;
}
