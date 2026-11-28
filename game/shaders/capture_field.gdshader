shader_type spatial;
// Capture field (spec v3.2 §4.3): a cyan hexagon-grid sphere around the target. The script
// shrinks it as capture_progress rises; here the grid lines brighten, cells light up one by one
// and a scan band climbs the sphere. Rose and flickering while the target resists.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 field_color : source_color = vec4(0.22, 0.88, 0.97, 1.0);
uniform float progress = 0.0;
uniform float intensity = 1.0;
uniform float cells = 12.0;
uniform float unstable = 0.0;     // 1 while the target resists: flicker, no lit cells

const vec2 HEX = vec2(1.0, 1.7320508);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// xy: offset from the nearest hexagon centre, zw: that cell's id
vec4 hex_cell(vec2 p) {
	vec4 hc = floor(vec4(p, p - vec2(0.5, 1.0)) / HEX.xyxy) + 0.5;
	vec4 h = vec4(p - hc.xy * HEX, p - (hc.zw + 0.5) * HEX);
	return dot(h.xy, h.xy) < dot(h.zw, h.zw) ? vec4(h.xy, hc.xy) : vec4(h.zw, hc.zw + 0.5);
}

void fragment() {
	vec2 p = vec2(UV.x * cells * 2.0, UV.y * cells * 1.15);
	vec4 h = hex_cell(p);
	vec2 a = abs(h.xy);
	float edge_d = max(dot(a, HEX * 0.5), a.x);      // 0.5 on the cell border
	float line = smoothstep(0.40, 0.49, edge_d);
	float lit = step(hash(h.zw), progress) * (1.0 - unstable);
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float rim = pow(1.0 - facing, 2.2);
	float band = 1.0 - smoothstep(0.0, 0.05, abs(fract(UV.y - TIME * 0.45) - 0.5));
	float flick = mix(1.0, 0.55 + 0.45 * step(0.5, fract(TIME * 9.0 + hash(h.zw) * 3.0)), unstable);
	float k = line * (0.2 + 0.55 * progress) + lit * 0.09 + rim * 0.4 + band * line * 0.5;
	k *= 0.88 + 0.12 * sin(TIME * 7.0);
	ALBEDO = field_color.rgb * k * flick * intensity;
}
