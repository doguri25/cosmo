shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;
// v4.1 lava (spec v4.1 §3.2): cooled basalt crust broken into plates with molten cracks, drawn
// from the Blender-baked tiles (tools/blender/gen_v41_lava.py). One shader, three meshes (mode):
//   0 the eruption's lava flow (LavaFlow): COLOR.rg = flow velocity xz * 0.5 + 0.5 (direction × relative speed),
//     COLOR.b = edge weight (1 on the rim: cooled levees and the rounded front), COLOR.a = thickness
//   1 a lava river ribbon: UV.x across 0..1, UV.y = metres along / 10, the flow runs along +UV.y
//   2 the lava sea plane: slow convection cells (hot upwelling, crust piling up where they sink)
// Flow mapping: two phases of the texture slide along the flow and cross-fade, so it moves without
// stretching; a noise shifts the phase per place so the fade never pulses everywhere at once. The
// crust slides slowly; the molten glow in the cracks streams faster. heat (1 hot .. 0 solid)
// narrows the cracks and cools the colour to grey-black. Far away the same tiles return MACRO
// times larger (big plates that still read at a distance), and the light of cracks too thin
// for a pixel is added back as a mean glow. Phones (low_quality): one phase, no normal map, no
// fast glow layer, no far layer. Compatibility-safe: no screen or depth textures.

uniform int mode = 0;
uniform bool low_quality = false;
uniform float heat : hint_range(0.0, 1.0) = 1.0;
uniform float flow_speed = 0.5;          // m/s of the crust in the middle of the flow
uniform float tile_m = 9.0;              // metres per texture tile
uniform bool ribbon_attrs = true;        // mode 1: the ribbon carries UV2 metres and depth colour
uniform float river_width = 21.0;        // m across a river ribbon (mode 1)
uniform vec2 main_dir = vec2(0.0, 1.0);  // low quality, mode 0: one scroll direction (world xz)
uniform float glow = 2.6;                // emission strength of the hottest cracks
uniform float crust = 0.55;              // crust brightness (the tiles hold sunlit basalt)
uniform float phase_sec = 6.0;           // seconds per flow-map cycle (shorter: less stretching)
uniform sampler2D crust_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D heat_mask : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform sampler2D crust_normal : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

const float MACRO = 5.0;                 // the far layer's scale
const float MEAN_HEAT = 0.34;            // mean of the baked molten mask

varying vec2 v_uv;      // texture space (tiles)
varying vec2 v_dir;     // flow direction in texture space
varying float v_edge;   // 1 at the cooled rim
varying float v_thick;  // 0..1, thicker = hotter and faster
varying float v_speed;  // relative crust speed (slower at the banks)
varying float v_across; // mode 1: -1 .. 1 across the river (per fragment: any cross-section works)

// black -> crimson -> orange -> yellow -> white-hot
vec3 ramp(float t) {
	vec3 c = mix(vec3(0.0), vec3(0.42, 0.018, 0.006), smoothstep(0.0, 0.28, t));
	c = mix(c, vec3(1.0, 0.2, 0.015), smoothstep(0.22, 0.55, t));
	c = mix(c, vec3(1.0, 0.55, 0.08), smoothstep(0.5, 0.8, t));
	c = mix(c, vec3(1.0, 0.86, 0.48), smoothstep(0.8, 1.0, t));
	return c;
}

// mode 2: a slowly drifting cellular convection field f (hot where it rises) and its gradient
vec3 convection(vec2 p) {
	float t = TIME * 0.004;
	vec2 q = p + 22.0 * vec2(sin(p.y * 0.011 + 1.3 + t), sin(p.x * 0.013 + 0.4 - t));
	float k1 = 0.047;
	float k2 = 0.071;
	float f = sin(q.x * k1) * sin(q.y * k1) + 0.45 * sin(q.x * k2 + 2.0) * sin(q.y * k2 * 0.8 - 1.0);
	vec2 g = vec2(k1 * cos(q.x * k1) * sin(q.y * k1) + 0.45 * k2 * cos(q.x * k2 + 2.0) * sin(q.y * k2 * 0.8 - 1.0),
		k1 * sin(q.x * k1) * cos(q.y * k1) + 0.45 * k2 * 0.8 * sin(q.x * k2 + 2.0) * cos(q.y * k2 * 0.8 - 1.0));
	return vec3(f, g);
}

// mean crack light per unit of `glow` at a crack opening `x` (0..1), measured on the baked mask
// (tools: the sharp emission below averaged over the tile): the fill for cracks the mips blur out
vec3 far_glow(float x) {
	vec3 a = mix(vec3(0.0014, 0.0001, 0.0), vec3(0.0230, 0.0033, 0.0003), clamp(x * 4.0, 0.0, 1.0));
	a = mix(a, vec3(0.0680, 0.0166, 0.0017), clamp(x * 4.0 - 1.0, 0.0, 1.0));
	a = mix(a, vec3(0.1216, 0.0513, 0.0071), clamp(x * 4.0 - 2.0, 0.0, 1.0));
	return mix(a, vec3(0.1887, 0.1156, 0.0480), clamp(x * 4.0 - 3.0, 0.0, 1.0));
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_across = 0.0;
	if (mode == 1) {
		// the river ribbon (RiverSystem, ribbon_attrs): UV2.x = metres across / 10 (signed), COLOR.g =
		// depth 0 at the waterline .. 1 in the channel; a plain ribbon (UV.x 0..1 across) otherwise
		v_uv = vec2((ribbon_attrs ? UV2.x * 10.0 : UV.x * river_width), UV.y * 10.0) / tile_m;
		v_dir = vec2(0.0, 1.0);
		v_across = ribbon_attrs ? clamp(1.0 - COLOR.g, 0.0, 1.0) : UV.x * 2.0 - 1.0;
		v_edge = 0.0;
		v_thick = 1.0;
		v_speed = 1.0;
	} else if (mode == 2) {
		v_uv = wp.xz / tile_m;
		vec3 c = convection(wp.xz);
		v_dir = -c.yz / 0.08;              // outward from the hot rising centres
		v_thick = 0.35 + 0.65 * smoothstep(-0.6, 1.1, c.x);
		v_edge = 0.5 * smoothstep(-0.3, -1.2, c.x);   // crust piles up where the cells sink
		v_speed = clamp(length(c.yz) / 0.06, 0.15, 1.0);
		VERTEX.y += sin(wp.x * 0.05 + TIME * 0.35) * sin(wp.z * 0.043 - TIME * 0.27) * 0.12;
	} else {
		v_uv = wp.xz / tile_m;
		v_dir = COLOR.rg * 2.0 - 1.0;
		v_edge = COLOR.b;
		v_thick = COLOR.a;
		v_speed = clamp(length(v_dir), 0.0, 1.0) * (1.0 - 0.8 * v_edge);   // RG carries the relative speed
	}
}

void fragment() {
	float h = clamp(heat, 0.0, 1.0);
	float dl = length(v_dir);
	vec2 dir = dl > 0.001 ? v_dir / dl : vec2(0.0, 1.0);
	float edge = v_edge;
	float thick = v_thick;
	float speed = v_speed;
	if (mode == 1) {   // a river: cooled crust banks, a hot fast middle
		float x = v_across;
		edge = smoothstep(0.55, 1.0, abs(x));
		thick = 1.0 - x * x;
		speed = 0.25 + 0.75 * thick;
	}
	float spd = flow_speed * h * h / tile_m;           // tiles per second; solid crust stops
	// mip level of the near layer (the heat mask has no anisotropy: the larger axis decides)
	vec2 fw = max(abs(dFdx(v_uv)), abs(dFdy(v_uv)));
	float lod = log2(max(max(fw.x, fw.y) * 1024.0, 1.0));
	float mb = smoothstep(2.6, 4.2, lod);               // 0 near layer .. 1 far (macro) layer
	vec4 alb;
	float hm;
	vec3 nt = vec3(0.0, 0.0, 1.0);
	float fast = 0.5;                                    // molten streaks moving along the cracks
	float breath = texture(noise_tex, v_uv * 0.11 + vec2(TIME * 0.013, -TIME * 0.009)).r;
	// one scroll direction for the single-phase layers (a per-pixel one scrolled for ever would
	// tear them apart): the river's, the flow's mean direction, none for the sea's cells
	vec2 mdir = mode == 1 ? vec2(0.0, 1.0) : (mode == 0 ? main_dir : vec2(0.0));
	if (low_quality) {
		vec2 uv = v_uv - mdir * TIME * spd * (mode == 1 ? 1.0 : 0.7);
		alb = texture(crust_albedo, uv);
		hm = texture(heat_mask, uv).r;
	} else {
		// the phase shift varies slowly over space: a fast one would warp the texture (the offsets
		// would differ a lot between neighbouring pixels)
		float jitter = texture(noise_tex, v_uv * 0.035).r * 1.5;
		float t = TIME / phase_sec + jitter;
		float p0 = fract(t);
		float p1 = fract(t + 0.5);
		// phase 1's weight: 1 while phase 0 resets; a short cross-fade, so two crack networks
		// overlap only briefly
		float w = smoothstep(0.25, 0.75, abs(p0 * 2.0 - 1.0));
		vec2 o0 = dir * spd * speed * phase_sec * (p0 - 0.5);
		vec2 o1 = dir * spd * speed * phase_sec * (p1 - 0.5);
		vec2 uv0 = v_uv - o0;
		vec2 uv1 = v_uv - o1 + vec2(0.43, 0.27);
		alb = mix(texture(crust_albedo, uv0), texture(crust_albedo, uv1), w);
		float h0 = texture(heat_mask, uv0).r;
		float h1 = texture(heat_mask, uv1).r;
		// variance-preserving blend: the cracks keep their contrast mid-fade
		hm = clamp(MEAN_HEAT + (mix(h0, h1, w) - MEAN_HEAT) / sqrt(w * w + (1.0 - w) * (1.0 - w)), 0.0, 1.0);
		nt = mix(texture(crust_normal, uv0).rgb, texture(crust_normal, uv1).rgb, w) * 2.0 - 1.0;
		nt = mix(nt, vec3(0.0, 0.0, 1.0), mb);
		// the molten layer under the crust streams 2.5x faster (two phases as well)
		vec2 m0 = v_uv * 0.55 - o0 * 2.5;
		vec2 m1 = v_uv * 0.55 - o1 * 2.5 + vec2(0.31, 0.62);
		fast = mix(texture(noise_tex, m0).r, texture(noise_tex, m1).r, w);
	}
	float lod_used = lod;
	if (!low_quality) {
		// the far layer: the same tiles MACRO times larger, drifting slowly along that direction
		// (phones skip it, v4.2 N10: two texture reads less; the far glow fill below stays)
		vec2 uvm = v_uv / MACRO + vec2(0.17, 0.61) - mdir * TIME * spd / MACRO * 0.5;
		vec4 albm = texture(crust_albedo, uvm);
		float hmm = texture(heat_mask, uvm).r;
		alb = mix(alb, albm, mb);
		hm = clamp(MEAN_HEAT + (mix(hm, hmm, mb) - MEAN_HEAT) / sqrt(mb * mb + (1.0 - mb) * (1.0 - mb)), 0.0, 1.0);
		lod_used = mix(lod, lod - log2(MACRO), mb);
	}

	// how far the cracks are open: hot flows show wide glowing seams, cooling ones only the cores;
	// the fast middle of a fresh channel runs hotter still (up to 1.25: seams wide open)
	float hot = h * (1.0 - 0.9 * edge) * (0.7 + 0.3 * smoothstep(0.0, 0.6, thick)) * (0.85 + 0.4 * speed);
	float thr = max(mix(0.985, 0.25, pow(hot, 0.8)), 0.1);
	float seam = smoothstep(thr, 1.0, hm);
	float pulse = (0.72 + 0.55 * breath) * (0.65 + 0.7 * fast);
	float temp = seam * (0.25 + 0.75 * min(hot, 1.0)) * pulse;
	vec3 em = ramp(clamp(temp, 0.0, 1.0)) * glow * temp;
	// cracks thinner than a pixel are blurred out of the mipmapped mask: add back the light
	// that is lost (the share fitted on the baked mask per mip level and opening)
	float lost = smoothstep(1.2 + 1.6 * hot, 5.4 + 2.4 * hot, lod_used);
	em += far_glow(hot) * glow * lost * pulse * (1.0 + 1.5 * max(hot - 1.0, 0.0));
	// thin hot crust glows a dull red between the cracks
	em += vec3(0.34, 0.04, 0.012) * smoothstep(0.55, 1.2, hot) * (1.0 - seam) * (0.35 + 0.65 * breath) * 0.45;

	vec3 base = alb.rgb * crust;
	// cooling: the crust greys out; levees and the front are cold, darker and rougher
	base = mix(base, vec3(dot(base, vec3(0.3, 0.5, 0.2))) * 1.1, 1.0 - h);
	base *= mix(1.0, 0.7, edge);
	base *= 1.0 - 0.85 * seam * h;                    // glowing seams are not lit crust
	ALBEDO = base;
	ROUGHNESS = clamp(mix(0.8 + 0.2 * alb.a, 1.0, edge * 0.7), 0.8, 1.0);   // matte basalt, glassy crests a little less
	METALLIC = 0.0;
	SPECULAR = 0.2;
	EMISSION = em;

	if (!low_quality) {
		nt.xy *= 1.0 + 0.7 * edge;                      // rubbly levees
		vec3 T;
		vec3 B;
		if (mode == 1) {
			// the ribbon has no tangents: a cotangent frame from the screen derivatives
			vec3 dp1 = dFdx(VERTEX);
			vec3 dp2 = dFdy(VERTEX);
			vec2 du1 = dFdx(v_uv);
			vec2 du2 = dFdy(v_uv);
			vec3 dp2p = cross(dp2, NORMAL);
			vec3 dp1p = cross(NORMAL, dp1);
			T = dp2p * du1.x + dp1p * du2.x;
			B = dp2p * du1.y + dp1p * du2.y;
			float im = inversesqrt(max(max(dot(T, T), dot(B, B)), 1e-12));
			T *= im;
			B *= im;
		} else {
			// texture space is world xz: +u along +x, +v along +z
			T = (VIEW_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz;
			B = (VIEW_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xyz;
			T = normalize(T - NORMAL * dot(NORMAL, T));
			B = normalize(B - NORMAL * dot(NORMAL, B));
		}
		NORMAL = normalize(T * nt.x + B * nt.y + NORMAL * max(nt.z, 0.05));
	}
}
