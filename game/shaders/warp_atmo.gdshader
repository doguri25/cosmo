shader_type spatial;
// Atmosphere shell of the warp-scene planet (spec v4.1 §6.2): an additive scattering glow on a
// slightly larger sphere, brightest just outside the planet's limb and fading to nothing at the
// shell's edge, lit by the sun, orange near the terminator and much brighter when the sun stands
// behind the limb (forward scattering).
render_mode unshaded, blend_add, cull_back, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(0.45, 0.75, 1.0, 1.0);
uniform vec4 sunset : source_color = vec4(1.0, 0.55, 0.3, 1.0);
uniform vec3 sun_dir = vec3(0.0, 0.3, 1.0);
uniform float intensity = 1.0;
uniform float inner = 0.37;      // shell N.V at the planet's limb: sqrt(1 - (R / R_shell)^2)

varying vec3 world_n;

void vertex() {
	world_n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float nv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float outer = smoothstep(0.0, inner, nv);
	float over = 1.0 - smoothstep(inner, inner + 0.3, nv);
	float band = pow(outer, 2.2) * mix(0.2, 1.0, over);
	vec3 n = normalize(world_n);
	vec3 L = normalize(sun_dir);
	vec3 V = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float ndl = dot(n, L);
	float lit = smoothstep(-0.3, 0.4, ndl);
	float forward = pow(max(dot(-V, L), 0.0), 8.0) * smoothstep(-0.45, 0.1, ndl);
	float dusk = smoothstep(-0.3, 0.0, ndl) * (1.0 - smoothstep(0.0, 0.35, ndl));
	vec3 c = mix(color.rgb, sunset.rgb, dusk * 0.85);
	ALBEDO = c * band * (lit * 1.5 + forward * 3.5 + 0.05) * intensity;
}
