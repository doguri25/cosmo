class_name ExplorerTools
extends Node
## Scanner / capture tool / laser. Finds the target under the reticle and applies the
## active tool while "use" is held. apply_tool_to() is the testable core. The visuals (beam,
## sparks, scorch marks, capture field, scan cone) live in ToolFX (spec v3.2 §4); heat, hits
## and resisting are read by the HUD reticle.

const Items = preload("res://data/items.gd")

const RANGE := {"scanner": 30.0, "capture": 16.0, "laser": 70.0}
const BASE_RATE := {"scanner": 0.34, "capture": 0.28}
const LASER_DPS := 42.0
const BOUNTY := 60
const HIT_TICK := 0.2      # a hit marker every 0.2 s while the beam burns a creature
const HEAT_UP := 0.35      # reticle heat ring: fills in ~3 s of firing, cools in ~1.3 s (visual only)
const HEAT_DOWN := 0.8

var world: Node = null
var active := "scanner"
var holding := false
var target = null
var fx: ToolFX
var heat := 0.0            # 0..1 while firing (reticle ring; no gameplay effect)
var hits := 0              # damage ticks on creatures (reticle hit markers)
var resisting := false     # capture target too strong (aggressive, above half health)
var _beam: MeshInstance3D  # laser core (fx.beam)
var _impact := {"to": Vector3.ZERO, "normal": Vector3.UP, "kind": "none", "creature": null}
var _hit_cd := 0.0
var muzzle_light: OmniLight3D      # laser flash at the emitter, flickers while firing
var impact_light: OmniLight3D      # glow where the beam lands
var scan_light: SpotLight3D        # cyan cone while the scanner is held
var _flicker := 0.0

func _init() -> void:
	fx = ToolFX.new()
	_beam = fx.beam
	muzzle_light = OmniLight3D.new()
	muzzle_light.light_color = Color("#F43F5E")
	muzzle_light.omni_range = 7.0
	impact_light = OmniLight3D.new()
	impact_light.light_color = Color("#FB7185")
	impact_light.omni_range = 6.0
	scan_light = SpotLight3D.new()
	scan_light.light_color = Color("#38E0F8")
	scan_light.spot_range = 30.0
	scan_light.spot_angle = 16.0
	scan_light.light_energy = 1.6
	for l in [muzzle_light, impact_light, scan_light]:
		l.top_level = true
		l.visible = false
		l.shadow_enabled = false

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for n in [fx, muzzle_light, impact_light, scan_light]:
			if is_instance_valid(n) and n.get_parent() == null:
				n.free()

func attach_beam(parent: Node) -> void:
	parent.add_child(fx)
	for l in [muzzle_light, impact_light, scan_light]:
		parent.add_child(l)

func select(tool_id: String) -> void:
	if RANGE.has(tool_id):
		active = tool_id
		Events.notify({"scanner": "스캐너 선택 — 생물을 겨누고 누르고 있으세요", "capture": "포획기 선택 — 약해진 생물을 생포합니다", "laser": "레이저 선택 — 위험 생물 제압"}[tool_id])

## v4.6: the scan lens and the capture coil reach further (by level); the quantum chip is speed only.
func range_of(tool_id: String) -> float:
	match tool_id:
		"scanner": return GameState.gear("scan_lens")
		"capture": return GameState.gear("capture_coil")
	return RANGE[tool_id]

## Reach of a tool against a target: v4 §5 the scanner reaches colossi up to Colossus.SCAN_RANGE.
func range_for(tool_id: String, c) -> float:
	if c is Colossus and tool_id == "scanner":
		return Colossus.SCAN_RANGE
	return range_of(tool_id)

func rate(tool_id: String) -> float:
	var role := GameState.role()
	match tool_id:
		"scanner":
			return BASE_RATE["scanner"] * float(role["scan_mult"]) * GameState.gear("quantum_scan")
		"capture":
			return BASE_RATE["capture"] * float(role["capture_mult"]) * GameState.gear("stasis_amp")
		"laser":
			return LASER_DPS * float(role["dmg_mult"]) * GameState.gear("plasma_core")
	return 0.0

## Applies tool_id to a creature for dt seconds. Returns true when the action completed.
func apply_tool_to(tool_id: String, c: Creature, dt: float) -> bool:
	if c == null or not c.is_alive():
		return false
	match tool_id:
		"scanner":
			var sid: String = c.species["id"]
			if GameState.discovered.has(sid):
				return false
			if c.receive_scan(rate("scanner") * dt):
				GameState.discovered[sid] = true
				GameState.wear("quantum_scan", 1.0)   # v4.6: a finished scan wears the chip and the lens
				GameState.wear("scan_lens", 1.0)
				GameState.queue_quiz("species_first")
				var note: String = c.species.get("note", "")
				if note != "" and not GameState.seen_notes.has(note):   # giants, glowing species
					GameState.seen_notes[note] = true
					Events.science_note.emit(note)
					GameState.queue_quiz("note:" + note)   # v4: notes with a quiz (square_cube)
				var gain := GameState.add_rewards(int(c.species["value_cr"]) / 4, int(c.species["value_sp"]))
				GameState.add_journal("생물 등록: " + c.species["name"], c.species["desc"] + " " + c.species["deep_note"])
				Events.notify("도감 등록: %s (%s)" % [c.species["name"], GameState.reward_text(gain)])
				Audio.play("scan_done")
				Events.say(c.species["deep_note"])
				Events.quest_changed.emit()
				if world:
					world.refresh_creature_labels(sid)
				return true
		"capture":
			if c.receive_capture(rate("capture") * dt):
				GameState.captured.append(c.species["id"])
				GameState.wear("stasis_amp", 1.0)   # v4.6: a capture wears the core and the coil
				GameState.wear("capture_coil", 1.0)
				Events.captured.emit(c.species["id"])   # HUD "포획 완료" card (name, colour, analysis hint)
				Audio.play("capture")
				Events.quest_changed.emit()
				return true
		"laser":
			if c.receive_laser(rate("laser") * dt):
				var bounty := BOUNTY + (120 if GameState.role_id == "mercenary" else 0)
				if c.species["aggressive"]:
					var g := GameState.add_rewards(bounty, 0)   # (what the role is paid)
					Events.notify("위험 생물 제압: %s (+%d CR)" % [c.species["name"], g.x])
				return true
	return false

func _process(dt: float) -> void:
	if world == null or world.player == null:
		return
	if world.ui_open or GameState.dead:
		holding = false
	_pool_t -= dt
	if _pool_t <= 0.0 or _pool_tool != active or _pool_of != world.creatures.size():
		_gather_pool()
	target = _find_target(_pool)
	resisting = false
	var cam: Camera3D = world.player.camera
	if target is Creature:
		var c: Creature = target
		_readout(c)
		if holding:
			apply_tool_to(active, c, dt)
	elif target is Dictionary:
		Events.target_info.emit(target["title"], target["sub"], 0.0)
		if holding and active == "scanner" and target.has("on_scan"):
			target["on_scan"].call()
			holding = false
	else:
		Events.target_info.emit("", "", 0.0)
	_beam.visible = holding and active == "laser"
	_wear_tools(dt, _beam.visible)
	_update_lights(cam, dt)
	Audio.scanning(holding and active == "scanner" and target is Creature and not GameState.discovered.has(target.species["id"]))
	Audio.capture_beam(holding and active == "capture" and target is Creature)
	Audio.laser(holding and active == "laser", target is Creature)
	if _beam.visible:
		var from := cam.global_position + cam.global_transform.basis * Vector3(0.25, -0.2, -0.3)
		var to: Vector3 = _impact["to"]   # creature surface, ground / rock hit, or 60 m ahead
		ToolFX.span(_beam, from, to)   # stretched from the emitter to the impact (scale set last)
		if world.has_method("on_laser"):
			world.on_laser(to)

## v4.6: the laser's power core wears while it fires (1 % per 3 s at Lv1).
func _wear_tools(dt: float, firing_now: bool) -> void:
	if firing_now and not GameState.menu_open:
		GameState.wear("plasma_core", dt)

## The reticle readout for a creature (name, distance, scan / capture / health).
## v4 §5: a colossus cannot be ranged by the laser or the capture tool ("거리 측정 불가").
func _readout(c: Creature) -> void:
	var cam: Camera3D = world.player.camera
	var known: bool = GameState.discovered.has(c.species["id"])
	var title: String = c.species["name"] if known else "미확인 생체 신호"
	var dist := cam.global_position.distance_to(c.aim_point())
	if c is Colossus:
		var hit: float = (c as Colossus).hit_distance(cam.global_position, -cam.global_transform.basis.z, Colossus.SCAN_RANGE * 2.0)
		dist = hit if hit >= 0.0 else dist
	var prog := 0.0
	var sub := "거리 %.1fm" % dist
	match active:
		"scanner":
			prog = 1.0 if known else c.scan_progress
			sub += " · 스캔 %d%%" % int(prog * 100) if not known else " · 등록됨 (%s)" % c.species["biome"]
		"capture":
			prog = c.capture_progress
			if c is Colossus:
				sub = Colossus.LASER_TEXT + " · 포획할 수 없는 크기"
			elif c.resists_capture():
				resisting = true
				sub += " · 저항 중 — 먼저 약화시키세요"
			elif c.has_method("capture_refusal") and c.capture_refusal() != "":
				sub += " · " + c.capture_refusal()
		"laser":
			prog = c.hp / float(c.species["max_hp"])
			if c is Colossus:
				sub = Colossus.LASER_TEXT + " · 레이저가 닿지 않습니다"
			else:
				sub += " · 체력 %d%%" % int(prog * 100)
	Events.target_info.emit(title, sub, prog)

## v4.5 §1: on a phone (low quality) the tool lights stay off. Each lit the ground, water, rocks and
## creatures around it in a light variant they had not been drawn in, so the first shot or scan compiled
## those shaders in the middle of play (the first scan: ~1.2 s of the terrain's and water's spot-lit
## variant in software GL), and every light in the forward pass costs each pixel it touches. The tool
## effects are unshaded and look the same; only the glow they cast on the ground goes.
static func lights_on() -> bool:
	return GameState.quality != "low"

func _update_lights(cam: Camera3D, dt: float) -> void:
	var firing := _beam.visible
	if firing:
		_impact = _laser_impact(cam)
	var lit := lights_on()
	muzzle_light.visible = firing and lit
	impact_light.visible = firing and lit and _impact["kind"] != "none"
	scan_light.visible = holding and active == "scanner" and lit
	if muzzle_light.visible:
		_flicker += dt * 40.0
		var from := cam.global_position + cam.global_transform.basis * Vector3(0.25, -0.2, -0.6)
		muzzle_light.global_position = from
		muzzle_light.light_energy = 2.6 + sin(_flicker) * 0.9
		if impact_light.visible:
			impact_light.global_position = _impact["to"] + (_impact["normal"] as Vector3) * 0.3
			impact_light.light_energy = 2.0 + cos(_flicker * 1.3) * 0.6
	if scan_light.visible:
		scan_light.global_transform = cam.global_transform
	_update_fx(cam, dt)

func firing() -> bool:
	return _beam.visible

## v4.3: where the beam really ends for the animals it passes (the warning shot, Creature._beam_threat):
## its impact (a creature, the ground, a rock or wall, else 60 m ahead), or LASER_WATER_REACH m into
## water if the path from the eye runs that far under the surface.
func beam_end() -> Vector3:
	var to: Vector3 = _impact["to"]
	var hf = world.get("hf") if world != null else null
	if hf == null or world.player == null:
		return to
	return Creature.water_stop(world.player.camera.global_position, to, hf.water_level, Creature.LASER_WATER_REACH)

## Where the emitter sits in front of the eye (beam start, capture spiral, dissolve sink).
static func muzzle(cam: Camera3D) -> Vector3:
	return cam.global_position + cam.global_transform.basis * Vector3(0.25, -0.2, -0.3)

## Where the beam lands: the creature's near side, the first solid surface within laser range
## (ground, rocks, walls — scorch marks go there), or nothing (the beam fades out 60 m ahead).
func _laser_impact(cam: Camera3D) -> Dictionary:
	var origin := cam.global_position
	var fwd := -cam.global_transform.basis.z
	if target is Colossus:   # v4: the beam stops on the giant's skin under the reticle and does nothing
		var at := _colossus_point(target, origin, fwd)
		return {"to": at, "mark": at, "normal": -fwd, "kind": "surface", "creature": null}
	if target is Creature:
		var c: Creature = target
		var aim := c.aim_point()
		var dir := (aim - muzzle(cam)).normalized()
		# sparks fly on the near side; the burn mark sits deeper, on the body (no colliders to hit)
		return {"to": aim - dir * c.radius * 0.7, "mark": aim - dir * c.radius * 0.45, "normal": -dir, "kind": "creature", "creature": c}
	var q := PhysicsRayQueryParameters3D.create(origin, origin + fwd * range_of("laser"))
	q.exclude = [world.player.get_rid()]
	var hit: Dictionary = world.player.get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		return {"to": hit["position"], "mark": hit["position"], "normal": hit["normal"], "kind": "surface", "creature": null}
	return {"to": origin + fwd * 60.0, "mark": origin + fwd * 60.0, "normal": -fwd, "kind": "none", "creature": null}

## Where the view ray meets a colossus (its body is far bigger than its aim point suggests).
static func _colossus_point(c: Colossus, origin: Vector3, fwd: Vector3) -> Vector3:
	var hit := c.hit_distance(origin, fwd, Colossus.SCAN_RANGE * 2.0)
	return origin + fwd * hit if hit >= 0.0 else c.aim_point()

func _update_fx(cam: Camera3D, dt: float) -> void:
	var firing := _beam.visible
	heat = move_toward(heat, 1.0 if firing else 0.0, dt * (HEAT_UP if firing else HEAT_DOWN))
	if firing and _impact["kind"] == "creature":
		_hit_cd -= dt
		if _hit_cd <= 0.0:
			_hit_cd = HIT_TICK
			hits += 1
	else:
		_hit_cd = 0.0
	var from := muzzle(cam)
	fx.update_laser({"firing": firing, "from": from, "to": _impact["to"], "mark": _impact.get("mark", _impact["to"]), "normal": _impact["normal"],
		"kind": _impact["kind"] if firing else "none", "creature": _impact["creature"]}, cam, dt)
	var c: Creature = target if (target is Creature and not (target is Colossus)) else null
	fx.update_capture({"on": holding and active == "capture" and c != null, "from": from, "creature": c,
		"progress": c.capture_progress if c else 0.0, "resist": resisting}, cam, dt)
	var scan_to := Vector3.ZERO
	var scan_r := 1.0
	if target is Colossus:
		scan_to = _colossus_point(target, cam.global_position, -cam.global_transform.basis.z)
		scan_r = 12.0
	elif c != null:
		scan_to = c.aim_point()
		scan_r = c.radius
	elif target is Dictionary:
		scan_to = target["pos"]
		scan_r = float(target.get("radius", 2.0)) * 0.5
	fx.update_scan({"on": holding and active == "scanner" and target != null, "from": from, "to": scan_to, "radius": scan_r})

## An animal's aim point lies at most this far (and its size) from its origin (a school's nearest fish).
const AIM_SLACK := 30.0
## v4.8 P5: the animals a frame's search looks through — those within the tool's reach and POOL_MARGIN of the
## explorer, gathered this many times a second (every frame went through all of the planet's, 150 of them).
const POOL_HZ := 8.0
const POOL_MARGIN := 15.0
var _pool: Array = []
var _pool_t := 0.0
var _pool_tool := ""
var _pool_of := -1

func _gather_pool() -> void:
	_pool_t = 1.0 / POOL_HZ
	_pool_tool = active
	_pool_of = world.creatures.size()
	_pool = []
	var origin: Vector3 = world.player.camera.global_position
	var r := range_of(active) + AIM_SLACK + POOL_MARGIN
	for c in world.creatures:
		var reach: float = r + 2.0 * c.radius
		if c is Colossus or c.global_position.distance_squared_to(origin) <= reach * reach:
			_pool.append(c)

func _find_target(among: Array = world.creatures):
	var cam: Camera3D = world.player.camera
	var origin := cam.global_position
	var fwd := -cam.global_transform.basis.z
	var r := range_of(active)
	var candidates := []   # [along, target, point to check the line of sight to]
	for c in among:
		# v4.8 P5: most of a planet's animals are nowhere near: a quick no before anything is asked of them
		if not is_instance_valid(c):
			continue   # (freed since the pool was gathered)
		var reach: float = r + AIM_SLACK + 2.0 * c.radius
		if c.global_position.distance_squared_to(origin) > reach * reach and not c is Colossus:
			continue
		if not c.is_alive() or not c.visible:
			continue
		if c is Colossus:   # v4 §5: hit test against its body, scanner reach 1.5 km
			var hit: float = (c as Colossus).hit_distance(origin, fwd, range_for(active, c))
			if hit >= 0.0:
				candidates.append([hit, c, origin + fwd * hit])
			continue
		var to: Vector3 = c.aim_point() - origin
		var d := to.length()
		if d > r + c.radius:
			continue
		var along := to.dot(fwd)
		if along <= 0.0:
			continue
		var perp := (to - fwd * along).length()
		if perp < c.radius + 0.6 + d * 0.035:
			candidates.append([along, c, c.aim_point()])
	candidates.sort_custom(func(a, b): return a[0] < b[0])
	for cand in candidates:
		if _line_of_sight(origin, cand[2]):
			return cand[1]
	if world.has_method("scan_targets"):
		for t in world.scan_targets():
			var to: Vector3 = t["pos"] - origin
			var d := to.length()
			if d > r:
				continue
			var along := to.dot(fwd)
			var rad: float = t.get("radius", 2.0)
			# a scan point may sit inside its own collider (ruins): hits within the target's radius count as seeing it
			if along > 0.0 and (to - fwd * along).length() < rad + d * 0.04 and _line_of_sight(origin, t["pos"], maxf(1.5, rad)):
				return t
	return null

## True when nothing solid (terrain, walls, rocks) blocks the straight line to the target.
## Hits closer than `slack` metres to the target do not count (the target's own body).
func _line_of_sight(from: Vector3, to: Vector3, slack: float = 1.5) -> bool:
	var space: PhysicsDirectSpaceState3D = world.player.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.exclude = [world.player.get_rid()]
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		return true
	return from.distance_to(hit["position"]) > from.distance_to(to) - slack
