shader_type canvas_item;
render_mode blend_disabled;   // the shader composites everything itself: straight alpha into the PNG
// Planet icon (v4 §8, v4.2 §5b), drawn by game/tools/planet_icons.gd into a transparent viewport
// (4× the icon size, then filtered down): a ray-cast sphere wearing the world's Blender globe map
// (globe_<id>.png: colour, A = liquid / glowing mask) and its cloud layer, lit from the upper left
// with a soft terminator, sun glint on the liquids, glowing night-side parts, an atmosphere rim and
// halo, optional rings, and one feature per world: black-hole disc, pulsar beams, day/night split
// (the map's day side turned to the light), twin moons, ring debris, dark nebula.

uniform sampler2D globe : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D clouds_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 cloud_ch = vec4(1.0, 0.0, 0.0, 0.0);
uniform float clouds = 0.3;
uniform vec3 col_cloud : source_color = vec3(1.0);
uniform float glow = 0.2;
uniform float day_glow = 0.0;
uniform vec3 col_atmo : source_color = vec3(0.5, 0.75, 1.0);
uniform float atmo = 1.0;         // rim strength
uniform float lon0 = 0.0;         // turns the map (u offset)
uniform float seed = 0.0;
uniform float ring = 0.0;         // 1 = rings
uniform vec3 col_ring : source_color = vec3(0.85, 0.8, 0.9);
uniform float ring_tilt = -0.35;
uniform int feature = 0;          // 1 black hole, 2 pulsar, 3 day/night, 4 twin moons, 5 ring debris, 6 dark nebula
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
		band *= 1.0 - 0.85 * exp(-pow((ring_r - 1.62) / 0.025, 2.0));   // a dark gap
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
		// tilt the spin axis a little so the poles sit off-centre
		float a = 0.35;
		vec3 s = vec3(n.x, n.y * cos(a) - n.z * sin(a), n.y * sin(a) + n.z * cos(a));
		vec2 uv = vec2(atan(s.x, s.z) * 0.1591549 + lon0, acos(clamp(s.y, -1.0, 1.0)) * 0.3183099);
		float lod = max(log2(0.6 / (R * max(n.z, 0.08))), 0.0);
		vec4 g = textureLod(globe, uv, lod);
		float cf = dot(textureLod(clouds_tex, uv + vec2(0.13, 0.0), lod), cloud_ch);
		float cl = smoothstep(0.88 - clouds, 1.35 - clouds, cf) * 0.88;
		vec3 surf = g.rgb;
		float ndl = dot(n, L);
		float diff = clamp(ndl, 0.0, 1.0);
		float term = smoothstep(-0.08, 0.35, ndl);
		float dusk = smoothstep(-0.2, 0.0, ndl) * (1.0 - smoothstep(0.0, 0.25, ndl));
		vec3 lit_c = surf * (0.06 + 1.05 * diff * term) + surf * vec3(1.0, 0.5, 0.25) * dusk * 0.35;
		vec3 hv = normalize(L + vec3(0.0, 0.0, 1.0));
		lit_c += vec3(1.0, 0.95, 0.85) * pow(clamp(dot(n, hv), 0.0, 1.0), 40.0) * 0.45 * term * g.a * (1.0 - cl);
		vec3 cc = col_cloud * (0.08 + 1.0 * diff * term) + vec3(1.0, 0.55, 0.3) * dusk * 0.4;
		lit_c = mix(lit_c, cc, cl * 0.92);
		float night = 1.0 - smoothstep(-0.2, 0.1, ndl);
		lit_c += surf * g.a * glow * (night + day_glow * (1.0 - night)) * (1.0 - cl * 0.85) * 1.3;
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
