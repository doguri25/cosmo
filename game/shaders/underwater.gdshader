shader_type canvas_item;
// v4.2 §6.4: the underwater screen overlay (scripts/fx/underwater.gd). A tint in the liquid's colour
// that deepens with depth, wavering light shafts slanting down from the surface, a caustic shimmer
// near the top and a soft vignette. It only paints over the scene (no screen texture: WebGL 2).

uniform vec4 tint : source_color = vec4(0.05, 0.3, 0.4, 1.0);
uniform float strength = 0.42;   // tint opacity just under the surface
uniform float depth = 0.0;       // 0 just under .. 1 deep (darker, fewer shafts)
uniform float shafts = 0.7;      // light shaft brightness (dim at night and in dark liquids)
uniform float look_up = 0.0;     // -1 looking down .. 1 looking up (the shafts grow looking up)
uniform float sway = 0.0;        // the shafts' origin drifts with the view's yaw (radians)

void fragment() {
	vec2 uv = UV;
	float t = TIME;
	float grad = mix(0.72, 1.18, 1.0 - uv.y);
	vec3 col = tint.rgb * grad * (1.0 - depth * 0.55);
	vec2 c = vec2(0.5 + 0.18 * sin(t * 0.13) - sway * 0.25, -0.7);
	vec2 d = uv - c;
	float ang = atan(d.x, d.y);
	float rays = pow(0.5 + 0.5 * sin(ang * 23.0 + t * 0.6 + sin(t * 0.37) * 2.0), 6.0);
	rays += 0.7 * pow(0.5 + 0.5 * sin(ang * 37.0 - t * 0.45), 8.0);
	rays += 0.5 * pow(0.5 + 0.5 * sin(ang * 11.0 + t * 0.21), 4.0);
	float fall = (1.0 - smoothstep(0.0, 1.1, uv.y)) * (0.45 + 0.55 * clamp(look_up + 0.5, 0.0, 1.0));
	vec3 light = tint.rgb * 1.8 + vec3(0.1);
	col += light * rays * fall * shafts * 0.4 * (1.0 - depth * 0.8);
	float caust = sin(uv.x * 41.0 + t * 1.7 + sin(uv.y * 31.0 + t)) * sin(uv.x * 23.0 - t * 1.1 + uv.y * 9.0);
	col += light * max(caust, 0.0) * 0.05 * shafts * (1.0 - smoothstep(0.0, 0.55, uv.y)) * (0.5 + 0.5 * clamp(look_up + 0.5, 0.0, 1.0));
	float r = length(uv - 0.5);
	float vig = smoothstep(0.32, 0.85, r);
	float a = strength + depth * 0.22 + vig * 0.28 + rays * fall * shafts * 0.05;
	COLOR = vec4(col, clamp(a, 0.0, 0.9));
}
