#version 300 es
// Loading-screen nebula (WebGL2): domain-warped fbm clouds in the UI palette,
// a twinkling star field, and a core glow that brightens with download progress.
precision highp float;

uniform vec2 u_res;
uniform float u_time;
uniform float u_progress;
out vec4 o_color;

const vec3 BG = vec3(0.043, 0.059, 0.102);        // #0B0F1A
const vec3 PRIMARY = vec3(0.220, 0.878, 0.973);   // #38E0F8
const vec3 VIOLET = vec3(0.655, 0.545, 0.980);    // #A78BFA
const vec3 ACCENT = vec3(0.957, 0.247, 0.369);    // #F43F5E

float hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 r = mat2(0.8, 0.6, -0.6, 0.8);
	for (int i = 0; i < 5; i++) {
		v += a * noise(p);
		p = r * p * 2.02;
		a *= 0.5;
	}
	return v;
}

void main() {
	vec2 uv = (gl_FragCoord.xy - 0.5 * u_res) / u_res.y;
	float t = u_time * 0.035;
	vec2 q = vec2(fbm(uv * 1.6 + vec2(0.0, t)), fbm(uv * 1.6 + vec2(5.2, -t)));
	float n = fbm(uv * 1.3 + 1.8 * q + vec2(t * 0.6, 0.0));
	vec3 col = BG;
	col += PRIMARY * smoothstep(0.45, 0.95, n) * 0.38;
	col += VIOLET * smoothstep(0.35, 0.85, q.x) * 0.22;
	col += ACCENT * smoothstep(0.62, 1.0, q.y * n * 1.6) * 0.30;
	// stars: one jittered, soft round point per cell (sized to the screen, not to pixels)
	vec2 g = uv * 70.0;
	vec2 id = floor(g);
	float h = hash(id);
	vec2 jitter = vec2(hash(id + 1.3), hash(id + 7.1)) - 0.5;
	float d = length(fract(g) - 0.5 - jitter * 0.6);
	float star = step(0.975, h) * (1.0 - smoothstep(0.0, 0.16, d)) * (0.55 + 0.45 * sin(u_time * 2.0 + h * 90.0));
	col += vec3(0.9, 0.95, 1.0) * star;
	// core glow grows with progress
	float r = length(uv - vec2(0.0, -0.12));
	col += mix(PRIMARY, ACCENT, u_progress) * exp(-r * 4.0) * (0.12 + 0.35 * u_progress);
	// vignette
	col *= 1.0 - 0.55 * smoothstep(0.35, 1.1, length(uv));
	o_color = vec4(col, 1.0);
}
