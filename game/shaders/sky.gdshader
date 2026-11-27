shader_type sky;
// Planet sky (spec v2 §3): 3-stop gradient, sun disc + halo, stars, nebula, aurora
// curtains and a ring arc. Animated parts read `anim_time` (set by SkyWeather) instead
// of TIME so the radiance map is not forced into real-time updates; the cubemap pass
// (ambient light) only gets the gradient and the sun halo.

uniform vec3 top_color : source_color = vec3(0.05, 0.1, 0.2);
uniform vec3 mid_color : source_color = vec3(0.1, 0.3, 0.45);
uniform vec3 horizon_color : source_color = vec3(0.4, 0.6, 0.7);
uniform vec3 ground_color : source_color = vec3(0.05, 0.06, 0.08);
uniform float sun_size = 1.0;
uniform float sun_halo = 0.6;
uniform float stars = 0.2;
uniform vec3 nebula_color : source_color = vec3(0.45, 0.25, 0.85);
uniform float nebula = 0.2;
uniform vec3 aurora_color : source_color = vec3(0.3, 0.95, 0.8);
uniform float aurora = 0.0;
uniform vec3 ring_color : source_color = vec3(0.9, 0.85, 1.0);
uniform float ring = 0.0;
uniform float anim_time = 0.0;

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash31(i), hash31(i + vec3(1, 0, 0)), f.x), mix(hash31(i + vec3(0, 1, 0)), hash31(i + vec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(hash31(i + vec3(0, 0, 1)), hash31(i + vec3(1, 0, 1)), f.x), mix(hash31(i + vec3(0, 1, 1)), hash31(i + vec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

float fbm(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * noise3(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

vec3 gradient(vec3 dir) {
	float y = dir.y;
	vec3 col = mix(horizon_color, mid_color, smoothstep(0.0, 0.28, y));
	col = mix(col, top_color, smoothstep(0.22, 0.8, y));
	return mix(col, ground_color, 1.0 - smoothstep(-0.25, 0.0, y));
}

void sky() {
	vec3 dir = EYEDIR;
	vec3 col = gradient(dir);
	float sun_glow = 0.0;
	if (LIGHT0_ENABLED) {
		float ang = acos(clamp(dot(dir, LIGHT0_DIRECTION), -1.0, 1.0));
		float disc_r = 0.03 * sun_size;
		float disc = 1.0 - smoothstep(disc_r * 0.75, disc_r, ang);
		sun_glow = exp(-ang * 5.0) * sun_halo + exp(-ang * 28.0) * 0.6;
		float e = clamp(LIGHT0_ENERGY, 0.0, 2.5);
		col += LIGHT0_COLOR * sun_glow * e * 0.45;
		if (!AT_CUBEMAP_PASS) {
			col += LIGHT0_COLOR * disc * e * 3.5;
		}
	}
	if (!AT_CUBEMAP_PASS) {
		float above = smoothstep(-0.02, 0.18, dir.y);
		float dark = 1.0 - clamp(sun_glow * 1.5, 0.0, 1.0);
		// nebula: soft fbm cloud gathered around one great circle
		if (nebula > 0.0) {
			float band = exp(-pow(dot(dir, normalize(vec3(0.35, 0.55, 0.75))) * 2.6, 2.0));
			float n = smoothstep(0.42, 0.85, fbm(dir * 3.0 + vec3(0.0, 0.0, anim_time * 0.003)));
			col += nebula_color * n * band * nebula * above * dark * 0.8;
		}
		// stars: one candidate per grid cell of the direction, a few twinkle
		if (stars > 0.0) {
			vec3 g = dir * 150.0;
			vec3 id = floor(g);
			float h = hash31(id);
			float star = step(0.9965 - stars * 0.0025, h);
			float d = length(fract(g) - 0.5);
			float tw = 0.65 + 0.35 * sin(anim_time * 2.3 + h * 80.0);
			col += vec3(0.85, 0.9, 1.0) * star * (1.0 - smoothstep(0.0, 0.3, d)) * tw * stars * above * dark * 1.6;
		}
		// aurora: curtains above the horizon, sharp lower edge, long upper fade
		if (aurora > 0.0) {
			float az = atan(dir.x, dir.z);
			float c = 0.3 + 0.07 * sin(az * 3.0 + anim_time * 0.11 + sin(az * 7.0 - anim_time * 0.17) * 0.7);
			float dy = dir.y - c;
			float curtain = dy < 0.0 ? exp(-dy * dy / 0.0016) : exp(-dy * dy / 0.03);
			float rays = 0.45 + 0.55 * noise3(vec3(az * 14.0, anim_time * 0.35, 0.0));
			vec3 ac = mix(aurora_color, aurora_color.bgr, smoothstep(0.0, 0.22, dy));
			col += ac * curtain * rays * aurora * dark * 0.9;
		}
		// ring arc: a banded great circle tilted across the sky
		if (ring > 0.0) {
			float rd = dot(dir, normalize(vec3(0.2, 0.42, 1.0)));
			float width = 0.05;
			float r = (1.0 - smoothstep(width * 0.6, width, abs(rd))) * smoothstep(0.0, 0.12, dir.y);
			float bands = 0.55 + 0.45 * sin(rd * 260.0) * sin(rd * 70.0 + 1.3);
			float gap = smoothstep(0.004, 0.008, abs(rd - 0.012));
			col += ring_color * r * bands * gap * ring * 0.55;
		}
	}
	COLOR = col;
}
