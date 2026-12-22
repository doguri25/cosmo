// Plain surfaces of many materials in one mesh (FlatBatch, v4.8 P6): what a StandardMaterial3D with one
// colour and no texture gives, taken from the vertices. UV.x: the colour, 8 bits a channel (used as it
// is: this renderer does not turn a material's colours linear either). UV.y: the roughness and the metal
// (8 bits each), the glow (6 bits, sixteenths of the colour) and the slot (2 bits). Both are whole
// numbers below 2^24, so a float holds them exactly. The vertex colour, where a model has one, is its
// baked shading.
uniform vec3 cloth : source_color = vec3(1.0);   // slot 1
uniform vec3 glow : source_color = vec3(1.0);    // slot 2

varying flat vec3 v_albedo;
varying flat vec3 v_orm;   // roughness, metal, glow

void vertex() {
	float rgb = floor(UV.x + 0.5);
	float rest = floor(UV.y + 0.5);
	v_albedo = vec3(floor(rgb / 65536.0), mod(floor(rgb / 256.0), 256.0), mod(rgb, 256.0)) / 255.0;
	v_orm = vec3(mod(rest, 256.0) / 255.0, mod(floor(rest / 256.0), 256.0) / 255.0, mod(floor(rest / 65536.0), 64.0) / 16.0);
	float slot = floor(rest / 4194304.0);
	if (slot > 1.5) {
		v_albedo = glow;
	} else if (slot > 0.5) {
		v_albedo = cloth;
	}
}

void fragment() {
	ALBEDO = v_albedo * COLOR.rgb;
	ROUGHNESS = v_orm.x;
	METALLIC = v_orm.y;
	EMISSION = v_albedo * v_orm.z;
}
