shader_type spatial;
// Hair, fur, lash and brow cards of the skinned city characters (spec v4.2 §7c): strands from
// Blender hair curves (assets/textures/citizens/strands.png: luminance, coverage in alpha) cut out
// with an alpha scissor, coloured by the class like the body (hair palette, fur tint, fixed for the
// lashes), lit with a soft wrap and a Kajiya-Kay highlight pair along the strands (the card's V axis,
// BINORMAL): a primary (T10b: partly the hair's colour) shifted toward the tip and a tinted secondary toward the root.
render_mode cull_disabled;

uniform sampler2D strand_tex : hint_default_white, filter_linear_mipmap, repeat_disable;   // sRGB, decoded below
uniform vec3 pal_h[8];
uniform float shine = 1.0;
uniform vec4 tint_cd = vec4(1.0, 1.0, 1.0, 0.0);   // the person's own (Crowd.wear)

varying vec3 l_dir;

void fragment() {
	vec4 s = texture(strand_tex, UV);
	s.rgb = s.rgb * (s.rgb * (s.rgb * 0.305306011 + 0.682171111) + 0.012522878);
	float cls = COLOR.a;
	int k = int(tint_cd.a + 0.5);
	vec3 c = s.rgb;
	if (cls < 0.3) {
		c *= pal_h[(k / 64) % 8];
	} else if (cls < 0.5) {
		c *= vec3(mod(tint_cd.r, 2.0), tint_cd.g, tint_cd.b) * 0.8;   // as dark as the coat under it (the face tile rides on the red)
	} else {
		c *= COLOR.rgb;
	}
	ALBEDO = c;
	ALPHA = s.a;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	ROUGHNESS = 0.55;
	SPECULAR = 0.3;
	l_dir = normalize(BINORMAL);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	DIFFUSE_LIGHT += clamp((ndl + 0.45) / 1.45, 0.0, 1.0) * ATTENUATION * LIGHT_COLOR / PI;
	vec3 h = normalize(LIGHT + VIEW);
	vec3 t1 = normalize(l_dir + NORMAL * 0.1);
	vec3 t2 = normalize(l_dir - NORMAL * 0.15);
	float c1 = dot(t1, h);
	float c2 = dot(t2, h);
	float s1 = pow(sqrt(max(0.0, 1.0 - c1 * c1)), 90.0);
	float s2 = pow(sqrt(max(0.0, 1.0 - c2 * c2)), 24.0);
	float lit = smoothstep(-0.2, 0.25, ndl);
	// T10b: the primary highlight takes some of the hair's colour (white streaks read as paint)
	SPECULAR_LIGHT += (mix(ALBEDO * 2.0, vec3(1.0), 0.35) * s1 * 0.16 + ALBEDO * s2 * 0.35) * shine * lit * ATTENUATION * LIGHT_COLOR;
}
