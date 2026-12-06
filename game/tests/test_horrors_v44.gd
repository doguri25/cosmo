extends "res://tests/test_case.gd"
## v4.4 §2: animal-form cosmic horrors. Six or more species that read as an animal at first glance
## and are wrong in shape and behaviour (scripts/creatures/horror_creature.gd), four or more new
## archetype models (tools/blender/gen_v44_horrors.py), mostly on Abyssia plus one or two round the
## ruins of another world. New behaviours: a head that turns further than a neck can (gaze), a herd
## that moves as one body (unison), a stalker that freezes while watched and creeps while not
## (stalk), a face that splits open as its warning (split), and a bird that copies the explorer's
## footsteps (mimic). Hostile ones keep every v4.2 rule (warning, windup >= 0.6 s with a sound,
## retreat, HUD marks, no attack in menus). Every species teaches one real piece of science.

const Species = preload("res://data/species.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Education = preload("res://data/education.gd")
const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const DIR := "res://assets/models/creatures/creature_%s%s.glb"
const DT := 1.0 / 30.0
const FIELDS := ["id", "planet", "zone", "name", "latin", "biome", "wavelength", "biochem", "value_cr", "value_sp", "max_hp",
	"color", "dna", "desc", "deep_note", "archetype", "move", "aggressive", "scale", "note"]
const BEHAVIOURS := ["gaze", "unison", "stalk", "split", "mimic"]
## The nodes each new archetype's animation drives.
const NODES := {
	"eye_antler": ["Head", "Leg_0", "Leg_1", "Leg_2", "Leg_3"],
	"split_hound": ["Head", "Face_L", "Face_R", "Inner", "Leg_0", "Leg_1", "Leg_2", "Leg_3"],
	"stilt_hare": ["Head", "Leg_0", "Leg_1", "Leg_2", "Leg_3"],
	"hollow_stag": ["Head", "Pulse", "Leg_0", "Leg_1", "Leg_2", "Leg_3"],
	"echo_bird": ["Head", "Leg_0", "Leg_1"],
}

## A test world with a pod (planet_world's pod_position) for the safety rule.
class PodWorld extends "res://tests/fake_world.gd":
	var pod := Vector3(1e6, 0, 1e6)
	func pod_position() -> Vector3:
		return pod

## Stands in for ExplorerTools: the laser is firing, its beam ending at `end`.
class FiringTools extends RefCounted:
	var end := Vector3.ZERO
	func firing() -> bool:
		return true
	func beam_end() -> Vector3:
		return end

static func horrors() -> Array:
	return Species.ALL.filter(func(s): return s.get("added", "") == "v4.4")

static func _by_horror(kind: String) -> Array:
	return horrors().filter(func(s): return s.get("horror", "") == kind)

func _world(id: String, script: Variant = "res://tests/fake_world.gd") -> Node:
	GameState.reset()
	GameState.current_planet = id   # v4.7 §H3: the map's stars temper a horror (planet_world.load_planet sets this)
	var w = (load(script) if script is String else script).new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	w.player.set_physics_process(false)   # the test places the explorer itself
	return w

func _free(w) -> void:
	HorrorCreature.clock_override = -1.0
	w.queue_free()
	await tree.process_frame

## A flat stretch of dry land with room around it (60 m by 60 m above the water).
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

## The explorer looks straight at p (or turns its back on it).
func _look(w, p: Vector3, away := false) -> void:
	var d: Vector3 = p - w.player.global_position
	if away:
		d = -d
	w.player.set_look(atan2(-d.x, -d.z), 0.0)

func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

# ------------------------------------------------------------------ data
func test_six_horror_species_mostly_on_abyssia() -> void:
	var hs := horrors()
	assert_true(hs.size() >= 6, "6+ animal-form horror species (%d)" % hs.size())
	var abyssia := hs.filter(func(s): return s["planet"] == "abyssia")
	var away := hs.filter(func(s): return s["planet"] != "abyssia")
	assert_true(abyssia.size() >= 4 and abyssia.size() > away.size(), "mostly on Abyssia (%d of %d)" % [abyssia.size(), hs.size()])
	assert_true(away.size() >= 1 and away.size() <= 2, "1-2 round the ruins of another world (%d)" % away.size())
	for s in away:
		assert_eq(s["zone"], "ruins", s["id"] + " lives round ruins or fossils")
		var L: Dictionary = Layout.get_planet(s["planet"])
		assert_true(L.has("ruins") or L.has("horror"), "%s: %s has ruins or fossils" % [s["id"], s["planet"]])
	assert_true(hs.any(func(s): return s["aggressive"]) and hs.any(func(s): return not s["aggressive"]), "passive and hostile ones")
	var kinds := {}
	var names := {}
	for s in Species.codex():
		names[s["name"]] = names.get(s["name"], 0) + 1
	for s in hs:
		kinds[s.get("horror", "")] = true
		assert_true(BEHAVIOURS.has(s.get("horror", "")), "%s has a horror behaviour (%s)" % [s["id"], s.get("horror", "")])
		for k in FIELDS:
			assert_true(s.has(k), "%s has %s" % [s["id"], k])
			if s.has(k) and s[k] is String:
				assert_true(String(s[k]).length() > 0, "%s %s is filled in" % [s["id"], k])
		assert_eq(names.get(s["name"], 0), 1, s["id"] + " has a unique name")
		assert_true(RegEx.create_from_string("[가-힣]").search(s["name"]) != null, s["id"] + " Korean name")
		assert_true(String(s["desc"]).length() >= 30 and String(s["deep_note"]).length() >= 30, s["id"] + " codex text")
		assert_true(RegEx.create_from_string("^[0-9~]+nm$").search(s["wavelength"]) != null, s["id"] + " wavelength")
		assert_true(Species.ARCHETYPES.has(s["archetype"]), s["id"] + " archetype listed")
		assert_true(ResourceLoader.exists(DIR % [s["archetype"], ""]) and ResourceLoader.exists(DIR % [s["archetype"], "_lod"]), s["id"] + " near and far model")
		assert_true(Species.for_planet(s["planet"]).has(s) and Species.codex().has(s), s["id"] + " lives on its planet and is in the codex")
		if s["aggressive"]:
			assert_true(s.get("attack", "bite") in ["bite", "charge", "spit"], s["id"] + " attack kind")
			assert_true(float(s.get("territory", 0.0)) >= 10.0, s["id"] + " defends a territory")
			assert_true(int(s.get("max", 99)) <= 4, s["id"] + " is rare")
	assert_true(kinds.size() >= 3, "3+ new behaviours (%s)" % str(kinds.keys()))
	var fresh := {}
	for s in hs:
		if not Species.ALL.any(func(o): return o.get("added", "") != "v4.4" and o["archetype"] == s["archetype"]):
			fresh[s["archetype"]] = true
	assert_true(fresh.size() >= 4, "4+ new archetypes (%s)" % str(fresh.keys()))

func test_every_horror_teaches_one_piece_of_science() -> void:
	var notes := {}
	for s in horrors():
		var note: String = s.get("note", "")
		assert_true(ScienceNotes.ALL.has(note), "%s science note %s exists" % [s["id"], note])
		assert_false(notes.has(note), "%s teaches its own topic (%s)" % [s["id"], note])
		notes[note] = true
		var n: Dictionary = ScienceNotes.get_note(note)
		assert_true(String(n.get("title", "")).length() > 3 and String(n.get("body", "")).length() > 80, note + " title and body")
		var lv_text: Dictionary = n.get("levels", {})
		assert_true(lv_text.has("elementary") and lv_text.has("high"), note + " has elementary and high school texts")
		for lv in Education.LEVELS:
			var qs: Array = Education.hooked("note:" + note, lv)
			assert_true(qs.size() >= 1, "%s: note %s has a %s quiz" % [s["id"], note, lv])
			for qid in qs:
				var q: Dictionary = Education.question(qid)
				assert_eq(q["choices"].size(), 4, qid + " four choices")
				assert_true(int(q["answer"]) >= 0 and int(q["answer"]) < 4, qid + " answer in range")
				assert_true(String(q.get("why", "")).length() > 20, qid + " explains the answer")
				assert_false(Education.concept(q["concept"]).is_empty(), qid + " concept exists")
	var ids := {}
	for q in Education.QUIZ:
		assert_false(ids.has(q["id"]), "unique quiz id " + q["id"])
		ids[q["id"]] = true

# ------------------------------------------------------------------ models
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

func test_new_archetype_models_within_the_v42_budget() -> void:
	for a in NODES:
		assert_true(Species.ARCHETYPES.has(a), a + " is an archetype")
		var m: Node3D = (load(DIR % [a, ""]) as PackedScene).instantiate()
		var t := _tris(m)
		assert_true(t >= 2500 and t <= 8000, "%s: %d triangles (2.5-8k)" % [a, t])
		for nm in NODES[a]:
			assert_true(m.find_child(nm, true, false) != null, "%s has %s" % [a, nm])
		for i in 4:
			var leg := m.find_child("Leg_%d" % i, true, false) as Node3D
			if leg:
				assert_true((leg.position.x > 0.0) == (i % 2 == 0), "%s Leg_%d on its side" % [a, i])
		var tex := CreatureLook.atlas_of(m)
		assert_true(tex.get("albedo") is Texture2D and tex.get("normal") is Texture2D, a + " baked albedo and normal atlas")
		if tex.get("albedo") is Texture2D:
			assert_true((tex["albedo"] as Texture2D).get_width() <= 512, a + " atlas 512²")
			assert_true((tex["albedo"] as Texture2D).get_image().is_compressed(), a + " atlas VRAM-compressed")
		var glow := false
		for mi in m.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var b: Material = mi.mesh.surface_get_material(s)
				glow = glow or (b != null and b.resource_name.begins_with("Glow"))
		assert_true(glow, a + " has glowing parts")
		m.free()
		var far: Node3D = (load(DIR % [a, "_lod"]) as PackedScene).instantiate()
		var tf := _tris(far)
		assert_true(tf > 100 and tf <= 1500, "%s far model (%d)" % [a, tf])
		assert_eq(far.find_children("*", "MeshInstance3D", true, false).size(), 1, a + " far model is one piece")
		far.free()

# ------------------------------------------------------------------ gaze: the head turns too far
func test_gaze_head_turns_further_than_a_neck_allows() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	assert_true(at != Vector2.INF, "found open ground")
	var deer := _spawn(w, _by_horror("gaze")[0]["id"], at)
	var grazer := _spawn(w, "dusk_grazer", at + Vector2(0, 40))
	assert_true(deer is HorrorCreature and not (grazer is HorrorCreature), "the horror has its own behaviour")
	var yaw0: float = deer.rotation.y
	var early := 0.0
	for i in 150:
		_put(w, at + Vector2(-3, -14))   # behind the deer (it faces +Z), close enough to stare
		deer._process(DT)
		grazer._process(DT)
		if i == 3:
			early = absf(deer.head.rotation.y)
	var turn := absf(wrapf(deer.head.rotation.y, -PI, PI))
	assert_true(turn > deg_to_rad(120.0), "its head turns round to watch from behind (%.0f°)" % rad_to_deg(turn))
	assert_true(absf(deer.head.rotation.z) > 0.2, "and tilts, owl-like, so the turn reads from behind (%.2f)" % deer.head.rotation.z)
	assert_true(early < turn * 0.5, "slowly, not at once (%.0f° after 4 frames)" % rad_to_deg(early))
	assert_true(absf(wrapf(deer.rotation.y - yaw0, -PI, PI)) < 0.05, "the body stays put while it stares")
	assert_true(_flat(deer.global_position, Vector3(deer.home)) < 0.3, "it stopped grazing to stare")
	for i in 150:
		_put(w, at + Vector2(-3, 26))
		grazer._process(DT)
	assert_true(absf(grazer.head.rotation.y) <= Creature.HEAD_TURN_MAX + 0.01, "an ordinary animal's head stops at 70°")
	await _free(w)

## v4.5 (deferred v4.4 #10): the head stops at GAZE_TURN on each side; an explorer crossing the blind
## wedge straight behind the deer flipped its target from +170° to −170°, and the head swung 340° the
## long way round through the front. It now waits on its side until the explorer is well round.
func test_gaze_head_does_not_swing_round_when_the_explorer_crosses_behind() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	assert_true(at != Vector2.INF, "found open ground")
	var deer = _spawn(w, _by_horror("gaze")[0]["id"], at)
	for i in 200:
		_put(w, at + Vector2(1.0, -14))   # straight behind, a little to one side
		deer._process(DT)
	var side := signf(deer._gaze_yaw)
	assert_true(absf(deer._gaze_yaw) > deg_to_rad(160.0), "it watches over its shoulder (%.0f°)" % rad_to_deg(deer._gaze_yaw))
	var least := absf(deer._gaze_yaw)
	for i in 120:
		_put(w, at + Vector2(-1.0, -14))   # a step across the line behind it
		deer._process(DT)
		least = minf(least, absf(deer._gaze_yaw) if signf(deer._gaze_yaw) == side else 0.0)
	assert_true(least > deg_to_rad(150.0), "the head stays over the same shoulder (it came down to %.0f°)" % rad_to_deg(least))
	for i in 300:
		_put(w, at + Vector2(-12, -2))   # well round on the other side: now it turns
		deer._process(DT)
	assert_true(signf(deer._gaze_yaw) == -side and absf(deer._gaze_yaw) > deg_to_rad(60.0), "and follows to the other side once the explorer is well round (%.0f°)" % rad_to_deg(deer._gaze_yaw))
	await _free(w)

func test_antler_eyes_blink_slowly_together() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	var id: String = _by_horror("gaze")[0]["id"]
	var a := _spawn(w, id, at)
	var b := _spawn(w, id, at + Vector2(12, 0))
	_put(w, at + Vector2(0, 60))
	var mats := []
	for c in [a, b]:
		var list := []
		for mi in c._model.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var base: Material = mi.mesh.surface_get_material(s)
				if base and base.resource_name.begins_with("GlowEye"):
					list.append(mi.get_surface_override_material(s))
		assert_true(not list.is_empty(), "the antler eyes have their own material")
		mats.append(list)
	HorrorCreature.clock_override = 0.0
	var lo := 1e9
	var hi := 0.0
	var dips := 0
	var was_open := true
	var open_n := 0
	var n := 0
	while HorrorCreature.clock_override < 30.0:
		HorrorCreature.clock_override += 0.05
		a._process(0.05)
		b._process(0.05)
		var ea: float = (mats[0][0] as StandardMaterial3D).emission_energy_multiplier
		var eb: float = (mats[1][0] as StandardMaterial3D).emission_energy_multiplier
		assert_near(ea, eb, 1e-4, "both deer blink at the same moment (t %.2f)" % HorrorCreature.clock_override)
		lo = minf(lo, ea)
		hi = maxf(hi, ea)
		var open := ea > hi * 0.9
		if was_open and ea < hi * 0.3:
			dips += 1
		was_open = open or (was_open and ea >= hi * 0.3)
		if open:
			open_n += 1
		n += 1
	assert_true(lo < hi * 0.2, "the eyes close (%.2f of %.2f)" % [lo, hi])
	assert_true(dips >= 2 and dips <= 8, "a slow blink every few seconds (%d in 30 s)" % dips)
	assert_true(open_n > n * 0.7, "open most of the time (%d of %d)" % [open_n, n])
	await _free(w)

# ------------------------------------------------------------------ stalk: freezes while watched
func _stalker_to_chase(w, c: Creature, off: Vector2) -> void:
	var h := Vector2(c.home.x, c.home.z)
	for i in int(5.0 / DT):
		_put(w, h + off)
		_look(w, c.aim_point(), true)
		c._process(DT)
		if c.state == "chase":
			return

func test_stalker_freezes_while_watched_and_creeps_while_not() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	var c := _spawn(w, _by_horror("stalk")[0]["id"], at)
	assert_true(c.is_hostile(), "the stalker is hostile")
	_stalker_to_chase(w, c, Vector2(11, 0))
	assert_eq(c.state, "chase", "it gives chase after its warning")
	var stand := Vector2(c.home.x, c.home.z) + Vector2(11, 0)
	# watched: not a twitch
	_put(w, stand)
	_look(w, c.aim_point())
	var p0: Vector3 = c.global_position
	var legs0: Array = c._legs.map(func(l): return (l as Node3D).rotation.x)
	var w0: int = c.brain.windups
	for i in 60:
		_put(w, stand)
		_look(w, c.aim_point())
		c._process(DT)
	assert_true(c.watched(), "it knows it is watched")
	assert_true(_flat(c.global_position, p0) < 0.02, "frozen while watched (moved %.3f m)" % _flat(c.global_position, p0))
	assert_true(c._legs.map(func(l): return (l as Node3D).rotation.x) == legs0, "legs frozen mid-step")
	assert_eq(c.brain.windups, w0, "no windup while watched")
	# back turned: it creeps closer, clicking
	var d0: float = _flat(c.global_position, w.player.global_position)
	var clicks0: int = c.cues.filter(func(q): return q == "click").size()
	for i in 45:
		_put(w, stand)
		_look(w, c.aim_point(), true)
		c._process(DT)
	assert_false(c.watched(), "unwatched with the explorer's back turned")
	var d1: float = _flat(c.global_position, w.player.global_position)
	assert_true(d0 - d1 > 1.0, "it creeps closer while unwatched (%.1f -> %.1f m)" % [d0, d1])
	assert_true(d0 - d1 < 7.0 * 1.5, "slower than the explorer walks")
	assert_true(c.cues.filter(func(q): return q == "click").size() > clicks0, "its knees click as it creeps (a sound cue)")
	await _free(w)

func test_stalker_never_strikes_while_watched_and_warns_before_it_strikes() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	var c := _spawn(w, _by_horror("stalk")[0]["id"], at)
	_stalker_to_chase(w, c, Vector2(11, 0))
	var h := Vector2(c.home.x, c.home.z)
	var suit0 := GameState.suit
	# let it get within reach behind the explorer, then turn round as it winds up
	var cancelled := false
	var t := 0.0
	while t < 12.0 and not cancelled:
		var stand := Vector2(c.global_position.x, c.global_position.z) + Vector2(1.6, 0)
		_put(w, h + Vector2(1.6, 0) if c.brain.phase == "" else stand)
		_look(w, c.aim_point(), c.brain.phase != "windup" or c.brain.phase_t < 0.3)
		c._process(DT)
		t += DT
		if c.brain.phase == "windup" and c.brain.phase_t >= 0.3:
			for i in 12:
				_look(w, c.aim_point())
				c._process(DT)
			cancelled = c.brain.phase == ""
	assert_true(cancelled, "turning round during its windup stops the attack")
	assert_true(GameState.suit >= suit0 - 0.01, "no hit while watched")
	# now keep the back turned: windup with a sound, at least 0.6 s, then the strike
	var windup := -1.0
	var hit := -1.0
	var cue_at := -1.0
	var threat2 := false
	t = 0.0
	var stand2 := Vector2(c.global_position.x, c.global_position.z) + Vector2(1.6, 0)
	while t < 10.0 and hit < 0.0:
		_put(w, stand2)
		_look(w, c.aim_point(), true)
		var n_cues: int = c.cues.size()
		c._process(DT)
		t += DT
		if c.brain.phase == "windup" and windup < 0.0:
			windup = t
		if windup > 0.0 and cue_at < 0.0 and c.cues.size() > n_cues:
			cue_at = t
		threat2 = threat2 or c.threat_level() == 2
		if GameState.suit < suit0 - 0.01:
			hit = t
	assert_true(windup > 0.0 and hit > 0.0, "it attacks an explorer who keeps their back turned")
	assert_true(hit - windup >= 0.6 - 0.001, "after a windup of %.2f s (>= 0.6)" % (hit - windup))
	assert_true(cue_at > 0.0 and cue_at - windup < 0.1, "the windup is heard at once")
	assert_true(threat2, "the HUD shows the attack coming")
	await _free(w)

# ------------------------------------------------------------------ unison: a herd as one body
func test_unison_herd_moves_as_one_body() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	var id: String = _by_horror("unison")[0]["id"]
	var herd := []
	for k in 4:
		herd.append(_spawn(w, id, at + Vector2(k * 9.0 - 13.0, (k % 2) * 7.0)))
	_put(w, at + Vector2(0, 80))
	var lead: HorrorCreature = herd[0]
	assert_eq(lead.herd_members().size(), 4, "the four join one herd")
	for c in herd:
		assert_true(_flat(c.global_position, lead.global_position) < 14.0, "they stand together (%.1f m)" % _flat(c.global_position, lead.global_position))
	var offs := herd.map(func(c): return c.global_position - lead.global_position)
	HorrorCreature.clock_override = 0.0
	var moved := 0.0
	var still_frames := 0
	var turned := false
	var yaw0: float = lead.rotation.y
	for f in 600:
		HorrorCreature.clock_override += DT
		var before: Vector3 = lead.global_position
		for c in herd:
			c._process(DT)
		var step := _flat(lead.global_position, before)
		moved += step
		if step < 1e-4:
			still_frames += 1
		turned = turned or absf(wrapf(lead.rotation.y - yaw0, -PI, PI)) > 0.5
		for i in herd.size():
			var c: HorrorCreature = herd[i]
			assert_near(c.rotation.y, lead.rotation.y, 1e-4, "same heading (frame %d)" % f)
			assert_near(c.head.rotation.y, lead.head.rotation.y, 1e-4, "heads turn together (frame %d)" % f)
			assert_near((c._legs[0] as Node3D).rotation.x, (lead._legs[0] as Node3D).rotation.x, 1e-4, "legs in step (frame %d)" % f)
			assert_near(c._pulse.scale.x, lead._pulse.scale.x, 1e-4, "the lights inside beat together (frame %d)" % f)
			var off: Vector3 = c.global_position - lead.global_position
			assert_true(Vector2(off.x - offs[i].x, off.z - offs[i].z).length() < 0.05, "the formation holds (frame %d)" % f)
		if failures.size() > 8:
			break
	assert_true(moved > 3.0, "the herd walks (%.1f m)" % moved)
	assert_true(still_frames > 60, "and stops, all at once (%d still frames)" % still_frames)
	assert_true(turned, "and turns, all at once")
	await _free(w)

# ------------------------------------------------------------------ mimic: copies the explorer's footsteps
func test_mimic_copies_the_explorers_footsteps() -> void:
	var w = await _world("mnemosyne")
	var at := _land(w.hf)
	var bird := _spawn(w, _by_horror("mimic")[0]["id"], at)
	var me := at + Vector2(14, 0)
	_put(w, me)
	for i in 60:   # the explorer stands still: so does the bird, and it makes no sound
		bird._process(DT)
	var p0: Vector3 = bird.global_position
	assert_eq(bird.echo_steps, 0, "no steps of its own")
	assert_true(_flat(bird.global_position, Vector3(at.x, 0, at.y)) < 0.01, "standing still")
	# the explorer walks away: a footstep every 0.45 s
	var steps := 0
	var t := 0.0
	var last_step := -1.0
	var delays := []
	var heard := 0
	var seen_steps: int = bird.echo_steps
	while t < 6.0:
		if t - last_step >= 0.45:
			last_step = t
			Audio.footstep("gravel")
			steps += 1
		me += Vector2(3.0 * DT, 0.0)
		_put(w, me)
		var n0: int = Audio.started
		bird._process(DT)
		t += DT
		if bird.echo_steps > seen_steps:
			seen_steps = bird.echo_steps
			delays.append(t - last_step)
			if Audio.started > n0 and Audio.recent[-1].begins_with("step_gravel"):
				heard += 1
	assert_true(absi(bird.echo_steps - steps) <= 1, "a step for every footstep (%d of %d)" % [bird.echo_steps, steps])
	assert_true(heard >= bird.echo_steps - 1, "each one sounds like the explorer's own (%d)" % heard)
	for d in delays:
		assert_true(d > 0.05 and d < 0.45, "a beat late (%.2f s)" % d)
	var d_follow: float = _flat(bird.global_position, w.player.global_position)
	assert_true(_flat(bird.global_position, p0) > 2.0, "it followed")
	assert_true(d_follow > 8.0 and d_follow < 20.0, "keeping its distance (%.1f m)" % d_follow)
	# the explorer stops: the bird stops with it
	var p1: Vector3 = bird.global_position
	var n_steps: int = bird.echo_steps
	for i in 60:
		_put(w, me)
		bird._process(DT)
	assert_true(bird.echo_steps <= n_steps + 1, "at most one late step after the explorer stops")
	assert_true(_flat(bird.global_position, p1) < 1.5, "then stands still")
	# the explorer walks at it: it steps back in the same rhythm
	t = 0.0
	last_step = -1.0
	var start_d: float = _flat(bird.global_position, w.player.global_position)
	var to_bird := Vector2(bird.global_position.x - me.x, bird.global_position.z - me.y).normalized()
	while t < 3.0:
		if t - last_step >= 0.45:
			last_step = t
			Audio.footstep("gravel")
		me += to_bird * 3.0 * DT
		_put(w, me)
		bird._process(DT)
		t += DT
	assert_true(_flat(bird.global_position, w.player.global_position) > 7.0, "it backs away as the explorer comes (%.1f -> %.1f m)" % [start_d, _flat(bird.global_position, w.player.global_position)])
	await _free(w)

# ------------------------------------------------------------------ split: the face opens as a warning
func test_split_face_opens_as_its_warning() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	var c := _spawn(w, _by_horror("split")[0]["id"], at)
	var fl := c._model.find_child("Face_L", true, false) as Node3D
	var fr := c._model.find_child("Face_R", true, false) as Node3D
	assert_true(fl != null and fr != null and fl.get_parent() == c.head, "the face halves turn with the head")
	_put(w, at + Vector2(60, 0))
	for i in 30:
		c._process(DT)
	assert_true(c.face_open() < 0.05, "closed at rest (%.2f)" % c.face_open())
	var h := Vector2(c.home.x, c.home.z)
	var dist := 30.0
	var t := 0.0
	var alert_open := -1.0
	var windup := -1.0
	var wide := -1.0
	var hit := -1.0
	var split_cue := -1.0
	var suit0 := GameState.suit
	while t < 25.0 and hit < 0.0:
		dist = maxf(1.8, dist - 3.0 * DT)
		_put(w, h + Vector2(dist, 0))
		var n_cues: int = c.cues.size()
		c._process(DT)
		t += DT
		if c.state == "alert" and alert_open < 0.0 and t > 0.5:
			alert_open = c.face_open()
		if c.brain.phase == "windup" and windup < 0.0:
			windup = t
		if c.cues.size() > n_cues and c.cues[-1] == "split" and split_cue < 0.0:
			split_cue = t
		if windup > 0.0 and wide < 0.0 and c.face_open() > 0.6:
			wide = t
		if GameState.suit < suit0 - 0.01:
			hit = t
	assert_true(alert_open > 0.02 and alert_open < 0.4, "a crack of light while it warns (%.2f)" % alert_open)
	assert_true(windup > 0.0 and wide > windup, "the face opens wide in the windup")
	assert_true(hit - windup >= 0.6 - 0.001, "%.2f s of windup before the bite" % (hit - windup))
	assert_true(wide < hit - 0.2, "wide open well before it bites (%.2f s before)" % (hit - wide))
	assert_true(split_cue > 0.0 and absf(split_cue - windup) < 0.1, "a sound as the face splits")
	# H2: the whole face peels back from a hinge at the brow: snout tips part, jaw edges swing out and up
	var tip := Vector3(0, -0.12, 0.3)   # the snout end, from the hinge (Godot: +Z forward, +Y up)
	var jaw := Vector3(0, -0.2, 0.12)   # the lower jaw edge
	var c2 := _spawn(w, _by_horror("split")[0]["id"], at + Vector2(40, 40))
	var fl2 := c2._model.find_child("Face_L", true, false) as Node3D
	var fr2 := c2._model.find_child("Face_R", true, false) as Node3D
	var gap0: float = (fl2.transform * tip).distance_to(fr2.transform * tip)
	var gap1: float = (fl.transform * tip).distance_to(fr.transform * tip)
	assert_true(gap1 - gap0 > 0.15, "the snout splits wide (%.2f -> %.2f m)" % [gap0, gap1])
	assert_true((fl.transform * jaw).x > (fl2.transform * jaw).x + 0.05 and (fr.transform * jaw).x < (fr2.transform * jaw).x - 0.05,
		"each jaw half swings out to its own side")
	assert_true((fl.transform * jaw).y > (fl2.transform * jaw).y, "and up, peeling back from the brow hinge")
	var in1 := c._model.find_child("Inner", true, false) as Node3D
	var in2 := c2._model.find_child("Inner", true, false) as Node3D
	assert_true(in1 != null and in1.get_parent() == c.head, "the inner face turns with the head")
	if in1 and in2:
		assert_true(in1.position.z - in2.position.z > 0.06, "the inner face pushes forward through the gap (%.2f m)" % (in1.position.z - in2.position.z))
	await _free(w)

# ------------------------------------------------------------------ hostile rules (v4.2)
func test_hostile_horrors_keep_the_v42_rules() -> void:
	var ids := horrors().filter(func(s): return s["aggressive"]).map(func(s): return s["id"])
	assert_true(ids.size() >= 2, "two or more hostile horrors")
	for id in ids:
		# warns first, HUD threat, telegraphed bite (back turned so a stalker comes too)
		var w = await _world("abyssia")
		var at := _land(w.hf)
		var c := _spawn(w, id, at)
		var h := Vector2(c.home.x, c.home.z)
		var dist := 30.0
		var t := 0.0
		var alert := -1.0
		var chase := -1.0
		var windup := -1.0
		var hit := -1.0
		var hud1 := false
		var suit0 := GameState.suit
		while t < 40.0 and hit < 0.0:
			dist = maxf(1.6, dist - 3.0 * DT)
			var p := h + Vector2(dist, 0) if c.brain.state != "chase" else Vector2(c.global_position.x, c.global_position.z) + Vector2(minf(dist, 1.6), 0)
			_put(w, p)
			_look(w, c.aim_point(), true)
			c._process(DT)
			t += DT
			if c.state == "alert" and alert < 0.0:
				alert = t
			hud1 = hud1 or (c.state == "alert" and c.threat_level() >= 1)
			if c.state == "chase" and chase < 0.0:
				chase = t
			if c.brain.phase == "windup" and windup < 0.0:
				windup = t
			if GameState.suit < suit0 - 0.01:
				hit = t
		assert_true(alert > 0.0 and chase > alert, "%s warns before it chases" % id)
		assert_true(hud1, id + " shows on the HUD while it warns")
		assert_true(hit > 0.0 and hit - windup >= 0.6 - 0.001, "%s: windup %.2f s before the hit" % [id, hit - windup])
		# a menu open: postures only
		c.brain = Creature.Brain.new(c.brain.kind, c.brain.territory, c.brain.reach)
		GameState.suit = 100.0
		w.ui_open = true
		var windups0: int = c.brain.windups
		for i in int(6.0 / DT):
			_put(w, Vector2(c.global_position.x, c.global_position.z) + Vector2(1.6, 0))
			_look(w, c.aim_point(), true)
			c._process(DT)
		assert_eq(c.brain.windups, windups0, id + " never winds up while a menu is open")
		assert_true(GameState.suit >= 100.0 - 0.01, id + " no damage while a menu is open")
		w.ui_open = false
		# the laser sends it away
		c.receive_laser(1.0)
		assert_eq(c.state, "retreat", id + " retreats from the laser")
		await _free(w)
		# safe at the pod
		var pw = await _world("abyssia", PodWorld)
		var c2 := _spawn(pw, id, at)
		pw.pod = Vector3(at.x + 6.0, 0.0, at.y)
		for i in int(4.0 / DT):
			_put(pw, at + Vector2(6, 0))
			_look(pw, c2.aim_point(), true)
			c2._process(DT)
		assert_true(c2.state in ["wander", "idle", "retreat"], "%s leaves the explorer alone by the pod (%s)" % [id, c2.state])
		await _free(pw)

# ------------------------------------------------------------------ ultra-black fur
func test_ultra_black_fur_reads_as_a_silhouette() -> void:
	var black := horrors().filter(func(s): return s.get("look", "") == "ultra_black")
	assert_eq(black.size(), 1, "one ultra-black species")
	var w = await _world("mnemosyne")
	var at := _land(w.hf)
	var c := _spawn(w, black[0]["id"], at)
	var plain_sp: Dictionary = horrors().filter(func(s): return s["archetype"] == black[0]["archetype"] and s.get("look", "") == "")[0]
	var plain := _spawn(w, plain_sp["id"], at + Vector2(10, 0))
	var skins := 0
	var plain_sig := {}
	for mi in plain._model.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var base: Material = mi.mesh.surface_get_material(s)
			if base and base.resource_name.begins_with("Skin"):
				plain_sig[Warmup.signature(mi.get_surface_override_material(s))] = true
	for mi in c._model.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var base: Material = mi.mesh.surface_get_material(s)
			var m := mi.get_surface_override_material(s) as StandardMaterial3D
			if base and base.resource_name.begins_with("Skin"):
				skins += 1
				assert_true(m.albedo_color.get_luminance() < 0.03, "%s swallows the light (%.3f)" % [base.resource_name, m.albedo_color.get_luminance()])
				assert_true(m.roughness >= 0.95 and m.metallic_specular <= 0.05, "no sheen")
				assert_true(m.next_pass == null, "no rim light round the silhouette")
				assert_true(plain_sig.has(Warmup.signature(m)), "the same shader as its plain cousin's (no new variant)")
			elif base and base.resource_name.begins_with("Glow"):
				assert_true(m.emission_enabled, "its inner face still glows")
	assert_true(skins >= 2, "the fur is overridden on the near and far model (%d)" % skins)
	await _free(w)

# ------------------------------------------------------------------ where they live
func test_horrors_spawn_where_they_live() -> void:
	var w = await _world("abyssia")
	var list: Array = CreatureSpawner.spawn(w, "abyssia", w.hf, w.layout, w.player)
	var land := Layout.v2(w.layout["landing"])
	var by := {}
	for c in list:
		if c.species.get("added", "") == "v4.4":
			by[c.species["id"]] = by.get(c.species["id"], []) + [c]
			assert_true(c is HorrorCreature, c.species["id"] + " is driven by HorrorCreature")
			assert_true(Vector2(c.home.x, c.home.z).distance_to(land) >= 30.0, c.species["id"] + " not in the landing's safe ring")
			if c.is_hostile():
				assert_true(c.brain != null, c.species["id"] + " has the v4.2 hostile brain")
	for s in horrors().filter(func(s): return s["planet"] == "abyssia"):
		assert_true(by.has(s["id"]), s["id"] + " spawns on Abyssia")
	var sites := Ruins.plan_sites(w.hf, w.layout, "abyssia", GameState.seed_for("%s:ruins" % Regions.seed_key("abyssia", "main")))
	for s in horrors().filter(func(s): return s["planet"] == "abyssia" and s["zone"] == "ruins"):
		for c in by.get(s["id"], []):
			var near := sites.any(func(st): return (st["c"] as Vector2).distance_to(Vector2(c.home.x, c.home.z)) < float(st["r"]) + 70.0)
			assert_true(near, "%s lives by a rib fossil" % s["id"])
	var herd: Array = by.get(_by_horror("unison")[0]["id"], [])
	assert_true(herd.size() >= 3, "a herd of three or more (%d)" % herd.size())
	for c in herd:
		assert_true(_flat(c.home, herd[0].home) < 16.0, "the herd stands together")
	for c in list:
		c.queue_free()
	await _free(w)
	var m = await _world("mnemosyne")
	var list2: Array = CreatureSpawner.spawn(m, "mnemosyne", m.hf, m.layout, m.player)
	var sites2 := Ruins.plan_sites(m.hf, m.layout, "mnemosyne", GameState.seed_for("%s:ruins" % Regions.seed_key("mnemosyne", "main")))
	var found := {}
	for c in list2:
		if c.species.get("added", "") == "v4.4" and c.species["planet"] == "mnemosyne":
			found[c.species["id"]] = true
			var near := sites2.any(func(st): return (st["c"] as Vector2).distance_to(Vector2(c.home.x, c.home.z)) < float(st["r"]) + 70.0)
			assert_true(near, "%s lives round the ruins" % c.species["id"])
	assert_eq(found.size(), horrors().filter(func(s): return s["planet"] == "mnemosyne").size(), "every Mnemosyne horror spawns there")
	for c in list2:
		c.queue_free()
	await _free(m)

# ------------------------------------------------------------------ cost
## Phones: a horror costs about what another animal does per frame (no heavy work per frame).
func test_a_horror_costs_about_what_another_animal_does() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	_put(w, at + Vector2(0, 12))
	var plain := [_spawn(w, "dusk_grazer", at + Vector2(20, 0)), _spawn(w, "gloom_spitter", at + Vector2(-20, 0))]
	var horror := []
	for s in horrors():
		horror.append(_spawn(w, s["id"], at + Vector2(randf_range(-25, 25), randf_range(-25, 25))))
	var cost := func(list: Array) -> float:
		var best := 1e9
		for r in 5:
			var t0 := Time.get_ticks_usec()
			for i in 60:
				for c in list:
					c._process(DT)
			best = minf(best, float(Time.get_ticks_usec() - t0) / (60.0 * list.size()))
		return best
	var a: float = cost.call(plain)
	var b: float = cost.call(horror)
	print("    per animal per frame: ordinary %.1f µs, horror %.1f µs" % [a, b])
	assert_true(b <= a * 2.5 + 40.0, "a horror costs %.1f µs a frame (ordinary %.1f)" % [b, a])
	await _free(w)

# ------------------------------------------------------------------ caves
## The hostile horrors also guard Abyssia's cave rooms: there too they are HorrorCreature (the stalker
## freezes when looked at, the hound's face cracks open) and, as every cave guardian, never attack.
func test_cave_guardians_keep_their_horror_and_never_attack() -> void:
	GameState.reset()
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.headless_fast = true
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build("abyssia")
	var horror: Array = cw.creatures.filter(func(c): return c.species.get("added", "") == "v4.4")
	assert_true(not horror.is_empty(), "horrors among the cave guardians")
	for c in horror:
		assert_true(c is HorrorCreature, c.species["id"] + " keeps its behaviour in the cave")
		c.set_process(false)
	cw.player.set_physics_process(false)
	var suit0 := GameState.suit
	for c in horror:
		var h := Vector2(c.home.x, c.home.z)
		for i in int(12.0 / DT):
			var p := h + Vector2(2.0, 0.0)
			cw.player.global_position = Vector3(p.x, cw.hf.height_at(p.x, p.y) + 1.0, p.y)
			_look(cw, c.aim_point(), true)
			c._process(DT)
		assert_eq(c.brain.windups, 0, c.species["id"] + " never winds up in a cave")
	assert_true(GameState.suit >= suit0, "the cave stays safe")
	cw.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ H2: palette
## The hides are desaturated (bone, ash, bruise violet, void black) and set apart from the glow colour,
## by uniform values only: the same shader as the creature materials they replace. The herd's chest
## light burns brighter, and the herd stands a little taller.
func test_hides_are_desaturated_and_keep_the_shader() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	var plain := _spawn(w, "dusk_grazer", at + Vector2(0, 30))
	var sig := {}
	for mi in plain._model.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			sig[Warmup.signature(mi.get_surface_override_material(s))] = true
	for sp in horrors():
		if sp.get("look", "") == "ultra_black":
			continue
		assert_true(sp.has("hide"), sp["id"] + " has a hide colour")
		var hide := Color(sp.get("hide", "#ffffff"))
		assert_true(hide.s < 0.25, "%s hide is desaturated (s %.2f)" % [sp["id"], hide.s])
		var c := _spawn(w, sp["id"], at + Vector2(randf_range(-20, 20), randf_range(-20, 20)))
		var skins := 0
		for mi in c._model.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var base: Material = mi.mesh.surface_get_material(s)
				var m := mi.get_surface_override_material(s) as StandardMaterial3D
				assert_true(sig.has(Warmup.signature(m)) or base.resource_name.begins_with("SkinEar") or base.resource_name.begins_with("Glow"),
					"%s %s: a shader the creatures already use" % [sp["id"], base.resource_name])
				if base.resource_name.begins_with("Skin"):
					skins += 1
					assert_true(Color(m.albedo_color.r, m.albedo_color.g, m.albedo_color.b).is_equal_approx(hide), "%s %s wears its hide colour" % [sp["id"], base.resource_name])
				elif base.resource_name.begins_with("Glow"):
					assert_true(m.emission.is_equal_approx(Color(sp["color"])), "%s %s glows in the species colour" % [sp["id"], base.resource_name])
		assert_true(skins >= 2, sp["id"] + " hide on the near and far model")
	var hart := _spawn(w, _by_horror("unison")[0]["id"], at + Vector2(-30, 0))
	assert_true(float(hart.species.get("scale", 1.0)) >= 1.1, "the herd stands taller")
	for mi in hart._model.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_material(s).resource_name == "GlowCore":
				assert_true((mi.get_surface_override_material(s) as StandardMaterial3D).emission_energy_multiplier >= 3.0, "the light inside burns bright")
	await _free(w)

## v4.4 review: a glance wavering on the edge of the stalker's watch cone (a touch-look jitter, glancing
## back while walking away) restarted its windup every few frames: 9 windups and 18 sounds in 3 s, the
## HUD attack mark flickering. A windup called off because it is watched rests it a moment first.
func test_a_wavering_glance_does_not_restart_the_windup_every_frame() -> void:
	var w = await _world("abyssia")
	var at := _land(w.hf)
	var c := _spawn(w, _by_horror("stalk")[0]["id"], at)
	_stalker_to_chase(w, c, Vector2(11, 0))
	# bring it within reach behind the explorer
	var t := 0.0
	while t < 12.0 and c.brain.phase != "windup":
		var stand := Vector2(c.global_position.x, c.global_position.z) + Vector2(1.6, 0)
		_put(w, stand)
		_look(w, c.aim_point(), true)
		c._process(DT)
		t += DT
	assert_eq(c.brain.phase, "windup", "it winds up behind the explorer's back")
	var stand2 := Vector2(c.global_position.x, c.global_position.z) + Vector2(1.6, 0)
	var w0: int = c.brain.windups
	var cues0: int = c.cues.size()
	for i in 90:   # 3 s, the glance flipping every 0.15 s
		_put(w, stand2)
		_look(w, c.aim_point(), (i / 5) % 2 == 0)
		c._process(DT)
	var restarts: int = c.brain.windups - w0
	var sounds: int = c.cues.size() - cues0
	print("    3 s of a wavering glance: %d windups, %d sounds" % [restarts, sounds])
	assert_true(restarts <= 3, "a wavering glance restarts the windup at most every ~0.8 s (%d in 3 s)" % restarts)
	assert_true(sounds <= 4, "the knees do not chatter on every flicker (%d sounds in 3 s)" % sounds)
	await _free(w)
