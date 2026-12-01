extends "res://tests/test_case.gd"
## v4.2 §6.3: hostile animals hold a territory. They warn (crouch, cry, glow) when the explorer comes
## in, chase and attack if the explorer keeps coming — every attack after a windup of 0.6 s or more —
## and retreat when hurt, threatened with the laser, when the explorer is safe (the pod, a cave
## mouth) or has left. Inside caves they never attack. The HUD shows the threat and the windup.

const Species = preload("res://data/species.gd")
const HUD = preload("res://scripts/ui/hud.gd")
const DT := 1.0 / 30.0

## A test world with a pod (planet_world's pod_position) for the safety rule.
class PodWorld extends "res://tests/fake_world.gd":
	var pod := Vector3(1e6, 0, 1e6)
	func pod_position() -> Vector3:
		return pod

## Stands in for ExplorerTools: the laser is firing, its beam ending at `end` (v4.3: beam_end).
class FiringTools extends RefCounted:
	var end := Vector3.ZERO
	func firing() -> bool:
		return true
	func beam_end() -> Vector3:
		return end

func _world(id: String, script: Variant = "res://tests/fake_world.gd") -> Node:
	GameState.reset()
	var w = (load(script) if script is String else script).new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	w.player.set_physics_process(false)   # the test places the explorer itself
	return w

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
	var c := Creature.new()
	c.player = w.player
	w.add_child(c)
	var sp: Dictionary = Species.by_id(id)
	var y: float = w.hf.height_at(at.x, at.y) + (float(sp.get("hover", 5.0)) if sp["move"] == "fly" else 0.0)
	c.setup(sp, Vector3(at.x, y, at.y), w.hf, w.hf.water_level, 0.0)
	c.set_process(false)
	w.creatures.append(c)
	return c

func _put(w, p: Vector2) -> void:
	w.player.global_position = Vector3(p.x, w.hf.height_at(p.x, p.y) + Player.CAPSULE_HALF_HEIGHT, p.y)
	w.player.velocity = Vector3.ZERO

## Walks the explorer from `start` m away toward the animal, stopping `stop` m short of it; records
## when it warned, chased, wound up and when the suit was first hurt.
func _approach(w, c: Creature, start: float, stop: float, secs: float) -> Dictionary:
	var h := Vector2(c.home.x, c.home.z)
	var dirv := Vector2(1, 0)
	var dist := start
	var t := 0.0
	var rec := {"alert": -1.0, "chase": -1.0, "windup": -1.0, "hit": -1.0, "crouch": false, "glow": false, "moved_in_alert": 0.0}
	var suit0 := GameState.suit
	var alert_pos := Vector3.INF
	while t < secs:
		dist = maxf(stop, dist - 3.0 * DT)
		_put(w, h + dirv * dist)
		c._process(DT)
		for g in c.spits.duplicate():
			g.step(DT)
		t += DT
		if c.state == "alert" and rec["alert"] < 0.0:
			rec["alert"] = t
			alert_pos = c.position
		if c.state == "alert":
			rec["crouch"] = rec["crouch"] or c._model.scale.y < c._model.scale.x * 0.95
			rec["glow"] = rec["glow"] or (c._warn_glow != null and c._warn_glow.visible)
			rec["moved_in_alert"] = maxf(rec["moved_in_alert"], Vector2(c.position.x - alert_pos.x, c.position.z - alert_pos.z).length())
		if c.state == "chase" and rec["chase"] < 0.0:
			rec["chase"] = t
		if c.brain.phase == "windup" and rec["windup"] < 0.0:
			rec["windup"] = t
		if GameState.suit < suit0 - 0.01 and rec["hit"] < 0.0:
			rec["hit"] = t
			break
	return rec

## Stands the explorer 12 m off (inside the territory) until the animal gives chase.
func _to_chase(w, c: Creature) -> void:
	var at := Vector2(c.home.x, c.home.z) + Vector2(12, 0)
	for i in int(3.0 / DT):
		_put(w, at)
		c._process(DT)
		if c.state == "chase":
			return

func test_warn_then_chase_then_a_telegraphed_attack() -> void:
	for id in ["briar_boar", "volt_mantis", "frost_boar", "ember_drake", "abyss_pike"]:
		if Species.by_id(id)["move"] == "swim":
			continue   # the hostile swimmer: test_underwater_v42.gd
		var w = await _world("verdant")
		var at := _land(w.hf)
		assert_true(at != Vector2.INF, "found open ground")
		var c := _spawn(w, id, at)
		assert_true(c.brain != null and c.is_hostile(), id + " is hostile")
		var rec := _approach(w, c, 40.0, 4.0 if id != "ember_drake" else 3.0, 30.0)
		assert_true(rec["alert"] > 0.0, "%s warns first (alert at %.1f s)" % [id, rec["alert"]])
		assert_true(rec["crouch"] and rec["glow"], "%s crouches and glows while it warns" % id)
		if c.species["move"] != "fly":
			assert_true(rec["moved_in_alert"] < 1.0, "%s holds its ground while warning (%.2f m)" % [id, rec["moved_in_alert"]])
		assert_true(rec["chase"] > rec["alert"], "%s gives chase only after warning (%.1f > %.1f)" % [id, rec["chase"], rec["alert"]])
		assert_true(rec["chase"] - rec["alert"] >= Creature.Brain.ALERT_SEC - 0.05, "%s warns for %.1f s" % [id, rec["chase"] - rec["alert"]])
		assert_true(rec["hit"] > 0.0, "%s attacks an explorer who keeps coming" % id)
		assert_true(rec["windup"] > 0.0 and rec["hit"] > rec["windup"], "%s winds up before it hurts" % id)
		assert_true(rec["hit"] - rec["windup"] >= 0.6 - 0.001, "%s telegraphs for %.2f s (>= 0.6)" % [id, rec["hit"] - rec["windup"]])
		assert_true(c.brain.last_windup >= 0.6, "%s windup %.2f s" % [id, c.brain.last_windup])
		assert_true(GameState.suit >= 100.0 - 15.0, "%s: one hit is a warning, not a kill (suit %.0f)" % [id, GameState.suit])
		assert_true(GameState.seen_notes.has("first:hostile") and GameState.seen_notes.has("territory"), "the first warning opens the territory note")
		w.queue_free()
		await tree.process_frame

func test_spit_is_telegraphed_and_can_be_dodged() -> void:
	for dodge in [false, true]:
		var w = await _world("solaris")
		var at := _land(w.hf)
		var c := _spawn(w, "sand_spitter", at)
		var h := Vector2(c.home.x, c.home.z)
		_put(w, h + Vector2(10, 0))
		var t := 0.0
		var windup := -1.0
		var launched := -1.0
		var hit := -1.0
		var suit0 := GameState.suit
		var where := h + Vector2(10, 0)
		while t < 20.0:
			c._process(DT)
			for g in c.spits.duplicate():
				g.step(DT)
			t += DT
			if c.brain.phase == "windup" and windup < 0.0:
				windup = t
			if not c.spits.is_empty() and launched < 0.0:
				launched = t
				if dodge:
					where = h + Vector2(10, 3.5)   # one step aside as the glob leaves
			_put(w, where)
			if GameState.suit < suit0 - 0.01 and hit < 0.0:
				hit = t
			if launched > 0.0 and t > launched + 1.5:
				break
		assert_true(windup > 0.0 and launched - windup >= 0.6 - 0.001, "the throat sac swells %.2f s before it spits" % (launched - windup))
		if dodge:
			assert_true(hit < 0.0, "stepping aside dodges the glob")
		else:
			assert_true(hit > launched, "standing still, the glob lands (%.2f s after launch)" % (hit - launched))
			assert_true(hit - windup >= 0.6, "and only after the windup")
		w.queue_free()
		await tree.process_frame

func test_laser_threat_sends_it_away() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "briar_boar", at)
	_to_chase(w, c)
	assert_eq(c.state, "chase", "it chases")
	var suit0 := GameState.suit
	c.receive_laser(5.0)
	assert_eq(c.state, "retreat", "a laser hit sends it away")
	var d0: float = c.global_position.distance_to(w.player.global_position)
	for i in 60:
		c._process(DT)
	assert_true(c.global_position.distance_to(w.player.global_position) > d0 + 2.0, "it runs off")
	assert_true(GameState.suit >= suit0, "and does not attack while retreating")
	# a warning shot: the beam passing close without a hit
	var c2 := _spawn(w, "mesa_boar", at + Vector2(0, 25))
	_put(w, Vector2(c2.home.x, c2.home.z) + Vector2(12, 0))
	for i in 75:
		c2._process(DT)
	assert_true(c2.state in ["alert", "chase"], "the second one warns (%s)" % c2.state)
	w.player.set_look(atan2(-(c2.home.x - w.player.global_position.x), -(c2.home.z - w.player.global_position.z)), -0.1)
	var ft := FiringTools.new()
	var cam: Camera3D = w.player.camera
	ft.end = cam.global_position - cam.global_transform.basis.z * 45.0   # nothing in the way
	w.tools = ft
	for i in 8:
		c2._process(DT)
	assert_eq(c2.state, "retreat", "a laser fired past it scares it off")
	assert_true(c2.hp >= float(c2.species["max_hp"]) - 0.01, "without hurting it")
	w.tools = null
	w.queue_free()
	await tree.process_frame

func test_retreats_when_hurt_or_the_explorer_leaves_then_calms_down() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "briar_boar", at)
	_to_chase(w, c)
	assert_eq(c.state, "chase", "it chases")
	c.hp = float(c.species["max_hp"]) * 0.3
	c._process(DT)
	assert_eq(c.state, "retreat", "badly hurt, it retreats")
	assert_false(c.resists_capture(), "and can be captured now (weakened below half health)")
	var c2 := _spawn(w, "briar_boar", at + Vector2(0, -20))
	_to_chase(w, c2)
	assert_eq(c2.state, "chase", "another one chases")
	_put(w, Vector2(c2.home.x, c2.home.z) + Vector2(c2.brain.territory * 2.5, 0))
	c2._process(DT)
	assert_eq(c2.state, "retreat", "the explorer left its territory: it goes back")
	for i in int((Creature.Brain.RETREAT_SEC + 0.5) / DT):
		c2._process(DT)
	assert_eq(c2.state, "wander", "then wanders again")
	_put(w, Vector2(c2.home.x, c2.home.z) + Vector2(6, 0))
	for i in int(2.0 / DT):
		c2._process(DT)
	assert_eq(c2.state, "wander", "and leaves the explorer alone for a while (calm)")
	w.queue_free()
	await tree.process_frame

func test_safe_at_the_pod_and_in_caves() -> void:
	var w = await _world("verdant", PodWorld)
	var at := _land(w.hf)
	var c := _spawn(w, "briar_boar", at)
	w.pod = c.home + Vector3(5, 0, 0)
	var suit0 := GameState.suit
	for i in int(20.0 / DT):
		_put(w, Vector2(c.home.x + 5, c.home.z + 1))   # standing at the pod, inside its territory
		c._process(DT)
		assert_true(c.state != "chase" or c.brain.phase == "", "no attack at the pod")
	assert_true(GameState.suit >= suit0, "the pod is safe")
	assert_eq(c.brain.windups, 0, "it never winds up at the pod")
	# chasing the explorer, who runs to the pod: it gives up
	w.pod = Vector3(1e6, 0, 1e6)
	var c2 := _spawn(w, "briar_boar", at + Vector2(0, 20))
	_to_chase(w, c2)
	assert_eq(c2.state, "chase", "chasing")
	w.pod = w.player.global_position
	for i in 3:
		c2._process(1.0 / Creature.THINK_HZ)
	assert_eq(c2.state, "retreat", "the explorer reached the pod: it retreats")
	w.queue_free()
	await tree.process_frame
	# in a cave: guardians posture (warn, follow within their room) but never attack
	var L := CaveGenerator.generate(5, "pyro")
	var ch := CaveHeight.new()
	ch.build(L, 5)
	GameState.reset()
	var p := Player.new()
	tree.root.add_child(p)
	p.set_physics_process(false)
	p.in_cave = true
	var g := Creature.new()
	g.player = p
	g.leash = 7.0
	tree.root.add_child(g)
	g.setup(Species.by_id("basalt_carapace"), Vector3(0, ch.height_at(0, 0), 0), ch, ch.water_level, 0.0)
	g.set_process(false)
	var s0 := GameState.suit
	for i in int(20.0 / DT):
		p.global_position = Vector3(2.0, ch.height_at(2, 0) + 1.0, 0)
		g._process(DT)
	assert_true(GameState.suit >= s0, "the cave is safe: no damage in 20 s right beside a guardian")
	assert_eq(g.brain.windups, 0, "it never winds up in a cave")
	assert_true(g.state in ["alert", "chase"], "but it still warns and guards (%s)" % g.state)
	g.queue_free()
	p.queue_free()
	await tree.process_frame

## Review: a menu (terminal, map, help, supplies) stops the explorer's controls and covers the HUD's
## threat marks, so while one is open animals only posture: no windup, no bite, and a glob already in
## the air bursts harmlessly. Closing the menu lets them attack again.
func test_no_attack_while_a_menu_is_open() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "briar_boar", at)
	w.ui_open = true
	var suit0 := GameState.suit
	for i in int(20.0 / DT):
		_put(w, Vector2(c.home.x + 12, c.home.z))   # inside its territory, as the reviewer's repro
		c._process(DT)
	assert_true(GameState.suit >= suit0, "no damage with the terminal open (%.1f → %.1f)" % [suit0, GameState.suit])
	assert_eq(c.brain.windups, 0, "it never winds up while a menu is open")
	w.ui_open = false
	var hurt := false
	for i in int(20.0 / DT):
		_put(w, Vector2(c.home.x + 12, c.home.z))
		c._process(DT)
		if GameState.suit < suit0 - 0.01:
			hurt = true
			break
	assert_true(c.brain.windups > 0 and hurt, "with the menu closed it attacks again")
	w.queue_free()
	await tree.process_frame
	# a glob in flight when the menu opens does not hurt
	var w2 = await _world("solaris")
	var at2 := _land(w2.hf)
	var s := _spawn(w2, "sand_spitter", at2)
	var h := Vector2(s.home.x, s.home.z)
	var s0 := GameState.suit
	var t := 0.0
	var launched := false
	while t < 20.0:
		_put(w2, h + Vector2(10, 0))
		s._process(DT)
		if not s.spits.is_empty() and not launched:
			launched = true
			w2.ui_open = true
		for g in s.spits.duplicate():
			g.step(DT)
		t += DT
		if launched and s.spits.all(func(g): return not is_instance_valid(g) or g.done):
			break
	assert_true(launched, "it spat before the menu opened")
	assert_true(GameState.suit >= s0, "the glob in the air does not hurt once a menu is open")
	w2.queue_free()
	await tree.process_frame

func test_capture_only_after_weakening() -> void:
	var w = await _world("verdant")
	var c := _spawn(w, "briar_boar", _land(w.hf))
	assert_true(c.resists_capture(), "a healthy hostile resists the capture tool")
	assert_false(c.receive_capture(1.0), "no capture at full health")
	c.hp = float(c.species["max_hp"]) * 0.45
	assert_false(c.resists_capture(), "weakened below half")
	var done := false
	for i in 10:
		done = c.receive_capture(0.2) or done
	assert_true(done and c.state == "captured", "then it can be captured")
	w.queue_free()
	await tree.process_frame

## The hostile species spawn on the worlds that only the v4.2 species made dangerous.
func test_spawned_hostiles_on_the_new_worlds() -> void:
	for pid in ["verdant", "glacies", "abyssia"]:
		var w = await _world(pid)
		var list: Array = CreatureSpawner.spawn(w, pid, w.hf, w.layout, w.player)
		var hostile := list.filter(func(c): return c.is_hostile())
		assert_true(hostile.size() >= 1, "%s: %d hostile animals spawned" % [pid, hostile.size()])
		var by := {}
		for c in hostile:
			by[c.species["id"]] = by.get(c.species["id"], 0) + 1
		for id in by:
			assert_true(by[id] <= int(Species.by_id(id).get("max", 99)), "%s: at most %d %s" % [pid, by[id], id])
		w.queue_free()
		await tree.process_frame

func test_hud_shows_the_threat_and_the_windup() -> void:
	var w = await _world("verdant")
	var at := _land(w.hf)
	var c := _spawn(w, "briar_boar", at)
	var hud = HUD.new()
	tree.root.add_child(hud)
	hud.bind(w)
	await tree.process_frame
	_put(w, at + Vector2(14, 0))
	w.player.set_look(PI / 2.0, 0.0)   # looking along -X: the animal is behind-left... (any direction will do)
	hud.update_threat(0.2)
	assert_false(hud.threat_mark.visible, "nothing while it is calm")
	var level_seen := 0
	var edge_max := 0.0
	var text := ""
	for i in int(8.0 / DT):
		_put(w, at + Vector2(maxf(5.0, 14.0 - i * DT * 2.0), 0))
		c._process(DT)
		hud.update_threat(DT)
		if hud.threat_mark.visible:
			level_seen = maxi(level_seen, hud.threat_mark.level)
			text = hud.threat_mark.text()
		edge_max = maxf(edge_max, hud.attack_edge.level)
		if GameState.suit < 100.0:
			break
	assert_true(level_seen >= 2, "the arrow shows the attack (level %d)" % level_seen)
	assert_true(text.contains("m") and (text.contains("공격") or text.contains("경고")), "with its distance: " + text)
	assert_true(edge_max > 0.3, "the screen edge glows while it winds up (%.2f)" % edge_max)
	var ang: float = hud.threat_mark.angle
	assert_true(absf(ang) <= PI + 0.01, "direction as an angle from the view (%.2f)" % ang)
	hud.queue_free()
	w.queue_free()
	await tree.process_frame

func test_brain_never_strikes_without_a_windup() -> void:
	for kind in ["bite", "charge", "spit", "dive"]:
		var b = Creature.Brain.new(kind, 16.0, 2.6)
		var since_windup := -1.0
		var t := 0.0
		for i in 3000:
			var sense := {"d_player": 1.5 + 6.0 * absf(sin(i * 0.01)), "d_home": 3.0, "can_reach": true, "safe": false, "no_attack": false,
				"hp_frac": 1.0, "threat": false}
			b.tick(DT, sense)
			t += DT
			if b.windup_started:
				since_windup = 0.0
			elif since_windup >= 0.0:
				since_windup += DT
			if b.strike_started:
				assert_true(since_windup >= Creature.Brain.MIN_TELEGRAPH - 0.001, "%s: strike %.2f s after its windup began" % [kind, since_windup])
				since_windup = -1.0
		assert_true(b.windups > 3, kind + " attacks again and again")
		assert_true(Creature.Brain.TELEGRAPH[kind] >= 0.6, kind + " telegraph >= 0.6 s")
