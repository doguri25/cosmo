shader_type spatial;
// Jump shockwave (spec v4.1 §6.2): an expanding ring of light on a flat quad (UV 0..1), its edge
// broken up by noise around the circle, a faint fill inside and a thin echo ring.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(0.6, 0.9, 1.0, 1.0);
uniform vec4 color2 : source_color = vec4(0.75, 0.55, 1.0, 1.0);
uniform float radius = 0.5;     // 0..1 of the quad's half size
uniform float width = 0.08;
uniform float intensity = 1.0;
uniform float seed = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	vec2 dir = p / max(r, 1e-4);
	float n = vnoise(dir * 3.0 + vec2(seed, radius * 4.0)) * 0.6 + vnoise(dir * 9.0 + vec2(radius * 7.0, seed)) * 0.4;
	float w = width * (0.55 + 0.9 * n);
	float ring = smoothstep(radius - w, radius, r) * (1.0 - smoothstep(radius, radius + w * 0.3, r));
	float echo = smoothstep(radius * 0.8 - w * 0.3, radius * 0.8, r) * (1.0 - smoothstep(radius * 0.8, radius * 0.8 + w * 0.15, r));
	float fill = (1.0 - smoothstep(0.0, radius, r)) * 0.1;
	vec3 c = mix(color.rgb, color2.rgb, n);
	ALBEDO = c * (ring * (0.6 + 0.8 * n) + echo * 0.35 + fill) * intensity * (1.0 - smoothstep(0.9, 1.0, r));
}
