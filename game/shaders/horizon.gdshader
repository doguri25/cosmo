shader_type spatial;
// v4.8 §G3: the land beyond the map (Horizon): one ring of mountains, mesas, dunes, ice walls ... built
// round the playable square, one draw call. It is far away, so it is its own haze: lit by the sun like
// the ground, faded into the air's colour with distance, depth and the weather's fog.
//  * COLOR rgb = the rock's own colour, a = glow (crater rims, crystal veins, a far city's windows)
//  * past the camera's far plane it would be cut off (1000 m on a phone; it stands up to 2300 m away):
//    vertices beyond `squeeze_from` are drawn in along the line of sight into the last stretch before
//    the far plane, in the same order, so the picture is the same
render_mode unshaded, fog_disabled, shadows_disabled, skip_vertex_transform;

uniform float far_plane = 1400.0;
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);      // toward the sun
uniform vec3 sun_light : source_color = vec3(1.0);
uniform vec3 sky_light : source_color = vec3(0.4);
uniform vec3 haze : source_color = vec3(0.3, 0.4, 0.5);     // the fog's colour: valleys and feet
uniform vec3 haze_high : source_color = vec3(0.5, 0.6, 0.7);  // the sky's at the horizon: peaks far off
uniform float clear_air = 0.6;                   // share of a near mountain that shows through the haze
uniform vec3 glow_color : source_color = vec3(1.0, 0.4, 0.1);
uniform float glow = 0.0;

varying vec3 lit;
varying float hazy;
varying vec3 air;
varying float shine;

const float SPAN = 1500.0;   // the ring's farthest vertex past `from`

void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 eye = p - CAMERA_POSITION_WORLD;
	float d = length(eye);
	float day = max(dot(n, sun_dir), 0.0);
	lit = COLOR.rgb * (sky_light * (0.75 + 0.25 * n.y) + sun_light * day);
	shine = COLOR.a;
	// haze: thicker with distance and low in the valleys, thinner on the peaks; brighter toward the sun
	float peak = smoothstep(70.0, 330.0, p.y);
	hazy = 1.0 - clear_air * exp(-max(d - 500.0, 0.0) * 0.00075) * mix(0.12, 1.0, peak);
	float toward = pow(max(dot(eye / d, sun_dir), 0.0), 4.0);
	air = mix(haze, haze_high, 0.25 + 0.5 * peak) + sun_light * toward * 0.12;
	float from = far_plane * 0.8;
	float d2 = d > from ? from + (d - from) / SPAN * far_plane * 0.17 : d;
	VERTEX = (VIEW_MATRIX * vec4(CAMERA_POSITION_WORLD + eye * (min(d2, far_plane * 0.97) / d), 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	ALBEDO = mix(lit, air, hazy) + glow_color * (shine * glow * (1.0 - hazy * 0.7));
}
