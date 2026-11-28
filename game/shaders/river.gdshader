shader_type spatial;
render_mode blend_mix, cull_disabled;
// Flowing river ribbon. UV.x across (0..1), UV.y = metres along the river / 10.
// kind: 0 water, 1 lava, 2 methane, 3 plasma, 4 blackwater, 5 acid

uniform vec3 liquid_color : source_color = vec3(0.1, 0.4, 0.5);
uniform vec3 emissive_color : source_color = vec3(0.0);
uniform float emission_strength = 0.3;
uniform float speed = 0.6;           // negative while a tidal surge reverses the flow
uniform int kind = 0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

void fragment() {
	vec2 uv = vec2(UV.x * 0.6, UV.y - TIME * speed);
	float n = texture(noise_tex, uv * vec2(1.0, 0.6)).r * 0.65 + texture(noise_tex, uv * 2.3 + vec2(0.3, -TIME * speed * 0.6)).r * 0.35;
	float edge = smoothstep(0.0, 0.12, UV.x) * (1.0 - smoothstep(0.88, 1.0, UV.x));
	vec3 c = liquid_color * (0.7 + n * 0.6);
	vec3 e = emissive_color * emission_strength;
	float streak = smoothstep(0.62, 0.78, n);
	if (kind == 1) {
		c = mix(vec3(0.07, 0.02, 0.01), liquid_color * 1.3, smoothstep(0.45, 0.7, n));
		e = liquid_color * (0.6 + smoothstep(0.45, 0.75, n) * 3.0);
	} else if (kind == 3) {
		e = emissive_color * (1.4 + sin(TIME * 4.0 + UV.y * 8.0) * 0.6) * (0.6 + n);
	} else if (kind == 4) {
		c = vec3(0.06, 0.04, 0.02) + vec3(0.12, 0.08, 0.03) * n;
		e = vec3(0.35, 0.45, 0.12) * smoothstep(0.86, 0.92, n);
	} else if (kind == 5) {
		// sulphuric acid: sickly yellow-green with frothy foam streaks and a faint glow
		c = mix(liquid_color * 0.75, vec3(0.93, 0.97, 0.62), smoothstep(0.68, 0.8, n));
		e = emissive_color * emission_strength * (0.5 + n * 0.8);
	} else {
		c += vec3(streak * 0.25);
	}
	ALBEDO = c;
	EMISSION = e;
	ROUGHNESS = kind == 1 ? 0.85 : 0.1;
	ALPHA = (kind == 1 ? 1.0 : 0.88) * mix(0.55, 1.0, edge);
}
