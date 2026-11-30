shader_type spatial;
// Deep-space backdrop of the warp scene (spec v4.1 §6.2) on a large sphere seen from inside: three
// layers of hashed stars, a faint galactic band and nebula clouds in two tints. The script keeps
// the sphere on the camera and dims it while the tunnel is up. detail = 0: one star layer, no clouds.
render_mode unshaded, cull_front, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 tint : source_color = vec4(0.3, 0.55, 0.9, 1.0);
uniform vec4 tint2 : source_color = vec4(0.6, 0.35, 0.8, 1.0);
uniform float brightness = 1.0;
uniform float detail = 1.0;
uniform vec3 band_axis = vec3(0.35, 0.8, -0.45);

varying vec3 dir;

void vertex() {
	dir = VERTEX;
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

float stars(vec3 d, float scale, float keep, float size) {
	vec3 p = d * scale;
	vec3 c = floor(p);
	vec3 f = fract(p);
	float h = hash3(c);
	vec3 o = vec3(hash3(c + 1.31), hash3(c + 2.77), hash3(c + 5.13)) * 0.6 + 0.2;
	float dist = length(f - o);
	return smoothstep(size, 0.0, dist) * step(keep, h) * (0.35 + 0.65 * hash3(c + 9.1));
}

void fragment() {
	vec3 d = normalize(dir);
	float s = stars(d, 260.0, 0.86, 0.22);
	vec3 col = vec3(s) * vec3(0.85, 0.92, 1.0);
	float band = exp(-pow(dot(d, normalize(band_axis)) * 3.0, 2.0));
	if (detail > 0.5) {
		col += stars(d, 120.0, 0.93, 0.16) * vec3(1.0, 0.92, 0.82) * 1.6;
		col += stars(d, 520.0, 0.8, 0.3) * band * vec3(0.8, 0.88, 1.0) * 0.8;
		float n1 = vnoise3(d * 3.0) * 0.5 + vnoise3(d * 6.3) * 0.3 + vnoise3(d * 13.0) * 0.2;
		float n2 = vnoise3(d * 4.5 + 7.0);
		float neb = smoothstep(0.42, 0.85, n1) * (0.3 + 0.7 * band);
		col += mix(tint.rgb, tint2.rgb, n2) * neb * 0.22;
		col += vec3(0.75, 0.8, 1.0) * band * 0.035 * (0.6 + 0.8 * n1);
	} else {
		col += mix(tint.rgb, tint2.rgb, 0.5) * band * 0.04;
	}
	ALBEDO = col * brightness;
}
