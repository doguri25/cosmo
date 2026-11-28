shader_type spatial;
// Planet terrain: height/slope colour bands + biome map + detail noise; slopes get rock
// detail projected triplanarly (v1 §4.4) so cliffs show grain and strata instead of the
// smeared streaks a top-down (XZ) projection leaves on steep faces.
// Compatible with the GL Compatibility renderer (WebGL 2): 5 plain texture fetches, no loops.

uniform sampler2D biome_tex : filter_nearest;
uniform sampler2D detail_noise : filter_linear_mipmap, repeat_enable;
uniform vec3 col_low : source_color = vec3(0.24, 0.42, 0.28);
uniform vec3 col_mid : source_color = vec3(0.30, 0.48, 0.32);
uniform vec3 col_high : source_color = vec3(0.55, 0.58, 0.55);
uniform vec3 col_rock : source_color = vec3(0.42, 0.42, 0.44);
uniform vec3 col_sand : source_color = vec3(0.76, 0.70, 0.52);
uniform vec3 col_zone : source_color = vec3(0.9, 0.5, 0.3);
uniform float water_level = 0.0;
uniform float world_size = 1536.0;
// tidally locked worlds (v3): colour the day side / night side along side_dir (toward the sun)
uniform vec3 day_col : source_color = vec3(0.75, 0.45, 0.25);
uniform vec3 night_col : source_color = vec3(0.88, 0.92, 0.95);
uniform vec2 side_dir = vec2(0.0, 1.0);
uniform float side_strength = 0.0;
uniform float rock_scale = 0.09;   // triplanar rock grain (1 / m)
uniform float rock_detail = 1.0;   // 0 at low quality: skip the three extra texture reads

varying vec3 wpos;
varying vec3 wnorm;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Detail noise seen from the three axes, blended by how much the surface faces each one.
float triplanar(vec3 p, vec3 w) {
	float x = texture(detail_noise, p.zy).r;
	float y = texture(detail_noise, p.xz).r;
	float z = texture(detail_noise, p.xy).r;
	return x * w.x + y * w.y + z * w.z;
}

void fragment() {
	vec2 uv = wpos.xz / world_size + 0.5;
	float b = floor(texture(biome_tex, uv).r * 255.0 + 0.5);
	float n1 = texture(detail_noise, wpos.xz * 0.045).r;
	float n2 = texture(detail_noise, wpos.xz * 0.006).r;
	float h = wpos.y - water_level;
	float slope = 1.0 - wnorm.y;

	// triplanar rock: weights sharpened so each face mostly takes one projection
	vec3 tw = pow(abs(wnorm), vec3(4.0));
	tw /= max(tw.x + tw.y + tw.z, 1e-4);
	float rn = rock_detail > 0.5 ? triplanar(wpos * rock_scale, tw) : n1;
	// strata: horizontal layers that wobble with the grain
	float strata = 0.5 + 0.5 * sin(wpos.y * 1.35 + rn * 6.0);
	float rock_w = smoothstep(0.28, 0.46, slope + (n1 - 0.5) * 0.12);
	float steep = smoothstep(0.18, 0.5, slope);    // where the top-down noise would smear

	vec3 c = mix(col_low, col_mid, smoothstep(2.0, 18.0, h + (n2 - 0.5) * 10.0));
	c = mix(c, col_high, smoothstep(24.0, 55.0, h + (n2 - 0.5) * 14.0));
	// shore sand
	c = mix(col_sand, c, smoothstep(0.6, 2.4, h + (n1 - 0.5) * 1.2));
	// cliffs
	vec3 rock = col_rock * (0.7 + rn * 0.5) * (0.86 + 0.2 * strata);
	c = mix(c, rock, rock_w);
	float dn = mix(n1, rn, steep);                 // fine detail: planar on flats, triplanar on slopes
	if (side_strength > 0.0) {
		float side = dot(wpos.xz, normalize(side_dir)) / (world_size * 0.42);
		c = mix(c, day_col * (0.85 + dn * 0.3), smoothstep(0.15, 0.9, side) * side_strength);
		c = mix(c, night_col * (0.9 + dn * 0.15), smoothstep(0.15, 0.9, -side) * side_strength);
	}
	// biome accents
	if (b > 6.5 && b < 7.5) { c *= vec3(0.72, 0.66, 0.64); }                 // crater
	if (b > 8.5 && b < 9.5) { c = mix(c, vec3(0.42, 0.44, 0.47), 0.3 + 0.2 * step(0.6, n1)); }  // landing pad / city
	if (b > 9.5 && b < 10.5) { c = mix(c, col_zone, 0.28 + 0.12 * n1); }      // hazard zone tint
	// tidally locked worlds (baked bands): cracked, scorched desert by day, glazed ice by night
	if (b > 10.5 && b < 11.5) { c = mix(c, day_col * (0.55 + 0.35 * step(0.45, n1)), 0.35); }
	if (b > 11.5 && b < 12.5) { c = mix(c, night_col * (1.0 + 0.12 * n2), 0.45); }
	if (b > 3.5 && b < 4.5) { c = mix(c, col_sand * 0.7, 0.5); }               // river bed

	ALBEDO = c * (0.82 + dn * 0.32);
	ROUGHNESS = 0.92;
	SPECULAR = 0.2;
}
