shader_type spatial;
// Market crowd (scripts/world/crowd.gd): every citizen body part is ONE merged surface drawn by
// a MultiMesh. Vertex colour = linear base colour, its alpha = material class:
//   0.0 glow   0.2 hair (palette H)   0.4 skin / fur (instance tint)
//   0.6 clothing B (palette B)        0.8 clothing A (palette A)   1.0 fixed colour
// INSTANCE_CUSTOM = skin or fur tint (rgb, linear) and the packed palette indices of the
// person's clothes and hair (a = ia + 8 * ib + 64 * ih). A person drawn on their own (a city NPC on a
// phone, scripts/world/city_npc.gd) has no such data: theirs is the material's tint_cd.
render_mode cull_back;

uniform vec3 pal_a[8];
uniform vec3 pal_b[8];
uniform vec3 pal_h[8];
uniform vec4 tint_cd = vec4(0.0);

varying vec4 tint;

void vertex() {
	tint = INSTANCE_CUSTOM + tint_cd;
}

void fragment() {
	vec3 c = COLOR.rgb;
	float cls = COLOR.a;
	int k = int(tint.a + 0.5);
	vec3 e = vec3(0.0);
	if (cls < 0.1) {
		e = c * 1.6;
		c *= 0.35;
	} else if (cls < 0.3) {
		c *= pal_h[(k / 64) % 8];
	} else if (cls < 0.5) {
		c *= tint.rgb;
	} else if (cls < 0.7) {
		c *= pal_b[(k / 8) % 8];
	} else if (cls < 0.9) {
		c *= pal_a[k % 8];
	}
	ALBEDO = c;
	EMISSION = e;
	ROUGHNESS = 0.8;
}
