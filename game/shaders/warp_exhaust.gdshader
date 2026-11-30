shader_type spatial;
// Engine and thruster plumes (spec v4.1 §6.2) on an open cone (UV.y 0 at the nozzle .. 1 at the
// tip): a soft volumetric look from the view angle, a white-hot core fading to the plume colour,
// shock diamonds near the nozzle and a fast flicker.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(0.35, 0.75, 1.0, 1.0);
uniform vec4 core_color : source_color = vec4(0.92, 0.97, 1.0, 1.0);
uniform float intensity = 1.0;
uniform float t = 0.0;
uniform float diamonds = 1.0;

void fragment() {
	float nv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float body = pow(nv, 1.6);
	float y = UV.y;
	float fade = pow(1.0 - y, 1.3) * smoothstep(0.0, 0.05, y);
	float dia = 1.0 + diamonds * 0.9 * pow(0.5 + 0.5 * cos(y * 40.0), 8.0) * (1.0 - smoothstep(0.1, 0.6, y));
	float flick = 0.85 + 0.15 * sin(y * 31.0 - t * 63.0 + UV.x * 6.2832 * 3.0);
	vec3 c = mix(core_color.rgb, color.rgb, smoothstep(0.0, 0.45, y));
	ALBEDO = c * body * fade * dia * flick * intensity;
}
