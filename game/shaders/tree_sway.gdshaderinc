// v4.1 trees (spec v4.1 §5): shared code of tree_sway.gdshader (bark, mushroom stalk and cap, glow
// pods) and tree_sway_leaf.gdshader (alpha-cut leaf cards, gills, fern fronds). Models come from
// tools/blender/gen_v41_trees.py; vertex colour R = ambient occlusion, G = sway weight (0 at the
// trunk base .. 1 at the leaf tips), B = branch phase / variation, A = plant-colour tint amount
// (on leaf cards: 1, or less for faintly glowing mushroom gills).
//
// Wind: the whole tree bends with sway weight², gusts travel across the world along wind_dir,
// branches swing with their own phase and leaves flutter. The planet's plant colour (`skin`) and
// glow colour tint it like ModelLib.tinted() tints the other props.
//
// LOD per instance (MultiMesh): lod_mode 1 keeps an instance only within lod_near m of the main
// camera, 2 only beyond it (the *_lod.glb model), 3 shrinks it away over the last fade_len m.
// The main camera is used so shadow passes pick the same model as the view.
// v4.2 (N3): across lod_band m around lod_near both models are drawn and cross-fade with a screen
// dither (interleaved gradient noise; the near model keeps the pixels the LOD model drops), so
// the switch no longer pops.

uniform vec3 skin : source_color = vec3(0.3, 0.62, 0.34);
uniform vec3 glow_color : source_color = vec3(0.6, 0.9, 1.0);
uniform float glow_energy = 1.6;
uniform float wind = 0.35;            // 0 calm .. 1 storm (SkyWeather weather)
uniform vec2 wind_dir = vec2(0.8, 0.6);
uniform float sway_scale = 1.0;       // stiffness: mushrooms sway less, ferns more
uniform int lod_mode = 0;
uniform float lod_near = 150.0;
uniform float fade_len = 14.0;
uniform float lod_band = 0.0;
// a family's LOD models in one mesh (PropsScatter._variant_mesh): UV2.x is the variant, the
// instance's custom data .r the one it shows
uniform bool pick_variant = false;

varying float v_near;
varying float v_ao;
varying float v_tint;
varying float v_var;
varying float v_inst;
varying float v_w;
varying vec3 v_nrm;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	float d = distance(origin.xz, cam.xz);
	float keep = 1.0;
	float hb = max(lod_band * 0.5, 0.01);
	v_near = 1.0 - smoothstep(lod_near - hb, lod_near + hb, d);
	if (lod_mode == 1) {
		keep = step(d, lod_near + hb);
	} else if (lod_mode == 2) {
		keep = step(lod_near - hb, d);
	}
	if (pick_variant) {
		keep *= step(abs(UV2.x - INSTANCE_CUSTOM.r), 0.5);
	}
	if (lod_mode == 3) {
		keep = 1.0 - smoothstep(lod_near - fade_len, lod_near, d);
	}
	float scale = length(MODEL_MATRIX[1].xyz);
	float inst = fract(sin(dot(origin.xz, vec2(12.9898, 78.233))) * 43758.5453);
	float w = COLOR.g;
	float ph = COLOR.b * 6.2832;
	vec3 wd = vec3(wind_dir.x, 0.0, wind_dir.y);
	vec3 across = vec3(-wind_dir.y, 0.0, wind_dir.x);
	float t = TIME;
	float strength = (0.12 + wind) * sway_scale * scale;
	// slow gusts rolling over the forest
	float g = 0.5 + 0.5 * sin(dot(origin.xz, wind_dir) * 0.035 - t * (0.45 + 0.7 * wind));
	g *= 0.75 + 0.25 * sin(dot(origin.xz, wind_dir.yx) * 0.021 + t * 0.31);
	// whole tree: leans with the gust and rocks back and forth
	float bend = (0.12 + 0.55 * g) * 0.55 + sin(t * (0.7 + 0.5 * wind) + inst * 6.2832) * 0.12;
	vec3 off = wd * bend * strength * w * w;
	// branches: their own phase, mostly across the wind
	float br = sin(t * (1.6 + 1.2 * wind) + ph + inst * 4.0) * (0.06 + 0.1 * g);
	off += (across + vec3(0.0, 0.4, 0.0)) * br * strength * w * w;
#ifdef TREE_LEAF
	// leaves flutter along their normal
	float fl = sin(t * (4.5 + 5.0 * wind) + dot(VERTEX, vec3(1.7, 1.1, 2.3)) + ph * 3.0);
	off += NORMAL * fl * 0.035 * (0.35 + wind) * w * sway_scale;
#endif
	VERTEX += off;
	VERTEX.y -= dot(off.xz, off.xz) * 0.12 * w;
	VERTEX = mix(origin, VERTEX, keep);
	v_ao = COLOR.r;
	v_tint = COLOR.a;
	v_var = fract(COLOR.b * 7.31 + inst * 3.7);
	v_inst = inst;
	v_w = w;
	v_nrm = (VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

// true when this pixel belongs to the other model of the cross-fade (lod_mode 1 near, 2 far)
bool lod_dropped(vec2 frag, float share) {
	if (lod_mode != 1 && lod_mode != 2) {
		return false;
	}
	float t = fract(52.9829189 * fract(dot(frag, vec2(0.06711056, 0.00583715))));
	return lod_mode == 1 ? t >= share : t < share;
}

#ifdef TREE_LEAF
uniform sampler2D leaf_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float alpha_cut = 0.5;
uniform float leaf_gain = 1.4;
uniform float translucency = 0.35;
uniform float gill_glow = 0.9;

void fragment() {
	if (lod_dropped(FRAGCOORD.xy, v_near)) {
		discard;
	}
	vec4 tx = texture(leaf_tex, UV);
	// alpha-tested cards thin out in the mip chain: lift alpha as the footprint grows
	vec2 px = UV * vec2(textureSize(leaf_tex, 0));
	float lod = max(0.0, 0.5 * log2(max(dot(dFdx(px), dFdx(px)), dot(dFdy(px), dFdy(px)))));
	ALPHA = clamp(tx.a * (1.0 + lod * 0.3), 0.0, 1.0);
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	NORMAL = normalize(v_nrm);   // both faces share the canopy normal (soft, volumetric light)
	vec3 c = tx.rgb * skin * leaf_gain;
	c *= 0.84 + 0.32 * v_var;
	c = mix(c, c * vec3(1.18, 1.06, 0.62), 0.3 * smoothstep(0.6, 1.0, v_var));   // some clusters yellower
	float ao = mix(1.0, v_ao, 0.85);
	ALBEDO = c * ao;
	AO = ao;
	ROUGHNESS = 0.75;
	SPECULAR = 0.2;
	BACKLIGHT = skin * translucency * ao;
	// mushroom gills (vertex alpha < 1) glow faintly with the planet's glow colour
	float g = 1.0 - v_tint;
	if (g > 0.01) {
		float pulse = 0.8 + 0.2 * sin(TIME * 1.1 + v_inst * 6.2832);
		EMISSION = glow_color * g * gill_glow * pulse * mix(0.35, 1.0, tx.r);
	}
}
#else
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform int part = 0;                 // 0 bark / stalk / cap, 1 glow
uniform float tint_gain = 1.6;
uniform float rough = 0.9;
uniform float normal_depth = 1.0;

void fragment() {
	if (lod_dropped(FRAGCOORD.xy, v_near)) {
		discard;
	}
	if (part == 1) {
		float pulse = 0.82 + 0.18 * sin(TIME * 1.4 + v_inst * 6.2832 + v_var * 3.0);
		ALBEDO = glow_color;
		EMISSION = glow_color * glow_energy * pulse;
		ROUGHNESS = 0.35;
	} else {
		vec3 tx = texture(albedo_tex, UV).rgb;
		// mushroom caps (fully plant-tinted) keep only a soft hint of the stalk fibres
		float cap = smoothstep(0.75, 0.98, v_tint);
		tx = mix(tx, vec3(0.42) + (tx - vec3(0.42)) * 0.3, cap);
		vec3 tint = mix(vec3(1.0), skin * tint_gain, v_tint);
		float ao = mix(1.0, v_ao, 0.9);
		ALBEDO = tx * tint * ao;
		AO = mix(ao, 1.0, 0.6);   // (v4.8: the bark's own shade is in its colour; twice left the trunks black)
		NORMAL_MAP = texture(normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = normal_depth * (1.0 - cap);
		ROUGHNESS = rough;
		SPECULAR = 0.35;
	}
}
#endif
