extends "res://tests/test_case.gd"
## v4.7 §H3: a horror's temper follows the stars of the map it is met on. On a one-star world a
## cosmic horror warns longer, keeps a smaller territory, winds up longer, moves slower, gives up
## sooner and bites for about a third; from three stars on it is the v4.2 hostile it always was.
## The stars are the visited planet's "difficulty" (0, the hub, counts as one); a region uses its
## planet's, and the gate world (four stars) is full strength whatever lives there. Only species with
## a "horror" key are tempered; every other hostile keeps its v4.2 values.

const Species = preload("res://data/species.gd")
const Temper = preload("res://data/temper.gd")
const Brain = preload("res://scripts/creatures/hostile_brain.gd")
const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const DT := 1.0 / 30.0
const KEYS := ["dmg_mult", "territory_mult", "alert_sec", "windup_mult", "speed_mult", "low_hp", "calm_sec", "leash"]
const ROWS := {
	1: {"dmg_mult": 0.35, "territory_mult": 0.6, "alert_sec": 3.0, "windup_mult": 1.5, "speed_mult": 0.75, "low_hp": 0.6, "calm_sec": 16.0, "leash": 1.4},
	2: {"dmg_mult": 0.6, "territory_mult": 0.8, "alert_sec": 2.2, "windup_mult": 1.25, "speed_mult": 0.9, "low_hp": 0.5, "calm_sec": 12.0, "leash": 1.8},
	3: {"dmg_mult": 1.0, "territory_mult": 1.0, "alert_sec": 1.5, "windup_mult": 1.0, "speed_mult": 1.0, "low_hp": 0.35, "calm_sec": 8.0, "leash": 2.2},
}

func _world(id: String, map := "") -> Node:
	GameState.reset()
	GameState.current_planet = map if map != "" else id   # planet_world.load_planet does this before spawning
	var w = load("res://tests/fake_world.gd").new()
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

func _look_away(w, p: Vector3) -> void:
	var d: Vector3 = w.player.global_position - p
	w.player.set_look(atan2(-d.x, -d.z), 0.0)

## The first non-horror hostile walker of a planet (the control group).
static func _plain_hostile(pid: String) -> Dictionary:
	for s in Species.for_planet(pid):
		if s["aggressive"] and not s.has("horror") and s["move"] in ["ground", "patrol"]:
			return s
	return {}

# ------------------------------------------------------------------ the table
func test_the_table_follows_the_stars() -> void:
	for stars in ROWS:
		var t: Dictionary = Temper.for_stars(stars)
		for k in KEYS:
			assert_true(t.has(k) and is_equal_approx(float(t[k]), float(ROWS[stars][k])), "★%d %s = %s" % [stars, k, str(ROWS[stars][k])])
	assert_eq(Temper.for_stars(0), Temper.for_stars(1), "the hub (0) counts as one star")
	assert_eq(Temper.for_stars(4), Temper.for_stars(3), "four stars (a gate world) is full strength")
	assert_eq(Temper.for_stars(5), Temper.for_stars(3), "and so is five")
	var t1: Dictionary = Temper.for_stars(1)
	t1["dmg_mult"] = 9.0
	assert_true(is_equal_approx(float(Temper.for_stars(1)["dmg_mult"]), 0.35), "a caller cannot change the table through its copy")

func test_three_stars_is_the_v42_hostile() -> void:
	var t: Dictionary = Temper.for_stars(3)
	assert_true(is_equal_approx(float(t["alert_sec"]), Brain.ALERT_SEC), "alert as v4.2")
	assert_true(is_equal_approx(float(t["low_hp"]), Brain.LOW_HP), "gives up as v4.2")
	assert_true(is_equal_approx(float(t["calm_sec"]), Brain.CALM_SEC), "calms as v4.2")
	assert_true(is_equal_approx(float(t["leash"]), Brain.LEASH), "leash as v4.2")
	for kind in Brain.TELEGRAPH:
		var plain = Brain.new(kind, 16.0, 2.6)
		var full = Brain.new(kind, 16.0, 2.6, t)
		for k in ["territory", "alert_sec", "low_hp", "calm_sec", "leash", "dmg_mult", "speed_mult"]:
			assert_true(is_equal_approx(float(plain.get(k)), float(full.get(k))), "%s: %s the same untempered and at ★3" % [kind, k])
		assert_true(is_equal_approx(plain.windup_len(), full.windup_len()), kind + ": the same windup")
		assert_true(is_equal_approx(plain.windup_len(), maxf(Brain.TELEGRAPH[kind], Brain.MIN_TELEGRAPH)), kind + ": the v4.2 windup")

func test_the_map_sets_the_stars() -> void:
	var want := {"novaterra": 1, "aether": 1, "verdant": 2, "solaris": 2, "mnemosyne": 2, "abyssia": 3, "pyro": 3, "architect": 3, "lumen": 3, "nyx": 3}
	for pid in want:
		GameState.reset()
		GameState.current_planet = pid
		assert_eq(Temper.stars_of(pid), clampi(int(Planets.get_planet(pid)["difficulty"]), 1, 3), pid + " stars")
		assert_eq(Temper.for_map(), Temper.for_stars(want[pid]), "%s plays at ★%d" % [pid, want[pid]])
	# a region is its planet's map
	for pid in ["aether", "verdant", "solaris", "mnemosyne"]:
		for rid in Regions.ids(pid):
			GameState.reset()
			GameState.current_planet = pid
			GameState.current_region = rid
			assert_eq(Temper.for_map(), Temper.for_stars(Temper.stars_of(pid)), "%s:%s uses %s's stars" % [pid, rid, pid])
	GameState.reset()

func test_every_tempered_windup_keeps_the_floor() -> void:
	for stars in [0, 1, 2, 3, 4, 5]:
		for kind in Brain.TELEGRAPH:
			var b = Brain.new(kind, 16.0, 2.6, Temper.for_stars(stars))
			assert_true(b.windup_len() >= Brain.MIN_TELEGRAPH, "★%d %s: windup %.2f s" % [stars, kind, b.windup_len()])
			assert_true(b.windup_len() >= Brain.new(kind, 16.0, 2.6).windup_len() - 0.001, "★%d %s: never shorter than at ★3" % [stars, kind])

# ------------------------------------------------------------------ on a creature
func test_a_one_star_horror_is_gentler() -> void:
	var w = await _world("aether")
	var at := _land(w.hf)
	var c := _spawn(w, "knee_hare", at)
	var sp: Dictionary = Species.by_id("knee_hare")
	assert_true(c.brain != null, "a hostile has a brain")
	assert_true(is_equal_approx(c.brain.alert_sec, 3.0), "warns for 3 s (%.2f)" % c.brain.alert_sec)
	assert_true(is_equal_approx(c.brain.territory, float(sp["territory"]) * 0.6), "a smaller territory (%.1f m)" % c.brain.territory)
	assert_true(is_equal_approx(c._dmg(), float(sp["dmg"]) * 0.35), "bites for about a third (%.2f)" % c._dmg())
	assert_true(is_equal_approx(c.brain.windup_len(), Brain.TELEGRAPH["bite"] * 1.5), "winds up longer (%.2f s)" % c.brain.windup_len())
	assert_true(is_equal_approx(c.brain.low_hp, 0.6) and is_equal_approx(c.brain.calm_sec, 16.0) and is_equal_approx(c.brain.leash, 1.4),
		"gives up sooner, stays calm longer, keeps a shorter leash")
	c.brain.state = "chase"
	assert_true(is_equal_approx(c._chase_speed(), HorrorCreature.CREEP_SPEED * 0.75), "creeps slower (%.2f m/s)" % c._chase_speed())
	await _free(w)
	# the same species on its own three-star world
	var w3 = await _world("abyssia")
	var c3 := _spawn(w3, "knee_hare", _land(w3.hf))
	assert_true(is_equal_approx(c3.brain.alert_sec, Brain.ALERT_SEC), "★3: the v4.2 warning")
	assert_true(is_equal_approx(c3.brain.territory, float(sp["territory"])), "★3: its whole territory")
	assert_true(is_equal_approx(c3._dmg(), float(sp["dmg"])), "★3: its whole bite")
	c3.brain.state = "chase"
	assert_true(is_equal_approx(c3._chase_speed(), HorrorCreature.CREEP_SPEED), "★3: the v4.4 creep")
	await _free(w3)

func test_two_star_ruins_temper_the_mnemosyne_horrors() -> void:
	var w = await _world("mnemosyne")
	for id in ["umbra_hound", "dust_hound"]:
		var c := _spawn(w, id, _land(w.hf))
		assert_true(is_equal_approx(c.brain.alert_sec, 2.2), id + " warns for 2.2 s")
		assert_true(is_equal_approx(c._dmg(), Brain.DAMAGE["bite"] * 0.6), "%s bites for 0.6 (%.2f)" % [id, c._dmg()])
	await _free(w)

func test_plain_hostiles_keep_their_v42_values() -> void:
	var sp := _plain_hostile("aether")
	assert_true(not sp.is_empty(), "aether has a hostile that is not a horror")
	var w = await _world("aether")
	var c := _spawn(w, sp["id"], _land(w.hf))
	assert_true(c.brain.temper.is_empty(), sp["id"] + " is not tempered")
	assert_true(is_equal_approx(c.brain.alert_sec, Brain.ALERT_SEC), "the v4.2 warning")
	assert_true(is_equal_approx(c.brain.territory, float(sp.get("territory", 16.0))), "the v4.2 territory")
	assert_true(is_equal_approx(c._dmg(), float(sp.get("dmg", Brain.DAMAGE[c.brain.kind]))), "the v4.2 damage")
	assert_true(is_equal_approx(c.brain.windup_len(), maxf(Brain.TELEGRAPH[c.brain.kind], Brain.MIN_TELEGRAPH)), "the v4.2 windup")
	await _free(w)

func test_the_gate_world_is_full_strength() -> void:
	var w = await _world("architect")
	var c := _spawn(w, "knee_hare", _land(w.hf))
	assert_true(c.brain.temper == Temper.for_stars(3), "the gate world (★4) is full strength")
	assert_true(is_equal_approx(c._dmg(), 6.0) and is_equal_approx(c.brain.alert_sec, Brain.ALERT_SEC), "whole bite, short warning")
	await _free(w)

func test_the_temper_survives_a_revive() -> void:
	var w = await _world("aether")
	var c := _spawn(w, "knee_hare", _land(w.hf))
	var terr: float = c.brain.territory
	c.revive()
	assert_true(is_equal_approx(c.brain.territory, terr), "the same territory after a revive (%.1f, was %.1f)" % [c.brain.territory, terr])
	assert_true(is_equal_approx(c.brain.alert_sec, 3.0) and is_equal_approx(c._dmg(), 6.0 * 0.35), "still gentle after a revive")
	await _free(w)

## End to end on a one-star world: it warns for its whole alert time, winds up longer than 0.6 s and
## bites for about a third of what the same animal does on three stars.
func _bite_run(planet: String) -> Dictionary:
	var w = await _world(planet)
	var at := _land(w.hf)
	var c := _spawn(w, "rift_hound", at)
	var h := Vector2(c.home.x, c.home.z)
	var dist := 30.0
	var t := 0.0
	var alert := -1.0
	var chase := -1.0
	var windup := -1.0
	var hit := -1.0
	var suit0 := GameState.suit
	while t < 40.0 and hit < 0.0:
		dist = maxf(1.6, dist - 3.0 * DT)
		var p := h + Vector2(dist, 0) if c.brain.state != "chase" else Vector2(c.global_position.x, c.global_position.z) + Vector2(minf(dist, 1.6), 0)
		_put(w, p)
		_look_away(w, c.aim_point())
		c._process(DT)
		t += DT
		if c.state == "alert" and alert < 0.0:
			alert = t
		if c.state == "chase" and chase < 0.0:
			chase = t
		if c.brain.phase == "windup" and windup < 0.0:
			windup = t
		if GameState.suit < suit0 - 0.01 and hit < 0.0:
			hit = t
	var out := {"alert": alert, "chase": chase, "windup": windup, "hit": hit, "lost": suit0 - GameState.suit, "territory": c.brain.territory}
	await _free(w)
	return out

func test_a_one_star_bite_is_warned_long_and_light() -> void:
	var r1: Dictionary = await _bite_run("aether")
	var r3: Dictionary = await _bite_run("abyssia")
	print("    ★1: warns %.2f s, winds up %.2f s, -%.2f suit; ★3: warns %.2f s, winds up %.2f s, -%.2f suit" % [
		r1["chase"] - r1["alert"], r1["hit"] - r1["windup"], r1["lost"], r3["chase"] - r3["alert"], r3["hit"] - r3["windup"], r3["lost"]])
	assert_true(r1["alert"] > 0.0 and r1["hit"] > 0.0, "★1: it warns, then it bites")
	assert_true(r1["chase"] - r1["alert"] >= 3.0 - DT - 0.001, "★1: a 3 s warning before the chase (%.2f)" % (r1["chase"] - r1["alert"]))
	assert_true(r1["hit"] - r1["windup"] >= 0.7 * 1.5 - 0.001, "★1: a long windup (%.2f s)" % (r1["hit"] - r1["windup"]))
	assert_true(r3["hit"] > 0.0 and r3["lost"] > 0.0, "★3: it bites")
	assert_true(absf(r1["lost"] / r3["lost"] - 0.35) < 0.02, "★1 bites for 0.35 of ★3 (%.2f vs %.2f)" % [r1["lost"], r3["lost"]])
	assert_true(r1["territory"] < r3["territory"], "★1 keeps a smaller territory")
