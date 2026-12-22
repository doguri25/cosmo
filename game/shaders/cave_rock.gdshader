shader_type spatial;
// v4.8 §G8: the cave's floor, walls and ceiling (CaveLook.rock): the planet's own rock from the terrain's
// ground materials, laid by world position, so it is sharp and never stretched, with
//  * beds of darker and lighter rock across the walls, and a damp foot along the floor
//  * thin seams that glow faintly in the planet's crystal colour: they draw the walls out of the dark
//  * puddles and glaze on the floor, which catch the torch
// High: the rock from three axes with its normals; low (detail 0): from the one axis the surface faces
// most, one read of the rock and one of the noise.
render_mode diffuse_burley;

uniform vec3 rock_col : source_color = vec3(0.4, 0.4, 0.45);
uniform vec3 seam_col : source_color = vec3(0.4, 0.9, 0.9);
uniform float seam_glow = 0.5;
uniform float wet = 0.5;               // puddles on the floor (ice worlds: glaze everywhere)
uniform float detail = 1.0;
uniform float layer = 3.0;
uniform float period = 3.2;
uniform float foot = 0.0;              // 1: a wall, whose object y 0 is its foot
uniform sampler2DArray ground_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail_noise : filter_linear_mipmap, repeat_enable;

varying vec3 wpos;
varying vec3 wnrm;
varying float oy;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	oy = VERTEX.y;
}

void fragment() {
	vec3 n = normalize(wnrm);
	vec3 a = abs(n);
	vec3 p = wpos / period;
	vec4 t;
	vec3 nn = n;
	if (detail > 0.5) {
		vec3 w = a * a * a * a;
		w /= w.x + w.y + w.z;
		vec4 tx = texture(ground_tex, vec3(p.zy, layer));
		vec4 ty = texture(ground_tex, vec3(p.xz, layer));
		vec4 tz = texture(ground_tex, vec3(p.xy, layer));
		t = tx * w.x + ty * w.y + tz * w.z;
		vec2 ox = tx.rg * 2.0 - 1.0;
		vec2 oy2 = ty.rg * 2.0 - 1.0;
		vec2 oz = tz.rg * 2.0 - 1.0;
		nn = normalize(n + vec3(oy2.x * w.y + oz.x * w.z, ox.y * w.x + oz.y * w.z, ox.x * w.x + oy2.y * w.y) * 1.1);
	} else {
		vec2 uv = a.y > max(a.x, a.z) ? p.xz : (a.x > a.z ? p.zy : p.xy);
		t = texture(ground_tex, vec3(uv, layer));
		nn = normalize(n + vec3(t.r - 0.5, 0.0, t.g - 0.5) * 1.2);
	}
	// one broad noise, turned with height so it does not streak down the walls
	vec2 q = vec2(wpos.x + wpos.y * 0.7, wpos.z - wpos.y * 0.55) * 0.021;
	float nb = texture(detail_noise, q).r;
	float grain = t.a * 2.0;
	float side = 1.0 - smoothstep(0.55, 0.85, n.y);          // 0 on the floor
	float y = wpos.y + (nb - 0.5) * 5.0;
	float bed = 0.5 + 0.5 * sin(y * 1.9 + sin(y * 0.63) * 2.0);
	vec3 c = rock_col * mix(0.95, 0.7 + 0.5 * bed, side) * (0.55 + 0.9 * nb) * grain;
	// a damp dark foot along the walls
	float low = foot * (1.0 - smoothstep(0.6, 3.4, oy + (nb - 0.5) * 2.0));
	c *= 1.0 - 0.45 * low;
	// glowing seams where the noise crosses its middle, broken by the rock's relief
	float seam = (1.0 - smoothstep(0.004, 0.02, abs(nb - 0.52) + (1.0 - t.b) * 0.012)) * smoothstep(0.35, 0.7, bed * 0.6 + t.b * 0.5);
	// puddles in the floor's hollows
	float pool = (1.0 - smoothstep(0.3, 0.42, nb + (t.b - 0.5) * 0.12)) * (1.0 - side) * wet;
	pool = max(pool, low * 0.5 * wet);
	nn = normalize(mix(nn, n, pool * 0.85));
	ALBEDO = c * mix(1.0, 0.5, pool);
	ROUGHNESS = mix(mix(0.92, 0.6, wet * 0.5), 0.12, pool);
	SPECULAR = mix(0.25, 0.6, pool);
	EMISSION = seam_col * (seam * seam_glow);
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
}
