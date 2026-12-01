extends "res://tests/test_case.gd"
## v4.3 T3: the gameplay minors deferred from the v4.2 final review (#1-#10). Each test failed on
## v4.2.0: the respawn point next to a hostile's ground, a dialogue over a warning animal, the
## science note timing out behind a menu, the laser's warning shot through cover, fliers diving
## into the sea, a charger looping at the shore, footings without a collider, citizens' routes
## through people standing at stalls, web volumes lost after a dive, and the gate world's hostiles.

const Species = preload("res://data/species.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const Underwater = preload("res://scripts/fx/underwater.gd")
const DT := 1.0 / 30.0

func after_each(_t) -> void:
	GameState.reset()

# ------------------------------------------------------------------ helpers
func _world(id: String) -> Node:
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	w.player.set_physics_process(false)   # the test places the explorer itself
	return w

## A real planet (headless_fast: no HUD, no loading screen).
func _planet(id: String) -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(n: Node) -> void:
	n.queue_free()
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

## A sea spot at least `depth` m deep (and that deep `ring` m round it).
func _sea(hf, depth: float, ring: float = 0.0) -> Vector2:
	for x in range(-700, 700, 11):
		for z in range(-700, 700, 11):
			var ok := true
			for d in ([Vector2.ZERO] if ring <= 0.0 else [Vector2.ZERO, Vector2(ring, 0), Vector2(-ring, 0), Vector2(0, ring), Vector2(0, -ring)]):
				var p: Vector2 = Vector2(x, z) + d
				if hf.water_level - hf.height_at(p.x, p.y) < depth or hf.biome_at(p.x, p.y) != HeightField.BIOME_OCEAN:
					ok = false
			if ok:
				return Vector2(x, z)
	return Vector2.INF

func _spawn(w, id: String, at: Vector2, y_over: float = 0.0) -> Creature:
	var c := Creature.new()
	c.player = w.player
	w.add_child(c)
	var sp: Dictionary = Species.by_id(id)
	var y: float = w.hf.height_at(at.x, at.y) + (float(sp.get("hover", 5.0)) if sp["move"] == "fly" else 0.0)
	if y_over != 0.0:
		y = w.hf.water_level + y_over
	c.setup(sp, Vector3(at.x, y, at.y), w.hf, w.hf.water_level, 0.0)
	c.set_process(false)
	w.creatures.append(c)
	return c

func _put(w, p: Vector2) -> void:
	w.player.global_position = Vector3(p.x, w.hf.height_at(p.x, p.y) + Player.CAPSULE_HALF_HEIGHT, p.y)
	w.player.velocity = Vector3.ZERO

## Turns the explorer's view to `at`.
func _aim(pl: Player, at: Vector3) -> void:
	var d := at - pl.camera.global_position
	pl.set_look(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))

## Aims `side` m to the side of the animal (a warning shot past it).
func _aim_past(pl: Player, c: Creature, side: float) -> void:
	var to := c.aim_point() - pl.camera.global_position
	var across := Vector3(-to.z, 0.0, to.x).normalized()
	_aim(pl, c.aim_point() + across * side)

## Real explorer tools with the laser in hand, driven by the test.
func _tools(w) -> ExplorerTools:
	var t := ExplorerTools.new()
	t.world = w
	w.add_child(t)
	t.attach_beam(w)
	w.tools = t
	t.set_process(false)
	t.active = "laser"
	return t

## Fires the laser for `frames` frames while the animal thinks.
func _fire(t: ExplorerTools, c: Creature, frames: int) -> void:
	t.holding = true
	for i in frames:
		t._process(DT)
		c._process(DT)
	t.holding = false
	t._process(DT)

func _in_viewport(sz: Vector2i, node: Node) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	tree.root.add_child(vp)
	vp.add_child(node)
	return vp

# ------------------------------------------------------------------ #1 respawn near hostiles
## The respawn point is 12 m from the pod, outside the pod's 10 m safety: a hostile whose ground
## reaches the landing warned (and attacked) the explorer the moment it woke up. The respawn point
## is safe now, on the surface and at the cave entrance.
func test_respawn_point_is_safe_from_hostiles() -> void:
	var w = await _planet("verdant")
	w.process_mode = Node.PROCESS_MODE_DISABLED   # the test drives the animal
	var sp: Vector3 = w.spawn_point()
	var pod: Vector3 = w.pod_position()
	var away := Vector2(sp.x - pod.x, sp.z - pod.z).normalized()
	var c := _spawn(w, "briar_boar", Vector2(sp.x, sp.z) + away * 6.0)   # its ground: 6 m past the respawn point
	w.respawn_player()
	var stirred := ""
	for i in int(6.0 / DT):
		w.player.global_position = sp   # standing where it woke up
		c._process(DT)
		if c.brain.state != "wander" and stirred == "":
			stirred = "%s at %.1f s" % [c.brain.state, i * DT]
	assert_eq(stirred, "", "no warning or attack at the respawn point")
	assert_eq(c.brain.windups, 0, "never winds up there")
	# a few metres on it is the animal's ground again
	w.player.global_position = Vector3(sp.x, sp.y, sp.z) + Vector3(away.x, 0, away.y) * 4.0 + Vector3(-away.y, 0, away.x) * 9.0
	for i in int(3.0 / DT):
		c._process(DT)
	assert_true(c.brain.state in ["alert", "chase"], "away from the respawn point it guards its ground (%s)" % c.brain.state)
	await _free(w)
	# in a cave: a guardian beside the entrance stays calm at the respawn point
	GameState.reset()
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.headless_fast = true
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build("pyro")
	cw.process_mode = Node.PROCESS_MODE_DISABLED
	cw.respawn_player()
	var p0: Vector3 = cw.player.global_position
	var e := CaveHeight.cell_center(cw.layout["entrance"])
	var g := Creature.new()
	g.player = cw.player
	g.leash = 6.5
	cw.add_child(g)
	g.setup(Species.by_id("basalt_carapace"), Vector3(e.x, cw.hf.height_at(e.x, e.y), e.y), cw.hf, cw.hf.water_level, 0.0)
	g.set_process(false)
	var cave_stirred := ""
	for i in int(6.0 / DT):
		cw.player.global_position = p0
		g._process(DT)
		if g.brain.state != "wander" and cave_stirred == "":
			cave_stirred = "%s at %.1f s" % [g.brain.state, i * DT]
	assert_eq(cave_stirred, "", "a guardian %.1f m away does not warn at the cave respawn point" % Vector2(e.x - p0.x, e.y - p0.z).length())
	await _free(cw)

# ------------------------------------------------------------------ #2 danger counts warnings
class StoryWorld extends Node:
	var ui_open := false
	var player: Node3D = null
	var creatures: Array = []
	func active_hazard_text() -> String:
		return ""

class Animal extends Node3D:
	var state := "wander"

## A dialogue pauses the world: it must not open while an animal warns (alert), as while one chases.
func test_no_dialogue_while_an_animal_warns() -> void:
	var w := StoryWorld.new()
	w.player = Node3D.new()
	w.add_child(w.player)
	tree.root.add_child(w)
	var a := Animal.new()
	w.add_child(a)
	a.position = Vector3(12, 0, 0)
	w.creatures = [a]
	var d: StoryDirector = Story.director
	assert_eq(d.danger(w), "", "a calm animal is no danger")
	a.state = "alert"
	assert_eq(d.danger(w), "alert", "an animal warning 12 m away is a dangerous moment")
	a.state = "chase"
	assert_eq(d.danger(w), "chase", "so is one chasing")
	a.state = "alert"
	a.position = Vector3(StoryDirector.CHASE_R + 5.0, 0, 0)
	assert_eq(d.danger(w), "", "far off, a warning does not matter")
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ #3 note timer under menus
class MenuWorld extends Node:
	var ui_open := false

## The education card's 10 s do not run while a terminal or map menu covers the screen.
func test_note_waits_while_a_menu_is_open() -> void:
	var hud = HUDScript.new()
	var vp := _in_viewport(Vector2i(1280, 720), hud)
	await tree.process_frame
	var w := MenuWorld.new()
	tree.root.add_child(w)
	hud.world = w
	Events.science_note.emit("acid")
	hud.tick_cards(3.0)
	w.ui_open = true
	hud.tick_cards(30.0)
	assert_true(hud.science_card.visible, "the note waits behind the open menu")
	w.ui_open = false
	hud.tick_cards(6.8)
	assert_true(hud.science_card.visible, "the rest of its 10 s once the menu closes")
	hud.tick_cards(0.3)
	assert_false(hud.science_card.visible, "then it closes")
	Events.info_card.emit("설계자 벽화", "벽화 설명", "")
	assert_true(hud.info_card.visible, "a picture card opens")
	w.ui_open = true
	hud.tick_cards(30.0)
	assert_true(hud.info_card.visible, "the picture card waits too")
	w.ui_open = false
	hud.tick_cards(9.8)
	assert_true(hud.info_card.visible, "its full 10 s after the menu")
	hud.tick_cards(0.3)
	assert_false(hud.info_card.visible, "then it closes")
	vp.queue_free()
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ #4 laser threat through cover
## The warning shot (a beam passing within 3 m) counted even when the beam could not get there:
## a wall or the ground in between, or more than 10 m of water.
func test_the_laser_warning_needs_the_beam_to_get_there() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "mesa_boar", at)
	_put(w, at + Vector2(25, 0))   # outside its territory: it wanders
	var pl: Player = w.player
	_aim_past(pl, c, c.radius + 2.2)
	var t := _tools(w)
	var wall := StaticBody3D.new()   # a rock wall 6 m in front of the explorer
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.8, 8.0, 10.0)
	cs.shape = box
	wall.add_child(cs)
	var wx := at.x + 19.0
	wall.position = Vector3(wx, w.hf.height_at(wx, at.y) + 2.5, at.y)
	w.add_child(wall)
	await tree.physics_frame
	await tree.physics_frame
	_fire(t, c, 12)
	assert_eq(c.brain.state, "wander", "a shot into the wall does not scare it")
	wall.queue_free()
	await tree.physics_frame
	await tree.physics_frame
	_fire(t, c, 12)
	assert_eq(c.brain.state, "retreat", "with nothing in between the same shot does")
	assert_true(c.hp >= float(c.species["max_hp"]) - 0.01, "without hitting it")
	await _free(w)
	# under water the beam dies out after 10 m
	var ws = await _world("thalassia")
	var sea := _sea(ws.hf, 8.0, 25.0)
	assert_true(sea != Vector2.INF, "deep sea found")
	var wl: float = ws.hf.water_level
	var diver: Player = ws.player
	diver.global_position = Vector3(sea.x, wl - 2.0, sea.y)
	var pike := _spawn(ws, "strait_pike", sea + Vector2(25, 0), -4.0)
	var ts := _tools(ws)
	_aim(diver, pike.aim_point())
	_fire(ts, pike, 12)
	assert_eq(pike.brain.state, "wander", "25 m of water: the beam never gets near the pike")
	assert_true(pike.hp >= float(pike.species["max_hp"]) - 0.01, "and does not hurt it")
	var near := _spawn(ws, "strait_pike", sea + Vector2(0, -9), -4.0)
	_aim_past(diver, near, near.radius + 2.2)
	_fire(ts, near, 12)
	assert_eq(near.brain.state, "retreat", "9 m away a warning shot still reaches it")
	await _free(ws)

# ------------------------------------------------------------------ #5 fliers stay out of the water
## A diving flier struck at a swimmer and plunged under the surface after them.
func test_a_diving_flier_stays_above_the_water() -> void:
	var w = await _world("thalassia")
	var at := _sea(w.hf, 6.0, 16.0)
	assert_true(at != Vector2.INF, "sea found")
	var wl: float = w.hf.water_level
	var c := _spawn(w, "ember_drake", at, float(Species.by_id("ember_drake").get("hover", 5.0)))
	assert_eq(c.brain.kind, "dive", "the drake dives")
	var low := INF
	for i in int(25.0 / DT):
		w.player.global_position = Vector3(at.x + 6.0, wl - 0.5, at.y)   # swimming, head above the water
		c._process(DT)
		low = minf(low, c.global_position.y)
	assert_true(c.brain.windups >= 1, "it dives at a swimmer on the surface (%d dives)" % c.brain.windups)
	assert_true(low >= wl + 0.5, "never under the surface (lowest %.2f m over it)" % (low - wl))
	var c2 := _spawn(w, "ember_drake", at + Vector2(0, 14), float(Species.by_id("ember_drake").get("hover", 5.0)))
	var low2 := INF
	for i in int(15.0 / DT):
		w.player.global_position = Vector3(at.x + 4.0, wl - 4.0, at.y + 14.0)   # diving, head under
		c2._process(DT)
		low2 = minf(low2, c2.global_position.y)
	assert_eq(c2.brain.windups, 0, "an explorer under water is out of its reach")
	assert_true(low2 >= wl + 0.5, "and it stays over the water (lowest %.2f m over it)" % (low2 - wl))
	await _free(w)

# ------------------------------------------------------------------ #6 charge loop at the shore
## Dry flat ground L and a spot S in shallow water 10 m away; the run from L toward S is under water
## for the last 4 m or more (a charge cannot reach S).
func _shore_pair(hf) -> Array:
	var wl: float = hf.water_level
	for x in range(-690, 690, 5):
		for z in range(-690, 690, 5):
			var d: float = wl - hf.height_at(x, z)
			if d < 0.25 or d > 0.55 or hf.biome_at(x, z) == HeightField.BIOME_RIVER:
				continue
			var s := Vector2(x, z)
			for k in 8:
				var dir := Vector2.from_angle(k / 8.0 * TAU)
				var l := s + dir * 10.0
				if hf.height_at(l.x, l.y) < wl + 0.8 or hf.biome_at(l.x, l.y) == HeightField.BIOME_RIVER:
					continue
				if PlayerPhysics.slope_deg(hf.normal_at(l.x, l.y)) > 12.0:
					continue
				var wet := true
				for j in 9:
					var q := s + dir * (j * 0.5)
					if hf.height_at(q.x, q.y) > wl + 0.3:
						wet = false
				if wet:
					return [l, s]
	return []

func test_a_charger_does_not_loop_at_the_shore() -> void:
	var found := false
	for pid in ["verdant", "thalassia", "glacies", "aether"]:
		var w = await _world(pid)
		var pair := _shore_pair(w.hf)
		if pair.is_empty():
			await _free(w)
			continue
		found = true
		var c := _spawn(w, "briar_boar", pair[0])
		var suit0 := GameState.suit
		var dry := true
		for i in int(25.0 / DT):
			_put(w, pair[1])   # standing in the shallows, out of reach of a charge
			c._process(DT)
			if w.hf.height_at(c.position.x, c.position.z) < w.hf.water_level + 0.3:
				dry = false
		print("    %s shore: %d windups, state %s" % [pid, c.brain.windups, c.brain.state])
		assert_true(c.brain.windups <= 1, "%s: no wind-up / charge loop at the shore (%d windups in 25 s)" % [pid, c.brain.windups])
		assert_true(c.brain.state != "chase", "%s: it gives up (%s)" % [pid, c.brain.state])
		assert_true(dry, "it keeps to dry land")
		assert_true(GameState.suit >= suit0, "no hit")
		await _free(w)
		break
	assert_true(found, "a shore with shallow water found")

# ------------------------------------------------------------------ #7 footings are solid
## Footing stones under structures on slopes had no collider: the explorer walked through them.
func test_footings_are_solid() -> void:
	var w = await _planet("meteora")
	await tree.physics_frame
	await tree.physics_frame
	var space: PhysicsDirectSpaceState3D = w.get_world_3d().direct_space_state
	var n := 0
	for f in w.find_children("Footing", "MeshInstance3D", true, false):
		var q := PhysicsPointQueryParameters3D.new()
		q.position = (f as Node3D).global_position   # the footing's middle
		var hits := space.intersect_point(q, 16)
		var solid := false
		for h in hits:
			if h["collider"] is Node and (f as Node).is_ancestor_of(h["collider"]):
				solid = true
		assert_true(solid, "footing at %s has a collider" % (f as Node3D).global_position)
		n += 1
	assert_true(n >= 1, "footings checked (%d)" % n)
	await _free(w)

# ------------------------------------------------------------------ #8 citizens keep clear of each other
func _hub() -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.quality = "high"
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	return w

## Distance (m) from p to the polyline rt between arc lengths a and b.
static func _route_dist(rt: PackedVector2Array, p: Vector2, a: float, b: float) -> float:
	var best := INF
	var s := 0.0
	for j in range(1, rt.size()):
		var L := rt[j - 1].distance_to(rt[j])
		var n := int(L / 0.1) + 1
		for k in n + 1:
			var at := s + L * k / n
			if at < a or at > b:
				continue
			best = minf(best, rt[j - 1].lerp(rt[j], float(k) / n).distance_to(p))
		s += L
	return best

## A citizen's route did not go round the people standing at stalls, benches and chat circles:
## string pulling cut straight through them. Routes now keep about 0.5 m from anyone standing (not
## counting the first and last metre or so, where a citizen leaves or joins company).
func test_citizen_routes_keep_clear_of_people_standing() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	c.set_process(false)
	w.player.global_position = Vector3(60, 40, 60)
	c._process(0.0)
	var routes := 0
	var bad := []
	var prev := c.people.map(func(p): return p["state"])
	for k in 450:   # 45 s
		c._process(0.1)
		for i in c.people.size():
			var p: Dictionary = c.people[i]
			if p["state"] == "depart" and prev[i] != "depart":
				routes += 1
				var rt: PackedVector2Array = p["route"]
				var L: float = p["len"]
				for j in c.people.size():
					var o: Dictionary = c.people[j]
					if j == i or o["state"] != "act":
						continue
					var op := Vector2(o["pos"].x, o["pos"].z)
					var d := _route_dist(rt, op, 1.2, L - 1.6)
					if d < 0.45:
						bad.append("person %d's route passes %.2f m from %d (%s) [from %.2f, to %.2f, len %.1f]" % [i, d, j, o["act"], op.distance_to(rt[0]), op.distance_to(rt[rt.size() - 1]), L])
			prev[i] = p["state"]
	print("    %d routes planned, %d pass through someone standing" % [routes, bad.size()])
	assert_true(routes > 30, "routes planned (%d)" % routes)
	assert_eq(bad.size(), 0, "no route cuts through people standing: %s" % [bad.slice(0, 3)])
	await _free(w)

# ------------------------------------------------------------------ #9 web volume after a dive
## On the web the buses are turned down under water (no bus effects there). A sound setting changed
## while diving was overwritten by the old volume on surfacing.
func test_sound_settings_changed_under_water_stay_after_surfacing() -> void:
	var saved: Dictionary = GameState.audio.duplicate(true)
	var w = await _world("thalassia")
	w.use_liquid = true
	w.add_sky()
	var uw = Underwater.new()
	w.add_child(uw)
	uw.setup(w)
	uw.web = true   # the web build's path
	var at := _sea(w.hf, 6.0)
	var wl: float = w.hf.water_level
	var pl: Player = w.player
	GameState.audio["sfx"] = 1.0
	GameState.audio["ambience"] = 1.0
	GameState.audio_changed.emit()
	var buses := {"SFX": "sfx", "Ambience": "ambience"}
	pl.global_position = Vector3(at.x, wl - 3.0, at.y)
	uw.update(0.1)
	assert_true(uw.active, "head under")
	for b in buses:
		var i := AudioServer.get_bus_index(b)
		assert_near(AudioServer.get_bus_volume_db(i), AudioRules.slider_db(1.0) + Underwater.WEB_DUCK_DB, 0.01, b + " turned down under water")
	GameState.audio["sfx"] = 0.5   # the player turns the effects down while diving
	GameState.audio["ambience"] = 0.3
	GameState.audio_changed.emit()
	for b in buses:
		var i := AudioServer.get_bus_index(b)
		var want := AudioRules.slider_db(float(GameState.audio[buses[b]]))
		assert_near(AudioServer.get_bus_volume_db(i), want + Underwater.WEB_DUCK_DB, 0.01, b + " follows the new setting, still turned down")
	pl.global_position = Vector3(at.x, wl + 1.0, at.y)
	uw.update(0.1)
	assert_false(uw.active, "back up")
	for b in buses:
		var i := AudioServer.get_bus_index(b)
		var want := AudioRules.slider_db(float(GameState.audio[buses[b]]))
		assert_near(AudioServer.get_bus_volume_db(i), want, 0.01, b + " after surfacing: the new setting, not the old volume")
	uw.queue_free()
	await _free(w)
	GameState.audio = saved
	GameState.audio_changed.emit()

# ------------------------------------------------------------------ #10 the gate world's hostiles
## The gate world (Architect) hosts every planet's species: a third of its land animals were
## hostile and nine hostile species lived round the cave mouth. Now no more hostile than the other worlds
## (cap 1/4, about 0.18 in practice; their median is ~0.26) and at most two
## hostile species near the cave; the run seed still decides, the same way every time.
func _gate_census(w) -> Dictionary:
	var list: Array = CreatureSpawner.spawn(w, "architect", w.hf, w.layout, w.player)
	var land := list.filter(func(c): return not (c is Colossus) and c.species["move"] != "swim")
	var hostile := land.filter(func(c): return c.is_hostile())
	var cave := Layout.v2(w.layout["cave"]["entrance"])
	var near := {}
	var sig := []
	for c in land:
		sig.append("%s@%d,%d" % [c.species["id"], int(c.home.x), int(c.home.z)])
	for c in hostile:
		if Vector2(c.home.x, c.home.z).distance_to(cave) < CreatureSpawner.CAVE_ZONE_R:
			near[c.species["id"]] = true
	for c in list:
		c.queue_free()
	return {"land": land.size(), "hostile": hostile.size(), "near": near.keys(), "sig": sig}

func test_the_gate_world_is_no_more_hostile_than_the_others() -> void:
	var seed0 := GameState.run_seed
	for s in [1234, 77, 90210]:
		GameState.run_seed = s
		var w = await _world("architect")
		var a := _gate_census(w)
		var b := _gate_census(w)
		var share := float(a["hostile"]) / maxf(1.0, float(a["land"]))
		print("    seed %d: %d of %d land animals hostile (%.2f), hostile species near the cave %s" % [s, a["hostile"], a["land"], share, a["near"]])
		assert_true(share >= 0.15 and share <= 0.30, "seed %d: about the other worlds' share of hostile land animals (median ~0.26), not more (%.2f)" % [s, share])
		assert_true(a["near"].size() <= CreatureSpawner.GATE_CAVE_HOSTILES, "seed %d: at most %d hostile species round the cave mouth (%s)" % [s, CreatureSpawner.GATE_CAVE_HOSTILES, a["near"]])
		assert_eq(a["sig"], b["sig"], "seed %d: the same animals in the same places every time" % s)
		await _free(w)
	GameState.run_seed = seed0
