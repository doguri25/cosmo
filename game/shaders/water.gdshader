shader_type spatial;
render_mode blend_mix, cull_disabled, specular_schlick_ggx;
// Ocean/lake/river liquids. kind: 0 water, 1 lava, 2 methane, 3 plasma, 4 blackwater, 5 acid

uniform vec3 liquid_color : source_color = vec3(0.05, 0.35, 0.45);
uniform vec3 emissive_color : source_color = vec3(0.0);
uniform float emission_strength = 0.4;
uniform float alpha = 0.82;
uniform int kind = 0;
uniform vec2 flow = vec2(0.0, 0.02);   // world-space flow speed (m/s scaled)
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME;
	float wave = sin(wpos.x * 0.15 + t * 1.2) * 0.08 + cos(wpos.z * 0.12 + t * 0.9) * 0.08;
	if (kind == 1) { wave *= 0.4; }
	VERTEX.y += wave;
}

void fragment() {
	vec2 uv1 = wpos.xz * 0.035 + flow * TIME;
	vec2 uv2 = wpos.xz * 0.06 - flow.yx * TIME * 0.7;
	float n = texture(noise_tex, uv1).r * 0.6 + texture(noise_tex, uv2).r * 0.4;
	vec3 c = liquid_color * (0.75 + n * 0.5);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	vec3 e = emissive_color * emission_strength;
	if (kind == 1) {            // lava: bright cracks
		float crack = smoothstep(0.55, 0.75, n);
		c = mix(vec3(0.08, 0.02, 0.01), liquid_color, crack);
		e = liquid_color * (0.4 + crack * 2.6);
	} else if (kind == 3) {     // plasma: pulsing
		e = emissive_color * (1.2 + 0.8 * sin(TIME * 3.0 + n * 6.0));
	} else if (kind == 4) {     // blackwater with bubbles
		c = vec3(0.05, 0.035, 0.02) + liquid_color * n * 0.15;
		e += vec3(0.25, 0.35, 0.1) * smoothstep(0.82, 0.9, n);
	}
	ALBEDO = c + fres * 0.15;
	EMISSION = e;
	ROUGHNESS = kind == 1 ? 0.8 : 0.08;
	METALLIC = 0.0;
	ALPHA = kind == 1 ? 1.0 : clamp(alpha + fres * 0.15, 0.0, 1.0);
}
