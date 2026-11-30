shader_type spatial;
// Contact shadow under a city character's feet (spec v4.2 §7c): a soft dark disc on the ground
// (one under the body, one under each foot; instance color alpha = strength, lower when a foot is
// lifted). Unshaded, alpha blended, no depth write.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float darkness = 0.55;

varying float strength;

void vertex() {
	strength = COLOR.a;
}

void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float f = 1.0 - smoothstep(0.0, 1.0, r);
	ALBEDO = vec3(0.0);
	ALPHA = darkness * strength * f * f;
}
