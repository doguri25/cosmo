// Film-look city characters (spec v4.2 §7c), shared by crowd_film.gdshader (MultiMesh, the crowd
// between the skinned set and 25 m), crowd_film_skin.gdshader (skinned citizens near the camera and
// the city NPCs). The material classes and palettes are the crowd's (crowd.gdshader): vertex alpha =
// class (0 glow, .2 hair, .4 skin / fur, .6 cloth B, .8 cloth A, 1 fixed), the person's tint (rgb)
// and packed palette indices (a = ia + 8 ib + 64 ih). One baked texture set per kind:
//   albedo  detail x material colour; the tinted classes are near white there (palette x class
//           colours them), fixed classes (leather, metal, eyes ...) carry their colour
//   normal  tangent space (high-res sculpt baked onto the game mesh + pores, weave, strands)
//   orm     baked ambient occlusion, roughness, metallic; for the animal-folk (fur = 1) the blue
//           channel of their fur is the marking weight instead (T10b): where it is 1 the albedo is
//           the coat's own colour (a white throat, black ear backs, a raccoon's mask), not tinted
// T10b faces: the human heads are portrait-kit heads whose face island has a small locked rectangle
// of the kind's atlas (face_rect, in UV); the face itself comes from a shared atlas of face tiles
// (face_albedo: the skin as a ratio to its tone, A = ambient occlusion; face_normal), one tile per
// person picked by the tint: tint.r = skin red + 2 x tile (the skin red is under 2). T10c: the tile's
// cell in integer arithmetic (a float division may come out one ULP low on GPUs that take a
// reciprocal: row 0, column 5, off the atlas); the tile's lower edge (the neck under the jaw, cut
// there) blends into the kind's own bake, which goes on down the neck without a seam.
// T10c fill: a soft light from the camera's side on the characters (a film set's fill / bounce card),
// stronger at night; the city sets it (Crowd.film_fill). Only this shader (high quality) has it.
// Lighting (light()): skin wraps the light round the terminator with a red bleed and glows through
// thin edges against the light (a fake subsurface scattering); cloth gets a soft sheen at grazing
// angles; everything a GGX highlight from the roughness map (leather and metal shine, eyes are wet
// and also catch a soft light near the camera); a soft rim where the light comes from behind
// (rim, the city's film lighting). No screen or depth textures (WebGL 2).
// v4.9 far bodies: where a pixel covers a good part of a limb its normals turn too far for one sample to
// stand for them, and highlight and rim came and went as white dots on dark clothes. The spread of the
// normals over the pixel widens the highlight and lets the rim and the sheen go (l_calm).
render_mode cull_back;

// the albedo is sRGB data decoded here (not with source_color: some GL / WebGL paths sample the
// compressed sRGB formats raw, which made dark leather and metal parts come out pale)
uniform sampler2D albedo_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform sampler2D face_albedo : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D face_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 face_rect = vec4(0.0);   // x0, y0, x1, y1 (UV); zero: the kind has no face tiles
uniform vec2 face_grid = vec2(5.0, 2.0);
uniform vec3 pal_a[8];
uniform vec3 pal_b[8];
uniform vec3 pal_h[8];
uniform vec3 sss_color = vec3(0.85, 0.42, 0.3);
uniform float sss_wrap = 0.42;
uniform float sheen = 0.18;
uniform float fur = 0.0;          // 1 for the animal-folk: their tinted class is fur (soft fuzz, no skin glow)
uniform float rim = 0.45;         // back-light rim strength
uniform float fill = 0.0;         // T10c: the character fill (backlit and night faces)
uniform vec3 rim_tint = vec3(1.0, 0.96, 0.9);

#ifdef FILM_SKINNED
// v4.9: a value of the person's own material (Crowd.wear), not a per-instance one: the web's shaders reach
// 256 rows of the engine's instance buffer, 16 to an object, so everybody past the 16th had black skin
uniform vec4 tint_cd = vec4(1.0, 1.0, 1.0, 0.0);
#endif

varying vec4 tint;
varying float l_skin;
varying float l_cloth;
varying float l_calm;

void vertex() {
#ifdef FILM_SKINNED
	tint = tint_cd;
#else
	tint = INSTANCE_CUSTOM;
#endif
}

vec3 srgb_to_lin(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

void fragment() {
	vec4 a = texture(albedo_tex, UV);
	a.rgb = srgb_to_lin(a.rgb);
	vec3 c = a.rgb;
	float cls = COLOR.a;
	int k = int(tint.a + 0.5);
	float tile = floor(tint.r * 0.5);
	vec3 tone = vec3(tint.r - 2.0 * tile, tint.g, tint.b);
	vec3 orm = texture(orm_tex, UV).rgb;
	vec3 nmap = texture(normal_tex, UV).rgb;
	float ao = orm.r;
	float metal = orm.b;
	// the face tile: its UV and their screen derivatives here, outside the branches (derivatives are only
	// defined in uniform control flow); the tile itself is sampled with them inside the face island only
	// (v4.3: cloth, hair and the animal-folk no longer pay two anisotropic samples per fragment)
	vec2 fr = (UV - face_rect.xy) / max(face_rect.zw - face_rect.xy, vec2(1e-5));
	int ti = int(tile + 0.5);
	int gx = int(face_grid.x + 0.5);
	vec2 cell = vec2(float(ti - (ti / gx) * gx), float(ti / gx));
	vec2 fuv = (cell + clamp(fr, vec2(0.004), vec2(0.996))) / face_grid;
	vec2 fdx = dFdx(fuv);
	vec2 fdy = dFdy(fuv);
	float inface = step(1e-5, face_rect.z) * step(0.0, fr.x) * step(fr.x, 1.0) * step(0.0, fr.y) * step(fr.y, 1.0);
	vec3 e = vec3(0.0);
	float skin = 0.0;
	float cloth = 0.0;
	if (cls < 0.1) {
		e = COLOR.rgb * 1.6;
		c *= COLOR.rgb * 0.35;
	} else if (cls < 0.3) {
		c *= pal_h[(k / 64) % 8];
	} else if (cls < 0.5) {
		// skin a little less saturated than the palette (sunlit film skin, not paint); fur as it is
		vec3 t = mix(mix(vec3(dot(tone, vec3(0.3, 0.59, 0.11))), tone, 0.7), tone, fur);
		c *= mix(0.9, 1.0, fur);        // the neck, ears and hands as deep as the faces' baked shading
		if (inface > 0.5) {
			vec4 fa = textureGrad(face_albedo, fuv, fdx, fdy);
			vec3 fn = textureGrad(face_normal, fuv, fdx, fdy).rgb;
			// the tile's lower edge: under the jaw the normal goes flat (fe; the kind bake there carries the
			// sculpt's voxel ripples), the colour and occlusion carry on from the chin (filmfaces.clean_tile)
			// and only low on the neck give way to the kind's bake (fc), which goes on down the neck
			float fe = smoothstep(0.82, 0.88, fr.y);
			float fc = smoothstep(0.9, 0.97, fr.y);
			c = mix(srgb_to_lin(fa.rgb), c, fc);
			nmap = mix(fn, vec3(0.5, 0.5, 1.0), fe);
			ao = mix(fa.a, ao, fc);
			orm.g = max(orm.g, 0.48);   // skin, not wax: a soft sheen on the T-zone at most
		}
		// the animal-folk's markings keep the coat's own colour
		c = mix(c * t, c, metal * fur);
		metal = 0.0;
		skin = 1.0;
	} else if (cls < 0.7) {
		c *= pal_b[(k / 8) % 8];
		cloth = 1.0;
	} else if (cls < 0.9) {
		c *= pal_a[k % 8];
		cloth = 1.0;
	}
	ALBEDO = c;
	NORMAL_MAP = nmap;
	NORMAL_MAP_DEPTH = 1.0;
	AO = ao;
	AO_LIGHT_AFFECT = 0.35;
	vec3 ndx = dFdx(NORMAL);
	vec3 ndy = dFdy(NORMAL);
	float spread = dot(ndx, ndx) + dot(ndy, ndy);
	float r2 = orm.g * orm.g;
	ROUGHNESS = sqrt(sqrt(min(r2 * r2 + min(spread * 0.5, 0.4), 1.0)));
	METALLIC = metal;
	// wet eyes (and noses): a small soft catch light from a light near the camera
	float wet = 1.0 - smoothstep(0.03, 0.14, orm.g);
	vec3 r = reflect(-VIEW, NORMAL);
	e += vec3(0.9, 0.95, 1.0) * wet * pow(max(dot(r, normalize(vec3(0.35, 0.55, 0.75))), 0.0), 220.0) * 1.4;
	// the character fill: from the camera's side, softer on cloth than on skin, in the occlusion
	e += c * fill * mix(0.55, 1.0, skin) * (0.35 + 0.65 * clamp(dot(NORMAL, VIEW), 0.0, 1.0)) * ao;
	EMISSION = e;
	l_skin = skin;
	l_cloth = cloth;
	l_calm = 1.0 - smoothstep(0.05, 0.5, spread);
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float lam = clamp(ndl, 0.0, 1.0);
	float skin = l_skin * (1.0 - fur);
	float hairy = l_skin * fur;
	float w = skin * sss_wrap + hairy * 0.3 + l_cloth * 0.12;
	float d = clamp((ndl + w) / (1.0 + w), 0.0, 1.0);
	vec3 diff = vec3(d);
	// fake subsurface scattering: a red bleed where the wrapped light passes the terminator,
	// and back light through thin edges (ears, nose wings, fingers) when facing the light
	float nv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float back = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 3.0) * pow(1.0 - nv, 2.0);
	diff += sss_color * skin * (max(d - lam, 0.0) * 0.45 + back * 0.4);
	DIFFUSE_LIGHT += diff * ATTENUATION * LIGHT_COLOR / PI;
	// GGX highlight with Schlick Fresnel; metals tint it with their colour
	vec3 h = normalize(VIEW + LIGHT);
	float ndh = clamp(dot(NORMAL, h), 0.0, 1.0);
	float rough = max(ROUGHNESS, 0.04);
	float a2 = rough * rough * rough * rough;
	float dd = ndh * ndh * (a2 - 1.0) + 1.0;
	float D = a2 / (PI * dd * dd);
	float k2 = (rough + 1.0) * (rough + 1.0) / 8.0;
	float G = 1.0 / ((nv * (1.0 - k2) + k2) * (lam * (1.0 - k2) + k2));
	vec3 f0 = mix(vec3(0.04 + 0.02 * skin), ALBEDO, METALLIC);
	vec3 F = f0 + (1.0 - f0) * pow(1.0 - clamp(dot(VIEW, h), 0.0, 1.0), 5.0);
	vec3 spec = D * G * F * 0.25 * lam;
	// cloth: a soft sheen at grazing angles (fibres catching the light)
	spec += l_calm * l_cloth * sheen * pow(1.0 - nv, 5.0) * lam * mix(ALBEDO, vec3(1.0), 0.4);
	// fur: light caught in the fuzz at the silhouette (a fresnel rim tinted by the fur)
	spec += l_calm * hairy * 0.3 * pow(1.0 - nv, 3.0) * clamp(ndl + 0.3, 0.0, 1.0) * mix(ALBEDO, vec3(1.0), 0.3);
	// rim: the edges turned from the camera catch a light from behind (a film key-and-back setup)
	float behind = smoothstep(-0.25, 0.65, dot(-LIGHT, VIEW));
	float rw = 0.3 + 0.7 * max(l_skin, l_cloth);   // hair and the fixed parts catch less of it
	spec += l_calm * rim * rw * rim_tint * pow(1.0 - nv, 3.0) * behind * clamp(ndl + 0.55, 0.0, 1.0) * mix(ALBEDO, vec3(1.0), 0.5 * rw);
	SPECULAR_LIGHT += spec * ATTENUATION * LIGHT_COLOR;
}
