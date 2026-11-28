shader_type spatial;
// v4 §5 colossi (scripts/creatures/colossus.gd): skips the planet fog and fogs itself with a
// fraction of it, so a 260 m giant still stands out over the haze 3 km away. Far away the model
// is drawn as a scaled-down copy inside the camera's far plane (same apparent size), so the
// true distance is length(VERTEX) * dist_scale. Glowing surfaces pulse in a wave up the body;
// a fresnel rim keeps the silhouette readable against dark skies.
render_mode cull_back, fog_disabled;

uniform vec4 albedo : source_color = vec4(0.35, 0.32, 0.4, 1.0);
uniform vec4 glow_color : source_color = vec4(0.55, 0.85, 1.0, 1.0);
uniform float glow = 0.0;          // 1 on glowing surfaces (pores, pits, eyes)
uniform float glow_energy = 3.2;
uniform float pulse = 0.0;         // extra brightness while singing or stepping
uniform float rim = 0.9;
uniform vec4 fog_color : source_color = vec4(0.3, 0.35, 0.45, 1.0);
uniform float fog_density = 0.003;
uniform float fog_keep = 0.22;     // share of the planet's fog density
uniform float fog_max = 0.78;      // the silhouette never fades out completely
uniform float dist_scale = 1.0;    // 1 / scale of the drawn copy

varying float vy;

void vertex() {
	vy = VERTEX.y;
}

void fragment() {
	float d = length(VERTEX) * dist_scale;
	float f = clamp(1.0 - exp(-d * fog_density * fog_keep), 0.0, fog_max);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	float wave = 0.65 + 0.35 * sin(TIME * 1.7 - vy * 0.08);
	vec3 em = glow_color.rgb * glow * glow_energy * (wave + pulse) + mix(albedo.rgb, glow_color.rgb, 0.45) * fres * rim * (1.0 - glow);
	ALBEDO = albedo.rgb * (1.0 - f);
	EMISSION = mix(em, fog_color.rgb, f);
	ROUGHNESS = 0.7;
}
