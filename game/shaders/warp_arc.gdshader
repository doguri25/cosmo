shader_type spatial;
// Additive energy strokes of the warp (spec v4.1 §6.2): electric arcs crawling over the hull,
// built every frame as camera-facing strips (UV.x across the stroke). The vertex colour carries the
// tint, its alpha the stroke's brightness (flicker and fade).
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float intensity = 1.0;

void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float core = exp(-x * x * 7.0);
	float halo = exp(-x * x * 2.0) * 0.8;
	vec3 hot = mix(COLOR.rgb, vec3(1.0), core * 0.7);   // white-hot centre, tinted fringe
	ALBEDO = hot * (core * 5.0 + halo) * COLOR.a * intensity;
}
