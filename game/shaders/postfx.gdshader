shader_type canvas_item;
// Screen post-processing (spec v2 §3, high quality only): edge chromatic aberration,
// contrast/saturation grade, vignette and a coloured edge pulse on hits and flares.
// v4.8 §G5: the planet's grade (Lighting.GRADE): its shadows and its lights lean to two colours, and a
// soft S-curve of the brightness gives the picture depth.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float vignette = 0.38;
uniform float aberration = 0.0025;
uniform float contrast = 1.06;
uniform float saturation = 1.1;
uniform vec3 shadow_tint = vec3(1.0);
uniform vec3 light_tint = vec3(1.0);
uniform float curve = 0.0;
uniform vec4 edge_color : source_color = vec4(1.0, 0.25, 0.3, 1.0);
uniform float edge = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - 0.5;
	float r = length(c);
	vec2 off = c * smoothstep(0.35, 0.8, r) * aberration;
	vec3 col = vec3(texture(screen_tex, uv + off).r, texture(screen_tex, uv).g, texture(screen_tex, uv - off).b);
	float l = dot(col, vec3(0.2126, 0.7152, 0.0722));
	col = mix(vec3(l), col, saturation);
	col = (col - 0.5) * contrast + 0.5;
	col = max(col, vec3(0.0)) * mix(shadow_tint, light_tint, smoothstep(0.05, 0.7, l));
	// (the curve on the brightness, not per channel: that would drive strong colours to neon)
	float b = clamp(dot(col, vec3(0.2126, 0.7152, 0.0722)), 0.001, 1.0);
	col *= mix(1.0, b * (3.0 - 2.0 * b), curve);
	float v = 1.0 - smoothstep(0.32, 0.82, r);
	col *= mix(1.0 - vignette, 1.0, v);
	float e = smoothstep(0.28, 0.72, r) * edge;
	col = mix(col, edge_color.rgb, clamp(e, 0.0, 1.0) * 0.65);
	COLOR = vec4(max(col, vec3(0.0)), 1.0);
}
