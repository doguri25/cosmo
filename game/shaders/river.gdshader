shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;
// v4.1 river and creek ribbon (RiverSystem._ribbon, spec §4.2).
//   UV.x  across, 0..1 from bank to bank; UV.y = metres along the river / 10 (the flow runs to +UV.y)
//   UV2   (signed metres from the centreline, metres along) / 10: the ripple and foam tiles
//   COLOR r = rapids (channel slope), g = depth (0 at the waterline, 1 deep), b = churn at fords and stones
//   TANGENT runs across, BINORMAL along the river.
// kind: 0 water, 1 lava (only when LavaLook is absent), 2 methane, 3 plasma, 4 blackwater, 5 acid
// No screen or depth texture (Compatibility / WebGL 2): the shallows are real alpha over the terrain.

uniform vec3 liquid_color : source_color = vec3(0.1, 0.4, 0.5);
uniform vec3 emissive_color : source_color = vec3(0.0);
uniform float emission_strength = 0.3;
uniform float speed = 0.6;           // UV.y per second; negative while a tidal surge reverses the flow
uniform float surge = 0.0;           // 0..1: a surge or flash flood churns the water
uniform int kind = 0;
uniform float channel_half = 9.0;    // m: half the main current (River.width / 2); calm water beyond
uniform float clarity = 0.6;         // 0 muddy .. 1 glass-clear shallows
uniform vec3 bed_color : source_color = vec3(0.45, 0.4, 0.3);
uniform vec3 foam_color : source_color = vec3(0.92, 0.95, 0.95);
uniform vec3 sky_color : source_color = vec3(0.35, 0.55, 0.8);      // reflected overhead
uniform vec3 horizon_color : source_color = vec3(0.7, 0.8, 0.9);    // reflected at grazing angles
uniform bool low_quality = false;    // one ripple layer, one foam sample
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : filter_linear_mipmap, repeat_enable;   // water_normal.png (A = ripple height)
uniform sampler2D foam_tex : filter_linear_mipmap, repeat_enable;     // water_foam.png (lace, streaks, bubbles, mask)

const float FLOW_VIS = 0.45;         // the drawn current is gentler than the push (m/s reads too fast on screen)
const float PERIOD = 1.7;            // s per flow-map cycle

void fragment() {
	float lat = UV2.x * 10.0;
	float core = 1.0 - smoothstep(channel_half - 1.5, channel_half + 2.5, abs(lat));
	float rapids = COLOR.r;
	float deep = smoothstep(0.0, 1.0, COLOR.g);
	float churn = COLOR.b;
	float shore = 1.0 - smoothstep(0.0, 0.2, COLOR.g);
	float sp = speed * FLOW_VIS;

	vec2 nxy;          // ripple slope (tangent space)
	vec4 fm;           // foam channels
	float ripple_h;    // ripple height, 0..1
	if (low_quality) {
		// one layer, one phase, one speed: plain scrolling cannot shear
		vec4 t = texture(normal_tex, UV2 * 1.4 - vec2(0.0, TIME * sp * 1.4));
		nxy = t.xy * 2.0 - 1.0;
		ripple_h = t.a;
		fm = texture(foam_tex, UV2 * 1.2 - vec2(0.0, TIME * sp * 1.2));
	} else {
		// flow map: the main current runs fast, the margins slow, rapids faster still. Two phases half a
		// cycle apart restart in turn (each faded out at its reset) so the varying speed never shears far.
		float v = sp * mix(0.3, 1.0, core) * (1.0 + rapids * 0.9 + surge * 0.6);
		float c0 = TIME / PERIOD;
		float c1 = c0 + 0.5;
		float p0 = fract(c0);
		float p1 = fract(c1);
		float w0 = 1.0 - abs(1.0 - 2.0 * p0);
		float w1 = 1.0 - w0;
		float norm = inversesqrt(w0 * w0 + w1 * w1);      // keep the contrast while the phases blend
		vec2 j0 = vec2(0.31, 0.17) * floor(c0);
		vec2 j1 = vec2(0.31, 0.17) * floor(c1) + vec2(0.5, 0.25);
		vec2 o0 = vec2(0.0, v * p0 * PERIOD);
		vec2 o1 = vec2(0.0, v * p1 * PERIOD);
		vec2 a = UV2 * 1.2;                       // swells, ~8 m tile
		vec4 ta0 = texture(normal_tex, a - o0 * 1.2 + j0);
		vec4 ta1 = texture(normal_tex, a - o1 * 1.2 + j1);
		vec2 b = UV2 * 3.3 + vec2(0.37, 0.11);    // fine ripples, ~3 m tile, a little faster
		vec4 tb0 = texture(normal_tex, b - o0 * 3.3 * 1.35 + j0);
		vec4 tb1 = texture(normal_tex, b - o1 * 3.3 * 1.35 + j1);
		vec2 na = ((ta0.xy * 2.0 - 1.0) * w0 + (ta1.xy * 2.0 - 1.0) * w1) * norm;
		vec2 nb = ((tb0.xy * 2.0 - 1.0) * w0 + (tb1.xy * 2.0 - 1.0) * w1) * norm;
		nxy = na + nb * 0.6;
		ripple_h = (ta0.a * w0 + ta1.a * w1);
		vec2 f = UV2 * 1.2;
		vec4 f0 = texture(foam_tex, f - o0 * 1.2 + j0);
		vec4 f1 = texture(foam_tex, f - o1 * 1.2 + j1);
		fm = 0.5 + ((f0 - 0.5) * w0 + (f1 - 0.5) * w1) * norm;
	}

	// calm margins, choppy current, rapids and surges churn
	float chop = mix(0.35, 1.0, core) * (1.0 + rapids * 0.9 + surge * 0.8 + churn * 0.5);
	if (kind == 1) { chop *= 0.4; }
	nxy *= chop * 0.5;
	// the steep face where the surface rounds off into lower ground (a mouth, a sea below the channel)
	float face = 1.0 - smoothstep(0.55, 0.9, (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y);
	vec3 nv = normalize(TANGENT * nxy.x + BINORMAL * nxy.y + NORMAL);
	NORMAL = nv;

	// foam: along the waterline, on the eddy line where the current meets the calm water, in rapids,
	// at fords and stepping stones, and everywhere in a surge
	float eddy = smoothstep(0.2, 0.5, core) * (1.0 - smoothstep(0.5, 0.85, core));
	float amount = shore * (0.5 + 0.5 * fm.a) + eddy * 0.3 + rapids * core * (0.55 + 0.45 * fm.a)
		+ churn * 0.75 + surge * 0.3;
	float pat = mix(fm.r, max(fm.r, fm.g), clamp(core * 0.7 + rapids * 0.5, 0.0, 1.0));
	pat = max(pat, fm.b * 0.85);
	if (kind == 5) { amount += 0.22 * fm.a; }      // acid froths everywhere
	amount = clamp(amount, 0.0, 1.0);
	float foam = smoothstep(1.0 - amount, min(1.0 - amount + 0.3, 1.0), pat) * smoothstep(0.02, 0.15, amount);
	foam *= 0.6 + 0.4 * smoothstep(0.3, 0.8, ripple_h);
	foam = max(foam, shore * smoothstep(0.35, 0.85, fm.a) * 0.3);   // a soft scum film along the waterline

	// body: the bed shows through the clear shallows, deep water takes the liquid's colour
	vec3 deep_col = liquid_color * 0.42;
	vec3 shallow_col = mix(bed_color, liquid_color, 0.4) * 0.85;
	vec3 body = mix(shallow_col, deep_col, deep);
	float alpha = mix(mix(0.8, 0.14, clarity), mix(0.97, 0.84, clarity), deep);
	alpha *= smoothstep(0.0, 0.05, COLOR.g) * 0.6 + 0.4;   // no hard line where the water meets the ground

	// fresnel: the sky (from SkyWeather) mirrored in the ripples
	float cosv = clamp(dot(nv, VIEW), 0.0, 1.0);
	float fres = 0.02 + 0.98 * pow(1.0 - cosv, 5.0);
	vec3 r = (INV_VIEW_MATRIX * vec4(reflect(-VIEW, nv), 0.0)).xyz;
	vec3 sky = mix(horizon_color, sky_color, smoothstep(-0.05, 0.55, r.y));
	float refl = fres;
	vec3 e = emissive_color * emission_strength * 0.25 * core;
	float rough = 0.05;
	vec3 fcol = foam_color;

	if (kind == 1) {
		// lava fallback (no LavaLook): glowing cracks in a dark crust; the slow margins have crusted over
		vec2 luv = vec2(UV2.x * 0.6, UV.y);
		float n = texture(noise_tex, vec2(luv.x, luv.y - TIME * speed) * vec2(1.0, 0.6)).r * 0.65
			+ texture(noise_tex, luv * 2.3 + vec2(0.3, -TIME * speed * 0.6)).r * 0.35;
		float melt = smoothstep(0.45, 0.7, n) * mix(0.25, 1.0, core) * (1.0 - face * 0.8);
		body = mix(vec3(0.07, 0.02, 0.01), liquid_color * 1.3, melt);
		e = liquid_color * (mix(0.12, 0.6, core) + smoothstep(0.45, 0.75, n) * mix(0.5, 3.0, core)) * (1.0 - face * 0.75);
		alpha = 1.0;
		refl = 0.0;
		foam = 0.0;
		rough = 0.85;
	} else if (kind == 2) {
		// liquid methane: cold, pale and glassy over the shallows, ink-blue where deep; frost lace creeps
		// over the still margins and a faint cold glow rides the current
		body = mix(liquid_color * 0.8 + vec3(0.05, 0.08, 0.1), liquid_color * vec3(0.18, 0.28, 0.5), deep);
		float frost = (1.0 - core) * smoothstep(0.55, 0.85, fm.r + fm.a * 0.35) * 0.5;
		foam = max(foam, frost);
		fcol = vec3(0.86, 0.93, 1.0);
		e = emissive_color * emission_strength * (0.12 + 0.25 * ripple_h * core);
		refl = min(1.0, fres * 1.4);
	} else if (kind == 3) {
		// plasma: pulsing glow, bright filaments along the current
		float n = fm.g * 0.6 + ripple_h * 0.4;
		e = emissive_color * (1.4 + sin(TIME * 4.0 + UV.y * 8.0) * 0.6) * (0.6 + n) * mix(0.2, 1.0, core);
		e += vec3(0.95, 0.85, 1.0) * foam * 1.6 * mix(0.4, 1.0, core);
		e *= 1.0 - face * 0.7;
		body = liquid_color * 0.25;
		alpha = max(alpha, mix(0.6, 0.92, core));
		refl *= 0.4;
		fcol = vec3(0.95, 0.85, 1.0);
	} else if (kind == 4) {
		// blackwater: dark tea over the bed, sickly green glints on the swells and scum on the foam
		body = mix(mix(bed_color, vec3(0.1, 0.07, 0.03), 0.6), vec3(0.05, 0.035, 0.018), deep);
		e = vec3(0.35, 0.45, 0.12) * smoothstep(0.86, 0.94, fm.b + ripple_h * 0.25) * 0.8;
	} else if (kind == 5) {
		// sulphuric acid: sickly yellow-green with froth and a faint glow
		body = mix(liquid_color * 0.85, liquid_color * 0.5, deep);
		fcol = vec3(0.93, 0.97, 0.62);
		e = emissive_color * emission_strength * (0.5 + pat * 0.8);
	}

	vec3 col = mix(body, fcol, foam);
	refl *= 1.0 - foam;
	ALBEDO = col * (1.0 - refl);
	EMISSION = e + sky * refl * 0.9;
	ROUGHNESS = mix(rough, 0.7, foam);
	SPECULAR = 0.5;
	ALPHA = clamp(max(max(alpha, foam * 0.95), refl), 0.0, 1.0);
}
