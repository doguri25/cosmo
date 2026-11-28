shader_type canvas_item;
render_mode blend_disabled;   // the shader composites everything itself: straight alpha into the PNG
// Planet icon (v4 §8), drawn by game/tools/planet_icons.gd into a 256² transparent viewport:
// a ray-cast sphere lit from the upper left, land from the planet's ground colours over a 3D
// noise height field, seas (glowing for lava), clouds, an atmosphere rim and halo, optional
// rings, and one feature per world: black-hole disc, pulsar beams, day/night split, twin moons,
// ring debris, dark nebula, lattice lines.

uniform vec3 col_low : source_color = vec3(0.2, 0.35, 0.25);
uniform vec3 col_mid : source_color = vec3(0.3, 0.5, 0.3);
uniform vec3 col_high : source_color = vec3(0.55, 0.6, 0.55);
uniform vec3 col_sand : source_color = vec3(0.75, 0.7, 0.5);
uniform vec3 col_sea : source_color = vec3(0.05, 0.25, 0.45);
uniform vec3 col_atmo : source_color = vec3(0.5, 0.75, 1.0);
uniform vec3 col_glow : source_color = vec3(0.4, 0.9, 1.0);
uniform float sea = 0.4;          // share of the surface under liquid
uniform float sea_glow = 0.0;     // 1 = emissive liquid (lava)
uniform float clouds = 0.3;
uniform float ice = 0.0;          // polar caps
uniform float atmo = 1.0;         // rim strength
uniform float seed = 0.0;
uniform float ring = 0.0;         // 1 = rings
uniform vec3 col_ring : source_color = vec3(0.85, 0.8, 0.9);
uniform float ring_tilt = -0.35;
uniform float craters = 0.0;
uniform int feature = 0;          // 1 black hole, 2 pulsar, 3 day/night, 4 twin moons, 5 ring debris, 6 dark nebula, 7 lattice

uniform float R = 0.6;            // planet radius in half-widths (smaller with rings, so they fit)

float hash3(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3) + seed * 0.0137);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise3(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
	float a = 0.5;
	float t = 0.0;
	for (int i = 0; i < 6; i++) {
		t += a * noise3(p);
		p = p * 2.03 + vec3(1.7, 9.2, 3.1);
		a *= 0.5;
	}
	return t;
}

float hash2(vec2 p) {
	return fract(sin(dot(p + seed, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 over(vec4 dst, vec4 src) {   // src over dst, straight alpha
	float a = src.a + dst.a * (1.0 - src.a);
	vec3 c = (src.rgb * src.a + dst.rgb * dst.a * (1.0 - src.a)) / max(a, 1e-4);
	return vec4(c, a);
}

// a small lit sphere (moons)
vec4 moon(vec2 p, vec2 c, float r, vec3 col, vec3 L) {
	vec2 d = (p - c) / r;
	float rr = dot(d, d);
	if (rr > 1.0) return vec4(0.0);
	vec3 n = vec3(d.x, -d.y, sqrt(1.0 - rr));
	float lit = clamp(dot(n, L), 0.0, 1.0);
	float sp = fbm(n * 4.0 + c.xyx * 7.0);
	vec3 base = col * (0.75 + 0.5 * sp);
	return vec4(base * (0.08 + 0.95 * lit), smoothstep(1.0, 0.92, rr));
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;                      // -1..1, y down
	vec2 q = p / R;
	float r = length(q);
	vec3 L = normalize(vec3(-0.62, 0.52, 0.6));     // light from the upper left, toward the viewer
	if (feature == 3) L = normalize(vec3(1.0, 0.15, 0.25));
	vec4 col = vec4(0.0);

	// ---------------------------------------------------------------- behind the planet
	if (feature == 6) {   // dark nebula
		float n = fbm(vec3(p * 1.6, seed * 0.1));
		float m = smoothstep(0.42, 0.85, n) * smoothstep(1.05, 0.35, length(p));
		col = over(col, vec4(mix(vec3(0.18, 0.05, 0.25), vec3(0.55, 0.25, 0.7), smoothstep(0.6, 0.9, n)), m * 0.85));
		for (int i = 0; i < 18; i++) {
			vec2 sp = vec2(hash2(vec2(float(i), 1.0)), hash2(vec2(float(i), 7.0))) * 2.0 - 1.0;
			float s = smoothstep(0.012, 0.0, length(p - sp));
			col = over(col, vec4(vec3(0.9, 0.85, 1.0), s * 0.9));
		}
	}
	if (feature == 2) {   // pulsar: a bright point and two sweeping beams
		vec2 c = vec2(-0.56, -0.6);
		vec2 dv = p - c;
		vec2 dir = normalize(vec2(1.0, 0.55));
		float along = dot(dv, dir);
		float across = abs(dot(dv, vec2(-dir.y, dir.x)));
		float beam = exp(-across * across * 900.0 / (1.0 + abs(along) * 2.0)) * smoothstep(1.9, 0.0, abs(along));
		col = over(col, vec4(vec3(0.75, 0.95, 1.0), clamp(beam, 0.0, 1.0) * 0.9));
		float core = smoothstep(0.08, 0.0, length(dv));
		col = over(col, vec4(vec3(1.0), core));
		col = over(col, vec4(vec3(0.6, 0.9, 1.0), smoothstep(0.22, 0.0, length(dv)) * 0.5));
	}
	if (feature == 1) {   // black hole with an accretion disc, upper right, partly behind
		vec2 c = vec2(0.56, -0.58);
		vec2 dv = (p - c) / 1.35;
		vec2 e = vec2(dv.x * cos(0.3) + dv.y * sin(0.3), -dv.x * sin(0.3) + dv.y * cos(0.3));
		float er = length(vec2(e.x, e.y * 3.4));
		float disc = smoothstep(0.1, 0.13, er) * smoothstep(0.34, 0.2, er);
		vec3 dc = mix(vec3(1.0, 0.95, 0.8), vec3(1.0, 0.45, 0.15), smoothstep(0.12, 0.32, er));
		float halo = smoothstep(0.2, 0.09, length(dv)) * smoothstep(0.075, 0.1, length(dv));
		col = over(col, vec4(dc, disc * 0.95));
		col = over(col, vec4(vec3(1.0, 0.7, 0.4), halo * 0.8));
		col = over(col, vec4(vec3(0.0), smoothstep(0.085, 0.075, length(dv))));
	}
	// rings behind the planet (upper half of the ellipse)
	float ring_r = 0.0;
	float ring_a = 0.0;
	vec3 ring_c = col_ring;
	if (ring > 0.5 || feature == 5) {
		vec2 rq = vec2(q.x * cos(ring_tilt) - q.y * sin(ring_tilt), q.x * sin(ring_tilt) + q.y * cos(ring_tilt));
		ring_r = length(vec2(rq.x, rq.y * 3.6));
		float band = smoothstep(1.3, 1.34, ring_r) * smoothstep(1.86, 1.8, ring_r);
		band *= 0.55 + 0.45 * sin(ring_r * 46.0) * sin(ring_r * 13.0 + 1.0);
		if (feature == 5) {   // broken ring: gaps and chunks
			float ang = atan(rq.y * 3.6, rq.x);
			band *= smoothstep(0.35, 0.65, noise3(vec3(ang * 3.0, ring_r * 4.0, seed)));
			vec2 cell = floor(p * 26.0);
			float rock = step(0.86, hash2(cell)) * smoothstep(0.18, 0.02, abs(ring_r - 1.65 - (hash2(cell + 3.0) - 0.5) * 0.5));
			band = max(band, rock * smoothstep(0.35, 0.1, length(fract(p * 26.0) - 0.5)));
		}
		ring_a = clamp(band, 0.0, 1.0) * 0.9;
		float lit = 0.55 + 0.45 * clamp(-rq.x * 0.5 + 0.5, 0.0, 1.0);
		ring_c = col_ring * lit;
		if (rq.y < 0.0) col = over(col, vec4(ring_c, ring_a));
	}

	// ---------------------------------------------------------------- the planet
	// atmosphere halo outside the disc
	float halo = smoothstep(1.13, 1.0, r) * atmo;   // also under the disc edge: no seam
	float lit_side = clamp(dot(normalize(vec3(q.x, -q.y, 0.25)), L) * 0.5 + 0.5, 0.0, 1.0);
	col = over(col, vec4(col_atmo, halo * (0.25 + 0.6 * lit_side)));
	if (r < 1.0) {
		vec3 n = vec3(q.x, -q.y, sqrt(1.0 - r * r));
		// spin the surface a little so the poles sit off-centre
		float a = 0.35;
		vec3 s = vec3(n.x * cos(a) - n.z * sin(a), n.y, n.x * sin(a) + n.z * cos(a));
		vec3 sp = s * 2.1 + vec3(seed * 0.37, seed * 0.11, seed * 0.23);
		float h = fbm(sp);
		h += (fbm(sp * 3.1 + 5.0) - 0.5) * 0.18;
		float lat = abs(s.y);
		float sea_t = mix(0.2, 0.78, sea);
		vec3 land = mix(col_sand, col_low, smoothstep(sea_t, sea_t + 0.05, h));
		land = mix(land, col_mid, smoothstep(sea_t + 0.06, sea_t + 0.16, h));
		land = mix(land, col_high, smoothstep(sea_t + 0.18, sea_t + 0.32, h));
		if (craters > 0.0) {
			vec3 cp = s * 5.0;
			vec3 ci = floor(cp);
			float cr = 0.0;
			for (int k = 0; k < 8; k++) {
				vec3 o = vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1));
				vec3 cc = ci + o + vec3(hash3(ci + o), hash3(ci + o + 3.1), hash3(ci + o + 7.7)) * 0.8;
				float dd = length(cp - cc);
				float rad = 0.18 + 0.25 * hash3(ci + o + 1.3);
				cr += smoothstep(rad, rad * 0.75, dd) * 0.5 - smoothstep(rad * 1.25, rad, dd) * smoothstep(rad * 0.9, rad, dd) * 0.6;
			}
			land *= 1.0 - clamp(cr, -0.4, 0.5) * craters;
		}
		bool wet = h < sea_t;
		vec3 surf = wet ? mix(col_sea * 0.55, col_sea, smoothstep(sea_t - 0.25, sea_t, h)) : land;
		if (ice > 0.0) {
			float cap = smoothstep(1.0 - ice * 0.45, 1.0 - ice * 0.35, lat + (fbm(sp * 2.0) - 0.5) * 0.15);
			surf = mix(surf, vec3(0.93, 0.96, 1.0), cap);
		}
		if (feature == 7) {   // lattice lines (the Architects' gate world)
			vec2 ll = vec2(atan(s.z, s.x), asin(clamp(s.y, -1.0, 1.0))) * 4.0;
			float g = max(smoothstep(0.06, 0.0, abs(fract(ll.x) - 0.5)), smoothstep(0.06, 0.0, abs(fract(ll.y) - 0.5)));
			surf = mix(surf, col_glow, g * 0.55);
		}
		float diff = clamp(dot(n, L), 0.0, 1.0);
		float term = smoothstep(-0.08, 0.35, dot(n, L));
		vec3 lit_c = surf * (0.06 + 1.05 * diff * term);
		if (wet) {
			vec3 hv = normalize(L + vec3(0.0, 0.0, 1.0));
			lit_c += vec3(1.0) * pow(clamp(dot(n, hv), 0.0, 1.0), 40.0) * 0.45 * term;
			lit_c = mix(lit_c, col_sea * 1.35 + col_glow * 0.25, sea_glow * (0.65 + 0.35 * (1.0 - term)));
		}
		if (feature == 3) {   // tidally locked: scorched day side, ice on the night side, a lit belt
			float side = dot(n, L);
			vec3 day = mix(surf, vec3(0.78, 0.42, 0.22), 0.55) * (0.25 + 0.9 * diff);
			vec3 night = mix(surf, vec3(0.75, 0.85, 0.95), 0.6) * 0.16;
			lit_c = mix(night, day, smoothstep(-0.12, 0.18, side));
			lit_c += vec3(1.0, 0.55, 0.3) * exp(-side * side * 60.0) * 0.25;
		}
		if (feature == 6) {   // nyx: faint living veins on the dark side
			float v = smoothstep(0.03, 0.0, abs(fbm(sp * 1.7) - 0.5));
			lit_c += col_glow * v * (0.35 + 0.65 * (1.0 - term)) * 0.6;
		}
		// clouds
		float cl = smoothstep(0.55 - clouds * 0.25, 0.78 - clouds * 0.2, fbm(s * 3.2 + vec3(4.0, seed * 0.2, 1.0))) * clouds;
		lit_c = mix(lit_c, vec3(0.95) * (0.08 + 1.0 * diff * term), clamp(cl * 1.3, 0.0, 0.85));
		// atmosphere rim on the disc
		float rim = pow(1.0 - n.z, 2.4) * atmo;
		lit_c += col_atmo * rim * (0.2 + 0.9 * clamp(dot(n, L) + 0.3, 0.0, 1.0));
		col = over(col, vec4(lit_c, smoothstep(1.0, 0.985, r)));
	}
	// rings in front of the planet (lower half)
	if ((ring > 0.5 || feature == 5) && ring_a > 0.0) {
		vec2 rq = vec2(q.x * cos(ring_tilt) - q.y * sin(ring_tilt), q.x * sin(ring_tilt) + q.y * cos(ring_tilt));
		if (rq.y >= 0.0) col = over(col, vec4(ring_c, ring_a));
	}
	if (feature == 4) {   // twin moons
		col = over(col, moon(p, vec2(0.74, 0.48), 0.13, vec3(0.86, 0.84, 0.8), L));
		col = over(col, moon(p, vec2(0.86, 0.12), 0.08, vec3(0.75, 0.8, 0.88), L));
	}
	COLOR = col;
}
