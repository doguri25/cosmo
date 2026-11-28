shader_type spatial;
// Warp tunnel (spec v3.2 §4.1) on the inside of an open cylinder around the ship (UV.y = 0 at
// the far end). Star points stretch into light-speed streaks (stretch 0..1), long speed lines
// and a faint energy swirl join at full speed, and the streaks split into red / blue fringes
// (chromatic aberration) when aberration > 0. The script feeds `scroll` (metres travelled), so
// speed changes never make the pattern jump. detail = 0 (low quality) draws one layer only.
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

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// One layer of streaks: n columns around the tube, a star every `period` metres per column.
float streaks(float u, float d, float n, float seed, float period_min, float len, float width) {
	float cu = u * n;
	float col = floor(cu);
	float fu = fract(cu) - 0.5;
	float r1 = hash(vec2(col, seed));
	float r2 = hash(vec2(col, seed + 7.31));
	float period = period_min * (1.0 + r1 * 2.2);
	// x: metres behind this column's leading star (heads stream toward the near end, d up)
	float x = mod(scroll * (0.8 + 0.4 * r2) + r2 * period - d, period);
	float head = 1.0 - smoothstep(0.0, len * (0.6 + r1 * 0.8), x);
	float across = 1.0 - smoothstep(0.0, width, abs(fu));
	return head * across * step(0.3, r1) * (0.45 + 0.75 * r2);
}

void fragment() {
	float u = UV.x;
	float d = UV.y * tube_len;
	float len = mix(0.9, 26.0, stretch);
	float width = mix(0.3, 0.13, stretch);
	vec3 col;
	if (aberration > 0.0) {
		float ab = aberration * len;
		col = vec3(streaks(u, d + ab, columns, 1.0, 45.0, len, width),
			streaks(u, d, columns, 1.0, 45.0, len, width),
			streaks(u, d - ab, columns, 1.0, 45.0, len, width));
	} else {
		col = vec3(streaks(u, d, columns, 1.0, 45.0, len, width));
	}
	float hue = hash(vec2(floor(u * columns), 3.7));
	col *= mix(vec3(1.0), mix(tint.rgb, tint2.rgb, hue), 0.55);
	if (detail > 0.5) {
		float lines = streaks(u, d * 0.6, 40.0, 9.0, 180.0, 70.0 * stretch + 0.1, 0.07) * smoothstep(0.45, 1.0, stretch);
		col += tint.rgb * lines * 1.3;
		float sw = sin(u * 6.2832 * 7.0 + d * 0.021 - scroll * 0.006) * sin(u * 6.2832 * 3.0 - d * 0.013 + scroll * 0.004);
		col += mix(tint.rgb, tint2.rgb, 0.5 + 0.5 * sin(d * 0.01)) * smoothstep(0.35, 1.0, sw) * 0.09 * stretch;
	}
	float fade = smoothstep(0.0, 0.3, UV.y) * (1.0 - smoothstep(0.92, 1.0, UV.y));
	ALBEDO = col * fade * intensity;
}
