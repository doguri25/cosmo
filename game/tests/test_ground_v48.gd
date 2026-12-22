extends "res://tests/test_case.gd"
## v4.8 §G1: the ground is not one flat colour: large patches of two other ground colours, soft biome
## borders (a blurred map instead of hard cells), a lush low ground and pale heights, a wider wet shore and
## a tinted sea bed — at both qualities, and on phones for no more texture reads than one over v4.7.1.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const SHADER := "res://shaders/terrain.gdshader"

func _world(id: String, q: String = "high", region: String = "main") -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, region)
	return w

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame
	GameState.quality = "high"
	GameState.reset()

func _maps() -> Array:
	var out := []
	for pid in Planets.ORDER:
		for rid in Regions.ids(pid):
			out.append(pid if rid == "main" else "%s__%s" % [pid, rid])
	return out

## The biome weights the shader reads at a point: river, landing, beach, high, crater, zone, day, night.
func _weights(img: Image, x: float, z: float) -> Dictionary:
	var c := img.get_pixel(clampi(roundi((x + HeightField.HALF) / 6.0), 0, 256), clampi(roundi((z + HeightField.HALF) / 6.0), 0, 256))
	var out := {}
	var names := [["river", "landing"], ["beach", "high"], ["crater", "zone"], ["day", "night"]]
	for i in 4:
		var v: float = c[i] * 2.0 - 1.0
		out[names[i][0]] = maxf(v, 0.0)
		out[names[i][1]] = maxf(-v, 0.0)
	return out

func test_every_map_has_its_soft_biome_map() -> void:
	var biomes := {"river": 4, "landing": 9, "beach": 1, "high": 6, "crater": 7, "zone": 10, "day": 11, "night": 12}
	for id in _maps():
		var t := GroundLook.blend_texture(id)
		assert_true(t != null and t.get_width() == 257 and t.get_height() == 257, id + ": one weight per 6 m")
		if t == null:
			continue
		var img := t.get_image()
		if img.is_compressed():
			img.decompress()
		var raw := FileAccess.get_file_as_bytes("res://assets/terrain/%s_biome.bin" % id)
		var checked := 0
		var bad := 0
		for gz in range(4, 508, 14):   # where a biome fills the 15 m round a point, its weight is 1 and the others 0
			for gx in range(4, 508, 14):
				var b := raw[gz * 513 + gx]
				var pure := true
				for dz in range(-3, 4):
					for dx in range(-3, 4):
						if raw[(gz + dz) * 513 + gx + dx] != b:
							pure = false
				if not pure:
					continue
				checked += 1
				var w := _weights(img, gx * 3.0 - 768.0, gz * 3.0 - 768.0)
				for k in w:
					if absf(w[k] - (1.0 if biomes[k] == b else 0.0)) > 0.06:
						bad += 1
		assert_true(checked > 100, "%s: points checked (%d)" % [id, checked])
		assert_eq(bad, 0, id + ": the soft map says what the biome map says")

func test_ground_uniforms_on_every_planet() -> void:
	var looks := {}
	for id in Planets.ORDER:
		var p: Dictionary = Planets.get_planet(id)
		var g: Dictionary = p["ground"]
		for q in ["high", "low"]:
			var m := ShaderMaterial.new()
			m.shader = load(SHADER)
			GroundLook.apply(m, p, q)
			var a: Color = m.get_shader_parameter("patch_a")
			var b: Color = m.get_shader_parameter("patch_b")
			var amount: float = m.get_shader_parameter("patch_amount")
			assert_true(amount >= 0.4 and amount <= 1.0, "%s %s: patches show (%.2f)" % [id, q, amount])
			var base := Color(g["low"]).lerp(Color(g["mid"]), 0.5)
			assert_true(_apart(a, base) > 0.05, "%s: patch a differs from the ground (%.3f)" % [id, _apart(a, base)])
			assert_true(_apart(b, base) > 0.05, "%s: patch b differs from the ground (%.3f)" % [id, _apart(b, base)])
			assert_true(_apart(a, b) > 0.1, "%s: the two patches differ (%.3f)" % [id, _apart(a, b)])
			assert_true(m.get_shader_parameter("sea_col") is Color, id + ": the sea bed's tint")
			looks["%s%s" % [a, b]] = true
	assert_eq(looks.size(), Planets.ORDER.size(), "each planet has its own patches")
	var py: ShaderMaterial = ShaderMaterial.new()
	py.shader = load(SHADER)
	GroundLook.apply(py, Planets.get_planet("pyro"), "high")
	assert_eq(float(py.get_shader_parameter("bed_tint")), 0.0, "no blue bed under a lava sea")

func _apart(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()

func test_world_uses_the_soft_map() -> void:
	for q in ["high", "low"]:
		var w = await _world("aether", q, "tidal")
		assert_eq(w.terrain_mat.get_shader_parameter("blend_tex"), GroundLook.blend_texture("aether__tidal"), q + ": this map's soft borders")
		await _free(w)

func test_shader_reads_at_low_quality() -> void:
	# v4.7.1 read five textures a pixel at low (3 noise, biome, material); v4.8 may read one more
	var code: String = load(SHADER).code
	var frag := code.substr(code.find("void fragment()"))
	var hq := frag.find("if (hq) {")
	var low := frag.find("} else {\n\t\t// one sample")
	assert_true(hq > 0 and low > hq, "the two quality paths")
	var reads := frag.substr(0, hq).count("texture(") + frag.substr(low).count("texture(")
	assert_true(reads <= 6, "low: at most one read over v4.7.1's five (%d)" % reads)
	assert_false(code.contains("biome_tex"), "the hard-edged biome cells are not read any more")
	assert_false(frag.contains("if (b >"), "no branch per biome")

func test_soft_maps_ship_with_their_planet() -> void:
	var files: Dictionary = load("res://tools/pack_rules.gd").build()["files"]
	for id in Planets.ORDER:
		for r in Regions.ids(id):
			assert_eq(files.get("assets/terrain/%s_blend.png" % Regions.stem(id, r), "core"), "planet." + id, "%s %s: not in the first download" % [id, r])
