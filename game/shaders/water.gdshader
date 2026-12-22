shader_type spatial;
render_mode blend_mix, cull_disabled, specular_schlick_ggx;
// Ocean/lake/river liquids. kind: 0 water, 1 lava, 2 methane, 3 plasma, 4 blackwater, 5 acid
// v4.8 §G9: the sea knows the ground under it (height_tex: GroundLook.height_texture): it is paler and
// clearer in the shallows, and foam runs along the shore. shore 2 (high): the depth of each pixel, one
// more read; shore 1 (low): the depth at the plane's vertices only, no read per pixel and no foam lines;
// shore 0: no ground known (a hazard's pool).

uniform vec3 liquid_color : source_color = vec3(0.05, 0.35, 0.45);
uniform vec3 emissive_color : source_color = vec3(0.0);
uniform float emission_strength = 0.4;
uniform float alpha = 0.82;
uniform int kind = 0;
uniform vec2 flow = vec2(0.0, 0.02);   // world-space flow speed (m/s scaled)
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform int shore = 0;
uniform vec3 shallow_color : source_color = vec3(0.3, 0.65, 0.65);
uniform vec3 foam_color : source_color = vec3(0.92, 0.96, 0.97);
uniform float foam = 0.0;

varying vec3 wpos;
varying float vdepth;

float bed(vec2 xz) {
	return textureLod(height_tex, (xz / 1536.0 + 0.5) * (512.0 / 513.0) + 0.5 / 513.0, 0.0).r;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vdepth = shore > 0 ? wpos.y - bed(wpos.xz) : 20.0;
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
	float a = kind == 1 ? 1.0 : clamp(alpha + fres * 0.15, 0.0, 1.0);
	float rough = kind == 1 ? 0.8 : 0.08;
	c += fres * 0.15;
	if (shore > 0) {
		float depth = shore > 1 ? wpos.y - bed(wpos.xz) : vdepth;
		float shallow = 1.0 - smoothstep(0.0, 4.5, depth + (n - 0.5) * 0.8);
		c = mix(c, shallow_color * (0.8 + n * 0.4), shallow * 0.65);
		a *= 1.0 - 0.4 * shallow * shallow;
		if (shore > 1 && foam > 0.0) {
			// a ragged edge of foam, and two thin lines that roll in and break up as they come
			float d = depth + (n - 0.5) * 0.55;
			float f = (1.0 - smoothstep(0.03, 0.26, d)) * (0.5 + 0.5 * smoothstep(0.4, 0.6, n));
			float roll = fract(d * 0.55 + TIME * 0.09 + n * 0.25);
			f = max(f, smoothstep(0.86, 0.95, roll) * (1.0 - smoothstep(0.95, 1.0, roll)) * smoothstep(0.46, 0.6, n) * (1.0 - smoothstep(0.4, 2.2, depth)) * 0.8);
			f *= foam;
			c = mix(c, foam_color, f);
			a = max(a, f * 0.9);
			rough = mix(rough, 0.7, f);
			e *= 1.0 - f;
		}
	}
	ALBEDO = c;
	EMISSION = e;
	ROUGHNESS = rough;
	METALLIC = 0.0;
	ALPHA = a;
}
