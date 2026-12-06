extends "res://tests/test_case.gd"
## v4.7 §H: cosmic horrors on the early planets, animal and plant forms. Two new rooted plant
## archetypes built in Blender (tools/blender/gen_v47_horror_plants.py): eye_bloom (behaviour "heed":
## a clump of stalks tipped with lidded eyes that turn after the explorer one after another, blink as
## one species, and shut tight and cower up close or under the scanner) and maw_pitcher (behaviour
## "snap", hostile: three human-high pods that turn, gape and glow as a warning, rear back as the windup
## and lunge about a metre shut as the bite — rooted, so it never walks, chases or slides, and stepping
## out of its reach always escapes it). Eight more species are variants of the v4.4 horrors and of the
## two new plants (data/species_v47.gd). Each plant teaches a new science note.

const Species = preload("res://data/species.gd")
const V47 = preload("res://data/species_v47.gd")
const Temper = preload("res://data/temper.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Education = preload("res://data/education.gd")
const Illustrations = preload("res://data/illustrations.gd")
const DIR := "res://assets/models/creatures/creature_%s%s.glb"
const DT := 1.0 / 30.0
const OPEN_T := 3.0   # a moment of the shared clock with every eye open (no blink)
## id: [Korean name, planet, base (species id or new archetype), behaviour, hostile, zone]
const TABLE := {
	"tide_eyebloom": ["물가눈망울꽃", "aether", "eye_bloom", "heed", false, "shore"],
	"mist_eyehorn": ["안개눈뿔사슴", "aether", "eyehorn_deer", "gaze", false, "plains"],
	"reed_hare": ["갈대겹무릎토끼", "aether", "knee_hare", "stalk", true, "plains"],
	"vine_maw": ["덩굴아가리풀", "verdant", "maw_pitcher", "snap", true, "basin"],
	"moss_hart": ["이끼빈갈비사슴", "verdant", "hollow_hart", "unison", false, "basin"],
	"leaf_strider": ["잎메아리걸음새", "verdant", "echo_strider", "mimic", false, "plains"],
	"sun_eyebloom": ["볕눈망울꽃", "solaris", "tide_eyebloom", "heed", false, "basin"],
	"dune_hound": ["모래갈래얼굴개", "solaris", "rift_hound", "split", true, "plains"],
	"heat_hart": ["아지랑이빈갈비사슴", "solaris", "hollow_hart", "unison", false, "basin"],
	"relic_maw": ["유적아가리풀", "mnemosyne", "vine_maw", "snap", true, "ruins"],
}
const NOTES := {"tide_eyebloom": "plant_tracking", "vine_maw": "carnivorous_plant"}

class PodWorld extends "res://tests/fake_world.gd":
	var pod := Vector3(1e6, 0, 1e6)
	func pod_position() -> Vector3:
		return pod

func _world(id: String, script: Variant = "res://tests/fake_world.gd") -> Node:
	GameState.reset()
	GameState.current_planet = id   # the map's stars temper a horror (planet_world.load_planet sets this)
	var w = (load(script) if script is String else script).new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	w.player.set_physics_process(false)
	return w

func _free(w) -> void:
	HorrorCreature.clock_override = -1.0
	w.queue_free()
	await tree.process_frame

func _land(hf) -> Vector2:
	for x in range(-560, 560, 23):
		for z in range(-560, 560, 23):
			var ok := true
			for dx in [-30, 0, 30]:
				for dz in [-30, 0, 30]:
					var h: float = hf.height_at(x + dx, z + dz)
					if h < hf.water_level + 1.0 or hf.biome_at(x + dx, z + dz) == HeightField.BIOME_RIVER:
						ok = false
			if ok and PlayerPhysics.slope_deg(hf.normal_at(x, z)) < 8.0 and absf(hf.height_at(x + 20, z) - hf.height_at(x, z)) < 2.5:
				return Vector2(x, z)
	return Vector2.INF

func _spawn(w, id: String, at: Vector2) -> Creature:
	var sp: Dictionary = Species.by_id(id)
	var c: Creature = CreatureSpawner.new_creature(sp)
	c.player = w.player
	w.add_child(c)
	c.setup(sp, Vector3(at.x, w.hf.height_at(at.x, at.y), at.y), w.hf, w.hf.water_level, 0.0)
	c.set_process(false)
	w.creatures.append(c)
	return c

func _put(w, p: Vector2) -> void:
	w.player.global_position = Vector3(p.x, w.hf.height_at(p.x, p.y) + Player.CAPSULE_HALF_HEIGHT, p.y)
	w.player.velocity = Vector3.ZERO

func _run(c: Creature, sec: float) -> void:
	for i in int(round(sec / DT)):
		c._process(DT)

static func _tris(node: Node) -> int:
	var n := 0
	if node is MeshInstance3D and node.mesh:
		for s in node.mesh.get_surface_count():
			var arr: Array = node.mesh.surface_get_arrays(s)
			var idx = arr[Mesh.ARRAY_INDEX]
			n += (idx.size() if idx != null else arr[Mesh.ARRAY_VERTEX].size()) / 3
	for c in node.get_children():
		n += _tris(c)
	return n

## The horizontal angle (rad) between a bulb's gaze (+Z) and the way to p.
static func _off(bulb: Node3D, p: Vector3) -> float:
	var g := bulb.global_transform.basis.z
	var to := p - bulb.global_position
	return absf(wrapf(atan2(g.x, g.z) - atan2(to.x, to.z), -PI, PI))

# ------------------------------------------------------------------ data
func test_ten_new_horror_species_as_in_the_table() -> void:
	assert_eq(V47.BASE.size(), 2, "two new plant base species")
	assert_eq(V47.VARIANTS.size(), 8, "eight variants")
	assert_false(Species.ALL.any(func(s): return s.get("added", "") == "v4.7"), "the v4.5.2 table stays as it is")
	for a in ["eye_bloom", "maw_pitcher"]:
		assert_true(Species.ARCHETYPES.has(a), a + " is an archetype")
	var names := {}
	var latin := {}
	for s in Species.codex():
		names[s["name"]] = names.get(s["name"], 0) + 1
		latin[s["latin"]] = latin.get(s["latin"], 0) + 1
	var hangul := RegEx.create_from_string("[가-힣]")
	for id in TABLE:
		var row: Array = TABLE[id]
		var s: Dictionary = Species.by_id(id)
		assert_false(s.is_empty(), id + " exists")
		if s.is_empty():
			continue
		assert_eq(s.get("added", ""), "v4.7", id + " added in v4.7")
		assert_eq(s["name"], row[0], id + " name")
		assert_eq(s["planet"], row[1], id + " planet")
		assert_eq(s.get("horror", ""), row[3], id + " behaviour")
		assert_eq(bool(s["aggressive"]), row[4], id + " hostile or not")
		assert_eq(s["zone"], row[5], id + " zone")
		if row[2] in ["eye_bloom", "maw_pitcher"]:
			assert_eq(s["archetype"], row[2], id + " is the new plant")
			assert_eq(s["move"], "static", id + " is rooted")
			assert_false(s.has("variant_of"), id + " is a base")
		else:
			var b: Dictionary = Species.by_id(row[2])
			assert_eq(s.get("variant_of", ""), row[2], id + " is a variant of " + row[2])
			assert_eq(s["archetype"], b.get("archetype", ""), id + " has its base's model")
			assert_eq(s["move"], b.get("move", ""), id + " moves as its base")
			assert_eq(s.get("note", ""), b.get("note", ""), id + " keeps its base's science note")
			assert_true(int(s["value_cr"]) == int(b["value_cr"]) and int(s["value_sp"]) == int(b["value_sp"]), id + " is worth its base")
		for k in ["name", "latin", "biome", "desc", "deep_note"]:
			assert_true(String(s.get(k, "")).length() > 0, "%s %s filled in" % [id, k])
		for k in ["name", "biome", "desc", "deep_note"]:
			assert_true(hangul.search(String(s.get(k, ""))) != null, "%s %s in Korean" % [id, k])
		assert_true(String(s["desc"]).length() >= 30 and String(s["deep_note"]).length() >= 30, id + " codex text")
		assert_eq(names.get(s["name"], 0), 1, id + " has a unique name")
		assert_eq(latin.get(s["latin"], 0), 1, id + " has a unique latin name")
		assert_true(RegEx.create_from_string("^[0-9~]+nm$").search(s["wavelength"]) != null, id + " wavelength")
		assert_true(int(s["value_cr"]) >= 320 and int(s["value_cr"]) <= 480, "%s: %d CR like the other horrors" % [id, s["value_cr"]])
		var mx := int(s.get("max", 0))
		if s["aggressive"]:
			assert_true(mx >= 2 and mx <= 3, "%s: a rare hostile (max %d)" % [id, mx])
			assert_eq(s.get("attack", "bite"), "bite", id + " bites")
		else:
			assert_true(mx >= 3 and mx <= 5, "%s: max %d" % [id, mx])
		assert_true(ScienceNotes.ALL.has(s.get("note", "")), "%s teaches a science note (%s)" % [id, s.get("note", "")])
		assert_true(Species.for_planet(s["planet"]).has(s), id + " lives on its planet")
		assert_true(Species.for_planet(Species.GATE).has(s), id + " at the gate world too")
		assert_true(Species.codex().has(s), id + " in the codex")
		assert_true(ResourceLoader.exists(DIR % [s["archetype"], ""]) and ResourceLoader.exists(DIR % [s["archetype"], "_lod"]), id + " near and far model")
	for id in NOTES:
		assert_eq(Species.by_id(id).get("note", ""), NOTES[id], id + " teaches " + NOTES[id])
	var maw: Dictionary = Species.by_id("vine_maw")
	assert_true(float(maw.get("territory", 0.0)) >= 6.0 and float(maw.get("territory", 0.0)) <= 8.0, "a small territory (about 7 m)")
	assert_true(absf(1.2 * float(maw.get("scale", 1.0)) + 1.4 - 2.6) < 0.05, "a bite reach of about 2.6 m")

func test_the_early_planets_meet_their_horrors() -> void:
	for pid in ["aether", "verdant", "solaris"]:
		var hs := Species.for_planet(pid).filter(func(s): return s.has("horror"))
		assert_true(hs.size() >= 3, "%s: three or more horror species (%d)" % [pid, hs.size()])
		assert_true(hs.any(func(s): return s["move"] == "static"), pid + ": a plant among them")
	for pid in ["aether", "verdant", "solaris", "mnemosyne"]:
		var news := Species.v47().filter(func(s): return s["planet"] == pid)
		assert_eq(news.filter(func(s): return s["aggressive"]).size(), 1, pid + ": one new hostile species")
		# the hostile share stays about where it was (Mnemosyne's one new species is its new hostile)
		var own := Species.for_planet(pid)
		var old := own.filter(func(s): return s.get("added", "") != "v4.7")
		var share := float(own.filter(func(s): return s["aggressive"]).size()) / float(own.size())
		var share0 := float(old.filter(func(s): return s["aggressive"]).size()) / float(old.size())
		assert_true(share <= share0 + 0.05, "%s: the hostile share stays low (%.2f, was %.2f)" % [pid, share, share0])
	assert_eq(Species.v47().size(), 10, "ten new species")
	# in the codex next to their own planet's species
	var all := Species.all()
	for s in Species.v47():
		var i := all.find(s)
		assert_true(i > 0 and all[i - 1]["planet"] == s["planet"], s["id"] + " follows its planet's species")

## The new species are few (max 2-5). They are placed first, each up to its max, and the planet's other
## land animals share the rest of CreatureSpawner.COUNT, so no slot goes to waste on a full species and
## a map keeps v4.6's twice the animals (test_species_v46) without going over COUNT.
func test_the_new_species_take_no_place_from_the_old_animals() -> void:
	var seed0 := GameState.run_seed
	GameState.run_seed = 1234
	for pid in ["aether", "verdant", "solaris", "mnemosyne"]:
		var parent := Node3D.new()
		tree.root.add_child(parent)
		var list: Array = CreatureSpawner.spawn(parent, pid, HeightField.load_planet(pid, "main"), Layout.get_region(pid, "main"), null, "main")
		var n := {}
		var land := 0
		for c in list:
			if c.species.get("colossal", false) or c.species["move"] == "swim":
				continue
			land += 1
			n[c.species["id"]] = n.get(c.species["id"], 0) + 1
		parent.free()
		var news := Species.v47().filter(func(s): return s["planet"] == pid)
		var placed := 0
		for s in news:
			assert_eq(n.get(s["id"], 0), int(s["max"]), "%s: %s, all %d of them" % [pid, s["id"], s["max"]])
			placed += int(s["max"])
		var old := Species.for_planet(pid).filter(func(s): return s.get("added", "") != "v4.7" and s["move"] != "swim" and not s.get("colossal", false))
		var share := (CreatureSpawner.COUNT - placed) / old.size()
		var full := old.filter(func(s): return n.get(s["id"], 0) >= mini(int(s.get("max", 9999)), share))
		print("    %s: %d land animals, %d new; %d of %d older species at their share (%d) or max" % [pid, land, placed, full.size(), old.size(), share])
		assert_true(land <= CreatureSpawner.COUNT, "%s: no more than COUNT (%d)" % [pid, land])
		assert_true(full.size() >= old.size() - 2, "%s: the older species keep their share (%d of %d)" % [pid, full.size(), old.size()])
	GameState.run_seed = seed0

# ------------------------------------------------------------------ models
func test_the_two_plant_models_within_the_budget() -> void:
	var want := {"eye_bloom": ["Stalk_", "Bulb_", "Lid_"], "maw_pitcher": ["Pod_", "Rim_"]}
	for a in want:
		var path := DIR % [a, ""]
		assert_true(ResourceLoader.exists(path), a + " model")
		if not ResourceLoader.exists(path):
			continue
		var m: Node3D = (load(path) as PackedScene).instantiate()
		var t := _tris(m)
		assert_true(t >= 2500 and t <= 6000, "%s: %d triangles (2.5-6k)" % [a, t])
		var n := 0
		while m.find_child("%s%d" % [want[a][0], n], true, false) != null:
			n += 1
		if a == "eye_bloom":
			assert_true(n >= 5 and n <= 7, "eye_bloom: 5-7 stalks (%d)" % n)
		else:
			assert_eq(n, 3, "maw_pitcher: three pods")
		for i in n:
			for pre in want[a]:
				assert_true(m.find_child("%s%d" % [pre, i], true, false) != null, "%s has %s%d" % [a, pre, i])
		var tex := CreatureLook.atlas_of(m)
		assert_true(tex.get("albedo") is Texture2D and tex.get("normal") is Texture2D, a + " baked albedo and normal atlas")
		if tex.get("albedo") is Texture2D:
			assert_true((tex["albedo"] as Texture2D).get_width() <= 512, a + " atlas 512²")
			assert_true((tex["albedo"] as Texture2D).get_image().is_compressed(), a + " atlas VRAM-compressed")
		var mats := {}
		for mi in m.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var b: Material = mi.mesh.surface_get_material(s)
				if b:
					mats[b.resource_name] = true
		assert_true(mats.keys().any(func(k): return String(k).begins_with("GlowEye" if a == "eye_bloom" else "Glow")), "%s glows (%s)" % [a, mats.keys()])
		m.free()
		var far: Node3D = (load(DIR % [a, "_lod"]) as PackedScene).instantiate()
		var tf := _tris(far)
		assert_true(tf > 100 and tf <= 1500, "%s far model (%d)" % [a, tf])
		assert_eq(far.find_children("*", "MeshInstance3D", true, false).size(), 1, a + " far model is one piece")
		far.free()

func test_the_plants_follow_the_lod_and_animation_rules() -> void:
	for id in ["tide_eyebloom", "vine_maw"]:
		var sp: Dictionary = Species.by_id(id)
		for q in ["high", "low"]:
			assert_true(Creature.lod_near_for(sp, q) > 0.0, "%s (%s): a far model takes over" % [id, q])
		assert_eq(Creature.anim_range_for(sp, "low"), Creature.ANIM_RANGE_LOW, id + ": animated as near as the others at low quality")
	var w = await _world("aether")
	var q := GameState.quality
	GameState.quality = "low"
	var c := _spawn(w, "tide_eyebloom", _land(w.hf))
	assert_true(c._far != null, "a low-quality plant has its far model")
	GameState.quality = q
	await _free(w)

# ------------------------------------------------------------------ heed (eye_bloom)
func test_heed_eyes_turn_after_the_explorer_one_after_another() -> void:
	HorrorCreature.clock_override = OPEN_T
	var w = await _world("aether")
	var at := _land(w.hf)
	var c := _spawn(w, "tide_eyebloom", at)
	var bulbs: Array = c.bulbs
	assert_true(bulbs.size() >= 5, "its eyes (%d)" % bulbs.size())
	for i in bulbs.size():
		var b: Node3D = bulbs[i]
		assert_eq(b.get_parent(), c.stalks[i], "Bulb_%d rides on its stalk" % i)
		assert_eq((c.lids[i] as Node3D).get_parent(), b, "Lid_%d on its eye" % i)
	_put(w, at + Vector2(20, 0))
	_run(c, 8.0)
	var eye: Vector3 = w.player.global_position
	for i in bulbs.size():
		assert_true(_off(bulbs[i], eye) < deg_to_rad(20.0), "eye %d looks at the explorer (%.0f°)" % [i, rad_to_deg(_off(bulbs[i], eye))])
	assert_true(c.lids_closed() < 0.05, "eyes open at 20 m")
	# round to the other side: the first eye comes round first, the others after it, one by one
	_put(w, at + Vector2(-20, 3))
	eye = w.player.global_position
	_run(c, 0.8)
	var offs := []
	for b in bulbs:
		offs.append(_off(b, eye))
	print("    0.8 s after the explorer crossed: " + ", ".join(offs.map(func(o): return "%.0f°" % rad_to_deg(o))))
	assert_true(offs[0] < offs[-1] - deg_to_rad(20.0), "the first eye turns ahead of the last")
	for i in range(1, offs.size()):
		assert_true(offs[i] >= offs[i - 1] - deg_to_rad(5.0), "eye %d turns after eye %d" % [i, i - 1])
	assert_true(offs[0] > deg_to_rad(20.0), "slowly: not round in an instant")
	_run(c, 8.0)
	for i in bulbs.size():
		assert_true(_off(bulbs[i], eye) < deg_to_rad(20.0), "eye %d comes round in the end" % i)
	# beyond 40 m the eyes let the explorer go
	_put(w, at + Vector2(-60, 0))
	_run(c, 0.5)
	assert_false(c.tracking(), "beyond 40 m it does not follow")
	await _free(w)

func test_heed_shuts_up_close_and_reopens_once_left_alone() -> void:
	HorrorCreature.clock_override = OPEN_T
	var w = await _world("aether")
	var at := _land(w.hf)
	var c := _spawn(w, "tide_eyebloom", at)
	var h := Vector2(c.home.x, c.home.z)
	_put(w, h + Vector2(12, 0))
	_run(c, 2.0)
	var stalk0: Node3D = c.stalks[0]
	var tip_open := (c.bulbs[0] as Node3D).global_position
	assert_false(c.eyes_shut(), "open at 12 m")
	var cues0: int = c.cues.size()
	_put(w, h + Vector2(4.5, 0))
	_run(c, 0.5)
	assert_true(c.eyes_shut() and c.lids_closed() > 0.95, "shut tight within 5 m (%.2f)" % c.lids_closed())
	assert_true(c.cues.slice(cues0).has("shut"), "a wet sound as they shut: %s" % [c.cues.slice(cues0)])
	assert_true((c.lids[0] as Node3D).basis.z.dot(Vector3.BACK) < -0.5, "the lid swings over the front of the eye")
	var tip_shut := (c.bulbs[0] as Node3D).global_position
	assert_true(tip_shut.y < tip_open.y - 0.05, "the stalks cower (eye %.2f m lower)" % (tip_open.y - tip_shut.y))
	assert_true(stalk0.scale.x < 0.95, "and shrink back (%.2f)" % stalk0.scale.x)
	# a step back to 5.5 m: still shut (it reopens only beyond 6 m)
	_put(w, h + Vector2(5.5, 0))
	_run(c, 4.0)
	assert_true(c.eyes_shut(), "still shut between 5 and 6 m")
	_put(w, h + Vector2(7.0, 0))
	_run(c, 1.9)
	assert_true(c.eyes_shut(), "still shut 1.9 s after the explorer stepped beyond 6 m")
	_run(c, 1.2)
	assert_false(c.eyes_shut(), "open again within 3 s")
	_run(c, 1.2)
	assert_true(c.lids_closed() < 0.1, "fully open (%.2f)" % c.lids_closed())
	assert_eq(c.position, c.home, "rooted: it never moved")
	await _free(w)

func test_heed_blinks_with_its_whole_species() -> void:
	var w = await _world("aether")
	var at := _land(w.hf)
	var a := _spawn(w, "tide_eyebloom", at)
	var b := _spawn(w, "tide_eyebloom", at + Vector2(14, 9))
	_put(w, at + Vector2(-12, 0))
	var shut_seen := false
	var open_seen := false
	for k in 160:   # two blink cycles, 0.1 s apart
		HorrorCreature.clock_override = 100.0 + k * 0.1
		a._process(DT)
		b._process(DT)
		assert_true(absf(a.lids_closed() - b.lids_closed()) < 0.02, "the same moment for the whole species (t %.1f: %.2f vs %.2f)" % [
			HorrorCreature.clock_override, a.lids_closed(), b.lids_closed()])
		shut_seen = shut_seen or a.lids_closed() > 0.9
		open_seen = open_seen or a.lids_closed() < 0.05
	assert_true(shut_seen and open_seen, "they blink: shut and open again")
	assert_false(a.eyes_shut() or b.eyes_shut(), "a blink is not shutting from the explorer")
	await _free(w)

func test_heed_shuts_from_the_scanner_but_the_scan_finishes() -> void:
	HorrorCreature.clock_override = OPEN_T
	var w = await _world("aether")
	var at := _land(w.hf)
	var c := _spawn(w, "tide_eyebloom", at)
	_put(w, Vector2(c.home.x, c.home.z) + Vector2(15, 0))
	_run(c, 1.0)
	assert_false(c.eyes_shut(), "open at 15 m")
	var tools := ExplorerTools.new()
	var notes := []
	var cb := func(id): notes.append(id)
	Events.science_note.connect(cb)
	var done := false
	var shut_while := false
	for i in 400:
		done = tools.apply_tool_to("scanner", c, DT)
		c._process(DT)
		shut_while = shut_while or c.eyes_shut()
		if done:
			break
	Events.science_note.disconnect(cb)
	assert_true(shut_while, "the eyes shut under the scanner")
	assert_true(done and GameState.discovered.has("tide_eyebloom"), "and the scan still finishes")
	assert_true(notes.has("plant_tracking"), "its first scan opens the note: %s" % [notes])
	var hooked: Array = Education.hooked("note:plant_tracking", GameState.edu_level)
	assert_true(GameState.pending_quiz.any(func(q): return hooked.has(q)), "a plant-tracking quiz waits: %s" % [GameState.pending_quiz])
	_run(c, 4.0)
	assert_false(c.eyes_shut(), "it opens again once the scanner is off")
	tools.free()
	await _free(w)

# ------------------------------------------------------------------ snap (maw_pitcher)
func _pod_tip(c: Creature, i: int) -> Vector3:
	return (c.rims[i] as Node3D).global_position

func test_snap_warns_winds_up_and_bites_without_moving() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "vine_maw", at)
	var h := Vector2(c.home.x, c.home.z)
	assert_true(c.pods.size() == 3 and c.rims.size() == 3, "three pods with their rims")
	for i in 3:
		assert_eq((c.rims[i] as Node3D).get_parent(), c.pods[i], "Rim_%d on its pod" % i)
	assert_true(is_equal_approx(c.brain.alert_sec, 2.2), "Verdant (★2) tempers it")
	var dist := 14.0
	var t := 0.0
	var alert := -1.0
	var windup := -1.0
	var hit := -1.0
	var gape := -1.0
	var snap := -1.0
	var open_alert := 0.0
	var lean_windup := 0.0
	var tip_windup := Vector3.ZERO
	var tip_strike := 0.0
	var moved := 0.0
	var suit0 := GameState.suit
	while t < 25.0 and hit < 0.0:
		dist = maxf(2.0, dist - 2.0 * DT)
		_put(w, h + Vector2(dist, 0))
		var n_cues: int = c.cues.size()
		c._process(DT)
		t += DT
		moved = maxf(moved, c.global_position.distance_to(c.home))
		for k in c.cues.slice(n_cues):
			if k == "gape" and gape < 0.0:
				gape = t
			if k == "snap" and snap < 0.0:
				snap = t
		if c.state == "alert" and alert < 0.0:
			alert = t
		if c.state == "alert" and t > alert + 0.8:
			open_alert = maxf(open_alert, c.mouth_open())
		if c.brain.phase == "windup":
			if windup < 0.0:
				windup = t
			lean_windup = minf(lean_windup, c.pod_lean())
			tip_windup = _pod_tip(c, c.nearest_pod())
		if GameState.suit < suit0 - 0.01 and hit < 0.0:
			hit = t
	# the lunge plays on after the bite lands
	var ex: Vector3 = w.player.global_position
	for i in 8:
		c._process(DT)
		moved = maxf(moved, c.global_position.distance_to(c.home))
		tip_strike = maxf(tip_strike, _flat(tip_windup, ex) - _flat(_pod_tip(c, c.nearest_pod()), ex))
	print("    alert %.2f s, windup %.2f s, bite %.2f s; the mouth %.2f open while it warns, the pods rear %.2f rad and lunge %.2f m" % [
		alert, windup, hit, open_alert, lean_windup, tip_strike])
	assert_true(alert > 0.0 and windup > alert + 2.2 - 0.05, "it warns first, for its whole alert time")
	assert_true(gape > 0.0 and absf(gape - alert) < 0.1, "a gaping sound as it warns")
	assert_true(open_alert > 0.25, "the mouths open while it warns (%.2f)" % open_alert)
	assert_true(c.threat_level() >= 1 or hit > 0.0, "the HUD marks it")
	assert_true(hit > 0.0, "it bites within reach")
	assert_true(hit - windup >= 0.6 - 0.001, "%.2f s of windup before the bite" % (hit - windup))
	assert_true(lean_windup < -0.15, "the pods rear back in the windup (%.2f rad)" % lean_windup)
	assert_true(snap > 0.0 and absf(snap - hit) < 0.1, "a snap as it bites")
	assert_true(tip_strike > 0.7, "the nearest pod lunges about a metre (%.2f m)" % tip_strike)
	assert_true(moved < 0.001, "rooted: it never left its place (%.3f m)" % moved)
	assert_true(absf((suit0 - GameState.suit) - Creature.Brain.DAMAGE["bite"] * 0.6) < 0.05, "a ★2 bite (%.1f)" % (suit0 - GameState.suit))
	await _free(w)

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func test_snap_never_reaches_beyond_its_reach_and_never_follows() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "vine_maw", at)
	var h := Vector2(c.home.x, c.home.z)
	var suit0 := GameState.suit
	var moved := 0.0
	# in its territory, just out of reach: it warns and turns, but never winds up
	_put(w, h + Vector2(c.brain.reach + 0.8, 0))
	for i in int(12.0 / DT):
		c._process(DT)
		moved = maxf(moved, c.global_position.distance_to(c.home))
	assert_true(c.state in ["alert", "chase"], "it warns (%s)" % c.state)
	assert_eq(c.brain.windups, 0, "no windup out of reach")
	assert_true(GameState.suit >= suit0 - 0.01, "no harm out of reach")
	# stepping back: it does not follow, and gives up
	var states := {}
	for k in 60:
		_put(w, h + Vector2(c.brain.reach + 0.8 + k * 0.25, 0))
		for i in 10:
			c._process(DT)
			moved = maxf(moved, c.global_position.distance_to(c.home))
		states[c.state] = true
	assert_true(states.has("retreat"), "it gives up on an explorer who walks away: %s" % [states.keys()])
	assert_true(moved < 0.001, "rooted through chase and retreat (%.3f m)" % moved)
	# in retreat it purses and cowers
	c.brain.threaten()
	_run(c, 1.0)
	assert_eq(c.state, "retreat", "retreating")
	assert_true(c.mouth_open() < 0.1, "the mouths purse shut (%.2f)" % c.mouth_open())
	assert_true((c.pods[0] as Node3D).scale.x < 0.95, "the pods shrink back")
	await _free(w)

func test_snap_keeps_the_v42_rules() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "vine_maw", at)
	var h := Vector2(c.home.x, c.home.z)
	# a menu open: it postures, never winds up
	w.ui_open = true
	_put(w, h + Vector2(2.0, 0))
	_run(c, 8.0)
	assert_eq(c.brain.windups, 0, "no windup while a menu is open")
	assert_true(GameState.suit >= 100.0 - 0.01, "no damage while a menu is open")
	w.ui_open = false
	# the laser sends it back
	c.receive_laser(1.0)
	assert_eq(c.state, "retreat", "the laser makes it retreat")
	await _free(w)
	# safe at the pod
	var pw = await _world("verdant", PodWorld)
	var c2 := _spawn(pw, "vine_maw", at)
	pw.pod = Vector3(at.x + 2.0, 0.0, at.y)
	_put(pw, at + Vector2(2.0, 0))
	_run(c2, 6.0)
	assert_eq(c2.brain.windups, 0, "no windup by the pod")
	await _free(pw)

func test_snap_breathes_out_spores_when_left_alone() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "vine_maw", at)
	_put(w, Vector2(c.home.x, c.home.z) + Vector2(18, 0))
	var lo := 9.0
	var hi := 0.0
	var mist := false
	for i in int(14.0 / DT):
		c._process(DT)
		var sc: float = (c.pods[0] as Node3D).scale.x
		lo = minf(lo, sc)
		hi = maxf(hi, sc)
		mist = mist or c.spores_shown()
	assert_true(hi - lo > 0.04, "the pods swell and shrink as it breathes (%.2f-%.2f)" % [lo, hi])
	assert_true(mist, "a pale spore mist on the out-breath")
	assert_true(c.cues.has("breath"), "a breathing sound: %s" % [c.cues])
	assert_true(c.state in ["idle", "wander"], "calm at 18 m (%s)" % c.state)
	await _free(w)

func test_relic_maw_lives_round_the_ruins() -> void:
	var s: Dictionary = Species.by_id("relic_maw")
	assert_eq(s["zone"], "ruins", "round the ruins")
	var L: Dictionary = Layout.get_planet("mnemosyne")
	assert_true(L.has("ruins") or L.has("horror"), "Mnemosyne has ruins")

# ------------------------------------------------------------------ temper
func test_an_aether_horror_is_tempered_by_the_map_not_its_home() -> void:
	var w = await _world("aether")
	var c := _spawn(w, "reed_hare", _land(w.hf))
	assert_eq(c.brain.temper, Temper.for_stars(1), "on Aether (★1) it is gentle")
	assert_true(is_equal_approx(c._dmg(), 6.0 * 0.35), "a light bite (%.2f)" % c._dmg())
	await _free(w)
	var g = await _world("architect")
	var c2 := _spawn(g, "reed_hare", _land(g.hf))
	assert_eq(c2.brain.temper, Temper.for_stars(3), "at the gate world (★4) it is full strength")
	assert_true(is_equal_approx(c2._dmg(), 6.0), "its whole bite (%.2f)" % c2._dmg())
	await _free(g)

# ------------------------------------------------------------------ notes
func test_two_new_science_notes_with_pictures_and_quizzes() -> void:
	for note in ["plant_tracking", "carnivorous_plant"]:
		assert_true(ScienceNotes.ALL.has(note), note + " exists")
		var n: Dictionary = ScienceNotes.get_note(note)
		assert_true(String(n.get("title", "")).length() > 3 and String(n.get("body", "")).length() > 80, note + " title and body")
		var lv: Dictionary = n.get("levels", {})
		for k in ["elementary", "high"]:
			assert_true(String(lv.get(k, "")).length() > 40, "%s: %s text" % [note, k])
		assert_true(String(lv.get("elementary", "")).ends_with("요.") or String(lv.get("elementary", "")).ends_with("요!"), note + ": elementary text in 해요체")
		var concept := Illustrations.concept_for_note(note)
		assert_true(concept != "" and Illustrations.for_concept(concept) != "", "%s: a picture (%s)" % [note, concept])
		for level in Education.LEVELS:
			var qs: Array = Education.hooked("note:" + note, level)
			assert_true(qs.size() >= 1, "%s: a %s quiz" % [note, level])
			for qid in qs:
				var q: Dictionary = Education.question(qid)
				assert_eq(q["choices"].size(), 4, qid + " four choices")
				assert_true(String(q.get("why", "")).length() > 20, qid + " explains the answer")
	var body: String = ScienceNotes.get_note("plant_tracking")["body"] + ScienceNotes.text("plant_tracking", "high")
	for word in ["해바라기", "미모사", "팽압"]:
		assert_true(body.contains(word), "plant_tracking speaks of " + word)
	body = ScienceNotes.get_note("carnivorous_plant")["body"] + ScienceNotes.text("carnivorous_plant", "high")
	for word in ["파리지옥", "감각털", "벌레잡이"]:
		assert_true(body.contains(word), "carnivorous_plant speaks of " + word)

# ------------------------------------------------------------------ the warm-up
func test_the_warm_up_record_covers_the_new_plants() -> void:
	expect_error("material_get_instance_shader_parameters")
	expect_error("Parameter \"material\" is null")
	var q0 := GameState.quality
	for q in ["high", "low"]:
		var known := {}
		for r in Warmup.recorded(q):
			known[r["sig"]] = r.get("planets", {})
		for id in ["tide_eyebloom", "vine_maw", "sun_eyebloom", "relic_maw"]:
			var sp: Dictionary = Species.by_id(id)
			var w = await _world(sp["planet"])
			GameState.quality = q
			var c := _spawn(w, id, _land(w.hf))
			var missing := []
			for e in Warmup.draws(c, Warmup.world_context(q)):
				if Warmup.recipe(e).is_empty():
					continue
				if not known.has(e["sig"]) or not (known[e["sig"]] as Dictionary).has(sp["planet"]):
					missing.append("%s %s" % [e["node"].name, e["sig"].substr(0, 80)])
			assert_eq(missing, [], "%s (%s): its draws are warmed for %s" % [id, q, sp["planet"]])
			GameState.quality = q0
			await _free(w)
	GameState.quality = q0

# ------------------------------------------------------------------ the phone pack
## H4: the two plant models and their sounds took the phone pack over its 180 MB budget (182.0 MB). The
## ending stills (1280x720 renders, 12 of them) were stored losslessly, about 0.56 MB each; as lossy
## WebP at quality 0.9, as the v4.6 shop icons, they keep 43-48 dB PSNR and the pack ends near 176 MB.
func test_the_story_stills_are_lossy_for_the_phone_pack() -> void:
	var dir := DirAccess.open("res://assets/story")
	var n := 0
	for f in dir.get_files():
		if not f.ends_with(".png.import"):
			continue
		n += 1
		var cfg := ConfigFile.new()
		assert_eq(cfg.load("res://assets/story/" + f), OK, f)
		assert_eq(int(cfg.get_value("params", "compress/mode", 0)), 1, f + ": lossy (compress/mode=1)")
		assert_near(float(cfg.get_value("params", "compress/lossy_quality", 0.0)), 0.9, 0.001, f + ": quality 0.9")
	assert_eq(n, 12, "the twelve ending stills")

# ------------------------------------------------------------------ caves
## Final review: a cave room is no place for a rooted plant. The cave guardians are the planet's
## hostile (or cave) species, so the new snapping pitchers of Verdant's swamp and Mnemosyne's ruins
## would stand in the rock rooms; the rooted plants ("move": "static") are left to the surface, and the
## animal horrors still guard as in v4.4.
func test_rooted_plants_never_guard_a_cave() -> void:
	for pid in ["aether", "verdant", "solaris", "mnemosyne"]:
		GameState.reset()
		var cw = load("res://scripts/cave/cave_world.gd").new()
		cw.headless_fast = true
		tree.root.add_child(cw)
		await tree.process_frame
		cw.build(pid)
		assert_true(not cw.creatures.is_empty(), pid + ": the cave has its guardians")
		for c in cw.creatures:
			assert_true(c.species["move"] != "static", "%s: %s is rooted and does not guard a cave room" % [pid, c.species["id"]])
		cw.queue_free()
		await tree.process_frame
