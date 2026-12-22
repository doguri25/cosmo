extends "res://tests/test_case.gd"
## v4.7.1 F: the small problems the v4.7 final review left. The gate world puts no v4.7 species first,
## another region of the planet the intro warmed still warms the view all round at high quality, a
## stalker creeps at its variant's speed, the snapping plant keeps one biting pod through its bite, and
## the codex's hazard notes wait below until the species cards are all built.

const Species = preload("res://data/species.gd")
const Regions = preload("res://data/regions.gd")
const DT := 1.0 / 30.0

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	GameState.reset()
	Warmup.cut_planet = ""
	HorrorCreature.clock_override = -1.0

## Land animals of a map by species id (no colossus, no swimmer).
func _census(pid: String) -> Dictionary:
	var parent := Node3D.new()
	tree.root.add_child(parent)
	var list: Array = CreatureSpawner.spawn(parent, pid, HeightField.load_planet(pid, "main"), Layout.get_region(pid, "main"), null, "main")
	var n := {}
	for c in list:
		if c.species.get("colossal", false) or c.species["move"] == "swim":
			continue
		n[c.species["id"]] = n.get(c.species["id"], 0) + 1
	parent.free()
	return n

# ------------------------------------------------------------------ F1 the gate world
## F1: the gate world (Architect) hosts every planet's species, v4.7's too. They were placed first there
## as on their own planets, each up to its max, so they were the gate world's commonest animals. There
## they now take their turn in the cycle like every other species; on their own planets they still come
## first (test_the_new_species_take_no_place_from_the_old_animals).
func test_the_gate_puts_no_new_species_first() -> void:
	var seed0 := GameState.run_seed
	var news := {}
	for s in Species.v47():
		news[s["id"]] = true
	for seed in [1234, 77, 90210]:
		GameState.run_seed = seed
		var n := _census(Species.GATE)
		var top_old := 0
		for id in n:
			if not news.has(id):
				top_old = maxi(top_old, n[id])
		var over := []
		for id in news:
			if n.get(id, 0) > top_old:
				over.append("%s %d" % [id, n[id]])
		print("    seed %d: the commonest older species %d at the gate; v4.7 species %s" % [seed, top_old, news.keys().map(func(id): return n.get(id, 0))])
		assert_eq(over, [], "seed %d: no v4.7 species commoner at the gate than the commonest older one (%d)" % [seed, top_old])
	GameState.run_seed = seed0

# ------------------------------------------------------------------ F2 the view all round, by region
## F2: the intro's held cuts warm the start planet's main map (WarmupPre: planet_view(planet, "main")).
## A landing on another region of that planet sees other draws all round, so its loading screen warms
## the view all round (high quality) as on any planet the intro did not warm.
func test_another_region_of_the_intro_planet_warms_round() -> void:
	var other := ""
	for r in Regions.list("verdant"):
		if r["id"] != Regions.MAIN:
			other = r["id"]
			break
	assert_true(other != "", "Verdant has another region")
	Warmup.cut_planet = "verdant"   # (the intro ran to its end warming Verdant)
	var w = load("res://scripts/world/planet_world.gd").new()
	w.planet_id = "verdant"
	for q in ["high", "low"]:
		GameState.quality = q
		w.region_id = Regions.MAIN
		assert_false(w.warms_around(), q + ": the main map the intro warmed draws no view all round again")
		w.region_id = other
		assert_eq(w.warms_around(), q == "high", q + ": another region of it draws its view all round at high quality only")
	w.planet_id = "solaris"
	w.region_id = Regions.MAIN
	GameState.quality = "high"
	assert_true(w.warms_around(), "another planet: as before")
	w.free()

# ------------------------------------------------------------------ F3 the stalker's creep
## F3: a stalker creeps up on the explorer at CREEP_SPEED, slowed on a gentler map (v4.7 temper). A
## variant's own speed (species "speed_mult", the reed hare 0.9) slowed every other gait of it but not
## that one; now it does too, as Creature._chase_speed does.
func test_a_stalker_creeps_at_its_variant_speed() -> void:
	GameState.current_planet = "aether"
	var hb := Node3D.new()
	tree.root.add_child(hb)
	var speeds := {}
	for id in ["reed_hare", "knee_hare"]:
		var sp: Dictionary = Species.by_id(id)
		var c: Creature = CreatureSpawner.new_creature(sp)
		hb.add_child(c)
		c.setup(sp, Vector3.ZERO, null, -100.0, 0.0)
		c.set_process(false)
		c.brain.state = "chase"
		speeds[id] = c._chase_speed()
	var mult := float(Species.by_id("reed_hare").get("speed_mult", 1.0))
	assert_true(mult < 1.0, "the reed hare is a slower variant (%.2f)" % mult)
	assert_near(speeds["reed_hare"], speeds["knee_hare"] * mult, 0.001, "the reed hare creeps at %.2f of the knee hare's creep (%.3f / %.3f)" % [mult, speeds["reed_hare"], speeds["knee_hare"]])
	hb.free()

# ------------------------------------------------------------------ F4 the biting pod
func _world(id: String) -> Node:
	GameState.current_planet = id
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	w.player.set_physics_process(false)
	return w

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

func _put(w, p: Vector2) -> void:
	w.player.global_position = Vector3(p.x, w.hf.height_at(p.x, p.y) + Player.CAPSULE_HALF_HEIGHT, p.y)
	w.player.velocity = Vector3.ZERO

## F4: the snapping plant's biting pod was the one facing the explorer most, picked again every frame.
## An explorer stepping round it in the windup or the bite moved the bite to another pod mid-lunge: one
## pod sprang back and another jumped forward. The pod is now picked as the windup starts and bites to the
## end of the recover; out of it the pods follow the explorer as before.
func test_the_biting_pod_holds_through_the_bite() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var sp: Dictionary = Species.by_id("vine_maw")
	var c = CreatureSpawner.new_creature(sp)
	c.player = w.player
	w.add_child(c)
	c.setup(sp, Vector3(at.x, w.hf.height_at(at.x, at.y), at.y), w.hf, w.hf.water_level, 0.0)
	c.set_process(false)
	w.creatures.append(c)
	var h := Vector2(c.home.x, c.home.z)
	var dist := 14.0
	var t := 0.0
	while t < 25.0 and c.brain.phase != "windup":
		dist = maxf(2.0, dist - 2.0 * DT)
		_put(w, h + Vector2(dist, 0))
		c._process(DT)
		t += DT
	assert_eq(c.brain.phase, "windup", "it winds up for a bite")
	var biter: int = c.biting_pod()
	assert_eq(biter, c.nearest_pod(), "the pod facing the explorer as it winds up bites")
	# the explorer steps round it, the same distance away: another pod faces them now
	var r := Vector2(dist, 0).rotated(TAU / 3.0)
	_put(w, h + r)
	assert_true(c.nearest_pod() != biter, "another pod faces the explorer now")
	var phases := {}
	var lean_strike := -INF
	var other_max := -INF
	var held := true
	t = 0.0
	while t < 6.0 and (c.brain.phase in ["windup", "strike", "recover"]):
		c._process(DT)
		t += DT
		phases[c.brain.phase] = true
		if c.brain.phase in ["windup", "strike", "recover"] and c.biting_pod() != biter:
			held = false
		if c.brain.phase == "strike":
			lean_strike = maxf(lean_strike, c._lean[biter])
			for i in c.pods.size():
				if i != biter:
					other_max = maxf(other_max, c._lean[i])
	print("    phases %s; the biting pod leans %.2f in the bite (lunge %.2f), the others at most %.2f" % [phases.keys(), lean_strike, HorrorCreature.SNAP_LUNGE, other_max])
	assert_true(phases.has("strike"), "the bite plays")
	assert_true(held, "one pod bites from the windup to the end of the recover")
	assert_true(lean_strike > HorrorCreature.SNAP_LUNGE * 0.8, "that pod lunges (%.2f)" % lean_strike)
	assert_true(other_max < HorrorCreature.SNAP_LUNGE * 0.5, "no other pod lunges (%.2f)" % other_max)
	for i in 3:
		c._process(DT)
	if not (c.brain.phase in ["windup", "strike", "recover"]):
		assert_eq(c.biting_pod(), c.nearest_pod(), "after the bite the pods follow the explorer again")
	HorrorCreature.clock_override = -1.0
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ F5 the codex notes
const NOTES_HEAD := "위험 도감 · 과학 노트"

func _notes_head(term) -> Control:
	for l in term._content.find_children("*", "Label", true, false):
		if l.text.begins_with(NOTES_HEAD):   # (v4.8: with their number)
			return l
	return null

## v4.8: one list a planet; all of them opened here, so the page is as long as it was.
func _open_codex(term) -> void:
	for pid in load("res://data/planets.gd").ORDER:
		term._codex_unfolded[pid] = true
	term.open("codex")

func _codex_cards(term) -> int:
	return term._codex_folds.values().reduce(func(n, f): return n + f.body.get_child(0).get_child_count(), 0)

## F5: the codex builds its species cards over several frames (v4.7 B6). The hazard notes below them
## were there at once and slid down the page as each frame's cards came in. They are still built at
## once, hidden until the last card is in, then shown where they stay.
func test_the_codex_notes_wait_for_the_cards() -> void:
	var codex := Species.codex()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	_open_codex(term)
	var head := _notes_head(term)
	assert_true(head != null, "the notes' heading is built at once")
	assert_false(head.is_visible_in_tree(), "hidden while the cards come in")
	var frames := 0
	while _codex_cards(term) < codex.size() and frames < 300:
		await tree.process_frame
		frames += 1
		if _codex_cards(term) < codex.size():
			assert_false(head.is_visible_in_tree(), "frame %d: still hidden (%d of %d cards)" % [frames, _codex_cards(term), codex.size()])
	assert_eq(_codex_cards(term), codex.size(), "every card built")
	assert_true(head.is_visible_in_tree(), "shown once the last card is in")
	# left part-way and opened again: hidden again, then shown
	term.show_tab("shop")
	term.open("codex")
	term.show_tab("shop")
	term.open("codex")
	head = _notes_head(term)
	assert_false(head.is_visible_in_tree(), "opened again: hidden while the cards come in")
	frames = 0
	while _codex_cards(term) < codex.size() and frames < 300:
		await tree.process_frame
		frames += 1
	assert_true(head.is_visible_in_tree(), "and shown once they are all in")
	term.queue_free()
	await tree.process_frame
