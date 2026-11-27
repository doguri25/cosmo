shader_type spatial;
// Additive light column (spec v2 §3): soft vertical fade, silhouette-edge fade so the
// open cylinder reads as a volume, distance fade, and drifting dust motes (off on low).
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec3 beam_color : source_color = vec3(0.5, 0.9, 1.0);
uniform float intensity = 1.0;
uniform float height = 10.0;
uniform float fade_top = 0.6;
uniform float fade_bottom = 0.1;
uniform float dust_amount = 1.0;
uniform float max_dist = 400.0;

varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	float h = clamp(local_pos.y / height + 0.5, 0.0, 1.0);
	float vert = smoothstep(0.0, fade_bottom, h) * (1.0 - smoothstep(1.0 - fade_top, 1.0, h));
	float edge = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 1.6);
	float d = length(VERTEX);
	float dist_fade = (1.0 - smoothstep(max_dist * 0.6, max_dist, d)) * smoothstep(1.5, 7.0, d);
	float shimmer = 0.85 + 0.15 * sin(TIME * 1.7 + local_pos.y * 0.25);
	float glow = vert * edge * shimmer * 0.4;
	float dust = 0.0;
	if (dust_amount > 0.0) {
		vec2 duv = vec2(atan(local_pos.x, local_pos.z) * 2.5, local_pos.y * 0.6 - TIME * 0.45) * 3.0;
		vec2 cell = floor(duv);
		vec2 jitter = vec2(hash12(cell + 3.1), hash12(cell + 7.7)) - 0.5;
		float r = hash12(cell);
		float mote = step(0.82, r) * (1.0 - smoothstep(0.0, 0.22, length(fract(duv) - 0.5 - jitter * 0.5)));
		dust = mote * dust_amount * vert * (0.5 + 0.5 * sin(TIME * 2.6 + r * 40.0));
	}
	ALBEDO = beam_color * (glow + dust * 0.9) * intensity * dist_fade;
}
