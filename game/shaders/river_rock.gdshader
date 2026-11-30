shader_type spatial;
render_mode cull_back, diffuse_burley;
// v4.1 water-worn bank stones (river_rock_a/b/c.glb, RiverSystem bank dressing).
// Vertex colour (baked in gen_v41_water.py): r = wet lower part, g = moss band, b = cavity shade.

uniform vec3 rock_color : source_color = vec3(0.45, 0.45, 0.47);
uniform vec3 moss_color : source_color = vec3(0.22, 0.32, 0.12);
uniform float moss_amount = 1.0;     // 0 by hot and toxic rivers
uniform float wet_amount = 1.0;
uniform sampler2D grain_tex : filter_linear_mipmap, repeat_enable;   // water_foam.png: speckle and patches

varying vec3 wpos;
varying vec3 wnrm;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 an = abs(wnrm);
	vec2 uv = an.y > 0.6 ? wpos.xz : (an.x > an.z ? wpos.zy : wpos.xy);
	float speck = texture(grain_tex, uv * 0.45).b;
	float patch = texture(grain_tex, uv * 0.13).a;
	float grain = speck * 0.35 + patch * 0.65;
	vec3 c = rock_color * (0.78 + 0.4 * grain) * COLOR.b;
	float moss = smoothstep(0.3, 0.62, COLOR.g * moss_amount + (patch - 0.55) * 0.45);
	c = mix(c, moss_color * (0.65 + 0.55 * grain), moss);
	float wet = COLOR.r * wet_amount * (1.0 - moss * 0.6);
	c *= mix(1.0, 0.52, wet);
	ALBEDO = c;
	ROUGHNESS = mix(mix(0.82, 0.95, moss), 0.22, wet);
	SPECULAR = mix(0.35, 0.6, wet);
}
