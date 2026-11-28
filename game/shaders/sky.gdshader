shader_type sky;
// Alien planet sky (spec v2 §3, v3 §5). Layers, back to front:
//   gradient → sun + second sun → stars / galaxy band / nebula → aurora → ring arc
//   → pulsar (small star, two opposite beams sweeping with anim_time)
//   → moons, gas giants & lattice satellites (lit by the sun, so they show phases; rings in front/behind)
//   → black hole (shadow, photon ring, accretion disk, bent star light).
// Animated parts read `anim_time` (set by SkyWeather at 15 Hz) instead of TIME so the
// radiance map is not forced into real-time updates; the cubemap pass (ambient light)
// only gets the gradient and the sun halo. Uniform arrays hold up to 3 bodies.

uniform vec3 top_color : source_color = vec3(0.05, 0.1, 0.2);
uniform vec3 mid_color : source_color = vec3(0.1, 0.3, 0.45);
uniform vec3 horizon_color : source_color = vec3(0.4, 0.6, 0.7);
uniform vec3 ground_color : source_color = vec3(0.05, 0.06, 0.08);
uniform float sun_size = 1.0;
uniform float sun_disc = 1.0;   // 0 at night: the directional light is the moon (spec v3.1 §3)
uniform float sun_halo = 0.6;
uniform float stars = 0.2;
uniform vec3 nebula_color : source_color = vec3(0.45, 0.25, 0.85);
uniform float nebula = 0.2;
uniform vec3 aurora_color : source_color = vec3(0.3, 0.95, 0.8);
uniform float aurora = 0.0;
uniform vec3 ring_color : source_color = vec3(0.9, 0.85, 1.0);
uniform float ring = 0.0;
uniform float meteors = 0.0;   // 0..1: share of meteor slots that streak (v4 Meteora)
uniform float anim_time = 0.0;
// bodies: dir.xyz + angular radius (rad); colour.rgb + kind (0 none, 1 moon, 2 giant, 3 lattice);
// extra: ring amount, ring tilt (rad), atmosphere glow, band frequency (lattice: grid cells around)
uniform vec4 body_dir[3];
uniform vec4 body_color[3];
uniform vec4 body_extra[3];
uniform vec4 sun2 = vec4(0.0, 1.0, 0.0, 0.0);         // dir + angular radius (0 = none)
uniform vec3 sun2_color : source_color = vec3(1.0, 0.7, 0.4);
uniform vec4 black_hole = vec4(0.0, 1.0, 0.0, 0.0);   // dir + shadow angular radius (0 = none)
uniform vec3 bh_disk_normal = vec3(0.0, 1.0, 0.0);
uniform vec4 pulsar = vec4(0.0, 1.0, 0.0, 0.0);      // dir + seconds per beam turn (0 = none)
uniform vec3 pulsar_color : source_color = vec3(0.75, 0.9, 1.0);
uniform float galaxy = 0.0;
uniform vec3 galaxy_axis = vec3(0.3, 0.8, 0.5);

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

void tangents(vec3 n, out vec3 t, out vec3 b) {
	vec3 up = abs(n.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
	t = normalize(cross(up, n));
	b = cross(n, t);
}

// Glow (and disc) of a star of angular radius r seen at angle ang from its centre.
vec3 star_disc(float ang, float r, vec3 c, float e, bool disc) {
	float g = (exp(-ang * 5.0) + exp(-ang * 28.0)) * sun_halo;
	vec3 o = c * g * e * 0.45;
	if (disc) {
		o += c * (1.0 - smoothstep(r * 0.75, r, ang)) * e * 3.5;
	}
	return o;
}

// Pulsar: a tiny hot star and two opposite beams (one line through the star) turning once
// every pulsar.w seconds; beams widen and fade away from the star like a lighthouse's.
vec3 draw_pulsar(vec3 dir) {
	vec3 pn = normalize(pulsar.xyz);
	float c = dot(dir, pn);
	if (c <= 0.0) {
		return vec3(0.0);
	}
	vec3 t;
	vec3 b;
	tangents(pn, t, b);
	vec2 p = vec2(dot(dir, t), dot(dir, b));
	float r = length(p);
	float a = anim_time * 6.2831853 / pulsar.w;
	vec2 ax = vec2(cos(a), sin(a));
	float along = abs(dot(p, ax));
	float across = abs(dot(p, vec2(-ax.y, ax.x)));
	float w = 0.0035 + along * 0.07;
	float beam = exp(-across * across / (w * w)) * exp(-along * 2.2) * smoothstep(0.0, 0.015, along);
	float core = exp(-r * 420.0) * 3.0 + exp(-r * 70.0) * 0.35;
	float tw = 0.85 + 0.15 * sin(anim_time * 4.7);
	return pulsar_color * (core * tw + beam * 0.5) * c;
}

// Meteor streaks (v4 Meteora): eight slots; each lights for a moment, a hot head with a fading tail
// sliding down a short arc of the sky, then waits for its next turn. `meteors` is the chance
// that a slot's turn shows a meteor.
vec3 draw_meteors(vec3 dir) {
	vec3 c = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		float fi = float(i);
		float t = anim_time / 2.1 + fi * 0.37;
		float ph = fract(t) / 0.45;
		vec3 hs = vec3(floor(t), fi, 7.0);
		if (ph > 1.0 || hash31(hs) > meteors) {
			continue;
		}
		float az = hash31(hs + 1.3) * 6.2831853;
		float el = 0.2 + hash31(hs + 2.7) * 0.7;
		vec3 start = vec3(sin(az) * cos(el), sin(el), -cos(az) * cos(el));
		vec3 t1;
		vec3 b1;
		tangents(start, t1, b1);
		float a = hash31(hs + 4.1) * 6.2831853;
		vec3 mv = t1 * cos(a) + b1 * sin(a) - vec3(0.0, 0.8, 0.0);
		mv = normalize(mv - start * dot(mv, start));
		vec3 head = normalize(start + mv * 0.35 * ph);
		float cd = dot(dir, head);
		if (cd < 0.97) {
			continue;
		}
		vec3 rel = dir - head * cd;
		float along = dot(rel, -mv);
		float across = length(rel + mv * along);
		float tl = 0.16;
		float f = clamp(along / tl, 0.0, 1.0);
		float k = step(-0.004, along) * (1.0 - f) * (1.0 - f);
		float w = 0.0034 * (1.0 - f) + 0.0008;
		c += mix(vec3(1.0, 0.95, 0.85), vec3(1.0, 0.6, 0.3), f) * k * exp(-across * across / (w * w)) * sin(ph * 3.1415927) * 2.6;
	}
	return c;
}

// Moon / gas giant i drawn over `col`. sun = direction toward the sun.
vec3 draw_body(vec3 col, vec3 dir, int i, vec3 sun, float sun_e) {
	vec4 bd = body_dir[i];
	vec4 bc = body_color[i];
	vec4 bx = body_extra[i];
	if (bc.a < 0.5 || bd.w <= 0.0) {
		return col;
	}
	vec3 n = normalize(bd.xyz);
	if (dot(dir, n) < cos(min(bd.w * 2.6, 3.0))) {
		return col;   // far from the disc and its ring
	}
	vec3 t;
	vec3 b;
	tangents(n, t, b);
	vec2 p = vec2(dot(dir, t), dot(dir, b)) / sin(bd.w);
	float d2 = dot(p, p);
	float light = clamp(sun_e, 0.25, 1.6);
	// ring plane through the body centre (body at unit distance)
	vec4 ring_c = vec4(0.0);
	bool ring_front = false;
	if (bx.x > 0.0) {
		vec3 rn = normalize(b * cos(bx.y) + n * sin(bx.y));
		float den = dot(dir, rn);
		if (abs(den) > 1e-4) {
			float tt = dot(n, rn) / den;
			if (tt > 0.0) {
				float rr = length(dir * tt - n) / tan(bd.w);
				if (rr > 1.35 && rr < 2.4) {
					float bands = 0.55 + 0.45 * sin(rr * 38.0) * sin(rr * 11.0 + 1.0);
					float a = bx.x * bands * smoothstep(1.35, 1.45, rr) * (1.0 - smoothstep(2.25, 2.4, rr));
					ring_front = tt < 1.0;
					if (ring_front || d2 >= 1.0) {
						ring_c = vec4((bc.rgb * 1.15 + 0.12) * (0.35 + 0.65 * light), a * 0.62);
					}
				}
			}
		}
	}
	if (!ring_front) {
		col = mix(col, ring_c.rgb, ring_c.a);   // ring beside or behind the planet
	}
	if (d2 < 1.0) {
		float z = sqrt(1.0 - d2);
		vec3 nw = normalize(t * p.x + b * p.y - n * z);   // surface normal facing us
		float lit = max(dot(nw, sun), 0.0);
		vec3 base = bc.rgb;
		vec3 glow = vec3(0.0);
		if (bc.a > 2.5) {
			// lattice satellite: dark plates held in a glowing grid that lights the night side too
			vec3 ax = normalize(b * cos(0.42) + t * sin(0.42));
			vec3 e1 = normalize(cross(ax, n));
			vec3 e2 = cross(e1, ax);
			float lon = atan(dot(nw, e1), dot(nw, e2)) / 6.2831853 + anim_time * 0.004;
			float lat = asin(clamp(dot(nw, ax), -1.0, 1.0)) / 3.1415927 + 0.5;
			vec2 g = vec2(lon * bx.w, lat * bx.w * 0.5);
			vec2 gd = abs(fract(g) - 0.5);
			vec2 gw = fwidth(g) * 1.2 + 0.035;
			float line = max(smoothstep(0.5 - gw.x, 0.5, gd.x), smoothstep(0.5 - gw.y, 0.5, gd.y));
			float node = smoothstep(0.5 - gw.x * 2.2, 0.5, gd.x) * smoothstep(0.5 - gw.y * 2.2, 0.5, gd.y);
			float cell = hash31(floor(vec3(g, 3.0)));
			base = bc.rgb * (0.16 + 0.14 * cell);
			float pulse = 0.75 + 0.25 * sin(anim_time * 0.9 + cell * 6.0);
			glow = mix(bc.rgb, vec3(1.0), 0.35) * (line * 0.9 + node * 1.4) * pulse * (0.35 + 0.65 * z);
		} else if (bc.a > 1.5) {
			vec3 axis = normalize(b * cos(0.35) + t * sin(0.35));
			float bnd = sin(dot(nw, axis) * bx.w + noise3(nw * 2.5) * 1.6);
			base = mix(base * 0.68, base * 1.12 + 0.04, 0.5 + 0.5 * bnd);
		} else {
			float cr = noise3(nw * 6.0 + 3.0) * 0.7 + noise3(nw * 15.0) * 0.3;
			base *= 0.72 + 0.4 * smoothstep(0.32, 0.62, cr);
		}
		vec3 c = base * (0.045 + lit * 1.05 * light);
		c += bc.rgb * pow(1.0 - z, 3.0) * bx.z * (0.25 + lit);   // atmosphere rim
		c += glow;
		col = mix(col, c, (1.0 - smoothstep(0.94, 1.0, d2)) * 0.97);
	}
	if (ring_front) {
		col = mix(col, ring_c.rgb, ring_c.a);
	}
	return col;
}

void sky() {
	vec3 dir = EYEDIR;
	vec3 col = gradient(dir);
	float sun_glow = 0.0;
	float e = 1.0;
	vec3 sun = vec3(0.0, 1.0, 0.0);
	if (LIGHT0_ENABLED) {
		sun = LIGHT0_DIRECTION;
		float ang = acos(clamp(dot(dir, sun), -1.0, 1.0));
		e = clamp(LIGHT0_ENERGY, 0.0, 2.5);
		sun_glow = (exp(-ang * 5.0) + exp(-ang * 28.0)) * sun_halo * sun_disc;
		col += star_disc(ang, 0.03 * sun_size, LIGHT0_COLOR, e, !AT_CUBEMAP_PASS) * sun_disc;
	}
	if (sun2.w > 0.0) {
		float a2 = acos(clamp(dot(dir, normalize(sun2.xyz)), -1.0, 1.0));
		col += star_disc(a2, sun2.w, sun2_color, 1.2, !AT_CUBEMAP_PASS) * 0.8;
	}
	if (!AT_CUBEMAP_PASS) {
		float above = smoothstep(-0.02, 0.18, dir.y);
		float dark = 1.0 - clamp(sun_glow * 1.5, 0.0, 1.0);
		// star light bends around a black hole (pushed outward: an Einstein-ring look)
		vec3 sdir = dir;
		if (black_hole.w > 0.0) {
			vec3 bn = normalize(black_hole.xyz);
			float ba = acos(clamp(dot(dir, bn), -1.0, 1.0));
			vec3 away = dir - bn * dot(dir, bn);
			if (length(away) > 1e-4) {
				sdir = normalize(dir + normalize(away) * black_hole.w * black_hole.w * 0.6 / (ba + 1e-3));
			}
		}
		if (nebula > 0.0) {
			float band = exp(-pow(dot(dir, normalize(vec3(0.35, 0.55, 0.75))) * 2.6, 2.0));
			float n = smoothstep(0.42, 0.85, fbm(dir * 3.0 + vec3(0.0, 0.0, anim_time * 0.003)));
			col += nebula_color * n * band * nebula * above * dark * 0.8;
		}
		if (galaxy > 0.0) {
			float gd = dot(dir, normalize(galaxy_axis));
			float band = exp(-gd * gd / 0.018);
			float dust = smoothstep(0.38, 0.7, fbm(dir * 7.0 + 11.0));
			vec3 gc = mix(vec3(0.72, 0.7, 0.98), vec3(1.0, 0.86, 0.72), 0.5 + 0.5 * dir.x);
			col += gc * band * (0.32 - 0.24 * dust) * galaxy * dark * above;
			vec3 g2 = sdir * 320.0;
			float h2 = hash31(floor(g2));
			col += vec3(0.92) * step(0.982, h2) * band * galaxy * (1.0 - smoothstep(0.0, 0.32, length(fract(g2) - 0.5))) * dark * above;
		}
		if (stars > 0.0) {
			vec3 g = sdir * 150.0;
			vec3 id = floor(g);
			float h = hash31(id);
			float star = step(0.9965 - stars * 0.0025, h);
			float d = length(fract(g) - 0.5);
			float tw = 0.65 + 0.35 * sin(anim_time * 2.3 + h * 80.0);
			col += vec3(0.85, 0.9, 1.0) * star * (1.0 - smoothstep(0.0, 0.3, d)) * tw * stars * above * dark * 1.6;
		}
		if (aurora > 0.0) {
			float az = atan(dir.x, dir.z);
			float c = 0.3 + 0.07 * sin(az * 3.0 + anim_time * 0.11 + sin(az * 7.0 - anim_time * 0.17) * 0.7);
			float dy = dir.y - c;
			float curtain = dy < 0.0 ? exp(-dy * dy / 0.0016) : exp(-dy * dy / 0.03);
			float rays = 0.45 + 0.55 * noise3(vec3(az * 14.0, anim_time * 0.35, 0.0));
			vec3 ac = mix(aurora_color, aurora_color.bgr, smoothstep(0.0, 0.22, dy));
			col += ac * curtain * rays * aurora * dark * 0.9;
		}
		if (pulsar.w > 0.0) {
			col += draw_pulsar(dir) * above * mix(1.0, dark, 0.6);
		}
		if (meteors > 0.0) {
			col += draw_meteors(dir) * above * dark;
		}
		if (ring > 0.0) {
			float rd = dot(dir, normalize(vec3(0.2, 0.42, 1.0)));
			float width = 0.05;
			float r = (1.0 - smoothstep(width * 0.6, width, abs(rd))) * smoothstep(0.0, 0.12, dir.y);
			float bands = 0.55 + 0.45 * sin(rd * 260.0) * sin(rd * 70.0 + 1.3);
			float gap = smoothstep(0.004, 0.008, abs(rd - 0.012));
			col += ring_color * r * bands * gap * ring * 0.55;
		}
		for (int i = 0; i < 3; i++) {
			col = draw_body(col, dir, i, sun, e);
		}
		if (black_hole.w > 0.0) {
			vec3 bn = normalize(black_hole.xyz);
			float r = black_hole.w;
			float ang = acos(clamp(dot(dir, bn), -1.0, 1.0));
			if (ang < r * 9.0) {
				vec3 dn = normalize(bh_disk_normal);
				float den = dot(dir, dn);
				float tt = abs(den) > 1e-4 ? dot(bn, dn) / den : -1.0;
				vec3 hp = dir * tt - bn;
				float rr = length(hp) / tan(r);
				vec3 hot = mix(vec3(1.0, 0.9, 0.72), vec3(1.0, 0.42, 0.12), smoothstep(1.6, 6.0, rr));
				if (tt > 0.0 && rr > 1.6 && rr < 6.0 && !(tt > 1.0 && ang < r)) {
					vec3 swirl = normalize(cross(dn, hp));
					float doppler = 0.55 + 0.55 * dot(swirl, -dir) * 4.0;
					float streaks = 0.7 + 0.3 * sin(rr * 9.0 - anim_time * 0.6);
					float a = smoothstep(1.6, 2.0, rr) * (1.0 - smoothstep(4.8, 6.0, rr));
					col = mix(col, hot * clamp(doppler, 0.2, 2.2) * streaks, a * 0.9);
				}
				// far side of the disk bent over and under the shadow, and the photon ring
				col += hot * exp(-pow((ang - r * 1.75) / (r * 0.3), 2.0)) * 0.35;
				col += vec3(1.0, 0.85, 0.65) * exp(-pow((ang - r * 1.08) / (r * 0.05), 2.0)) * 1.4;
				col *= smoothstep(r * 0.96, r * 1.02, ang);
			}
		}
	}
	COLOR = col;
}
