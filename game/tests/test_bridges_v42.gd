extends "res://tests/test_case.gd"
## v4.2: the river crossings stand on the ground. Every Architects' bridge is carried by abutments at
## its deck ends and piers down into the riverbed (with colliders: nobody swims through stone), its
## ramps are drawn as causeways, the natural arches are one weathered rock (rock.gdshader) instead of
## a chain of flat boxes, and the stepping stones use all three stone shapes.

const Planets = preload("res://data/planets.gd")
const STONES := ["stepping_stone.glb", "stepping_stone_2.glb", "stepping_stone_3.glb"]
const VISUAL_LAYER := 1 << 19   # a layer nothing else uses: the drawn supports, for ray tests

var _quality := ""

func before_each(_t) -> void:
	GameState.reset()
	_quality = GameState.quality
	GameState.quality = "high"

func after_each(_t) -> void:
	GameState.quality = _quality

func _fake(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	w.setup(id)
	await tree.physics_frame
	return w

## The planet's river system, or null on a planet without a river.
func _river_system(w: Node) -> RiverSystem:
	var rs := RiverSystem.new()
	w.add_child(rs)
	rs.setup(w)
	if rs.is_queued_for_deletion():
		return null
	await tree.physics_frame
	await tree.physics_frame
	return rs

func _drop(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

## The drawn meshes whose names start with one of `prefixes`, as trimesh colliders on VISUAL_LAYER
## (so a ray can tell where the drawing is).
func _visual_body(rs: Node, prefixes: Array) -> StaticBody3D:
	var vb := StaticBody3D.new()
	vb.collision_layer = VISUAL_LAYER
	vb.collision_mask = 0
	rs.add_child(vb)
	for mi in rs.find_children("*", "MeshInstance3D", true, false):
		var ok := false
		for p in prefixes:
			ok = ok or String(mi.name).begins_with(p)
		if not ok or mi.mesh == null:
			continue
		var cs := CollisionShape3D.new()
		cs.shape = mi.mesh.create_trimesh_shape()
		vb.add_child(cs)
		cs.global_transform = mi.global_transform
	return vb

func _ray(w: Node, from: Vector3, to: Vector3, mask: int, exclude: Array = []) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, mask, exclude)
	return w.get_world_3d().direct_space_state.intersect_ray(q)

## Solid at p by one of the river system's own bodies (not the terrain).
func _built_solid_at(w: Node, rs: Node, p: Vector3) -> bool:
	var q := PhysicsPointQueryParameters3D.new()
	q.position = p
	for r in w.get_world_3d().direct_space_state.intersect_point(q):
		if rs.is_ancestor_of(r["collider"]):
			return true
	return false

## Every bridge's deck, found the way a walker finds it: the first solid thing over the crossing's
## centre is the deck's top. {xform: local Z along the deck, origin in its middle; deck: its body}.
func _decks(w: Node, rs: Node) -> Array:
	var out := []
	for c in rs.crossings:
		if c["kind"] != "bridge":
			continue
		var centre: Vector3 = c["centre"]
		var nrm: Vector3 = c["nrm"]
		var hit := _ray(w, centre + Vector3(0, 60, 0), centre - Vector3(0, 10, 0), 1)
		assert_false(hit.is_empty(), "a deck over the crossing at %s" % Vector2(centre.x, centre.z))
		if not hit.is_empty():
			var o := Vector3(centre.x, hit["position"].y - RiverSystem.DECK_HALF_T, centre.z)
			out.append({"xform": Transform3D(Basis(Vector3.UP, atan2(nrm.x, nrm.z)), o), "deck": hit["collider"]})
	return out

# ------------------------------------------------------------------ bridges
## Every bridge on every planet: each deck end rests on something solid (abutment, causeway or
## ground) within 0.3 m below it, in the colliders and in what is drawn.
func test_every_bridge_deck_end_is_supported() -> void:
	var checked := 0
	for id in Planets.ORDER:
		var w = await _fake(id)
		var rs := await _river_system(w)
		if rs == null:
			await _drop(w)
			continue
		var vb := _visual_body(rs, ["BridgeSupports"])
		await tree.physics_frame
		for b in _decks(w, rs):
			var xf: Transform3D = b["xform"]
			var bottom := -RiverSystem.DECK_HALF_T
			for side in [-1.0, 1.0]:
				for x in [-1.6, 0.0, 1.6]:
					var top: Vector3 = xf * Vector3(x, bottom + 0.05, side * (RiverSystem.DECK_HALF_L - 0.3))
					var low: Vector3 = xf * Vector3(x, bottom - 0.3, side * (RiverSystem.DECK_HALF_L - 0.3))
					var hit := _ray(w, top, low, 1, [b["deck"].get_rid()])
					var ground: float = w.hf.height_at(low.x, low.z)
					assert_true(not hit.is_empty() or ground >= low.y, "%s bridge at %s: deck end %+.0f (x %.1f) rests on something solid (ground %.2f m below)" % [id, Vector2(xf.origin.x, xf.origin.z), side, x, top.y - 0.05 - ground])
					var seen := _ray(w, top, low, VISUAL_LAYER)
					assert_true(not seen.is_empty() or ground >= low.y, "%s bridge at %s: deck end %+.0f (x %.1f) visibly rests on its abutment" % [id, Vector2(xf.origin.x, xf.origin.z), side, x])
					checked += 1
		vb.queue_free()
		await _drop(w)
	assert_true(checked >= 150, "deck ends checked: %d" % checked)

## Under every deck: supports at most 12 m apart from end to end; the piers between the abutments
## are solid (colliders: no swimming through stone) and drawn from the deck down into the riverbed.
func test_every_pier_reaches_the_riverbed() -> void:
	var piers := 0
	for id in Planets.ORDER:
		var w = await _fake(id)
		var rs := await _river_system(w)
		if rs == null:
			await _drop(w)
			continue
		var vb := _visual_body(rs, ["BridgeSupports"])
		await tree.physics_frame
		for b in _decks(w, rs):
			var xf: Transform3D = b["xform"]
			var at := Vector2(xf.origin.x, xf.origin.z)
			var under := []   # local z of the samples with a support right under the deck
			for i in 69:
				var z := -RiverSystem.DECK_HALF_L + 0.5 * i
				var hit := _ray(w, xf * Vector3(0, -RiverSystem.DECK_HALF_T + 0.05, z), xf * Vector3(0, -RiverSystem.DECK_HALF_T - 0.1, z), 1, [b["deck"].get_rid()])
				if not hit.is_empty():
					under.append(z)
			assert_true(not under.is_empty() and under[0] <= -RiverSystem.DECK_HALF_L + 0.6 and under[-1] >= RiverSystem.DECK_HALF_L - 0.6, "%s bridge at %s: both ends carried" % [id, at])
			var runs := []   # [from z, to z] of each support
			for z in under:
				if runs.is_empty() or z - runs[-1][1] > 0.51:
					runs.append([z, z])
				else:
					runs[-1][1] = z
			for i in runs.size() - 1:
				assert_true(runs[i + 1][0] - runs[i][1] <= 12.0, "%s bridge at %s: supports at most 12 m apart (%.1f)" % [id, at, runs[i + 1][0] - runs[i][1]])
			var mid := runs.filter(func(r): return absf((r[0] + r[1]) * 0.5) < RiverSystem.DECK_HALF_L - 3.0)
			assert_true(mid.size() >= 2, "%s bridge at %s stands on piers (%d)" % [id, at, mid.size()])
			for r in mid:
				var p: Vector3 = xf * Vector3(0, 0, (r[0] + r[1]) * 0.5)
				var bed: float = w.hf.height_at(p.x, p.z)
				var t: Vector3 = xf.basis.x
				for y in [bed + 0.05, (bed + xf.origin.y) * 0.5, xf.origin.y - RiverSystem.DECK_HALF_T - 0.1]:
					assert_true(_built_solid_at(w, rs, Vector3(p.x, y, p.z)), "%s pier at %s: solid at %.1f m (bed %.1f)" % [id, Vector2(p.x, p.z), y, bed])
				var seen := _ray(w, Vector3(p.x, bed + 0.05, p.z) + t * 8.0, Vector3(p.x, bed + 0.05, p.z), VISUAL_LAYER)
				assert_false(seen.is_empty(), "%s pier at %s: drawn down into the riverbed" % [id, Vector2(p.x, p.z)])
				piers += 1
		vb.queue_free()
		await _drop(w)
	assert_true(piers >= 60, "piers checked: %d" % piers)

## Wherever a ramp collider leads down to the bank, a causeway is drawn under the walker's feet.
func test_every_ramp_is_drawn() -> void:
	var ramps := 0
	for id in ["aether", "glacies", "pyro", "solaris"]:
		var w = await _fake(id)
		var rs := await _river_system(w)
		var vb := _visual_body(rs, ["BridgeSupports"])
		await tree.physics_frame
		for r in rs.find_children("BridgeRamp*", "StaticBody3D", true, false):
			var sh: BoxShape3D = (r.get_child(0) as CollisionShape3D).shape
			for f in [-0.4, 0.0, 0.4]:
				var p: Vector3 = r.global_transform * Vector3(0, 0, sh.size.z * f)
				var hit := _ray(w, p + Vector3(0, 3, 0), p - Vector3(0, 3, 0), 1, [vb.get_rid()])
				var seen := _ray(w, p + Vector3(0, 3, 0), p - Vector3(0, 3, 0), VISUAL_LAYER)
				assert_false(seen.is_empty(), "%s: the ramp at %s is drawn" % [id, Vector2(p.x, p.z)])
				if not seen.is_empty() and not hit.is_empty():
					assert_near(seen["position"].y, hit["position"].y, 0.15, "%s: the drawn causeway is where the feet are" % id)
			ramps += 1
		vb.queue_free()
		await _drop(w)
	assert_true(ramps >= 8, "ramps checked: %d" % ramps)

## The supports share their meshes' materials with the deck's tint (no material per instance).
func test_bridge_supports_match_the_deck() -> void:
	var w = await _fake("aether")
	var rs := await _river_system(w)
	var supports := rs.find_children("BridgeSupports*", "MeshInstance3D", true, false)
	assert_true(supports.size() >= 2, "a supports mesh per bridge (%d)" % supports.size())
	var style: Dictionary = PropsScatter.STYLE["aether"]
	var mats := {}
	for mi in supports:
		for s in mi.mesh.get_surface_count():
			var m: Material = mi.mesh.surface_get_material(s)
			assert_true(m is StandardMaterial3D, "a plain Architects' surface")
			mats[m.get_instance_id()] = m
	var skins := mats.values().filter(func(m): return not (m as StandardMaterial3D).emission_enabled)
	assert_eq(skins.size(), 1, "one shared pale material for every support")
	if not skins.is_empty():
		assert_true((skins[0] as StandardMaterial3D).albedo_color.is_equal_approx(Color(style["rock"]).lightened(0.2)), "in the deck's tint")
	await _drop(w)

# ------------------------------------------------------------------ arches
## The natural arches are one weathered rock in the rock shader (planet moss and dust), not a chain
## of flat-coloured boxes; the drawn walkway lies on the walkway collider.
func test_arch_is_textured_rock() -> void:
	var arches := 0
	for id in Planets.ORDER:
		var has_arch := false
		for c in Layout.get_planet(id)["river"]["crossings"]:
			has_arch = has_arch or c[2] == "arch"
		if not has_arch:
			continue
		var w = await _fake(id)
		var rs := await _river_system(w)
		var rocks := rs.find_children("ArchRock*", "MeshInstance3D", true, false)
		assert_eq(rocks.size(), rs.arches.size(), "%s: one rock mesh per arch" % id)
		for mi in rs.find_children("*", "MeshInstance3D", true, false):
			assert_false(mi.mesh is BoxMesh, "%s: no plain box left in the crossings (%s)" % [id, mi.name])
		for mi in rocks:
			var m: Material = mi.mesh.surface_get_material(0) if mi.material_override == null else mi.material_override
			assert_true(m is ShaderMaterial and (m as ShaderMaterial).shader.resource_path.ends_with("rock.gdshader"), "%s: the arch is in the rock shader" % id)
			if m is ShaderMaterial:
				var opts := RockLook.planet_opts(id, Color(PropsScatter.STYLE[id]["plant"]))
				assert_near(float((m as ShaderMaterial).get_shader_parameter("moss_amount")), float(opts["moss"]), 0.001, "%s: the planet's moss" % id)
				assert_true((m as ShaderMaterial).get_shader_parameter("normal_atlas") != null, "%s: textured" % id)
			var arr: Array = mi.mesh.surface_get_arrays(0)
			assert_true((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() > 1000, "%s: a detailed rock mesh (%d vertices)" % [id, (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()])
			assert_true(arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() > 0, "%s: AO, moss, dust and strata in the vertex colours" % id)
		var vb := _visual_body(rs, ["ArchRock"])
		await tree.physics_frame
		for a in rs.arches:
			arches += 1
			var centre: Vector3 = a["centre"]
			var nrm: Vector3 = a["nrm"]
			var t := Vector3(nrm.z, 0, -nrm.x)
			var widths := []
			for i in 13:
				var p: Vector3 = centre + nrm * float(a["half"]) * (-0.9 + 1.8 * i / 12.0)
				var top := 0.0
				for x in [-2.0, 0.0, 2.0]:
					var q: Vector3 = p + t * x
					var hit := _ray(w, q + Vector3(0, 80, 0), q - Vector3(0, 80, 0), 1, [vb.get_rid()])
					var seen := _ray(w, q + Vector3(0, 80, 0), q - Vector3(0, 80, 0), VISUAL_LAYER)
					assert_false(seen.is_empty(), "%s: the arch is drawn at step %d" % [id, i])
					if not seen.is_empty() and not hit.is_empty():
						assert_near(seen["position"].y, hit["position"].y, 0.2, "%s: the drawn walkway is where the feet are (step %d, x %.0f)" % [id, i, x])
					if x == 0.0 and not seen.is_empty():
						top = seen["position"].y
				# how wide the drawn rock is here: rays from either side a little under the walkway
				var y := Vector3(p.x, top - 0.8, p.z)
				var hl := _ray(w, y + t * 12.0, y, VISUAL_LAYER)
				var hr := _ray(w, y - t * 12.0, y, VISUAL_LAYER)
				if not hl.is_empty() and not hr.is_empty():
					widths.append((hl["position"] - hr["position"]).length())
			widths.sort()
			assert_true(widths.size() >= 8 and widths[-1] - widths[0] > 0.6, "%s: the arch's width varies along it like weathered rock (%s)" % [id, str(widths)])
		vb.queue_free()
		await _drop(w)
	assert_true(arches >= 4, "arches checked: %d" % arches)

# ------------------------------------------------------------------ stepping stones
## The three stepping-stone shapes all get used, picked by index (the same every load).
func test_stepping_stones_use_their_variants() -> void:
	var planets := 0
	for id in Planets.ORDER:
		var has := false
		var kind: String = Planets.get_planet(id)["river"]["kind"]
		for c in Layout.get_planet(id)["river"]["crossings"]:
			has = has or RiverSystem.crossing_type(c[2], kind) in ["stones", "ford"]
		if not has:
			continue
		var w = await _fake(id)
		var rs := await _river_system(w)
		var used := {}
		for n in rs.get_children():
			var f := String(n.scene_file_path).get_file()
			if f in STONES:
				used[f] = int(used.get(f, 0)) + 1
		assert_true(used.size() >= 2, "%s: stepping stones in %d shapes (%s)" % [id, used.size(), str(used)])
		planets += 1
		await _drop(w)
	assert_true(planets >= 5, "planets with stones checked: %d" % planets)
