shader_type spatial;
// The jobs above the market's people (v4.8 M2, CrowdJobs): a dark plate with a word from the baked
// picture, turned to the camera. INSTANCE_CUSTOM: tile, plate width (px of the tile), how far it grows,
// and how much nearer than it is it counts for what hides it (m).
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D words : filter_linear_mipmap, repeat_disable;
uniform vec2 tile = vec2(256.0, 48.0);
uniform vec2 sheet = vec2(1024.0, 480.0);   // the picture as painted: phones get it at half this size
uniform int cols = 4;
uniform float metre = 0.00625;      // of a pixel, 5 m away
uniform float clear_to = 10.0;
uniform float gone_from = 13.0;
uniform vec3 ink : source_color = vec3(1.0, 0.953, 0.78);
uniform vec3 plate : source_color = vec3(0.05, 0.08, 0.14);

varying flat vec2 origin;   // the tile's corner (px)
varying flat float wide;    // the plate (px)
varying flat float keep;

void vertex() {
	vec3 at = MODEL_MATRIX[3].xyz;
	float d = distance(at, INV_VIEW_MATRIX[3].xyz);
	float s = metre * clamp(d / 5.0, 0.2, INSTANCE_CUSTOM.z);
	int j = int(INSTANCE_CUSTOM.x + 0.5);
	origin = vec2(float(j % cols), float(j / cols)) * tile;
	wide = INSTANCE_CUSTOM.y;
	keep = 1.0 - smoothstep(clear_to, gone_from, d);
	VERTEX.xy *= vec2(wide, tile.y) * s * step(0.001, keep);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION = PROJECTION_MATRIX * v;
	vec4 near_by = PROJECTION_MATRIX * vec4(v.xyz * max(1.0 - INSTANCE_CUSTOM.w / max(d, 0.001), 0.05), 1.0);
	POSITION.z = near_by.z / near_by.w * POSITION.w;
}

void fragment() {
	vec2 px = UV * vec2(wide, tile.y);
	float r = tile.y * 0.5;
	float out_by = length(px - vec2(clamp(px.x, r, wide - r), r)) - r;
	float body = clamp(0.5 - out_by / max(fwidth(px.y), 0.001), 0.0, 1.0);
	vec2 at = origin + vec2(tile.x * 0.5 + px.x - wide * 0.5, px.y);
	float word = texture(words, at / sheet).r;
	ALBEDO = mix(plate, ink, word);
	ALPHA = keep * body * mix(0.72, 1.0, word);
}
