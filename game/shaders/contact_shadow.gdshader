shader_type spatial;
// v4.8 §G6: the shadow a thing throws on the ground, for all things in one draw (ContactShadows): a dark
// core where it stands and a softer streak away from the sun. The quad lies on the terrain: every
// vertex takes the height of the terrain mesh under it (the same samples, the same two triangles).
// Unshaded, alpha blended, no depth write. Phones have no real shadows; on a computer the real ones
// stay and this grounds the foot of things (and the animals, which cast none).
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

uniform sampler2D height_tex : filter_nearest, repeat_disable;
uniform float cell = 3.0;                 // m between the terrain mesh's vertices (3 near, 6 at low)
uniform float half_size = 768.0;
uniform vec3 tint : source_color = vec3(0.02, 0.025, 0.04);
uniform vec2 away = vec2(0.0, 1.0);       // unit, from the sun
uniform float streak = 1.0;               // how far a thing's shadow falls, in its own heights
uniform float core_strength = 0.6;
uniform float streak_strength = 0.35;     // 0 under clouds
uniform float reach = 60.0;               // faded out this far from the camera

varying vec2 at;                          // from the thing's foot, in its radii
varying float strength;
varying float fall;                       // the streak's length, in its radii

float sample_h(ivec2 c) {
	ivec2 k = clamp(c * int(cell / 3.0 + 0.5), ivec2(0), ivec2(512));
	return texelFetch(height_tex, k, 0).r;
}

float ground(vec2 p) {
	vec2 f = (p + half_size) / cell;
	ivec2 i = ivec2(floor(f));
	vec2 t = f - floor(f);
	float b = sample_h(i + ivec2(1, 0));
	float c = sample_h(i + ivec2(0, 1));
	if (t.x + t.y < 1.0) {
		float a = sample_h(i);
		return a + (b - a) * t.x + (c - a) * t.y;
	}
	float d = sample_h(i + ivec2(1, 1));
	return d + (c - d) * (1.0 - t.x) + (b - d) * (1.0 - t.y);
}

void vertex() {
	// INSTANCE_CUSTOM: radius (m), strength, height in radii, unused
	vec3 foot = MODEL_MATRIX[3].xyz;
	float r = INSTANCE_CUSTOM.x;
	fall = min(INSTANCE_CUSTOM.z * streak, 5.0);
	vec2 side = vec2(-away.y, away.x);
	at = away * (VERTEX.x * (1.0 + fall * 0.5) + fall * 0.5) + side * VERTEX.z;
	vec3 p = vec3(foot.x + at.x * r, 0.0, foot.z + at.y * r);
	p.y = ground(p.xz);
	vec3 to_eye = CAMERA_POSITION_WORLD - p;
	float d = length(to_eye);
	p += to_eye / max(d, 0.01) * (0.05 + d * 0.006);     // toward the eye: never into the ground it lies on
	strength = INSTANCE_CUSTOM.y * (1.0 - smoothstep(reach * 0.7, reach, distance(foot.xz, CAMERA_POSITION_WORLD.xz)));
	VERTEX = (VIEW_MATRIX * vec4(p, 1.0)).xyz;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	float core = 1.0 - smoothstep(0.15, 1.0, length(at));
	float along = clamp(dot(at, away), 0.0, fall);
	float far = along / max(fall, 0.01);
	float cast = (1.0 - smoothstep(0.25 - 0.2 * far, 1.0, length(at - away * along))) * (1.0 - far * 0.75);
	ALBEDO = tint;
	ALPHA = clamp(max(core * core_strength, cast * streak_strength), 0.0, 1.0) * strength;
}
