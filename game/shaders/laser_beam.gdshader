shader_type spatial;
// Laser beam layer (spec v3.2 §4.2). Laser: a unit quad whose local Y runs from the emitter
// (top, UV.y = 0) to the impact point; the vertex stage turns it about that axis to face the
// camera, so the beam reads as a solid line even when seen almost end-on. core = 1 draws the
// hot centre line, core = 0 the soft outer glow; both carry energy flowing toward the target
// and a width pulse. With segments > 0 the same shader draws the scanner cone (spec §4.4) on a
// cone mesh: cyan bands sweeping outward like the reticle's segments.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 beam_color : source_color = vec4(0.96, 0.25, 0.37, 1.0);
uniform vec4 core_color : source_color = vec4(1.0, 0.92, 0.95, 1.0);
uniform float intensity = 1.0;
uniform float core = 0.0;
uniform float width = 0.3;        // metres across (laser)
uniform float beam_len = 10.0;    // metres: the pattern keeps its spacing at any length
uniform float flow_speed = 26.0;  // m/s toward the target
uniform float pulse = 0.18;       // width pulse amount
uniform float pulse_rate = 24.0;
uniform float edge_power = 1.6;   // softness across the width
uniform float segments = 0.0;     // scanner cone: bands per metre (0 = laser)

void vertex() {
	if (segments <= 0.0) {
		vec3 axis_pt = (MODEL_MATRIX * vec4(0.0, VERTEX.y, 0.0, 1.0)).xyz;
		vec3 axis = normalize((MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		vec3 to_cam = INV_VIEW_MATRIX[3].xyz - axis_pt;
		vec3 side = cross(axis, to_cam);
		side = length(side) > 1e-5 ? normalize(side) : normalize((MODEL_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz);
		float w = width * (1.0 + pulse * sin(TIME * pulse_rate - UV.y * beam_len * 0.9));
		vec3 world_pos = axis_pt + side * sign(VERTEX.x) * w * 0.5;
		VERTEX = (inverse(MODEL_MATRIX) * vec4(world_pos, 1.0)).xyz;
	}
}

void fragment() {
	float d = UV.y * beam_len;
	if (segments > 0.0) {
		// scanner cone: thin bright bands moving out along the cone, brighter silhouette
		float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
		float band = fract(d * segments - TIME * 1.6);
		band = smoothstep(0.82, 0.95, band) * (1.0 - smoothstep(0.95, 1.0, band));
		float rim = pow(1.0 - facing, 2.0);
		float far_fade = 1.0 - smoothstep(beam_len * 0.75, beam_len, d);
		ALBEDO = beam_color.rgb * (0.025 + band * 0.32 + rim * 0.12) * intensity * far_fade;
	} else {
		float tail = smoothstep(0.0, 0.3, d) * (1.0 - smoothstep(beam_len - 0.2, beam_len, d));
		float across = pow(1.0 - abs(UV.x * 2.0 - 1.0), edge_power);
		float x = d - TIME * flow_speed;
		float flow = 0.5 + 0.5 * sin(x * 1.7);
		float flow2 = 0.5 + 0.5 * sin(x * 4.3 + 1.9 + sin(x * 0.6) * 2.0);
		float energy = 0.62 + 0.38 * flow * (0.55 + 0.45 * flow2);
		vec3 col;
		if (core > 0.5) {
			col = mix(beam_color.rgb * 1.6, core_color.rgb * 2.2, smoothstep(0.3, 0.9, across)) * across;
		} else {
			col = beam_color.rgb * across * 0.7;
		}
		ALBEDO = col * energy * tail * intensity;
	}
}
