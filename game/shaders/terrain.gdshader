shader_type spatial;
// Planet terrain (v3.2 §2.2). Ground colours come from height/slope bands + the biome map as
// before; on top, five generated ground materials (sand, soil, gravel, rock, snow: one
// Texture2DArray, tools/terrain/make_ground_textures.py, RGBA = normal xy, height, albedo)
// add grain, relief and natural borders:
//  * four ground roles (base lowland, alt high ground, shore, snow) get weights from altitude,
//    shore distance, biome and slope; the two strongest are sampled and blended by the
//    material heights (stones poke through sand) - the third-strongest weight is subtracted
//    first so the pair can change without a visible seam
//  * slope rock is laid over them, projected triplanarly on cliffs (v1 §4.4), height blended
//  * two tiling scales (near_period ~2 m, far_period ~23 m) blended by camera distance
//  * material normals perturb the surface normal (NORMAL, UDN blend; the mesh has no tangents)
//  * wet shore band (0..1.5 m above the water), snow/frost on high gentle ground (snow_amount)
//  * vertex AO from TerrainChunks (COLOR.r openness, COLOR.g 1 - ridge)
// v4.8 §G1, for a ground that is not one flat colour:
//  * large patches (40-200 m) of two other ground colours of the planet (patch_a dry and pale,
//    patch_b rich and dark: GroundLook.PATCHES), from one broad noise read; damp low ground leans
//    to patch_b, the bare earth of gentle slopes to the rock colour, a few planets have veins
//  * blend_tex: the biome weights, already blurred (tools/terrain/make_ground_blend.py): soft
//    borders for one read and no `if` per biome
//  * the sea bed takes the liquid's colour with depth, so the shallows shade off
// Quality: ground_detail / rock_detail = 0 at low: one material sample, no triplanar; its normal
// (in the same sample) still perturbs the surface. Compatible with the GL Compatibility renderer
// (WebGL 2): no loops, plain texture() fetches (high: 4 material + 3 rock + 4 maps; low: 1 + 4).

uniform sampler2D blend_tex : filter_linear, repeat_disable;
uniform sampler2D detail_noise : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray ground_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 col_low : source_color = vec3(0.24, 0.42, 0.28);
uniform vec3 col_mid : source_color = vec3(0.30, 0.48, 0.32);
uniform vec3 col_high : source_color = vec3(0.55, 0.58, 0.55);
uniform vec3 col_rock : source_color = vec3(0.42, 0.42, 0.44);
uniform vec3 col_sand : source_color = vec3(0.76, 0.70, 0.52);
uniform vec3 col_snow : source_color = vec3(0.91, 0.94, 0.96);
uniform vec3 col_zone : source_color = vec3(0.9, 0.5, 0.3);
uniform float water_level = 0.0;
uniform float world_size = 1536.0;
// tidally locked worlds (v3): colour the day side / night side along side_dir (toward the sun)
uniform vec3 day_col : source_color = vec3(0.75, 0.45, 0.25);
uniform vec3 night_col : source_color = vec3(0.88, 0.92, 0.95);
uniform vec2 side_dir = vec2(0.0, 1.0);
uniform float side_strength = 0.0;
uniform float side_offset = 0.0;    // v4 day-side / night-side regions: the whole map shifted (= bake tidal_offset)
// material layers of the roles base, alt, shore, slope (snow is always layer 4)
uniform vec4 mat_layers = vec4(1.0, 2.0, 0.0, 3.0);
uniform float ground_detail = 1.0;  // 0 at low quality: one material sample, no normal map
uniform float rock_detail = 1.0;    // 0 at low quality: no triplanar rock
uniform float near_period = 2.0;    // m per texture tile close up
uniform float far_period = 23.0;    // m per texture tile far away (hides the repetition)
uniform float low_period = 3.0;     // the single low-quality sample
uniform float rock_period = 4.5;    // triplanar cliff rock
uniform float normal_strength = 1.0;
uniform float far_contrast = 0.55;  // the far scale magnifies features 11x: keep them subtle
uniform float snow_amount = 0.0;    // planet ground.snow: 0 none .. 1 down to the shore
uniform float wet_strength = 1.0;   // 0 beside lava
uniform float ao_strength = 0.5;
// v4.2 strata on cliffs (mesa and canyon walls, sinkholes, karst towers): beds of three rock
// colours of the planet (GroundLook.strata_colors), thin laminae, dark seams between beds, a
// gentle dip; ALU only (no extra texture fetch), so it costs the same at low quality
uniform vec3 strata_a : source_color = vec3(0.62, 0.50, 0.40);
uniform vec3 strata_b : source_color = vec3(0.30, 0.26, 0.24);
uniform vec3 strata_c : source_color = vec3(0.50, 0.48, 0.46);
uniform float strata_strength = 1.0;
// v4.8 patches of other ground, veins (vein_glow > 0: they shine by themselves), the bed of the sea
uniform vec3 patch_a : source_color = vec3(0.55, 0.55, 0.40);
uniform vec3 patch_b : source_color = vec3(0.12, 0.22, 0.16);
uniform float patch_amount = 0.8;
uniform vec3 pad_col : source_color = vec3(0.42, 0.44, 0.47);
uniform float pad_mix = 0.3;
uniform vec3 vein_col : source_color = vec3(0.0, 0.0, 0.0);
uniform float vein_amount = 0.0;
uniform float vein_glow = 0.0;
uniform vec3 sea_col : source_color = vec3(0.05, 0.30, 0.38);
uniform vec3 mist_col : source_color = vec3(0.5, 0.6, 0.65);
uniform float mist_amount = 0.0;
uniform float bed_tint = 1.0;       // 0 under lava and plasma

varying vec3 wpos;
varying vec3 wnorm;
varying vec2 vao;
varying float mist;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vao = COLOR.rg;
	// mist in the hollows, thicker with distance (Horizon.sync gives its colour and strength)
	mist = mist_amount * (1.0 - exp(-max(distance(wpos, CAMERA_POSITION_WORLD) - 35.0, 0.0) * 0.007)) * (1.0 - smoothstep(1.0, 26.0, wpos.y - water_level));
}

// descending compare-swap of (weight, role) pairs
void cswap(inout float a, inout float ia, inout float b, inout float ib) {
	float s = step(a, b);
	float na = mix(a, b, s);
	float nb = mix(b, a, s);
	float nia = mix(ia, ib, s);
	float nib = mix(ib, ia, s);
	a = na; b = nb; ia = nia; ib = nib;
}

vec4 one_hot(float role) {
	return vec4(1.0) - min(abs(vec4(role) - vec4(0.0, 1.0, 2.0, 3.0)), vec4(1.0));
}

// Rock layer seen from the three axes, blended by how much the surface faces each one; the
// returned normal xy is already a world-space offset (x, y, z) in .xyz, height in .w.
vec4 triplanar_rock(vec3 p, vec3 w, float layer, out float alb) {
	vec4 x = texture(ground_tex, vec3(p.zy, layer));
	vec4 y = texture(ground_tex, vec3(p.xz, layer));
	vec4 z = texture(ground_tex, vec3(p.xy, layer));
	alb = x.a * w.x + y.a * w.y + z.a * w.z;
	vec2 nx = x.rg * 2.0 - 1.0;   // u -> world z, v -> world y
	vec2 ny = y.rg * 2.0 - 1.0;   // u -> world x, v -> world z
	vec2 nz = z.rg * 2.0 - 1.0;   // u -> world x, v -> world y
	vec3 off = vec3(ny.x * w.y + nz.x * w.z, nx.y * w.x + nz.y * w.z, nx.x * w.x + ny.y * w.y);
	return vec4(off, x.b * w.x + y.b * w.y + z.b * w.z);
}

// Sedimentary beds at world point p: `grain` is the rock texture (or noise) for the laminae,
// `warp` a broad noise that bends the beds. Returns the bed colour (darker in the seams).
vec3 strata_col(vec3 p, float grain, float warp) {
	float y = p.y + p.x * 0.035 + p.z * 0.021 + (warp - 0.5) * 7.0 + grain * 0.6;
	float yb = y * 0.137;                                  // beds ~7.3 m thick
	float bed = fract(yb);
	float pick = fract(sin(floor(yb) * 12.9898 + 4.1) * 43758.5453);
	vec3 c = mix(strata_a, strata_b, smoothstep(0.3, 0.6, pick));
	c = mix(c, strata_c, smoothstep(0.72, 0.92, pick));
	float thin = 0.5 + 0.5 * sin(y * 2.9 + grain * 2.0);   // laminae within a bed
	c *= 0.84 + 0.28 * thin;
	float seam = smoothstep(0.0, 0.05, bed) * (1.0 - smoothstep(0.93, 1.0, bed));
	return c * mix(0.62, 1.0, seam);
}

// height blend of two materials: share of the second (0..1)
float height_share(float h1, float w1, float h2, float w2) {
	float a = h1 + w1 * 1.6;
	float b = h2 + w2 * 1.6;
	float m = max(a, b) - 0.22;
	float s1 = max(a - m, 0.0) * smoothstep(0.0, 0.08, w1);
	float s2 = max(b - m, 0.0) * smoothstep(0.0, 0.08, w2);
	return s2 / max(s1 + s2, 1e-4);
}

void fragment() {
	// noise at three scales: grain (22 m a tile), relief (167 m) and patches (530 m, turned, so the
	// tiles never line up)
	float n1 = texture(detail_noise, wpos.xz * 0.045).r;
	float n2 = texture(detail_noise, wpos.xz * 0.006).r;
	float nm = texture(detail_noise, vec2(wpos.x * 0.00173 + wpos.z * 0.00077, wpos.z * 0.00173 - wpos.x * 0.00077)).r;
	// biome weights (pairs that never touch: river / landing, beach / high ground, crater / hazard
	// zone, day side / night side), their borders frayed by the grain
	vec4 bw = texture(blend_tex, (wpos.xz / world_size + 0.5) * (256.0 / 257.0) + 0.5 / 257.0) * 2.0 - 1.0;
	float fray = (n1 - 0.5) * 0.9 + (n2 - 0.5) * 0.3;
	vec4 bp = smoothstep(vec4(0.22), vec4(0.78), bw + fray * smoothstep(vec4(0.02), vec4(0.3), bw));
	vec4 bn = smoothstep(vec4(0.22), vec4(0.78), -bw + fray * smoothstep(vec4(0.02), vec4(0.3), -bw));
	float h = wpos.y - water_level;
	float slope = 1.0 - wnorm.y;
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	bool hq = ground_detail > 0.5;

	// ---- ground role weights: a chain of mixes (base -> alt -> shore -> snow) as weights
	float w_alt = smoothstep(24.0, 55.0, h + (n2 - 0.5) * 14.0);
	w_alt = max(w_alt, 0.45 * bn.y);                                          // high ground
	float w_shore = 1.0 - smoothstep(0.6, 2.4, h + (n1 - 0.5) * 1.2);
	w_shore = max(w_shore, max(0.7 * bp.y, max(0.85 * bp.x, 0.55 * bp.w)));   // beach, river bed, scorched day-side sand
	float snow_line = mix(75.0, -6.0, snow_amount);
	float w_snow = snow_amount > 0.0 ? smoothstep(snow_line, snow_line + 14.0, h + (n2 - 0.5) * 18.0 + (n1 - 0.5) * 3.0) : 0.0;
	w_snow = max(w_snow, step(0.001, snow_amount) * 0.8 * bn.w);               // night-side frost
	w_snow *= 1.0 - smoothstep(0.1, 0.3, slope);                               // snow stays on gentle ground
	float k = (1.0 - w_snow);
	vec4 W = vec4((1.0 - w_alt) * (1.0 - w_shore) * k, w_alt * (1.0 - w_shore) * k, w_shore * k, w_snow);

	// v4.8: the lowland's colour in large patches; damp ground near the water is richer, the gentle
	// slopes show some bare earth, so hills and hollows read from afar
	vec3 c_base = mix(col_low, col_mid, smoothstep(2.0, 18.0, h + (n2 - 0.5) * 10.0));
	float pm = nm + (n2 - 0.5) * 0.45 + (n1 - 0.5) * 0.16;
	float pa = smoothstep(0.54, 0.66, pm);
	float pb = max(1.0 - smoothstep(0.35, 0.47, pm), 0.55 * (1.0 - smoothstep(1.5, 9.0, h + (n2 - 0.5) * 8.0)));
	c_base = mix(c_base, patch_b, pb * patch_amount);
	c_base = mix(c_base, patch_a, pa * patch_amount);
	c_base = mix(c_base, col_rock, 0.5 * smoothstep(0.05, 0.22, slope + (n1 - 0.5) * 0.09));
	vec3 c_high = mix(col_high, patch_a, 0.45 * pa * patch_amount);
	vec4 role_layer = vec4(mat_layers.xyz, 4.0);

	// strongest two roles, and the third weight
	float a0 = W.x; float a1 = W.y; float a2 = W.z; float a3 = W.w;
	float r0 = 0.0; float r1 = 1.0; float r2 = 2.0; float r3 = 3.0;
	cswap(a0, r0, a1, r1); cswap(a2, r2, a3, r3); cswap(a0, r0, a2, r2); cswap(a1, r1, a3, r3); cswap(a1, r1, a2, r2);
	vec4 o0 = one_hot(r0);
	vec4 o1 = one_hot(r1);
	float L0 = dot(o0, role_layer);
	float L1 = dot(o1, role_layer);
	vec3 col0 = c_base * o0.x + c_high * o0.y + col_sand * o0.z + col_snow * o0.w;
	vec3 col1 = c_base * o1.x + c_high * o1.y + col_sand * o1.z + col_snow * o1.w;

	float rock_w = smoothstep(0.28, 0.46, slope + (n1 - 0.5) * 0.12);
	float steep = smoothstep(0.18, 0.5, slope);    // where a top-down projection would smear
	float cliff = smoothstep(0.24, 0.5, slope) * strata_strength;   // strata show on cliffs
	vec3 tw = pow(abs(wnorm), vec3(4.0));
	tw /= max(tw.x + tw.y + tw.z, 1e-4);

	vec3 c;
	float alb;          // albedo modulation (1 = unchanged)
	float hgt;          // ground material height
	float rough;
	vec3 nrm = wnorm;   // world normal with material detail
	float rn;           // rock grain for the strata
	if (hq) {
		// two materials x two scales, height blended
		float ft = smoothstep(5.0, 38.0, dist);
		vec2 pn = wpos.xz / near_period;
		vec2 pf = wpos.xz / far_period + vec2(0.37, 0.61);
		vec4 f0 = texture(ground_tex, vec3(pf, L0));
		vec4 f1 = texture(ground_tex, vec3(pf, L1));
		f0 = vec4(mix(vec2(0.5), f0.rg, far_contrast), f0.b, mix(0.5, f0.a, far_contrast));
		f1 = vec4(mix(vec2(0.5), f1.rg, far_contrast), f1.b, mix(0.5, f1.a, far_contrast));
		vec4 t0 = mix(texture(ground_tex, vec3(pn, L0)), f0, ft);
		vec4 t1 = mix(texture(ground_tex, vec3(pn, L1)), f1, ft);
		float s = height_share(t0.b, a0 - a2, t1.b, a1 - a2);
		vec4 t = mix(t0, t1, s);
		c = mix(col0, col1, s);
		alb = t.a * 2.0;
		hgt = t.b;
		vec2 dn = (t.rg * 2.0 - 1.0) * normal_strength * (1.0 - steep);
		nrm = normalize(vec3(wnorm.x + dn.x, wnorm.y, wnorm.z + dn.y));
		rough = mix(0.93, 0.62, max(o0.w * (1.0 - s), o1.w * s));             // packed snow is smoother
		// slope rock, triplanar on cliffs
		float ralb;
		vec4 tr;
		if (rock_detail > 0.5) {
			tr = triplanar_rock(wpos / rock_period, tw, mat_layers.w, ralb);
		} else {
			vec4 rt = texture(ground_tex, vec3(wpos.xz / rock_period, mat_layers.w));
			ralb = rt.a;
			tr = vec4((rt.r * 2.0 - 1.0), 0.0, (rt.g * 2.0 - 1.0), rt.b);
		}
		rn = ralb;
		float strata = 0.5 + 0.5 * sin(wpos.y * 1.35 + rn * 6.0);
		vec3 rock = mix(col_rock * (0.86 + 0.2 * strata), strata_col(wpos, rn, n2), cliff);
		float rs = height_share(hgt, 1.0 - rock_w, tr.w, rock_w);
		rs = mix(rs * smoothstep(0.0, 0.15, rock_w), 1.0, smoothstep(0.85, 1.0, rock_w));
		vec3 rnrm = normalize(wnorm + tr.xyz * normal_strength);
		c = mix(c, rock, rs);
		alb = mix(alb, ralb * 2.0, rs);
		nrm = normalize(mix(nrm, rnrm, rs));
		rough = mix(rough, 0.86, rs);
	} else {
		// one sample: the strongest material (rock on cliffs); its contrast fades out where
		// the strongest role changes, so the swap leaves no seam
		vec3 cs = c_base * W.x + c_high * W.y + col_sand * W.z + col_snow * W.w;
		float on_rock = step(0.5, rock_w);
		vec4 t = texture(ground_tex, vec3(wpos.xz / low_period, mix(L0, mat_layers.w, on_rock)));
		float contrast = mix(smoothstep(0.0, 0.25, a0 - a1) * (1.0 - smoothstep(0.3, 0.5, rock_w)), smoothstep(0.5, 0.7, rock_w), on_rock);
		contrast *= 1.0 - steep * 0.85;   // a top-down sample would streak down cliffs: leave them to the broad strata
		alb = mix(1.0, t.a * 2.0, contrast);
		hgt = t.b;
		nrm = normalize(wnorm + vec3(t.r * 2.0 - 1.0, 0.0, t.g * 2.0 - 1.0) * (normal_strength * (1.0 - steep) * (1.0 - smoothstep(12.0, 60.0, dist))));
		rn = n1;
		c = cs;
		if (rock_w > 0.0) {   // (the rock colour and its strata only where there is rock: v4.3 #17)
			float strata = 0.5 + 0.5 * sin(wpos.y * 1.35 + rn * 6.0);
			vec3 rock = mix(col_rock * (0.7 + rn * 0.5) * (0.86 + 0.2 * strata), strata_col(wpos, rn, n2), cliff);
			c = mix(cs, rock, rock_w);
		}
		rough = mix(0.93, 0.62, W.w);
	}

	float dn = mix(n1, rn, steep);                 // fine detail: planar on flats, rock grain on slopes
	if (side_strength > 0.0) {
		float side = dot(wpos.xz, normalize(side_dir)) / (world_size * 0.42) + side_offset;
		c = mix(c, day_col * (0.85 + dn * 0.3), smoothstep(0.15, 0.9, side) * side_strength);
		c = mix(c, night_col * (0.9 + dn * 0.15), smoothstep(0.15, 0.9, -side) * side_strength);
	}
	// biome accents
	c *= mix(vec3(1.0), vec3(0.72, 0.66, 0.64), bp.z);                         // crater
	c = mix(c, pad_col, bn.x * pad_mix * (0.75 + 0.5 * smoothstep(0.45, 0.62, n2)));     // trodden landing ground / city
	c = mix(c, col_zone, bn.z * (0.28 + 0.12 * n1));                           // hazard zone tint
	// tidally locked worlds (baked bands): cracked, scorched desert by day, glazed ice by night
	c = mix(c, day_col * (0.55 + 0.35 * smoothstep(0.4, 0.5, n1)), 0.35 * bp.w);
	c = mix(c, night_col * (1.0 + 0.12 * n2), 0.45 * bn.w);
	c = mix(c, col_sand * 0.7, 0.5 * bp.x);                                    // river bed

	// veins: thin winding lines where the relief noise crosses its middle, broken up by the grain
	float vein = 0.0;
	if (vein_amount > 0.0) {
		vein = (1.0 - smoothstep(0.006, 0.035, abs(n2 - 0.5) + n1 * 0.02)) * smoothstep(0.42, 0.6, n1 + (nm - 0.5)) * vein_amount;
		vein *= smoothstep(1.0, 3.0, h) * (1.0 - bn.x);
		c = mix(c, vein_col, vein);
	}

	// wet shore: 0 .. 1.5 m above the water (and river beds) are darker and glossier, most at the
	// water's edge; v4.8: with a line of dry crust along its top, and a sea bed tinted with depth
	float hs = h + (n1 - 0.5) * 0.9 + (n2 - 0.5) * 0.6 - hgt * 0.25;
	float wet = 1.0 - smoothstep(0.35, 1.5, hs);
	wet = max(wet, 0.65 * bp.x) * wet_strength;
	c *= 1.0 + 0.22 * wet_strength * w_shore * (1.0 - smoothstep(0.0, 0.35, abs(hs - 1.85)));
	float deep = bed_tint * (1.0 - exp(min(h + 0.15, 0.0) * 0.55));
	c = mix(c, sea_col * 0.55, deep * 0.85);

	// vertex AO: valleys and crevices darker, ridges slightly lifted
	float open = mix(1.0, vao.r, ao_strength);
	float lift = 1.0 + 0.12 * (1.0 - vao.g);

	ALBEDO = c * alb * (0.88 + n2 * 0.24) * mix(1.0, 0.55, wet) * open * lift * (1.0 - mist);
	ROUGHNESS = mix(rough, 0.4, wet);
	SPECULAR = mix(0.2, 0.42, wet);
	AO = mix(1.0, vao.r, 0.7);
	EMISSION = vein_col * (vein * vein_glow) + mist_col * mist;
	NORMAL = normalize((VIEW_MATRIX * vec4(nrm, 0.0)).xyz);
}
