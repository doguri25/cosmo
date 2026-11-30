shader_type spatial;
// Hull light of the warp (spec v4.1 §6.2), drawn as an additive overlay over the ship (high quality):
// a charge glow along the silhouette, and the tunnel's light washing over the hull while jumping —
// bands of the two tunnel tints sliding from the nose to the tail on the faces turned to the
// tunnel walls.
render_mode unshaded, blend_add, cull_back, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 energy_color : source_color = vec4(0.35, 0.85, 1.0, 1.0);
uniform float energy = 0.0;
uniform vec4 wash_a : source_color = vec4(0.45, 0.85, 1.0, 1.0);
uniform vec4 wash_b : source_color = vec4(0.66, 0.55, 0.98, 1.0);
uniform float wash = 0.0;
uniform float scroll = 0.0;

varying vec3 wp;
varying vec3 wn;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float nv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - nv, 2.6);
	vec3 c = energy_color.rgb * rim * energy;
	vec3 n = normalize(wn);
	float side = clamp(length(n.xy), 0.0, 1.0);
	float ang = atan(n.y, n.x);
	float b1 = smoothstep(0.72, 1.0, 0.5 + 0.5 * sin(wp.z * 0.33 + scroll * 0.11));
	float b2 = smoothstep(0.8, 1.0, 0.5 + 0.5 * sin(wp.z * 0.21 - ang * 2.0 + scroll * 0.067));
	c += (wash_a.rgb * b1 + wash_b.rgb * b2) * (0.2 + 0.8 * rim) * side * wash;
	ALBEDO = c;
}
