shader_type spatial;
// Engine trails (spec v4.1 §6.2): a ribbon along the node's +Z (UV.y 0 at the nozzle .. 1 at the
// end, UV.x across) turned to face the camera around its own axis, tapering and fading out, with
// a ripple running down its length and flickering energy knots.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, skip_vertex_transform;

uniform vec4 color : source_color = vec4(0.45, 0.85, 1.0, 1.0);
uniform vec4 color2 : source_color = vec4(0.6, 0.45, 1.0, 1.0);
uniform float width = 0.7;
uniform float intensity = 1.0;
uniform float t = 0.0;
uniform float wave = 0.0;

void vertex() {
	vec3 c = (MODELVIEW_MATRIX * vec4(0.0, 0.0, VERTEX.z, 1.0)).xyz;
	vec3 axis = normalize((MODELVIEW_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
	vec3 side = normalize(cross(axis, normalize(c)));
	float taper = mix(1.0, 0.2, UV.y);
	c += side * ((UV.x - 0.5) * 2.0 * width * taper + sin(UV.y * 9.0 - t * 14.0) * wave * UV.y);
	VERTEX = c;
	NORMAL = normalize(cross(side, axis));
}

void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float core = exp(-x * x * 10.0) + exp(-x * x * 2.0) * 0.35;
	float along = pow(1.0 - UV.y, 1.6) * smoothstep(0.0, 0.02, UV.y);
	float knots = 0.75 + 0.25 * sin(UV.y * 70.0 - t * 90.0);
	ALBEDO = mix(color.rgb, color2.rgb, UV.y) * core * along * knots * intensity;
}
