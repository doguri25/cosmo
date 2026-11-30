shader_type spatial;
render_mode cull_disabled, diffuse_burley;
// v4.1 reed and cattail clumps on the river banks (reeds.glb, RiverSystem bank dressing).
// Vertex colour r = sway weight (0 at the root, 1 at the tip). Cards are alpha-cut from reed_atlas.png;
// the cattail heads (is_head) are plain geometry.

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 tint : source_color = vec3(0.45, 0.6, 0.3);
uniform vec3 head_color : source_color = vec3(0.36, 0.22, 0.12);
uniform bool is_head = false;
uniform float wind = 1.0;

void vertex() {
	vec2 o = MODEL_MATRIX[3].xz;                 // each clump sways on its own phase
	float ph = dot(o, vec2(0.37, 0.53));
	float t = TIME * wind;
	float w = COLOR.r * wind;
	VERTEX.x += (sin(t * 1.7 + ph) + 0.35 * sin(t * 4.1 + ph * 2.3)) * 0.1 * w;
	VERTEX.z += cos(t * 1.3 + ph * 1.1) * 0.06 * w;
}

void fragment() {
	vec4 a = is_head ? vec4(head_color, 1.0) : texture(atlas, UV);
	vec3 c = is_head ? head_color : a.rgb * tint * 1.3;
	ALBEDO = c * mix(0.6, 1.0, COLOR.r);         // darker, wetter roots
	ALPHA = a.a;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	// foliage-style soft normals: lean toward up so thin cards light evenly
	NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, 0.55));
	ROUGHNESS = 0.75;
	SPECULAR = 0.25;
}
