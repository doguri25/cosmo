shader_type spatial;
// Fresnel rim glow added as a next_pass on creature materials (spec v2 §3): keeps
// silhouettes readable in dark caves and storms. Fades out with distance so it does
// not give creatures away through thick fog.
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec3 rim_color : source_color = vec3(0.4, 1.0, 0.9);
uniform float rim_power = 2.8;
uniform float rim_strength = 0.8;
uniform float fade_near = 45.0;
uniform float fade_far = 95.0;

void fragment() {
	float f = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), rim_power);
	float d = length(VERTEX);
	f *= 1.0 - smoothstep(fade_near, fade_far, d);
	ALBEDO = rim_color * f * rim_strength;
}
