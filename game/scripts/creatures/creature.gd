class_name Creature
extends Node3D

## One alien creature. Movement styles: static, ground, patrol, fly, water, swim (v4.2).
## Tools interact through receive_scan / receive_capture / receive_laser.
## v4.2 §6.3 hostiles (species "aggressive"): a territorial state machine (hostile_brain.gd) — they
## warn (crouch, cry, glow) when the explorer enters their territory, chase and attack with a
## telegraphed bite, charge, dive or spit if the explorer keeps coming, and retreat when hurt,
## threatened with the laser, or when the explorer is safe (the pod, a cave mouth) or has left.
## Inside a cave they only posture (caves are safe). threat_level() / telegraph() feed the HUD.
## v4.2 §6.4 swimmers (move "swim"): they stay 1-30 m under the sea or lake surface and never
## leave the water; solitary ones roam, seabed gardens stay put; a swimming explorer draws curious
## ones closer and sends shy ones away (species "temper"); schools are SwimSchool (swim_school.gd).

signal removed(c: Creature)

const Brain := preload("res://scripts/creatures/hostile_brain.gd")
const Temper := preload("res://data/temper.gd")
const Spit := preload("res://scripts/creatures/creature_spit.gd")

const HEAD_TURN_MAX := deg_to_rad(70.0)   # walking creatures turn their head at most this far
const DRAW_RANGE := 240.0          # ordinary creatures: drawn to 240 m, animated to 260 m
const ANIM_RANGE := 260.0
const GIANT_SCALE := 3.0           # leviathan, void jelly: seen from afar (spec v3 §12)
const GIANT_RANGE := 600.0         # giants are drawn and keep walking / bobbing to 600 m
## v4.6 §C (twice the creatures) fallback 1: at low quality the far ones stop animating sooner (they are
## still drawn to DRAW_RANGE / GIANT_RANGE, standing still)
const ANIM_RANGE_LOW := 150.0
const GIANT_ANIM_LOW := 300.0

const MODEL_DIR := "res://assets/models/creatures/creature_%s.glb"
const LOD_DIR := "res://assets/models/creatures/creature_%s_lod.glb"   # v4.2: one-piece far model
const LOD_NEAR := 32.0             # the far model is drawn beyond this (x scale / 1.5 for big species;
const LOD_NEAR_LOW := 14.0         # low quality switches sooner: lod_near_for). v4.6 §C fallback 2: 20 -> 14 m
                                   # at low quality, and there giants with a far model switch too

# v4.2 swimmers
const SWIM_MIN_DEPTH := 1.0        # never closer to the surface than this (m)
const SWIM_MAX_DEPTH := 30.0
const SEABED_CLEAR := 0.45         # keep this far above the bottom
const SWIM_RANGE := 160.0          # under the surface (fog, the sea's opacity): drawn and animated to here
const SWIM_SENSE := 16.0           # a swimming explorer this close changes what a swimmer does
const SWIM_SPEED := {"school": 2.0, "solo": 1.4, "bottom": 0.0}
const LASER_WATER_REACH := 10.0    # water absorbs the laser: it reaches this far through water
# v4.2 hostiles
const THINK_HZ := 10.0             # pod / cave / laser-beam checks (staggered by phase)
const SAFE_POD_R := 10.0           # the explorer is safe this close to the pod
const SAFE_CAVE_R := 9.0           # ... or at the cave mouth
const SAFE_SPAWN_R := 8.0          # ... or at the respawn point (v4.3: 12 m from the pod; a cave's entrance)
const WARN_COLOR := Color(1.0, 0.32, 0.12)
const NAME_RANGE := 32.0          # m: the name over an animal is drawn this near
const NAME_KEEPS := 14.0          # m: farther than this it keeps its size on the screen (12 px letters at 720p)
const TURN_60 := 0.1           # share of the way to its heading a creature turns in 1/60 s

var species: Dictionary
var home := Vector3.ZERO
var hp := 100.0
var radius := 1.4
var state := "idle"          # idle | wander | chase | captured | dead (v4.2 hostiles: + alert | retreat)
var scan_progress := 0.0
var capture_progress := 0.0
var hf  # HeightField or CaveHeight (same query API)
var water_level := 0.0
var player: Node3D = null
var _model: Node3D
var _label: Label3D
var _name_y := 0.0          # the middle of the name, at its own size (over the body)
var _t := 0.0
var _turn := TURN_60        # share of the way _face turns this frame
var _phase := 0.0
var _target := Vector3.ZERO
var _wing_l: Node3D
var _wing_r: Node3D
var head: Node3D = null      # eye flowers / sentinels turn this toward the player
var _legs: Array = []        # Leg_0..Leg_5 of giant walkers
var _pulse: Node3D = null    # flesh-tree pods
var _far: Node3D = null      # the far model (child of _model), its wings flap with the near ones
var _far_wing_l: Node3D = null
var _far_wing_r: Node3D = null
var _flash := 0.0
var leash := 0.0             # >0: never move further than this from home (cave guardians)
var _call_cd := randf_range(4.0, 20.0)   # spec v3.2 §3.2: an occasional call when the player is near
# v4.2
var brain = null             # HostileBrain for hostile species
var _think_t := 0.0
var _safe := false
var _no_attack := false
var _threat := false
var _strike_dir := Vector3.ZERO
var _hit_done := false
var _warn_glow: Sprite3D = null
var _rest_y := 0.0
var spits: Array = []        # glob(s) in flight (tests)
var _tail: Node3D = null
var _jaw: Node3D = null
var _segs: Array = []        # Seg_1..Seg_3 of the eel
var _seg_rest: Array = []
var _vel := Vector3.ZERO     # swimmers
var _flee_t := 0.0
var _absorb_note := 0.0
var _run_blocked := false    # v4.3: a charger's run to the explorer crosses water (_charge_blocked)
var speed_mult := 1.0        # v4.6 §C: a variant's movement speed against its base (species "speed_mult")
var anim_range := ANIM_RANGE # animated this close to the explorer (anim_range_for)

## v4.8 P5: an animal farther than this from the explorer (x scale / 1.5 for big species) is moved every
## other frame, with the time of both, and every fourth one beyond QUARTER_RATE_R: at 80 m what an animal
## moves in a frame is a pixel or less.
const HALF_RATE_R := 80.0
const QUARTER_RATE_R := 140.0

const MAX_WAIT := 0.1   # nobody waits this long (s): at ten frames a second every animal moves in each
var _big := 1.0         # how much bigger than an ordinary animal (HALF_RATE_R goes with it)
var _beat := 0          # frames so far (the animals take turns)
var _waited := 0.0      # time of the frames left out

func setup(sp: Dictionary, pos: Vector3, field, wl: float, phase: float) -> void:
	species = sp
	_big = maxf(1.0, float(sp.get("scale", 1.0)) / 1.5)
	if sp.get("horror", "") == "unison":
		_big = INF   # a herd that moves as one body: no member may be a frame behind the others
	_beat = int(fposmod(phase * 0.71, 1.0) * 4.0)
	speed_mult = float(sp.get("speed_mult", 1.0))
	anim_range = anim_range_for(sp, GameState.quality)
	home = pos
	hf = field
	water_level = wl
	_phase = phase
	_think_t = fposmod(phase * 0.37, 1.0) / THINK_HZ   # AI checks spread over frames
	hp = float(sp["max_hp"])
	position = pos
	_target = pos
	var col := Color(sp["color"])
	var skin := col.lerp(Color(0.85, 0.85, 0.85), 0.35)
	_model = CreatureLook.instance(MODEL_DIR % sp["archetype"], skin, col)
	var s := float(sp.get("scale", 1.0))
	_model.scale = Vector3.ONE * s
	add_child(_model)
	radius = 1.2 * s
	if is_swimmer():
		radius = clampf(0.75 * s, 0.6, 1.6)   # fish are slimmer than walkers
	_wing_l = _model.find_child("Wing_L", true, false)
	_wing_r = _model.find_child("Wing_R", true, false)
	head = _model.find_child("Head", true, false)
	_pulse = _model.find_child("Pulse", true, false)
	_tail = _model.find_child("Tail", true, false)
	_jaw = _model.find_child("Jaw", true, false)
	for i in 8:
		var leg := _model.find_child("Leg_%d" % i, true, false)
		if leg:
			_legs.append(leg)
	for i in range(1, 6):
		var seg := _model.find_child("Seg_%d" % i, true, false) as Node3D
		if seg:
			_segs.append(seg)
			_seg_rest.append(seg.position)
	var far_end := GIANT_RANGE if is_giant() else DRAW_RANGE
	if is_swimmer():
		far_end = minf(far_end, SWIM_RANGE)
	var lod_at := lod_near_for(sp, GameState.quality) if ResourceLoader.exists(LOD_DIR % sp["archetype"]) else 0.0
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		mi.visibility_range_end = lod_at if lod_at > 0.0 else far_end
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if lod_at > 0.0:
		_far = CreatureLook.instance(LOD_DIR % sp["archetype"], skin, col, CreatureLook.atlas_of(_model))
		_far.name = "FarModel"
		_far_wing_l = _far.find_child("Wing_L", true, false)
		_far_wing_r = _far.find_child("Wing_R", true, false)
		for mi in _far.find_children("*", "MeshInstance3D", true, false):
			mi.visibility_range_begin = lod_at
			mi.visibility_range_end = far_end
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_model.add_child(_far)
	Lighting.add_rim(_model, col.lightened(0.25), 0.75)
	_label = ModelLib.label3d("", 36, Color(0.75, 1.0, 0.9))
	Legible.leave(_label)   # (_size_name keeps it readable)
	_name_y = maxf((1.0 * s + 0.4) if is_swimmer() else (2.6 * s + 0.6), _model_top(_model, sp["archetype"]) * s + 0.45)
	_size_name(0.0)
	_label.visibility_range_end = maxf(NAME_RANGE, _name_y + 20.0)   # (a giant's hangs high over it)
	add_child(_label)
	refresh_label()
	if is_hostile():
		# v4.7 §H3: a horror is tempered by the stars of the map it is met on
		brain = Brain.new(String(sp.get("attack", "dive" if sp["move"] == "fly" else "bite")), float(sp.get("territory", 20.0 if sp["move"] == "fly" else 16.0)),
			radius + 1.4, Temper.for_map() if sp.has("horror") else {})
		_build_warn_glow(s)
	if is_swimmer():
		_vel = Vector3(sin(phase), 0.0, cos(phase)) * 0.3

## How far from the explorer a species is animated: giants 600 m, swimmers 160 m, the others 260 m;
## at low quality at most 300 m for giants and 150 m for the others (v4.6 fallback 1).
static func anim_range_for(sp: Dictionary, quality: String) -> float:
	var giant := float(sp.get("scale", 1.0)) >= GIANT_SCALE
	var r := GIANT_RANGE if giant else (SWIM_RANGE if sp.get("move", "") == "swim" else ANIM_RANGE)
	if quality == "low":
		r = minf(r, GIANT_ANIM_LOW if giant else ANIM_RANGE_LOW)
	return r

## Where the far model takes over (0: never) for a species whose kind has one: LOD_NEAR (low quality
## LOD_NEAR_LOW) x scale / 1.5 for big species. Giants keep their full model, except at low quality
## (v4.6 fallback 2).
static func lod_near_for(sp: Dictionary, quality: String) -> float:
	var s := float(sp.get("scale", 1.0))
	if s >= GIANT_SCALE and quality != "low":
		return 0.0
	return (LOD_NEAR_LOW if quality == "low" else LOD_NEAR) * maxf(1.0, s / 1.5)

## Huge species (scale >= 3: leviathan, void jelly) are landmarks seen across the plains.
func is_giant() -> bool:
	return float(species.get("scale", 1.0)) >= GIANT_SCALE

## v4.2 §6.3: territorial and dangerous (not the colossi, which never attack).
func is_hostile() -> bool:
	return bool(species.get("aggressive", false)) and not species.get("colossal", false)

func is_swimmer() -> bool:
	return species.get("move", "") == "swim"

## How high a model's body reaches (model space, unscaled), measured once per kind.
static var _tops := {}

static func _model_top(model: Node3D, kind: String) -> float:
	if not _tops.has(kind):
		var top := 0.0
		for mi in model.find_children("*", "MeshInstance3D", true, false):
			if mi.mesh == null:
				continue
			var x: Transform3D = mi.transform
			var p: Node = mi.get_parent()
			while p != model:
				if p is Node3D:
					x = p.transform * x
				p = p.get_parent()
			top = maxf(top, (x * (mi.mesh as Mesh).get_aabb()).end.y)
		_tops[kind] = top
	return _tops[kind]

## v4.8: from NAME_KEEPS on the name keeps its size on the screen: its letters shrank to 5 px at 30 m
## (less than their strokes need), so they broke up and flickered with every step.
func _size_name(dist_p: float) -> void:
	if dist_p > NAME_RANGE + 8.0:
		return   # (not drawn)
	var d := Vector2(dist_p, _name_y).length()   # (a giant's name hangs high)
	var k := d / NAME_KEEPS if d > NAME_KEEPS else Legible.near(_label, d)   # (v4.9: close by, within the screen)
	_label.scale = Vector3.ONE * k
	_label.position.y = _name_y + 0.18 * (k - 1.0)   # its lower edge stays over the body

func refresh_label() -> void:
	if GameState.discovered.has(species["id"]):
		_label.text = species["name"]
		_label.modulate = Color(0.75, 1.0, 0.9)
	else:
		_label.text = "미확인 생체 신호"
		_label.modulate = Color(1.0, 0.85, 0.5)

func is_alive() -> bool:
	return state != "dead" and state != "captured"

func aim_point() -> Vector3:
	if is_swimmer():   # swimmers are centred on their origin; a seabed garden stands on it
		return global_position + Vector3(0, 0.6 * float(species.get("scale", 1.0)) if species.get("swim", "") == "bottom" else 0.1, 0)
	return global_position + Vector3(0, radius * 0.9, 0)

func receive_scan(amount: float) -> bool:
	scan_progress = minf(1.0, scan_progress + amount)
	return scan_progress >= 1.0

## Predators must be weakened first: aggressive and above half health.
func resists_capture() -> bool:
	return species["aggressive"] and hp > float(species["max_hp"]) * 0.5

func receive_capture(amount: float) -> bool:
	if resists_capture():
		return false
	capture_progress = minf(1.0, capture_progress + amount)
	if capture_progress >= 1.0:
		state = "captured"
		_vanish()
		return true
	return false

func receive_laser(dmg: float) -> bool:
	if laser_absorbed():
		return false   # v4.2 §6.4: the beam dies out in the water before it gets there
	hp -= dmg
	_flash = 0.15
	if brain != null:
		brain.threaten()   # v4.2 §6.3: the laser sends a hostile away
		state = brain.state
	elif species["aggressive"] or species["move"] == "patrol":
		state = "chase"
	if is_swimmer():
		_flee_t = 4.0
	if hp <= 0.0:
		state = "dead"
		_vanish()
		return true
	return false

## Water between the explorer's eye and a swimmer absorbs the laser beyond LASER_WATER_REACH m.
func laser_absorbed() -> bool:
	if hf == null or player == null:
		return false
	var cam = player.get("camera")
	var eye: Vector3 = cam.global_position if cam is Camera3D else player.global_position
	var wet := water_path(eye, aim_point(), hf.water_level)
	if wet <= LASER_WATER_REACH:
		return false
	if _absorb_note <= 0.0:
		_absorb_note = 6.0
		Events.notify("물이 레이저 빛을 흡수합니다 — %d m 안으로 다가가세요" % int(LASER_WATER_REACH))
	return true

## Length (m) of the straight path from a to b that runs below the water level wl.
static func water_path(a: Vector3, b: Vector3, wl: float) -> float:
	var da := wl - a.y
	var db := wl - b.y
	if da <= 0.0 and db <= 0.0:
		return 0.0
	if da >= 0.0 and db >= 0.0:
		return a.distance_to(b)
	var t := da / (da - db)   # where the segment crosses the surface
	var cross := a.lerp(b, t)
	return cross.distance_to(b) if db > 0.0 else a.distance_to(cross)

## v4.3: where a beam from a toward b dies out in water: the point after `reach` m of its path have
## run under the water level wl, or b when less of it is wet.
static func water_stop(a: Vector3, b: Vector3, wl: float, reach: float) -> Vector3:
	if water_path(a, b, wl) <= reach:
		return b
	var dir := (b - a).normalized()
	if a.y <= wl:   # starts under water
		return a + dir * reach
	var t := (wl - a.y) / (b.y - a.y)   # enters the water there
	return a.lerp(b, t) + dir * reach

func _vanish() -> void:
	if state == "captured":
		_dissolve()
		return
	var tw := create_tween()
	tw.tween_property(self, "scale", Vector3.ONE * 0.05, 0.4)
	tw.tween_callback(func(): visible = false; removed.emit(self))

## Captured (spec v3.2 §4.3): the body breaks into particles drawn into the capture device
## in front of the explorer's eye, while the model shrinks away.
func _dissolve() -> void:
	var sink := Callable()
	var cam = player.get("camera") if player != null else null
	if cam is Camera3D:
		sink = func() -> Vector3: return ExplorerTools.muzzle(cam) if is_instance_valid(cam) else global_position
	if get_parent() != null:
		ToolFX.dissolve(get_parent(), self, Color(species["color"]), sink)
	var tw := create_tween()
	tw.tween_property(self, "scale", Vector3.ONE * 0.05, 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(func(): visible = false; removed.emit(self))

func revive() -> void:
	hp = float(species["max_hp"])
	state = "idle"
	scan_progress = 0.0
	capture_progress = 0.0
	scale = Vector3.ONE
	position = home
	visible = true
	if brain != null:
		brain = Brain.new(brain.kind, brain.radius, brain.reach, brain.temper)

func _process(dt: float) -> void:
	if not visible:
		return
	_t += dt
	var dist_p := 9999.0
	if player:
		dist_p = global_position.distance_to(player.global_position)
		if dist_p > anim_range:
			_waited = 0.0
			return   # far away: skip animation (giants stay alive on the horizon)
		_size_name(dist_p)
		dt += _waited
		_beat += 1
		if dist_p > HALF_RATE_R * _big and dt < MAX_WAIT and _beat % (4 if dist_p > QUARTER_RATE_R * _big else 2) != 0:
			_waited = dt
			return
	_waited = 0.0
	_turn = 1.0 - pow(1.0 - TURN_60, dt * 60.0)   # (after the frames left out are in dt)
	_call_cd -= dt
	_absorb_note -= dt
	if _call_cd <= 0.0:
		_call_cd = randf_range(10.0, 26.0)
		if is_alive() and dist_p < (300.0 if is_giant() else 45.0):
			Audio.creature_call(species, aim_point())
	if brain != null and is_alive():
		_think(dt, dist_p)
	match species["move"]:
		"static":
			_model.rotation.z = sin(_t * 0.9 + _phase) * 0.04
			_model.scale.y = _model.scale.x * (1.0 + sin(_t * 1.7 + _phase) * 0.03)
		"water":
			position.y = hf.water_level + sin(_t * 1.1 + _phase) * 0.12   # the sea of now (a tide or a tsunami lifts it)
			rotation.y += dt * 0.08
		"fly":
			if brain != null and brain.state != "wander":
				_fly_hostile(dt, dist_p)
			else:
				var a := _t * 0.25 * speed_mult + _phase
				var target := home + Vector3(cos(a) * 14.0, 5.0 + sin(_t * 0.7 + _phase) * 1.5, sin(a) * 14.0)
				target.y = maxf(target.y, _fly_floor(target.x, target.z) + 1.5)   # it rises ahead of a slope
				_face(target - position)
				position = position.lerp(target, clampf(dt * 1.5, 0, 1))
				position.y = maxf(position.y, _fly_floor(position.x, position.z))
			_flap((2.2 if brain == null or brain.phase != "strike" else 0.6) * speed_mult)
		"ground", "patrol":
			_walk(dt, dist_p)
		"swim":
			_swim(dt, dist_p)
	_animate_parts(dt, dist_p)
	if brain != null:
		_pose_hostile(dt)
	for g in spits.duplicate():
		if not is_instance_valid(g) or g.done:
			spits.erase(g)
	if _flash > 0.0:
		_flash -= dt
		_model.visible = fmod(_flash, 0.06) > 0.03 or _flash <= 0.0

## v3 archetypes: watching heads, swinging giant legs, pulsing pods, giants' tremor.
func _animate_parts(dt: float, dist_p: float) -> void:
	if head and player and dist_p < 45.0 and not is_swimmer():
		var local := global_transform.affine_inverse() * player.global_position - head.position
		var want := atan2(local.x, local.z)
		if species.get("move", "") != "static":
			want = clampf(want, -HEAD_TURN_MAX, HEAD_TURN_MAX)   # animals: no owl-like spins; rooted plants may swivel
		head.rotation.y = lerp_angle(head.rotation.y, want, clampf(dt * 2.5, 0.0, 1.0))
	if not _legs.is_empty():
		var rate := 1.4
		if brain != null and brain.state in ["chase", "retreat"]:
			rate = 4.2   # running
		rate *= speed_mult
		for i in _legs.size():
			(_legs[i] as Node3D).rotation.x = sin(_t * rate + i * PI / 3.0) * 0.32
	if _pulse:
		_pulse.scale = Vector3.ONE * (1.0 + 0.09 * sin(_t * 2.2 + _phase))
	var R := float(species.get("tremor", 0.0))
	if R > 0.0 and player and dist_p < R and is_alive():
		var k := (1.0 - dist_p / R) * (0.4 + 0.6 * absf(sin(_t * 1.4)))
		player.shake = maxf(player.shake, 0.14 * k)
		if dist_p < radius + 3.0:
			GameState.apply_damage(dt * 2.0, 0.0, species["name"] + "의 발걸음")

func _walk(dt: float, dist_p: float) -> void:
	if brain != null:
		_walk_hostile(dt, dist_p)
		return
	# (hostile species walk with _walk_hostile: every attack is telegraphed, spec v4.2 §6.3;
	# a lasered patrol animal still follows the explorer here, but it never attacks)
	if state == "chase" and player:
		_target = player.global_position
		if leash > 0.0:
			var off := Vector3(_target.x - home.x, 0, _target.z - home.z)
			if off.length() > leash:
				_target = home + off.normalized() * leash
		if dist_p > 34.0:
			state = "wander"
	elif position.distance_to(_target) < 1.5 or state == "idle":
		_pick_wander_target()
	var to := _target - position
	to.y = 0.0
	var speed := (5.5 if state == "chase" else 1.6) * (1.0 if species["move"] == "patrol" else 0.6)
	if float(species.get("scale", 1.0)) >= 3.0:
		speed = 2.2
	_step_ground(to, speed * speed_mult, dt)

func _pick_wander_target() -> void:
	var r := 18.0 if species["move"] == "patrol" else 7.0
	if float(species.get("scale", 1.0)) >= 3.0:
		r = 140.0   # giants roam the plains
	if brain != null:
		r = minf(r, brain.territory * 0.6)
	if leash > 0.0:
		r = minf(r, leash)
	var a := randf() * TAU
	_target = home + Vector3(cos(a) * r, 0, sin(a) * r)
	state = "wander"

## One step over the ground toward `to` (horizontal); stops at water, rivers and the leash.
func _step_ground(to: Vector3, speed: float, dt: float, face_dir := Vector3.ZERO) -> void:
	if to.length() > 0.2 and speed > 0.0:
		var step := to.normalized() * speed * dt
		var nx := position.x + step.x
		var nz := position.z + step.z
		var ok := _walkable(nx, nz)
		if ok and leash > 0.0 and Vector2(nx - home.x, nz - home.z).length() > leash:
			ok = false
		if ok:
			position.x = nx
			position.z = nz
		else:
			_target = home
		_face(face_dir if face_dir != Vector3.ZERO else to)
	elif face_dir != Vector3.ZERO:
		_face(face_dir)
	position.y = hf.height_at(position.x, position.z)
	_model.position.y = _rest_y + absf(sin(_t * 7.0)) * 0.05 * (1.0 if speed > 0.0 else 0.0)

## Dry ground a walking animal may step on (not water, not a river).
func _walkable(x: float, z: float) -> bool:
	return hf.height_at(x, z) > water_level + 0.3 and hf.biome_at(x, z) != HeightField.BIOME_RIVER

# ------------------------------------------------------------------ v4.2 hostile behaviour
## Senses (the explorer, safety, the laser) and ticks the brain; acts on its one-frame events.
func _think(dt: float, dist_p: float) -> void:
	_think_t -= dt
	if _think_t <= 0.0:
		_think_t = 1.0 / THINK_HZ
		_check_safety()
		_run_blocked = _charge_blocked(dist_p)
		if _beam_threat():
			_threat = true
	var pp := player.global_position if player else global_position + Vector3(9999, 0, 0)
	var sense := {
		"d_player": dist_p,
		"d_home": Vector2(pp.x - home.x, pp.z - home.z).length(),
		"can_reach": _can_reach(),
		"safe": _safe,
		"no_attack": _no_attack,
		"hp_frac": hp / float(species["max_hp"]),
		"threat": _threat,
	}
	_threat = false
	brain.tick(dt, sense)
	state = brain.state
	if brain.warned:
		_cry()
		if player != null and player.has_method("first_experience"):
			player.first_experience("hostile", "territory")   # the first warning: the territory note and quiz
	if brain.windup_started:
		_cry(2.0)
	if brain.strike_started:
		_strike_begin(dist_p)

## The explorer is out of reach for this animal: land animals do not follow into deep water,
## swimmers only reach an explorer in the water, fliers not one under it.
func _can_reach() -> bool:
	if player == null:
		return false
	if is_swimmer():
		return explorer_in_water()
	if species["move"] == "fly":
		return not _explorer_head_under()   # v4.3: a diver is out of a flier's reach
	return player.get("swimming") != true and not _run_blocked

## v4.3: a charger's straight run to the explorer crosses water or a river before it would touch
## them (an explorer standing in the shallows): it cannot get there, so it leaves the explorer alone
## instead of winding up and charging at the shore again and again. Checked at THINK_HZ.
func _charge_blocked(dist_p: float) -> bool:
	if brain == null or brain.kind != "charge" or player == null or species["move"] == "fly" or is_swimmer():
		return false
	if dist_p > brain.territory * brain.leash + 10.0:
		return false   # far off: it does not matter
	var a := Vector2(position.x, position.z)
	var b := Vector2(player.global_position.x, player.global_position.z)
	var run := a.distance_to(b) - (radius + 1.1)   # the charge hits on touching (_strike_move)
	if run <= 0.0:
		return false
	var dir := (b - a).normalized()
	var n := int(run / 1.5) + 1
	for k in range(1, n + 1):
		var p := a + dir * run * k / n
		if not _walkable(p.x, p.y):
			return true
	return false

## The explorer's eye is under the sea or lake surface.
func _explorer_head_under() -> bool:
	if hf == null:
		return false
	var cam = player.get("camera")
	var eye: Vector3 = cam.global_position if cam is Camera3D else player.global_position + Vector3(0, 0.65, 0)
	return eye.y < hf.water_level and hf.height_at(eye.x, eye.z) < hf.water_level

## The explorer is in the sea (swimming, sunk or with the head under).
func explorer_in_water() -> bool:
	if player == null or hf == null:
		return false
	if player.get("swimming") == true or player.get("sinking") == true:
		return true
	var feet := player.global_position.y - 0.9
	return hf.water_level - feet > 0.6 and hf.height_at(player.global_position.x, player.global_position.z) < hf.water_level - 0.6

## Pod, cave mouth and respawn point on the surface (the explorer is safe: it backs off), inside a
## cave (it only postures; at the cave's respawn point it stays calm).
func _check_safety() -> void:
	_safe = false
	_no_attack = false
	if player == null:
		return
	var w := player.get_parent()
	var pp := player.global_position
	if player.get("in_cave") == true or (w != null and w.has_method("in_cave") and w.in_cave()):
		_no_attack = true
		_safe = _near_spawn(w, pp)
		return
	if w == null:
		return
	if w.get("ui_open") == true:   # a menu stops the explorer's controls and covers the threat marks: posture only
		_no_attack = true
		return
	if _near_spawn(w, pp):
		_safe = true
	if w.has_method("pod_position"):
		var pod: Vector3 = w.pod_position()
		if Vector2(pp.x - pod.x, pp.z - pod.z).length() < SAFE_POD_R:
			_safe = true
	if w.has_method("cave_position") and w.get("layout") is Dictionary and w.layout.get("cave", {}).has("entrance"):
		var cv: Vector3 = w.cave_position()
		if Vector2(pp.x - cv.x, pp.z - cv.z).length() < SAFE_CAVE_R:
			_safe = true

## v4.3: the explorer stands where the world (re)starts them (spawn_point): just woken up, never
## warned or attacked there.
func _near_spawn(w: Node, pp: Vector3) -> bool:
	if w == null or not w.has_method("spawn_point"):
		return false
	var sp: Vector3 = w.spawn_point()
	return Vector2(pp.x - sp.x, pp.z - sp.z).length() < SAFE_SPAWN_R

## A laser beam fired within 3 m of the animal (a warning shot) is a threat too. v4.3: only the beam
## as far as it gets (ExplorerTools.beam_end: it stops on the ground, a rock or a wall, and dies out
## LASER_WATER_REACH m into water).
func _beam_threat() -> bool:
	if player == null:
		return false
	var w := player.get_parent()
	var t = w.get("tools") if w != null else null
	if t == null or not t.has_method("firing") or not t.firing():
		return false
	var cam = player.get("camera")
	if not (cam is Camera3D):
		return false
	var o: Vector3 = cam.global_position
	var seg: Vector3 = t.beam_end() - o
	var to := aim_point() - o
	var along := to.dot(seg)
	if along <= 0.0 or seg.length_squared() < 1e-6:
		return false
	var k := minf(along / seg.length_squared(), 1.0)
	return (to - seg * k).length() < radius + 3.0

func _cry(louder := 0.0) -> void:
	if not is_inside_tree():
		return
	Audio.play_at(AudioRules.voice_for(species), aim_point(), -3.0 + louder)

func _damage_name() -> String:
	return {"bite": "의 공격", "charge": "의 돌진", "spit": "의 침", "dive": "의 급강하"}.get(brain.kind, "의 공격")

func _hurt_player(dmg: float, push: Vector3) -> void:
	GameState.apply_damage(dmg, 0.0, species["name"] + _damage_name(), true)
	Events.screen_flash.emit(Color(1, 0.2, 0.2), 0.35)
	if player != null and player.has_method("add_impulse") and push != Vector3.ZERO:
		player.add_impulse(push)

func _strike_begin(dist_p: float) -> void:
	var pp := player.global_position if player else global_position
	var dir := pp - global_position
	if species["move"] != "fly" and not is_swimmer():
		dir.y = 0.0
	_strike_dir = dir.normalized() if dir.length() > 0.01 else global_transform.basis.z
	_hit_done = false
	var dmg := _dmg()
	match brain.kind:
		"bite":
			if player != null and dist_p <= brain.reach + 0.3:
				_hit_done = true
				_hurt_player(dmg, _strike_dir * 3.0)
		"spit":
			if get_parent() == null or player == null:
				return
			var g := Spit.new()
			g.damage = dmg
			g.cause = species["name"] + _damage_name()
			g.player = player
			g.hf = hf
			get_parent().add_child(g)
			var from := aim_point() + _strike_dir * radius * 0.6 + Vector3(0, 0.2, 0)
			var grav := float(player.get("gravity")) if player.get("gravity") != null else 22.0
			g.launch(from, pp, grav, Color(species["color"]))
			spits.append(g)

## Strike movement shared by walkers, fliers and swimmers: the charge / dive / lunge along the
## strike direction, hitting once on contact.
func _strike_move(dt: float, speed: float) -> Vector3:
	var step := _strike_dir * speed * dt
	if not _hit_done and player != null and global_position.distance_to(player.global_position) < radius + 1.1:
		_hit_done = true
		_hurt_player(_dmg(), _strike_dir * 7.0 + Vector3.UP * 2.0)
		if brain.kind == "charge":
			brain.end_strike()
	return step

## One blow of its attack: the species' "dmg" (or the attack's v4.2 damage), scaled by the temper
## (v4.7 §H3; 1 for an untempered hostile).
func _dmg() -> float:
	return float(species.get("dmg", Brain.DAMAGE[brain.kind])) * brain.dmg_mult

func _chase_speed() -> float:
	return 5.5 * (1.0 if species["move"] == "patrol" else 0.75) * speed_mult * brain.speed_mult

func _walk_hostile(dt: float, dist_p: float) -> void:
	var pp := player.global_position if player else home
	var to_p := pp - position
	to_p.y = 0.0
	match brain.state:
		"wander", "idle":
			if position.distance_to(_target) < 1.5 or Vector2(_target.x - home.x, _target.z - home.z).length() > brain.territory:
				_pick_wander_target()
			var to := _target - position
			to.y = 0.0
			_step_ground(to, 1.6 * (1.0 if species["move"] == "patrol" else 0.6) * speed_mult, dt)
		"alert":
			_step_ground(Vector3.ZERO, 0.0, dt, to_p)
		"chase":
			match brain.phase:
				"":
					var target := pp
					if leash > 0.0:
						var off := Vector3(target.x - home.x, 0, target.z - home.z)
						if off.length() > leash:
							target = home + off.normalized() * leash
					var to := target - position
					to.y = 0.0
					var spd := _chase_speed()
					if brain.kind == "spit" and dist_p < Brain.SPIT_RANGE * 0.6:
						spd = 0.0   # a spitter keeps its distance
					elif brain.kind == "bite" and dist_p < brain.reach * 0.8:
						spd = 0.0
					_step_ground(to, spd, dt, to_p)
				"windup":
					_step_ground(Vector3.ZERO, 0.0, dt, to_p)
				"strike":
					if brain.kind == "charge":
						var st := _strike_move(dt, _chase_speed() * 2.6)
						_step_ground(st, st.length() / maxf(dt, 1e-4), dt)
					elif brain.kind == "bite":
						_step_ground(_strike_dir, 2.5, dt)
						if not _hit_done and player != null and dist_p <= brain.reach + 0.3:
							_hit_done = true
							_hurt_player(_dmg(), _strike_dir * 3.0)
					else:
						_step_ground(Vector3.ZERO, 0.0, dt, to_p)
				"recover":
					_step_ground(-to_p, 0.8, dt, to_p)
		"retreat":
			var away := position - pp
			away.y = 0.0
			if Vector2(position.x - home.x, position.z - home.z).length() > brain.territory * 1.5:
				away = home - position   # back to its ground, still away from the explorer
				away.y = 0.0
			_step_ground(away, _chase_speed() * 0.9, dt)

## The lowest a flier goes at (x, z): over the ground, and over the water's surface (v4.3: a dive
## never plunges into the sea after a swimmer).
func _fly_floor(x: float, z: float) -> float:
	return maxf(hf.height_at(x, z), hf.water_level) + 0.8

func _fly_hostile(dt: float, dist_p: float) -> void:
	var pp := player.global_position if player else home
	var hover := home + Vector3(0, float(species.get("hover", 5.0)), 0)
	match brain.state:
		"alert":
			_face(pp - position)
			position.y = lerpf(position.y, maxf(pp.y + 4.0, _fly_floor(position.x, position.z) + 2.2), clampf(dt, 0, 1))
		"chase":
			match brain.phase:
				"", "recover":
					var want := pp + Vector3(0, 4.5, 0) - (pp - position).normalized() * 3.0
					if brain.phase == "recover":
						want = position + Vector3(0, 3.0, 0) - _strike_dir * 2.0
					var to := want - position
					position += to.normalized() * minf(to.length(), 7.0 * speed_mult * dt)
					_face(pp - position)
				"windup":
					_face(pp - position)
				"strike":
					position += _strike_move(dt, 16.0 * speed_mult)
					if position.y < _fly_floor(position.x, position.z):
						position.y = _fly_floor(position.x, position.z)
						brain.end_strike()
		"retreat":
			var to := hover + Vector3(0, 10.0, 0) - position
			position += to.normalized() * minf(to.length(), 8.0 * speed_mult * dt)
			_face(to)
	position.y = maxf(position.y, _fly_floor(position.x, position.z))

## Warning poses: crouch and glow on alert, a stronger glow and the attack's own windup (head down
## for a charge, the throat sac swelling before a spit, the jaw dropping open before a bite).
func _pose_hostile(dt: float) -> void:
	var p: float = brain.telegraph()
	var alert: bool = brain.state == "alert" or brain.phase == "windup"
	var crouch := 0.0
	if alert:
		crouch = 0.12 + 0.1 * p
	_model.scale.y = lerpf(_model.scale.y, _model.scale.x * (1.0 - crouch), clampf(dt * 8.0, 0.0, 1.0))
	if head and brain.kind == "charge":
		head.rotation.x = lerpf(head.rotation.x, 0.35 * p, clampf(dt * 8.0, 0.0, 1.0))
	if _pulse and brain.kind == "spit":
		_pulse.scale = Vector3.ONE * (1.0 + 0.09 * sin(_t * 2.2) + 0.65 * p)
	if _jaw:
		var open := 0.0
		if brain.phase == "windup":
			open = 0.25 + 0.3 * p
		elif brain.phase == "strike":
			open = 0.55
		elif brain.state == "alert":
			open = 0.15 + 0.1 * sin(_t * 6.0)
		_jaw.rotation.x = lerpf(_jaw.rotation.x, open, clampf(dt * 10.0, 0.0, 1.0))
	if _warn_glow:
		var on: bool = alert or brain.phase == "strike"
		_warn_glow.visible = on
		if on:
			var pulse := 0.5 + 0.5 * sin(_t * (16.0 if brain.phase == "windup" else 6.0))
			var sz := (0.55 + 0.9 * p + 0.25 * pulse) * maxf(radius, 1.0)
			_warn_glow.scale = Vector3.ONE * sz
			(_warn_glow.material_override as StandardMaterial3D).albedo_color = Color(WARN_COLOR, 0.35 + 0.45 * pulse + 0.2 * p)

## An additive billboard glow at the head: the warning light (one per hostile animal; a sprite,
## not a mesh, so the creature's meshes stay the rim-lit model).
func _build_warn_glow(s: float) -> void:
	_warn_glow = Sprite3D.new()
	_warn_glow.name = "WarnGlow"
	_warn_glow.texture = _glow_texture()
	_warn_glow.pixel_size = 1.0 / 64.0   # 1 m across at scale 1
	_warn_glow.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_warn_glow.shaded = false
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.no_depth_test = false
	m.albedo_texture = _glow_texture()
	m.albedo_color = Color(WARN_COLOR, 0.6)
	_warn_glow.material_override = m
	_warn_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_warn_glow.visibility_range_end = 80.0
	var at := Vector3(0, 1.0 * s, 0.9 * s)
	if head:
		at = head.position * s + Vector3(0, 0.25 * s, 0.25 * s)
	elif is_swimmer():
		at = Vector3(0, 0.15 * s, 0.6 * s)
	_warn_glow.position = at
	_warn_glow.visible = false
	add_child(_warn_glow)

static var _glow_tex: GradientTexture2D = null

static func _glow_texture() -> GradientTexture2D:
	if _glow_tex == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		g.add_point(0.35, Color(1, 1, 1, 0.55))
		_glow_tex = GradientTexture2D.new()
		_glow_tex.gradient = g
		_glow_tex.fill = GradientTexture2D.FILL_RADIAL
		_glow_tex.fill_from = Vector2(0.5, 0.5)
		_glow_tex.fill_to = Vector2(1.0, 0.5)
		_glow_tex.width = 64
		_glow_tex.height = 64
	return _glow_tex

## HUD: 0 calm, 1 warning or chasing, 2 an attack is coming (windup / strike, or a glob in flight).
func threat_level() -> int:
	if brain == null or not is_alive():
		return 0
	if not spits.is_empty():
		return 2
	return brain.threat_level()

## HUD: how far the windup has gone (0..1), 1 while a glob flies.
func telegraph() -> float:
	if brain == null:
		return 0.0
	return 1.0 if not spits.is_empty() else brain.telegraph()

# ------------------------------------------------------------------ v4.2 swimmers
## The water band at (x, z): [lowest y, highest y] a swimmer may be at, or [] where the water is
## too shallow (or a river): always at least SWIM_MIN_DEPTH under the surface and SEABED_CLEAR
## over the bottom, never deeper than SWIM_MAX_DEPTH.
static func water_band(field, x: float, z: float, wl: float) -> Array:
	var bed: float = field.height_at(x, z)
	var hi := wl - SWIM_MIN_DEPTH
	var lo := maxf(bed + SEABED_CLEAR, wl - SWIM_MAX_DEPTH)
	if lo > hi or field.biome_at(x, z) == HeightField.BIOME_RIVER:
		return []
	return [lo, hi]

## The species' own depth band at (x, z), inside water_band.
func _depth_band(x: float, z: float) -> Array:
	var wl: float = hf.water_level
	var b := water_band(hf, x, z, wl)
	if b.is_empty():
		return b
	var d: Array = species.get("depth", [SWIM_MIN_DEPTH, SWIM_MAX_DEPTH])
	var lo := maxf(b[0], wl - float(d[1]))
	var hi := minf(b[1], wl - float(d[0]))
	if lo > hi:
		return [b[0], b[1]]   # too shallow for its liking here: any water will do
	return [lo, hi]

func _swim(dt: float, dist_p: float) -> void:
	if species.get("swim", "solo") == "bottom":
		_garden(dt, dist_p)
		return
	var near := player != null and dist_p < SWIM_SENSE and explorer_in_water()
	var temper: String = species.get("temper", "shy")
	var pp := player.global_position if player else home
	var speed: float = float(SWIM_SPEED.get(species.get("swim", "solo"), 1.4)) * float(species.get("scale", 1.0)) * speed_mult
	_flee_t = maxf(0.0, _flee_t - dt)
	var target := _target
	if brain != null and brain.state != "wander":
		match brain.state:
			"alert":
				target = position + (pp - position) * 0.05
				speed *= 0.3
			"chase":
				match brain.phase:
					"", "recover":
						target = pp if brain.phase == "" else position - (pp - position).normalized() * 3.0
						speed *= 2.2
					"windup":
						target = position
						speed = 0.2
					"strike":
						var st := _strike_move(dt, speed * 6.0)
						target = position + st.normalized() * 2.0
						speed = st.length() / maxf(dt, 1e-4)
						_vel = _strike_dir * speed   # the lunge is instant, not eased in
			"retreat":
				target = position + (position - pp).normalized() * 10.0
				speed *= 2.0
	elif near and (temper == "shy" or _flee_t > 0.0):
		target = position + (position - pp).normalized() * 10.0
		speed *= 2.4
	elif near and temper == "curious":
		var side := Vector3(cos(_t * 0.4 + _phase), 0.0, sin(_t * 0.4 + _phase)) * 3.5
		target = pp + side
		speed *= 1.2
	elif position.distance_to(_target) < 1.5 or _t < dt * 1.5:
		_pick_swim_target()
		target = _target
	if _flee_t > 0.0 and brain == null:
		target = position + (position - pp).normalized() * 10.0
		speed = maxf(speed, 3.0)
	_swim_step(target, speed, dt)
	_animate_swim(dt, speed)

func _pick_swim_target() -> void:
	var roam := 22.0 * float(species.get("scale", 1.0))
	if brain != null:
		roam = minf(roam, brain.territory * 0.6)
	for i in 8:
		var a := randf() * TAU
		var r := sqrt(randf()) * roam
		var x := home.x + cos(a) * r
		var z := home.z + sin(a) * r
		var band := _depth_band(x, z)
		if not band.is_empty():
			_target = Vector3(x, randf_range(band[0], band[1]), z)
			return
	_target = home

## Steer toward `target` at `speed`, then keep inside the water: a step over water too shallow is
## refused (the swimmer turns for home), and the height is held inside the water band.
func _swim_step(target: Vector3, speed: float, dt: float) -> void:
	var want := target - position
	var desired := want.normalized() * speed if want.length() > 0.05 else Vector3.ZERO
	_vel = _vel.lerp(desired, clampf(dt * 1.8, 0.0, 1.0))
	var np := position + _vel * dt
	var band := water_band(hf, np.x, np.z, hf.water_level)
	if band.is_empty():
		np.x = position.x
		np.z = position.z
		var back := home - position
		back.y = 0.0
		_vel = back.normalized() * maxf(0.5, speed * 0.5)
		_target = home
		band = water_band(hf, np.x, np.z, hf.water_level)
	if not band.is_empty():
		np.y = clampf(np.y, band[0], band[1])
	else:   # the water fell away under it (a receding sea): sink to the deepest point allowed
		np.y = minf(np.y, hf.water_level - SWIM_MIN_DEPTH)
	position = np
	if Vector2(_vel.x, _vel.z).length() > 0.05:
		rotation.y = lerp_angle(rotation.y, atan2(_vel.x, _vel.z), clampf(dt * 3.0, 0.0, 1.0))
	var pitch := -atan2(_vel.y, maxf(Vector2(_vel.x, _vel.z).length(), 0.2)) * 0.7
	_model.rotation.x = lerpf(_model.rotation.x, clampf(pitch, -0.5, 0.5), clampf(dt * 3.0, 0.0, 1.0))

## Tail beats, the eel's travelling wave, slow ray wing strokes and the drifter's pulse.
func _animate_swim(dt: float, speed: float) -> void:
	var k := clampf(0.6 + speed * 0.5, 0.6, 4.0)
	if _tail:
		_tail.rotation.y = sin(_t * 5.0 * k + _phase) * 0.45
	for i in _segs.size():
		var seg: Node3D = _segs[i]
		var ph := _t * 3.2 * k - float(i + 1) * 1.1 + _phase
		var amp := 0.06 * float(i + 1)
		seg.position = _seg_rest[i] + Vector3(sin(ph) * amp, 0.0, 0.0)
		seg.rotation.y = cos(ph) * 0.25 * (0.5 + 0.25 * i)
	if _wing_l or _wing_r:
		var a := sin(_t * 1.6 * k + _phase) * 0.35
		for w in [_wing_l, _far_wing_l]:
			if w:
				w.rotation.z = a
		for w in [_wing_r, _far_wing_r]:
			if w:
				w.rotation.z = -a
	if _jaw and brain == null:
		_jaw.rotation.x = 0.06 + 0.04 * sin(_t * 1.3 + _phase)

## Seabed gardens stay on the bottom, sway in the current and pull in their fans when a swimmer
## comes close (the shy ones).
func _garden(dt: float, dist_p: float) -> void:
	var bed: float = hf.height_at(home.x, home.z)
	position = Vector3(home.x, bed, home.z)
	_model.rotation.z = sin(_t * 0.7 + _phase) * 0.06
	_model.rotation.x = cos(_t * 0.55 + _phase) * 0.04
	var shy: bool = player != null and dist_p < 4.0 and explorer_in_water() and species.get("temper", "shy") == "shy"
	var s := float(species.get("scale", 1.0))
	var want := s * (0.62 if shy else 1.0)
	_model.scale = _model.scale.lerp(Vector3.ONE * want, clampf(dt * (6.0 if shy else 1.2), 0.0, 1.0))

## Turns toward `dir`: TURN_60 of the way per 1/60 s, whatever the frame rate.
func _face(dir: Vector3) -> void:
	if Vector2(dir.x, dir.z).length() < 0.01:
		return
	# models look along local +Z (see tools/blender/gen_creatures.py)
	rotation.y = lerp_angle(rotation.y, atan2(dir.x, dir.z), _turn)

func _flap(speed: float) -> void:
	var a := sin(_t * speed * 3.0) * 0.5
	for w in [_wing_l, _far_wing_l]:
		if w:
			w.rotation.z = a
	for w in [_wing_r, _far_wing_r]:
		if w:
			w.rotation.z = -a
