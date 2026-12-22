shader_type sky;
// Alien planet sky (spec v2 §3, v3 §5, v4.2 §5b). Layers, back to front:
//   gradient → sun + second sun → night-sky panorama (Blender: Milky Way, nebulae, clusters,
//   galaxies) → twinkling coloured stars / galaxy band / nebula → aurora → ring arc
//   → pulsar (small star, two opposite beams sweeping with anim_time) → meteors
//   → up to 4 bodies: textured spheres (Blender equirect maps) lit by the system's star with a
//     soft terminator, bump from the map's height, glowing night sides (lava, lattice, storms),
//     an atmosphere rim and halo, slow spin, rings from rings.png that cast shadows on the planet
//     and fall into its shadow → black hole (shadow, photon ring, accretion disk, bent light)
//   → cloud layers (cumulus and cirrus from clouds.png, driven by the weather).
// The fixed stars (panorama, stars, galaxy band, nebula) turn slowly about pano_pole.
// Animated parts read `anim_time` (set by SkyWeather at 15 Hz) instead of TIME so the radiance
// map is not forced into real-time updates; the cubemap pass (ambient light) only gets the
// gradient and the sun halo. Low quality (SkyWeather): smaller panorama and cloud textures, no
// bump samples, two cloud samples.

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
// extra: ring amount, ring tilt (rad; also the spin axis), atmosphere glow, band frequency (untextured)
// map: x 1 = textured (body_texN), y spin (rad/s), z glow (map alpha = emission), w bump (map alpha = height)
// ring: x ring style row in rings.png (v; < 0 = procedural bands), y inner and z outer radius
// (planet radii), w how much the body colour tints the map
uniform vec4 body_dir[4];
uniform vec4 body_color[4];
uniform vec4 body_extra[4];
uniform vec4 body_map[4];
uniform vec4 body_ring[4];
uniform sampler2D body_tex0 : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D body_tex1 : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D body_tex2 : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D body_tex3 : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D ring_tex : source_color, filter_linear, repeat_disable;
uniform vec3 star_dir = vec3(0.0);   // toward the system's star for the bodies (zero: the light's direction)
uniform vec4 sun2 = vec4(0.0, 1.0, 0.0, 0.0);         // dir + angular radius (0 = none)
uniform vec3 sun2_color : source_color = vec3(1.0, 0.7, 0.4);
uniform vec4 black_hole = vec4(0.0, 1.0, 0.0, 0.0);   // dir + shadow angular radius (0 = none)
uniform vec3 bh_disk_normal = vec3(0.0, 1.0, 0.0);
uniform vec4 pulsar = vec4(0.0, 1.0, 0.0, 0.0);      // dir + seconds per beam turn (0 = none)
uniform vec3 pulsar_color : source_color = vec3(0.75, 0.9, 1.0);
uniform float galaxy = 0.0;
uniform vec3 galaxy_axis = vec3(0.3, 0.8, 0.5);
// night-sky panorama (equirect; its galactic plane is the map's equator)
uniform sampler2D pano : source_color, filter_linear, repeat_enable;
uniform float pano_amt = 0.0;
uniform vec3 pano_tint : source_color = vec3(1.0);
uniform mat3 pano_basis = mat3(1.0);    // columns: the panorama's x, y (galactic pole), z in the world
uniform vec3 pano_pole = vec3(0.0, 0.79, -0.61);   // the celestial pole the fixed stars turn about
uniform float pano_spin = 0.0017;       // rad/s (about one turn an hour)
// cloud layers (tileable: r thickness, g cirrus field, b detail, a cumulus field)
uniform sampler2D cloud_tex : filter_linear_mipmap, repeat_enable;
uniform float cloud_cover = 0.0;
uniform float cirrus = 0.0;
uniform vec3 cloud_lit : source_color = vec3(1.0);
uniform vec3 cloud_shade : source_color = vec3(0.45, 0.5, 0.6);
uniform float cloud_detail = 1.0;       // 0 (low quality): two samples, no fine edges or shading toward the star
uniform vec2 cloud_wind = vec2(0.006, 0.0025);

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

vec3 rotate_about(vec3 v, vec3 k, float a) {
	float c = cos(a);
	float s = sin(a);
	return v * c + cross(k, v) * s + k * dot(k, v) * (1.0 - c);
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

// Star colours by temperature: blue-white, white, yellow, orange, red.
vec3 star_tint(float h) {
	vec3 c = mix(vec3(0.62, 0.72, 1.0), vec3(1.0, 0.97, 0.94), smoothstep(0.0, 0.4, h));
	c = mix(c, vec3(1.0, 0.86, 0.62), smoothstep(0.55, 0.8, h));
	return mix(c, vec3(1.0, 0.58, 0.42), smoothstep(0.88, 1.0, h));
}

// One layer of point stars on a 3D cell grid: jittered centres, coloured, twinkling (more near
// the horizon, where the air is thicker).
vec3 star_layer(vec3 d, float scale, float density, float tw_amp, float seed) {
	vec3 g = d * scale;
	vec3 id = floor(g);
	float h = hash31(id + seed);
	if (h < 1.0 - density) {
		return vec3(0.0);
	}
	vec3 c = 0.5 + (vec3(hash31(id + seed + 1.7), hash31(id + seed + 4.3), hash31(id + seed + 9.1)) - 0.5) * 0.6;
	float r = length(fract(g) - c);
	float mag = pow(hash31(id + seed + 2.9), 3.0);
	float tw = 1.0 - tw_amp * (0.5 + 0.5 * sin(anim_time * (2.5 + 6.0 * hash31(id + 5.5)) + h * 90.0));
	return star_tint(hash31(id + seed + 3.3)) * (1.0 - smoothstep(0.0, 0.26 + mag * 0.12, r)) * (0.45 + 1.6 * mag) * tw;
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

// Body map i at uv, mip level from the surface angle one screen pixel covers (k, radians).
vec4 body_sample(int i, vec2 uv, float k) {
	if (i == 0) {
		return textureLod(body_tex0, uv, log2(max(float(textureSize(body_tex0, 0).x) * 0.1591549 * k, 1e-4)));
	} else if (i == 1) {
		return textureLod(body_tex1, uv, log2(max(float(textureSize(body_tex1, 0).x) * 0.1591549 * k, 1e-4)));
	} else if (i == 2) {
		return textureLod(body_tex2, uv, log2(max(float(textureSize(body_tex2, 0).x) * 0.1591549 * k, 1e-4)));
	}
	return textureLod(body_tex3, uv, log2(max(float(textureSize(body_tex3, 0).x) * 0.1591549 * k, 1e-4)));
}

// Opacity and colour of a ring at radius rr (planet radii) of body i.
vec4 ring_at(int i, float rr, vec3 tint) {
	vec4 br = body_ring[i];
	float x = (rr - br.y) / max(br.z - br.y, 1e-3);
	if (x <= 0.0 || x >= 1.0) {
		return vec4(0.0);
	}
	if (br.x < 0.0) {   // procedural bands (no style)
		float bands = 0.55 + 0.45 * sin(rr * 38.0) * sin(rr * 11.0 + 1.0);
		return vec4(tint * 1.15 + 0.12, bands * smoothstep(0.0, 0.08, x) * (1.0 - smoothstep(0.88, 1.0, x)) * 0.62);
	}
	vec4 t = textureLod(ring_tex, vec2(x, br.x), 0.0);
	return vec4(t.rgb * mix(vec3(1.0), tint * 1.4, 0.35), t.a);
}

// Body i drawn over `col`. L = direction toward the star lighting it, light = its strength,
// px = sky angle of one screen pixel.
vec3 draw_body(vec3 col, vec3 dir, int i, vec3 L, float sun_e, float px, vec4 haze) {
	vec4 bd = body_dir[i];
	vec4 bc = body_color[i];
	vec4 bx = body_extra[i];
	vec4 bm = body_map[i];
	vec4 br = body_ring[i];
	if (bc.a < 0.5 || bd.w <= 0.0) {
		return col;
	}
	vec3 n = normalize(bd.xyz);
	float reach = bx.x > 0.0 ? max(br.z, 1.2) * 1.08 : 1.25;
	float cang = dot(dir, n);
	if (cang < cos(min(bd.w * reach, 3.0))) {
		return col;   // far from the disc, its halo and its ring
	}
	vec3 t;
	vec3 b;
	tangents(n, t, b);
	float dc = 1.0 / sin(bd.w);                 // distance to the centre, in planet radii
	vec2 p = vec2(dot(dir, t), dot(dir, b)) * dc;
	float d2 = dot(p, p);
	float light = clamp(sun_e, 0.25, 1.6);
	vec3 axis = normalize(b * cos(bx.y) + n * sin(bx.y));   // spin axis = ring plane normal
	vec3 cen = n * dc;
	// planet surface hit (if any)
	float z = sqrt(max(1.0 - d2, 0.0));
	float s_hit = dc * cang - z;
	vec3 X = normalize(dir * s_hit - cen);
	// ring plane hit
	vec4 ring_c = vec4(0.0);
	bool ring_front = false;
	if (bx.x > 0.0) {
		float den = dot(dir, axis);
		if (abs(den) > 1e-4) {
			float s = dc * dot(n, axis) / den;
			if (s > 0.0) {
				vec3 H = dir * s - cen;
				vec4 rc = ring_at(i, length(H), bc.rgb);
				if (rc.a > 0.0) {
					float hl = dot(H, L);
					float shadow = (hl < 0.0 && length(H - L * hl) < 1.0) ? 0.12 : 1.0;   // in the planet's shadow
					float lit = (0.3 + 0.7 * abs(dot(axis, L))) * shadow;
					ring_front = d2 >= 1.0 || s < s_hit;
					ring_c = vec4(rc.rgb * (0.06 + lit * light * 0.95), rc.a * bx.x);
				}
			}
		}
	}
	if (!ring_front) {
		col = mix(col, ring_c.rgb, ring_c.a);   // ring beside or behind the planet
	}
	float atmo = bx.z;
	if (d2 >= 1.0) {
		// atmosphere halo just outside the limb, brighter on the lit side
		if (atmo > 0.0) {
			float rr = sqrt(d2);
			vec3 Xe = normalize(t * p.x + b * p.y);
			float side = smoothstep(-0.35, 0.45, dot(Xe, L));
			float halo = exp(-(rr - 1.0) * 26.0 / (0.25 + atmo)) * atmo;
			col += bc.rgb * halo * (0.06 + 1.1 * side) * light * 0.8;
		}
	} else {
		float ndl_g = dot(X, L);
		float day = smoothstep(-0.05, 0.16, ndl_g);
		vec3 base = bc.rgb;
		vec3 glow = vec3(0.0);
		vec3 Xb = X;
		if (bm.x > 0.5) {
			// textured: longitude about the spin axis (turning slowly), latitude from it
			vec3 e1 = normalize(cross(axis, n));
			vec3 e2 = cross(e1, axis);
			float lon = atan(dot(X, e1), dot(X, e2)) + anim_time * bm.y;
			float lat = asin(clamp(dot(X, axis), -1.0, 1.0));
			vec2 uv = vec2(lon * 0.1591549, 0.5 - lat * 0.3183099);
			float k = px * dc / max(z, 0.12);       // surface radians per screen pixel
			vec4 tx = body_sample(i, uv, k);
			base = tx.rgb * mix(vec3(1.0), bc.rgb * 1.5, br.w);
			if (bm.w > 0.0) {
				float eps = max(1.0 / 1024.0, k * 0.1591549);
				float hx = body_sample(i, uv + vec2(eps, 0.0), k).a;
				float hy = body_sample(i, uv + vec2(0.0, eps), k).a;
				float dhe = (hx - tx.a) / (eps * 6.2831853 * max(cos(lat), 0.15));
				float dhn = -(hy - tx.a) / (eps * 3.1415927);
				vec3 east = normalize(cross(axis, X));
				vec3 north = cross(X, east);
				Xb = normalize(X - (east * dhe + north * dhn) * bm.w * 0.08);
			}
			if (bm.z > 0.0) {
				float pulse = 0.85 + 0.15 * sin(anim_time * 0.7 + lon * 3.0);
				glow = tx.rgb * tx.a * bm.z * pulse * (0.5 + 0.9 * (1.0 - day)) * 1.6;
			}
		} else if (bc.a > 2.5) {
			// untextured lattice satellite: dark plates in a glowing grid that lights the night side too
			vec3 ax = normalize(b * cos(0.42) + t * sin(0.42));
			vec3 f1 = normalize(cross(ax, n));
			vec3 f2 = cross(f1, ax);
			float lon = atan(dot(X, f1), dot(X, f2)) / 6.2831853 + anim_time * 0.004;
			float lat = asin(clamp(dot(X, ax), -1.0, 1.0)) / 3.1415927 + 0.5;
			vec2 g = vec2(lon * bx.w, lat * bx.w * 0.5);
			vec2 gd = abs(fract(g) - 0.5);
			vec2 gw = vec2(0.035) + px * dc * bx.w * 0.3;
			float line = max(smoothstep(0.5 - gw.x, 0.5, gd.x), smoothstep(0.5 - gw.y, 0.5, gd.y));
			float node = smoothstep(0.5 - gw.x * 2.2, 0.5, gd.x) * smoothstep(0.5 - gw.y * 2.2, 0.5, gd.y);
			float cell = hash31(floor(vec3(g, 3.0)));
			base = bc.rgb * (0.16 + 0.14 * cell);
			float pulse = 0.75 + 0.25 * sin(anim_time * 0.9 + cell * 6.0);
			glow = mix(bc.rgb, vec3(1.0), 0.35) * (line * 0.9 + node * 1.4) * pulse * (0.35 + 0.65 * z);
		} else if (bc.a > 1.5) {
			vec3 ax = normalize(b * cos(0.35) + t * sin(0.35));
			float bnd = sin(dot(X, ax) * bx.w + noise3(X * 2.5) * 1.6);
			base = mix(base * 0.68, base * 1.12 + 0.04, 0.5 + 0.5 * bnd);
		} else {
			float cr = noise3(X * 6.0 + 3.0) * 0.7 + noise3(X * 15.0) * 0.3;
			base *= 0.72 + 0.4 * smoothstep(0.32, 0.62, cr);
		}
		float diff = max(dot(Xb, L), 0.0) * day;
		if (bc.a > 1.5 && bc.a < 2.5) {
			diff *= 0.55 + 0.45 * pow(z, 0.4);   // a giant's limb darkens
		}
		// sunlight, and a faint planetshine on the night side (light reflected by the world below)
		vec3 c = base * (0.035 + diff * 1.05 * light) + base * vec3(0.5, 0.6, 0.75) * 0.12 * (1.0 - day);
		// shadow of the ring on the planet
		if (bx.x > 0.0) {
			float dl = dot(L, axis);
			if (abs(dl) > 1e-3) {
				float sr = -dot(X, axis) / dl;
				if (sr > 0.0) {
					vec4 rs = ring_at(i, length(X + L * sr), bc.rgb);
					c *= 1.0 - rs.a * bx.x * 0.75;
				}
			}
		}
		// atmosphere rim, lit on the day side, a little orange at the terminator
		float rim = pow(1.0 - z, 2.6) * atmo;
		float dusk = smoothstep(-0.25, 0.0, ndl_g) * (1.0 - smoothstep(0.0, 0.3, ndl_g));
		c += mix(bc.rgb, vec3(1.0, 0.6, 0.35), dusk * 0.5) * rim * (0.08 + 1.2 * smoothstep(-0.3, 0.45, ndl_g)) * light;
		c += glow;
		// the bright day sky stays in front of the body (its night side takes the sky's colour)
		float cover = 1.0 - smoothstep(1.0 - 2.5 * px * dc, 1.0, sqrt(d2));
		col = mix(col, mix(c, haze.rgb, haze.a), cover);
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
	vec3 sun_tint = vec3(1.0);
	if (LIGHT0_ENABLED) {
		sun_tint = LIGHT0_COLOR;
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
		float px = length(fwidth(dir));
		float above = smoothstep(-0.02, 0.18, dir.y);
		float dark = 1.0 - clamp(sun_glow * 1.5, 0.0, 1.0);
		// v4.8: the air scatters light along the horizon, most under the star
		vec2 flat_dir = dir.xz / max(length(dir.xz), 1e-3);
		float under = max(dot(flat_dir, sun.xz), 0.0);
		float low_air = exp(-abs(dir.y) * 9.0) * min(e, 1.4);
		col += mix(horizon_color, sun_tint, 0.4 * under) * low_air * (0.08 + 0.26 * under * under) * (0.3 + 0.7 * sun_disc);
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
		// the fixed stars turn slowly about the celestial pole
		vec3 cdir = rotate_about(sdir, normalize(pano_pole), -anim_time * pano_spin);
		if (pano_amt > 0.0) {
			vec3 pd = cdir * pano_basis;
			vec2 puv = vec2(atan(pd.x, pd.z) * 0.1591549, acos(clamp(pd.y, -1.0, 1.0)) * 0.3183099);
			vec3 pc = textureLod(pano, puv, 0.0).rgb;
			col += pc * pano_tint * pano_amt * (0.25 + 0.75 * above) * dark;
		}
		if (nebula > 0.0) {
			float band = exp(-pow(dot(cdir, normalize(vec3(0.35, 0.55, 0.75))) * 2.6, 2.0));
			float n = smoothstep(0.42, 0.85, fbm(cdir * 3.0 + vec3(0.0, 0.0, anim_time * 0.003)));
			col += nebula_color * n * band * nebula * above * dark * 0.8 * (1.0 - 0.7 * min(pano_amt, 1.0));
		}
		if (galaxy > 0.0) {
			float gd = dot(cdir, normalize(galaxy_axis));
			float band = exp(-gd * gd / 0.018);
			float dust = smoothstep(0.38, 0.7, fbm(cdir * 7.0 + 11.0));
			vec3 gc = mix(vec3(0.72, 0.7, 0.98), vec3(1.0, 0.86, 0.72), 0.5 + 0.5 * cdir.x);
			col += gc * band * (0.32 - 0.24 * dust) * galaxy * dark * above * (1.0 - 0.5 * min(pano_amt, 1.0));
			vec3 g2 = cdir * 320.0;
			float h2 = hash31(floor(g2));
			col += vec3(0.92) * step(0.982, h2) * band * galaxy * (1.0 - smoothstep(0.0, 0.32, length(fract(g2) - 0.5))) * dark * above;
		}
		if (stars > 0.0) {
			float tw = mix(0.18, 0.6, 1.0 - smoothstep(0.0, 0.45, dir.y));
			float gb = galaxy > 0.0 ? exp(-pow(dot(cdir, normalize(galaxy_axis)), 2.0) / 0.03) : 0.0;
			vec3 s = star_layer(cdir, 150.0, 0.0035 + stars * 0.0025 + gb * 0.004, tw, 0.0);
			s += star_layer(cdir, 290.0, (0.004 + gb * 0.01) * stars, tw, 17.0) * 0.55;
			col += s * stars * above * dark * 1.5;
		}
		if (aurora > 0.0) {
			float az = atan(dir.x, dir.z);
			float c = 0.3 + 0.07 * sin(az * 3.0 + anim_time * 0.11 + sin(az * 7.0 - anim_time * 0.17) * 0.7);
			float dy = dir.y - c;
			float curtain = dy < 0.0 ? exp(-dy * dy / 0.0016) : exp(-dy * dy / 0.03);
			float rays = 0.45 + 0.55 * noise3(vec3(dir.xz / max(length(dir.xz), 1e-3) * 14.0, anim_time * 0.35))   /* by direction: an angle has a seam at +-180 degrees */;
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
		vec3 L = length(star_dir) > 0.5 ? normalize(star_dir) : sun;
		vec3 g0 = gradient(dir);
		vec4 haze = vec4(g0, clamp(dot(g0, vec3(0.3, 0.59, 0.11)) * 1.0, 0.0, 0.35));
		for (int i = 0; i < 4; i++) {
			col = draw_body(col, dir, i, L, e, px, haze);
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
		// cloud layers: cumulus (thresholded by the cover, lit from the star's side) and cirrus higher up,
		// both drifting with the wind, taking the horizon's colour far away. v4.8: a second, three times
		// larger sample gathers the clouds into banks with open sky between them (and carries the cirrus),
		// and the layer is domed, so far clouds are not squeezed into streaks.
		if (cloud_cover > 0.0 || cirrus > 0.0) {
			float hgt = max(dir.y, 0.0) * 0.9 + 0.15;
			// Both reads take the alpha channel: the compressed texture keeps it apart, while red, green and blue
			// share one line of colours in each 4x4 block, which drew a weave over the clouds.
			vec2 cuv = mat2(vec2(0.829, 0.559), vec2(-0.559, 0.829)) * (dir.xz / hgt * 0.28) + cloud_wind * anim_time;
			float cs = texture(cloud_tex, cuv).a;
			vec4 bank = texture(cloud_tex, mat2(vec2(0.6, 0.8), vec2(-0.8, 0.6)) * cuv * 0.31 + vec2(0.37, 0.61));
			float body = (cs * 0.5 + bank.a * 0.5 - 0.5) * 1.35 + 0.5;
			float fray = 0.0;
			float relief = (cs - bank.a) * 0.45;              // bumps lighter, folds darker
			if (cloud_detail > 0.5) {
				fray = texture(cloud_tex, cuv * 3.1 + vec2(0.13, 0.71)).a - 0.5;    // finer edges
				vec2 toward = mat2(vec2(0.829, 0.559), vec2(-0.559, 0.829)) * normalize(sun.xz + vec2(1e-4)) * 0.035;
				relief += (cs - texture(cloud_tex, cuv + toward).a) * 1.3;        // the star's side bright, the far one in shade
			}
			float lo = 1.0 - cloud_cover;
			float dens = smoothstep(lo - 0.16, lo + 0.42, body + fray * 0.14);
			float thick = smoothstep(lo + 0.05, lo + 0.75, body);   // deep inside a cloud: its shaded base
			float light = clamp((1.0 - thick * 0.8) * (1.0 + relief) - cloud_cover * cloud_cover * 0.3, 0.2, 1.0);
			float near = max(dot(dir, sun), 0.0) * sun_disc;
			vec3 cc = mix(cloud_shade, cloud_lit, light);
			cc += cloud_lit * (near * near * near * 0.22 + pow(near, 20.0) * (1.0 - thick) * 0.8);   // brighter toward the star, a silver lining
			cc = mix(horizon_color, cc, 0.3 + 0.7 * smoothstep(0.02, 0.4, dir.y));
			float cir = smoothstep(1.0 - cirrus, 1.0 - cirrus + 0.6, bank.g) * 0.2 * (1.0 - dens);
			float a = max(dens, cir) * smoothstep(0.0, 0.14, dir.y);
			if (black_hole.w > 0.0) {   // its light burns the clouds in front of its disk away
				a *= smoothstep(5.0, 9.0, acos(clamp(dot(dir, normalize(black_hole.xyz)), -1.0, 1.0)) / black_hole.w);
			}
			col = mix(col, cc, a * (0.55 + 0.4 * sun_disc));
		}
	}
	COLOR = col;
}
