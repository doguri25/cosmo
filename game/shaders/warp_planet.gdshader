shader_type spatial;
// Destination (and departure) world in the warp scene (spec v4.1 §6.2, v4.2 §5b), lit in the
// shader: the world's Blender globe map (globe_<id>.png: colour, A = liquid / glowing mask) turning
// slowly, its cloud layer from the shared cloud map turning at its own speed and casting soft
// shadows, a soft day / night terminator with a sunset band, sun glint on the liquids, glowing
// lava, crystal seas and veins on the night side and haze toward the limb.
// detail = 0 (low quality): no cloud shadows, one cloud sample.
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;

uniform sampler2D globe : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D clouds_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 cloud_ch = vec4(1.0, 0.0, 0.0, 0.0);   // channel of clouds_tex for this world
uniform vec4 col_atmo : source_color = vec4(0.5, 0.75, 1.0, 1.0);
uniform vec4 col_cloud : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec3 sun_dir = vec3(0.0, 0.3, 1.0);   // world space, toward the sun
uniform float spin = 0.0;
uniform float cloud_spin = 0.0;
uniform float lon0 = 0.0;       // turns the map (a tidally locked world keeps its day side to the sun)
uniform float clouds = 0.5;
uniform float glow = 0.3;       // emission of the masked parts on the night side
uniform float day_glow = 0.0;   // share of it in daylight (lava)
uniform float glint = 1.0;
uniform float detail = 1.0;
uniform float exposure = 1.0;
uniform float haze_k = 0.55;    // how much the limb haze covers the ground (less from low orbit)

varying vec3 world_n;

void vertex() {
	world_n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 uv = UV + vec2(lon0 - spin * 0.1591549, 0.0);
	vec4 g = texture(globe, uv);
	vec2 cuv = UV + vec2(lon0 - cloud_spin * 0.1591549, 0.0);
	float lo = 1.0 - clouds;
	float cl = smoothstep(lo - 0.12, lo + 0.35, dot(texture(clouds_tex, cuv), cloud_ch)) * 0.9;
	// lighting
	vec3 n = normalize(world_n);
	vec3 L = normalize(sun_dir);
	vec3 V = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float ndl = dot(n, L);
	float day = smoothstep(-0.1, 0.28, ndl);
	float dusk = smoothstep(-0.18, 0.0, ndl) * (1.0 - smoothstep(0.0, 0.22, ndl));
	vec3 sunset = vec3(1.0, 0.5, 0.25) * dusk;
	float shadow = 0.0;
	if (detail > 0.5) {
		// a point is shaded by the cloud a little toward the sun from it
		vec3 east = normalize(cross(vec3(0.0, 1.0, 0.0), n) + vec3(1e-4, 0.0, 0.0));
		vec3 north = cross(n, east);
		vec2 off = vec2(dot(L, east), -dot(L, north)) * 0.004;
		shadow = smoothstep(lo - 0.12, lo + 0.35, dot(texture(clouds_tex, cuv + off), cloud_ch)) * 0.4;
	}
	vec3 surf = g.rgb;
	vec3 lit = surf * (day * (0.16 + 1.0 * max(ndl, 0.0)) * (1.0 - shadow) + sunset * 0.5);
	vec3 H = normalize(L + V);
	lit += vec3(1.0, 0.94, 0.82) * pow(max(dot(n, H), 0.0), 70.0) * g.a * glint * (1.0 - cl) * day * 0.9;
	float night = 1.0 - smoothstep(-0.25, 0.02, ndl);
	lit += surf * vec3(0.55, 0.65, 0.85) * 0.16 * night;   // starlight: the night side stays readable
	vec3 ccol = col_cloud.rgb * (day * (0.15 + 1.05 * max(ndl, 0.0)) + sunset * 0.9 + vec3(0.6, 0.7, 0.9) * 0.08 * night);
	lit = mix(lit, ccol, cl * 0.94);
	lit += surf * g.a * glow * (night + day_glow * (1.0 - night)) * (1.0 - cl * 0.85) * 1.4;
	float nv = clamp(dot(n, V), 0.0, 1.0);
	float haze = pow(1.0 - nv, 3.4);
	lit = mix(lit, col_atmo.rgb * (day * 1.0 + dusk * 0.5), haze * haze_k * (0.15 + 0.85 * day));
	ALBEDO = lit * exposure;
}
