shader_type spatial;
// Warp tunnel (spec v4.1 §6.2, v3.2 §4.1) on the inside of an open cylinder around the ship (UV.y = 0
// at the far end). Three parallax layers of star streaks (stretch 0..1) with blue-shifted heads and
// red-shifted tails, long speed lines, drifting nebula clouds in two tints, energy rings and red / blue
// colour fringes (aberration > 0). The script feeds `scroll` (metres travelled), so speed changes
// never make the pattern jump. detail = 0 (low quality): one layer, no clouds.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 tint : source_color = vec4(0.45, 0.85, 1.0, 1.0);
uniform vec4 tint2 : source_color = vec4(0.66, 0.55, 0.98, 1.0);
uniform float intensity = 1.0;
uniform float stretch = 0.0;
uniform float scroll = 0.0;
uniform float aberration = 0.0;
uniform float detail = 1.0;
uniform float columns = 150.0;
uniform float tube_len = 640.0;
uniform float nebula = 0.0;      // cloud strength (0..1)
uniform float blueshift = 0.0;   // head / tail colour shift (0..1)
uniform float twist = 0.0;       // turns of the pattern per 100 m (a slow spiral)
uniform float rings = 0.0;       // energy rings sweeping past (0..1)

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// Value noise that wraps every `period` cells in x (the tube's seam).
float vnoise(vec2 p, float period) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float x0 = mod(i.x, period);
	float x1 = mod(i.x + 1.0, period);
	float a = hash(vec2(x0, i.y));
	float b = hash(vec2(x1, i.y));
	float c = hash(vec2(x0, i.y + 1.0));
	float d = hash(vec2(x1, i.y + 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p, float period) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		s += vnoise(p, period) * a;
		p *= 2.0;
		period *= 2.0;
		a *= 0.5;
	}
	return s / 0.875;
}

// One layer of streaks: n columns around the tube, a star every `period` metres per column.
// Returns (brightness, position along the streak: 0 head .. 1 tail).
vec2 streaks(float u, float d, float n, float seed, float period_min, float len, float width, float speed) {
	float cu = u * n;
	float col = floor(cu);
	float fu = fract(cu) - 0.5;
	float r1 = hash(vec2(col, seed));
	float r2 = hash(vec2(col, seed + 7.31));
	float period = period_min * (1.0 + r1 * 2.2);
	float x = mod(scroll * speed * (0.8 + 0.4 * r2) + r2 * period - d, period);
	float l = len * (0.6 + r1 * 0.8);
	float head = 1.0 - smoothstep(0.0, l, x);
	float across = 1.0 - smoothstep(0.0, width, abs(fu));
	return vec2(head * across * step(0.3, r1) * (0.45 + 0.75 * r2), clamp(x / l, 0.0, 1.0));
}

void fragment() {
	float d = UV.y * tube_len;
	float u = fract(UV.x + twist * d * 0.01);
	float len = mix(0.9, 26.0, stretch);
	float width = mix(0.3, 0.13, stretch);
	vec2 a = streaks(u, d, columns, 1.0, 45.0, len, width, 1.0);
	vec3 col;
	if (aberration > 0.0) {
		float ab = aberration * len;
		col = vec3(streaks(u, d + ab, columns, 1.0, 45.0, len, width, 1.0).x, a.x,
			streaks(u, d - ab, columns, 1.0, 45.0, len, width, 1.0).x);
	} else {
		col = vec3(a.x);
	}
	float hue = hash(vec2(floor(u * columns), 3.7));
	vec3 shift = mix(vec3(0.7, 0.88, 1.3), vec3(1.25, 0.6, 0.45), a.y);
	col *= mix(vec3(1.0), mix(tint.rgb, tint2.rgb, hue), 0.55) * mix(vec3(1.0), shift, blueshift);
	if (detail > 0.5) {
		// far layer: dense, thin, slow (parallax depth)
		vec2 b = streaks(u, d, columns * 1.8, 5.0, 30.0, len * 0.6, width * 0.7, 0.55);
		vec3 bshift = mix(vec3(0.75, 0.9, 1.25), vec3(1.2, 0.65, 0.5), b.y);
		col += mix(tint2.rgb, vec3(1.0), 0.45) * b.x * 0.5 * mix(vec3(1.0), bshift, blueshift);
		// near layer: sparse, long, fast and bright
		vec2 c = streaks(u, d, columns * 0.34, 9.0, 120.0, len * 2.2, width * 1.25, 1.6);
		col += mix(vec3(1.0, 0.98, 0.95), vec3(0.8, 0.92, 1.0), c.y) * c.x * 1.25 * smoothstep(0.1, 0.6, stretch);
		// speed lines
		float lines = streaks(u, d * 0.6, 40.0, 19.0, 180.0, 70.0 * stretch + 0.1, 0.07, 1.0).x * smoothstep(0.45, 1.0, stretch);
		col += tint.rgb * lines * 1.3;
		// energy swirl
		float sw = sin(u * 6.2832 * 7.0 + d * 0.021 - scroll * 0.006) * sin(u * 6.2832 * 3.0 - d * 0.013 + scroll * 0.004);
		col += mix(tint.rgb, tint2.rgb, 0.5 + 0.5 * sin(d * 0.01)) * smoothstep(0.35, 1.0, sw) * 0.09 * stretch;
		// nebula clouds drifting past, two tints, slowly twisting
		if (nebula > 0.0) {
			vec2 q = vec2(u * 10.0, d * 0.014 - scroll * 0.0035);
			float n1 = fbm(q, 10.0);
			float n2 = fbm(q * 2.0 + vec2(0.0, n1 * 2.5 + 3.1), 20.0);
			float cl = smoothstep(0.38, 0.85, n1 * 0.55 + n2 * 0.55);
			vec3 ncol = mix(tint.rgb, tint2.rgb, smoothstep(0.3, 0.7, n2));
			col += ncol * cl * (0.22 + 0.25 * n2) * nebula;
			col += ncol * 0.035 * nebula;   // a faint haze everywhere
		}
		// rings of light sweeping toward the viewer
		if (rings > 0.0) {
			float rr = fract((d + scroll * 0.9) / 90.0);
			col += mix(tint.rgb, vec3(1.0), 0.4) * smoothstep(0.93, 1.0, rr) * (1.0 - smoothstep(0.995, 1.0, rr)) * 0.5 * rings;
		}
	}
	float fade = smoothstep(0.0, 0.3, UV.y) * (1.0 - smoothstep(0.92, 1.0, UV.y));
	ALBEDO = col * fade * intensity;
}
