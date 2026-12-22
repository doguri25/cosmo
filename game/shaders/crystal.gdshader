shader_type spatial;
// v4.8 §G8: crystals and prism plants (CaveLook.crystal): light held inside, not a white lamp. The heart
// of a facet seen head-on is deep and saturated, thinner toward its edges, which catch the light; each
// facet has its own tone; clouded veins run through it; the root is dark where it grows from the rock.
// ALU only, one pass, the same at both qualities. The light swells slowly (as Lighting's pulse does for
// the standard materials).
render_mode cull_back, specular_schlick_ggx;

uniform vec3 color : source_color = vec3(0.4, 0.9, 0.9);
uniform float inner = 0.55;            // light held inside
uniform float edge = 0.9;              // light on the edges
uniform float body = 0.35;             // how much of the outer light its surface gives back
uniform float root = 0.0;              // object height below which it darkens into the ground
uniform float root_len = 0.7;

varying vec3 opos;
varying vec3 onrm;
varying float phase;

void vertex() {
	opos = VERTEX;
	onrm = NORMAL;
	phase = fract(sin(dot(MODEL_MATRIX[3].xz, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	vec3 f = floor(onrm * 3.0 + 0.5);
	float facet = fract(sin(dot(f, vec3(17.13, 41.7, 9.31)) + phase * 6.0) * 4375.85);
	float cloud = 0.5 + 0.5 * sin(opos.y * 9.0 + sin(opos.x * 11.0 + opos.z * 7.0) * 1.6 + facet * 6.0);
	float up = smoothstep(0.0, 1.0, (opos.y - root) / root_len);
	float rim = 1.0 - ndv;
	rim *= rim * rim;
	float pulse = 0.88 + 0.12 * sin(TIME * 1.6 + phase * 6.2832);
	vec3 deep = mix(color, color * color, 0.6);             // saturated heart
	vec3 light = mix(color, vec3(1.0), 0.45);               // pale edges
	ALBEDO = color * body * (0.6 + 0.6 * facet) * (0.35 + 0.65 * up);
	EMISSION = (deep * inner * (0.45 + 0.55 * facet + 0.35 * cloud) * (0.35 + 0.65 * ndv) + light * rim * edge) * (0.25 + 0.75 * up) * pulse;
	ROUGHNESS = 0.18;
	SPECULAR = 0.7;
}
