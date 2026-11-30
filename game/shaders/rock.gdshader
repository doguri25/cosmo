shader_type spatial;
render_mode cull_back, diffuse_burley;
// v4.2 rocks (tools/blender/gen_v42_rocks.py, RockLook): rock_a/b/c and their variants, stepping
// stones, the rolling boulder, basalt columns and the cave's pillars and stalactites.
//  * normal_atlas / ao_atlas: tangent-space normals and ambient occlusion baked from the sculpt
//    (each model has its own tile; the UVs point into it)
//  * vertex colour: r = ambient occlusion, g = moss, b = dust, a = strata bed (picks a bed tone)
//  * `skin` is the planet's rock colour (ModelLib.tinted / PropsScatter), moss and dust colours
//    come from its plants and sand
//  * detail: the terrain's rock texture (ground materials, layer `detail_layer`) in the model's own
//    space, three planar samples blended (high quality only; low quality uses a cheap ALU grain)
//  * LOD per instance (MultiMesh): lod_mode 1 keeps an instance within lod_near m of the main
//    camera, 2 beyond it; across a lod_band m wide band the two models cross-fade with a screen
//    dither (interleaved gradient noise), so the switch does not pop
// Compatibility (WebGL 2): plain texture() fetches, no loops.

uniform vec3 skin : source_color = vec3(0.5, 0.48, 0.46);
uniform vec3 moss_color : source_color = vec3(0.24, 0.34, 0.16);
uniform vec3 dust_color : source_color = vec3(0.72, 0.64, 0.5);
uniform float moss_amount = 0.5;
uniform float dust_amount = 0.6;
uniform sampler2D normal_atlas : hint_normal, filter_linear_mipmap, repeat_disable;
uniform sampler2D ao_atlas : filter_linear_mipmap, repeat_disable;
uniform sampler2DArray detail_tex : filter_linear_mipmap, repeat_enable;
uniform float detail_layer = 3.0;
uniform float detail_period = 1.1;
uniform float detail = 1.0;
uniform int lod_mode = 0;
uniform float lod_near = 70.0;
uniform float lod_band = 10.0;
// a rock family's LOD models in one mesh (PropsScatter._variant_mesh): UV2.x is the variant, the
// instance's custom data .r the one it shows
uniform bool pick_variant = false;

varying vec3 opos;
varying vec3 onrm;
varying float v_near;

void vertex() {
	opos = VERTEX;
	onrm = NORMAL;
	v_near = 1.0;
	if (pick_variant && abs(UV2.x - INSTANCE_CUSTOM.r) > 0.5) {
		VERTEX = vec3(0.0);
	}
	if (lod_mode != 0) {
		vec3 origin = MODEL_MATRIX[3].xyz;
		vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
		float d = distance(origin.xz, cam.xz);
		v_near = 1.0 - smoothstep(lod_near - lod_band * 0.5, lod_near + lod_band * 0.5, d);
		bool gone = lod_mode == 1 ? v_near <= 0.0 : v_near >= 1.0;
		if (gone) {
			VERTEX = vec3(0.0);   // collapse: no fragments
		}
	}
}

float ign(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	if (lod_mode != 0) {
		float t = ign(FRAGCOORD.xy);
		if (lod_mode == 1 ? t >= v_near : t < v_near) {
			discard;
		}
	}
	float ao_t = texture(ao_atlas, UV).r;
	float ao = ao_t * mix(1.0, COLOR.r, 0.3);
	float g;
	if (detail > 0.5) {
		vec3 w = pow(abs(onrm), vec3(4.0));
		w /= max(w.x + w.y + w.z, 1e-4);
		vec3 p = opos / detail_period;
		g = texture(detail_tex, vec3(p.zy, detail_layer)).a * w.x
			+ texture(detail_tex, vec3(p.xz, detail_layer)).a * w.y
			+ texture(detail_tex, vec3(p.xy, detail_layer)).a * w.z;
	} else {
		g = 0.5 + 0.22 * sin(opos.x * 7.3 + opos.y * 3.1) * sin(opos.z * 6.1 - opos.y * 2.3);
	}
	float bed = COLOR.a;
	vec3 base = skin * mix(vec3(0.8, 0.79, 0.77), vec3(1.12, 1.08, 1.02), smoothstep(0.15, 0.85, bed));
	base = mix(base, skin * vec3(1.2, 1.03, 0.86), smoothstep(0.86, 0.97, bed) * 0.55);   // a warm bed now and then
	base *= 0.74 + 0.52 * g;
	float moss = smoothstep(0.38, 0.66, COLOR.g * moss_amount * 1.4 + (g - 0.5) * 0.5);
	float dust = smoothstep(0.45, 0.75, COLOR.b * dust_amount * 1.3 + (g - 0.5) * 0.3);
	vec3 c = mix(base, mix(base, dust_color, 0.7) * (0.85 + 0.3 * g), dust * 0.75);
	c = mix(c, moss_color * (0.7 + 0.6 * g), moss);
	ALBEDO = c * mix(1.0, ao, 0.55);
	AO = ao;
	AO_LIGHT_AFFECT = 0.35;
	NORMAL_MAP = texture(normal_atlas, UV).rgb;
	NORMAL_MAP_DEPTH = 1.0 - moss * 0.5;
	ROUGHNESS = mix(mix(0.84, 0.95, moss), 0.93, dust);
	SPECULAR = 0.3;
}
