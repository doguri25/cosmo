extends "res://tests/test_case.gd"
## v4.2 §6.1: the creature archetypes are detailed organic models (tools/blender/creature_kit.py) —
## 3-8k triangles, a baked VRAM-compressed atlas (albedo + normal), vertex ambient occlusion and a
## light far model — and keep everything the game drives: node names and pivots, the tint rule, the
## wing / leg / head / pulse animation.

const Species = preload("res://data/species.gd")
const DIR := "res://assets/models/creatures/creature_%s%s.glb"
const COLOSSI := ["horizon_strider", "tide_chorister", "eye_cluster"]   # their own models (colossus.gd)
const NEAR_MIN := 2500
const NEAR_MAX := 8000
const FAR_MAX := 1500

## Animated nodes and their v4.1 pivots (Godot space, metres): the rebuilt models keep them close.
const PIVOTS := {
	"beetle": {"Head": Vector3(0, 0.65, 1.25)},
	"mantis": {"Head": Vector3(0, 1.75, 0.85)},
	"drake": {"Head": Vector3(0, 0.35, 1.2), "Wing_L": Vector3(-0.4, 0.25, 0.1), "Wing_R": Vector3(0.4, 0.25, 0.1)},
	"manta": {"Wing_L": Vector3(-0.45, 0, 0), "Wing_R": Vector3(0.45, 0, 0)},
	"leviathan": {"Leg_0": Vector3(0.42, 2.56, 1.2), "Leg_5": Vector3(-0.42, 2.56, -1.3)},
	"eye_flower": {"Head": Vector3(0, 2.0, 0)},
	"flesh_tree": {"Pulse": Vector3(0, 3.3, 0)},
	"sentinel": {"Head": Vector3(0, 2.28, 0)},
	"lantern_crab": {"Leg_0": Vector3(0.62, 0.34, 0.25), "Leg_5": Vector3(-0.62, 0.34, -0.28)},
	"spire_kelp": {"Pulse": Vector3(0, 1.6, 0)},
	"reef_lancer": {"Head": Vector3(0, 0.52, 0.55), "Leg_0": Vector3(0.2, 0.42, 0.25), "Leg_3": Vector3(-0.2, 0.42, -0.55)},
	"shard_kite": {"Wing_L": Vector3(0.08, 0.04, 0.15), "Wing_R": Vector3(-0.08, 0.04, 0.15)},
	"stilt_hunter": {"Head": Vector3(0, 1.87, 0.33), "Leg_0": Vector3(0.22, 1.77, 0.1), "Leg_3": Vector3(-0.22, 1.77, -0.35)},
	"dusk_lamp": {"Pulse": Vector3(-0.01, 1.31, -0.03)},
	"ground_maw": {"Pulse": Vector3(0, 0.3, 0)},
	"veil_walker": {"Leg_0": Vector3(0, 2.45, 0.3), "Leg_2": Vector3(-0.26, 2.45, -0.15)},
	"sanctum_hound": {"Head": Vector3(0, 0.86, 0.62), "Leg_0": Vector3(0.16, 0.72, 0.4), "Leg_3": Vector3(-0.16, 0.72, -0.55)},
}
## Walkers: how many legs each has (Leg_0..Leg_n-1, even = left = +X).
const LEGS := {"beetle": 6, "mantis": 4, "leviathan": 6, "lantern_crab": 6, "reef_lancer": 4, "stilt_hunter": 4, "veil_walker": 3,
	"sanctum_hound": 4}

static func archetypes() -> Array:
	var out := []
	for a in Species.ARCHETYPES:
		if not COLOSSI.has(a):
			out.append(a)
	return out

static func tri_count(node: Node) -> int:
	var n := 0
	if node is MeshInstance3D and node.mesh:
		for s in node.mesh.get_surface_count():
			var arr: Array = node.mesh.surface_get_arrays(s)
			var idx = arr[Mesh.ARRAY_INDEX]
			n += (idx.size() if idx != null else arr[Mesh.ARRAY_VERTEX].size()) / 3
	for c in node.get_children():
		n += tri_count(c)
	return n

func _inst(a: String, suffix: String = "") -> Node3D:
	var ps = load(DIR % [a, suffix])
	return (ps as PackedScene).instantiate() if ps is PackedScene else null

func _species_of(a: String) -> Dictionary:
	for s in Species.ALL:
		if s["archetype"] == a:
			return s
	return {}

func test_every_species_model_loads() -> void:
	for s in Species.ALL:
		if s.get("colossal", false):
			continue
		for suffix in ["", "_lod"]:
			assert_true(load(DIR % [s["archetype"], suffix]) is PackedScene, "%s: creature_%s%s.glb" % [s["id"], s["archetype"], suffix])

func test_animated_nodes_kept() -> void:
	for a in PIVOTS:
		var m := _inst(a)
		for nm in PIVOTS[a]:
			var n := m.find_child(nm, true, false) as Node3D
			assert_true(n != null, "%s has %s" % [a, nm])
			if n:
				var d := n.position.distance_to(PIVOTS[a][nm])
				assert_true(d < 0.45, "%s %s pivot stays put (moved %.2f m)" % [a, nm, d])
		m.free()
	for a in LEGS:
		var m := _inst(a)
		for i in LEGS[a]:
			var leg := m.find_child("Leg_%d" % i, true, false) as Node3D
			assert_true(leg != null, "%s Leg_%d" % [a, i])
			if leg and LEGS[a] != 3:
				assert_true((leg.position.x > 0.0) == (i % 2 == 0), "%s Leg_%d on its side (x %.2f)" % [a, i, leg.position.x])
		m.free()

func test_triangle_budgets() -> void:
	for a in archetypes():
		var near := _inst(a)
		var t := tri_count(near)
		assert_true(t >= NEAR_MIN and t <= NEAR_MAX, "%s: %d triangles in %d..%d" % [a, t, NEAR_MIN, NEAR_MAX])
		near.free()
		var far := _inst(a, "_lod")
		var tf := tri_count(far)
		assert_true(tf > 100 and tf <= FAR_MAX, "%s far model: %d triangles <= %d" % [a, tf, FAR_MAX])
		far.free()

## The far model is one Body (plus the wings, which keep flapping) and has no images of its own.
func test_far_model_is_one_piece() -> void:
	for a in archetypes():
		var far := _inst(a, "_lod")
		var names := []
		for mi in far.find_children("*", "MeshInstance3D", true, false):
			names.append(String(mi.name))
			for s in mi.mesh.get_surface_count():
				var b := mi.mesh.surface_get_material(s) as BaseMaterial3D
				assert_true(b == null or b.albedo_texture == null, "%s far model borrows the near atlas" % a)
		names.sort()
		var want := ["Body"]
		if _inst_has(a, "Wing_L"):
			want = ["Body", "Wing_L", "Wing_R"]
		assert_eq(names, want, a + " far model nodes")
		far.free()

func _inst_has(a: String, nm: String) -> bool:
	var m := _inst(a)
	var ok := m.find_child(nm, true, false) != null
	m.free()
	return ok

func test_textures_baked_and_compressed() -> void:
	for a in archetypes():
		var m := _inst(a)
		var tex := CreatureLook.atlas_of(m)
		m.free()
		assert_true(tex.get("albedo") is Texture2D and tex.get("normal") is Texture2D, a + " has an albedo and a normal atlas")
		for k in ["albedo", "normal"]:
			var t: Texture2D = tex.get(k)
			if t == null:
				continue
			assert_eq(t.resource_path, "res://assets/models/creatures/creature_%s_%s.png" % [a, k], "%s %s is the shared atlas file" % [a, k])
			assert_true(t.get_width() <= 1024 and t.get_height() <= 1024, "%s %s <= 1024² (%d)" % [a, k, t.get_width()])
			assert_true(t.get_image().is_compressed(), "%s %s is VRAM-compressed" % [a, k])
			assert_true(t.get_image().has_mipmaps(), "%s %s has mipmaps" % [a, k])

func test_vertex_ambient_occlusion() -> void:
	for a in archetypes():
		var m := _inst(a)
		var with_ao := 0
		var total := 0
		for mi in m.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				total += 1
				if mi.mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_COLOR:
					with_ao += 1
		assert_eq(with_ao, total, a + " every surface carries vertex AO")
		m.free()

## ModelLib.tinted's rule holds: Skin* = the species colour, Glow* = the glow colour (emissive),
## and the atlas, normal map and vertex AO are kept.
func test_tint_rule_with_textures() -> void:
	for a in ["beetle", "jelly", "lantern_crab", "sanctum_hound"]:
		var sp := _species_of(a)
		var col := Color(sp["color"])
		var skin := col.lerp(Color(0.85, 0.85, 0.85), 0.35)
		var m := CreatureLook.instance(DIR % [a, ""], skin, col)
		var seen := {"Skin": false, "Glow": false}
		for mi in m.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var base: Material = mi.mesh.surface_get_material(s)
				var nm := base.resource_name
				var mat := mi.get_surface_override_material(s) as StandardMaterial3D
				assert_true(mat != null, "%s %s overridden" % [a, nm])
				if mat == null:
					continue
				assert_true(mat.albedo_texture != null and mat.normal_enabled and mat.normal_texture != null, "%s %s keeps the atlas" % [a, nm])
				assert_true(mat.vertex_color_use_as_albedo, "%s %s uses the vertex AO" % [a, nm])
				if nm.begins_with("Skin"):
					seen["Skin"] = true
					assert_true(Color(mat.albedo_color.r, mat.albedo_color.g, mat.albedo_color.b).is_equal_approx(skin), "%s %s takes the species colour" % [a, nm])
				elif nm.begins_with("Glow"):
					seen["Glow"] = true
					assert_true(mat.emission_enabled and mat.emission.is_equal_approx(col), "%s %s glows in the species colour" % [a, nm])
					assert_eq(mat.emission_operator, BaseMaterial3D.EMISSION_OP_MULTIPLY, a + " glow keeps its hue")
				else:
					assert_true(mat.albedo_color.is_equal_approx(Color.WHITE), "%s %s keeps its baked colour" % [a, nm])
		assert_true(seen["Skin"] and seen["Glow"], a + " has Skin and Glow parts")
		m.free()

func _world() -> Node3D:
	var w := Node3D.new()
	tree.root.add_child(w)
	return w

func _spawn(w: Node3D, a: String, player: Node3D, hf) -> Creature:
	var c := Creature.new()
	c.player = player
	w.add_child(c)
	var sp := _species_of(a)
	var pos := Vector3(20, 0, 20)
	if hf:
		pos.y = hf.height_at(pos.x, pos.z)
	c.setup(sp, pos, hf, hf.water_level if hf else 0.0, 0.0)
	c.set_process(false)
	return c

## Wings flap, legs swing, heads turn toward the explorer and pods pulse after a few frames —
## near and far wings alike.
func test_animation_nodes_move() -> void:
	expect_error("material_get_instance_shader_parameters")
	var hf := HeightField.load_planet("aether")
	var w := _world()
	var player := Node3D.new()
	w.add_child(player)
	player.position = Vector3(26, hf.height_at(26, 14) + 1.6, 14)
	var cs := {}
	for a in ["drake", "manta", "shard_kite", "beetle", "reef_lancer", "veil_walker", "eye_flower", "flesh_tree", "spire_kelp"]:
		cs[a] = _spawn(w, a, player, hf)
	await tree.process_frame
	var before := {}
	for a in cs:
		before[a] = _pose(cs[a])
	for i in 12:
		for a in cs:
			cs[a]._process(0.05)
	for a in cs:
		var after := _pose(cs[a])
		for k in before[a]:
			assert_true(not (after[k] as Vector3).is_equal_approx(before[a][k]), "%s %s moves" % [a, k])
		assert_true(not before[a].is_empty(), a + " has animated parts")
	for a in ["drake", "shard_kite"]:
		var c: Creature = cs[a]
		assert_true(c._far_wing_l != null and c._far_wing_r != null, a + " far model has wings")
		if c._far_wing_l:
			assert_true(absf(c._far_wing_l.rotation.z - c._wing_l.rotation.z) < 1e-4, a + " far wings flap with the near ones")
	w.queue_free()
	await tree.process_frame

func _pose(c: Creature) -> Dictionary:
	var out := {}
	for nm in ["Wing_L", "Wing_R", "Head", "Leg_0", "Leg_1", "Pulse"]:
		var n := c._model.find_child(nm, true, false) as Node3D
		if n:
			out[nm] = n.scale if nm == "Pulse" else n.rotation
	return out

## The near model hands over to the one-piece far model at LOD_NEAR (x scale for big species);
## giants (leviathan, void jelly) keep their full model to GIANT_RANGE, as before.
func test_far_model_takes_over_at_distance() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w := _world()
	var giant := _spawn(w, "leviathan", null, null)
	assert_true(giant.is_giant() and giant._far == null, "the leviathan has no far model")
	for mi in giant._model.find_children("*", "MeshInstance3D", true, false):
		assert_eq(mi.visibility_range_end, Creature.GIANT_RANGE, "giants are drawn to %.0f m" % Creature.GIANT_RANGE)
	for a in ["beetle", "flesh_tree"]:
		var c := _spawn(w, a, null, null)
		var s := float(c.species["scale"])
		var at := Creature.LOD_NEAR * maxf(1.0, s / 1.5)
		assert_true(c._far != null, a + " has a far model")
		for mi in c._model.find_children("*", "MeshInstance3D", true, false):
			if c._far and c._far.is_ancestor_of(mi):
				assert_near(mi.visibility_range_begin, at, 0.01, a + " far model from %.0f m" % at)
				assert_true(mi.visibility_range_end > at, a + " far model drawn beyond")
			else:
				assert_near(mi.visibility_range_end, at, 0.01, a + " near model to %.0f m" % at)
	w.queue_free()
	await tree.process_frame
