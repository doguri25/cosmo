class_name HorrorCreature
extends Creature
## v4.4 animal-form cosmic horrors (spec v4.4 §2). A species with "horror" reads as an animal and then
## behaves wrongly, on top of the Creature it is (a ground walker; hostile ones keep the v4.2
## HostileBrain and every one of its rules — the warning, a windup of 0.6 s or more with a cry, the
## retreat from the laser / pod / cave mouth / respawn point, the HUD marks, no attack in menus):
##   gaze    the head turns on its own, much further than a neck allows (GAZE_TURN), slowly, to keep
##           watching the explorer; it stops grazing to stare inside STARE_R and walks off inside FLEE_R
##           with its head still turned back. The antler eyes (materials "GlowEye*") blink slowly —
##           every one of the species at the same moment (one shared material, one clock).
##   unison  the herd (the species on this map) moves as one body: one plan for all of it from one clock
##           (walk a heading, then stand and turn every head the same way), legs in step, the lights in
##           their chests beating together. Members gather in a formation round the first one.
##   stalk   (hostile) freezes while the explorer looks at it (WATCH_DEG cone, WATCH_R): no step, no
##           twitch, no windup (one already started is called off). With the explorer's back turned it
##           creeps closer (CREEP_SPEED, slower than walking) with its knees clicking (a sound cue);
##           its bite has the full windup with a cry, the clicks and the HUD warning.
##   split   (hostile) the face opens down the middle (Face_L / Face_R, hinged, reparented to the Head):
##           a crack of light while it warns, wide open through the windup (a splitting sound as it
##           starts), shut again after.
##   mimic   copies the explorer's footsteps: one stride a beat later (ECHO_DELAY) for each of theirs,
##           with the explorer's own footstep sound played from where it stands, keeping FOLLOW_D m off
##           (following, or backing away, in their rhythm). It stands perfectly still otherwise and
##           never calls.
## "look": "ultra_black" (with any behaviour): the Skin materials swallow the light — near black, fully
## rough, no specular, no rim pass. Only uniform values change, so the shader is the one the plain
## materials use (nothing new for the warm-up).
## cues: the behaviour's sound cues, in order (tests).

const GAZE_TURN := deg_to_rad(170.0)   # an animal's head stops at Creature.HEAD_TURN_MAX (70°)
const GAZE_RATE := 1.6                 # rad/s: the head comes round slowly
const GAZE_SWAP := deg_to_rad(140.0)   # v4.5: behind, the head changes shoulder only once the explorer is this far round
const GAZE_R := 45.0
const STARE_R := 24.0
const FLEE_R := 8.0
const BLINK_EVERY := 6.5               # s between blinks, the same for the whole species
const BLINK_LEN := 1.1                 # closing 0.4 s, shut 0.2 s, opening 0.5 s
const EYE_GLOW := 2.2                  # the antler eyes shine brighter than other glow parts
const WATCH_R := 60.0
const WATCH_DEG := 32.0                # the explorer's view within this angle of the animal = watched
const CREEP_SPEED := 2.4               # m/s (the explorer walks 7)
const CLICK_EVERY := 0.9               # m crept per knee click
const FACE_SWING := 0.45               # rad each face half swings out when wide open (yaw)
const FACE_ROLL := 0.45                # ... rolls out about the snout axis, jaw edge outward and up
const FACE_LIFT := 0.25                # ... and tips its snout up, peeling back from the brow hinge
const INNER_PUSH := 0.11               # m the inner face pushes forward through the opened seam
const GAZE_TILT := 0.45                # rad the skull tilts, owl-like, when turned far round
const HERD_SEG := 7.0                  # s per herd plan: walk WALK_FOR s, then stand
const HERD_WALK_FOR := 4.5
const HERD_SPEED := 1.25
const HERD_GAP := 3.6                  # m between members in the formation
const ECHO_DELAY := 0.22               # s after the explorer's footstep
const STRIDE_TIME := 0.3
const STRIDE_MAX := 3.0
const FOLLOW_D := 12.0
const FOLLOW_SENSE := 40.0
const FOLLOW_LEASH := 110.0
const ULTRA_BLACK := Color(0.012, 0.012, 0.014)

static var clock_override := -1.0      # tests drive the shared clock
static var _herds := {}                # "<parent id>|<species id>" -> {members, seg, dir, walk}
static var _black := {}                # Skin material -> its ultra-black copy
static var _dressed := {}              # [material, colour or boost] -> its copy (hides, brighter glow)
static var _eyes_now := {}             # species id -> how open its eyes were last set (gaze)

var horror := ""
var cues: Array = []
var echo_steps := 0
var _watched := false
var _safety_no_attack := false
var _frozen := false
var _gaze_yaw := 0.0
var _blink_mats: Array = []
var _creep := 0.0
var _face_l: Node3D = null
var _face_r: Node3D = null
var _inner: Node3D = null
var _inner_rest := Vector3.ZERO
var _open := 0.0
var _herd_key := ""
var _heard := 0
var _echoes: Array = []                # times (_t) of the strides still to take
var _stride_from := Vector3.ZERO
var _stride_to := Vector3.ZERO
var _stride_t := -1.0

static var _frame := -1
static var _frame_t := 0.0

## The shared clock (s): wall time read once per frame (every member of a herd sees the same moment),
## or the tests' clock.
static func now() -> float:
	if clock_override >= 0.0:
		return clock_override
	var f := Engine.get_process_frames()
	if f != _frame:
		_frame = f
		_frame_t = Time.get_ticks_msec() / 1000.0
	return _frame_t

func setup(sp: Dictionary, pos: Vector3, field, wl: float, phase: float) -> void:
	super.setup(sp, pos, field, wl, phase)
	horror = String(sp.get("horror", ""))
	if sp.get("look", "") == "ultra_black":
		_ultra_black()
	elif sp.has("hide"):
		_dress(Color(sp["hide"]))
	if float(sp.get("glow_boost", 1.0)) != 1.0:
		_boost_glow(float(sp["glow_boost"]))
	match horror:
		"gaze":
			_blink_mats = _materials_named("GlowEye")
		"split":
			_face_l = _hinge("Face_L")
			_face_r = _hinge("Face_R")
			_inner = _hinge("Inner")
			if _inner:
				_inner_rest = _inner.position
		"unison":
			_join_herd()
		"mimic":
			_call_cd = INF   # silent but for the footsteps it copies
			_heard = Audio.footsteps

## The explorer is looking at it: within WATCH_R and WATCH_DEG of the view direction.
func watched() -> bool:
	return _watched

## How far the face has opened (0 shut .. 1 wide).
func face_open() -> float:
	return _open

func herd_members() -> Array:
	return _herds[_herd_key]["members"] if _herds.has(_herd_key) else [self]

func _process(dt: float) -> void:
	if not visible:
		return
	if horror == "stalk" and brain != null:
		_watched = _sees_me()
		_no_attack = _safety_no_attack or _watched
	if horror == "gaze" and not _blink_mats.is_empty():
		_blink()
	super._process(dt)

# ------------------------------------------------------------------ senses
func _sees_me() -> bool:
	if player == null or not is_alive() or global_position.distance_squared_to(player.global_position) > WATCH_R * WATCH_R:
		return false
	var cam = player.get("camera")
	var eye: Vector3 = cam.global_position if cam is Camera3D else player.global_position
	var to := aim_point() - eye
	var d := to.length()
	if d > WATCH_R or d < 0.01:
		return false
	var fwd: Vector3 = -(cam.global_transform.basis.z if cam is Camera3D else player.global_transform.basis.z)
	return fwd.normalized().dot(to / d) > cos(deg_to_rad(WATCH_DEG))

func _check_safety() -> void:
	super._check_safety()
	_safety_no_attack = _no_attack
	if horror == "stalk" and _watched:
		_no_attack = true

func _think(dt: float, dist_p: float) -> void:
	super._think(dt, dist_p)
	if brain.windup_started:
		match horror:
			"stalk":
				_cue("click", 3.0)   # the knees chatter as it gathers itself
			"split":
				_cue("split", 1.0)

func _cue(name: String, db: float = 0.0) -> void:
	cues.append(name)
	if cues.size() > 64:
		cues.pop_front()
	if not is_inside_tree():
		return
	match name:
		"click":
			Audio.play_at("creature_click", aim_point(), -6.0 + db)
		"split":
			Audio.play_at("creature_split", aim_point(), -4.0 + db)
		"step":
			Audio.play_at("step_" + Audio.last_footstep, global_position, -6.0 + db, 45.0)

# ------------------------------------------------------------------ movement
func _walk(dt: float, dist_p: float) -> void:
	match horror:
		"unison":
			_herd_walk(dt)
		"mimic":
			_mimic_walk(dt, dist_p)
		"gaze":
			if player != null and dist_p < FLEE_R:
				var away := global_position - player.global_position
				away.y = 0.0
				_step_ground(away, 1.4, dt)
			elif player != null and dist_p < STARE_R:
				_step_ground(Vector3.ZERO, 0.0, dt)   # it stops grazing and stares
			else:
				super._walk(dt, dist_p)
		_:
			super._walk(dt, dist_p)

func _walk_hostile(dt: float, dist_p: float) -> void:
	var was := global_position
	_frozen = horror == "stalk" and _watched and brain.state != "retreat" and brain.phase in ["", "windup"]
	if _frozen:
		return   # not a step, not a turn of the head
	super._walk_hostile(dt, dist_p)
	if horror == "stalk" and brain.state == "chase" and brain.phase == "":
		_creep += Vector2(global_position.x - was.x, global_position.z - was.z).length()
		if _creep >= CLICK_EVERY:
			_creep = 0.0
			_cue("click")

func _chase_speed() -> float:
	if horror == "stalk" and brain != null and brain.state == "chase":
		return CREEP_SPEED * brain.speed_mult   # v4.7 §H3: slower on a gentler map
	return super._chase_speed()

# ------------------------------------------------------------------ poses
func _animate_parts(dt: float, dist_p: float) -> void:
	if _frozen:
		return   # the stalker, watched: legs and head stay exactly as they were
	super._animate_parts(dt, dist_p)
	match horror:
		"gaze":
			_gaze_head(dt, dist_p)
			if player != null and dist_p < STARE_R and dist_p >= FLEE_R:
				for l in _legs:   # standing: the legs settle
					(l as Node3D).rotation.x = lerpf((l as Node3D).rotation.x, 0.0, clampf(dt * 6.0, 0.0, 1.0))
		"unison":
			_herd_pose(dt)
		"mimic":
			_mimic_pose(dt, dist_p)

func _gaze_head(dt: float, dist_p: float) -> void:
	if head == null:
		return
	var want := 0.0
	if player != null and dist_p < GAZE_R:
		var local := global_transform.affine_inverse() * player.global_position - head.position
		var a := atan2(local.x, local.z)
		# v4.5: past GAZE_SWAP on the far side (the wedge behind the deer) the head waits over the
		# shoulder it is on; it crosses only when the explorer is well round, not on a step across.
		if absf(_gaze_yaw) > deg_to_rad(90.0) and signf(a) != signf(_gaze_yaw) and absf(a) > GAZE_SWAP:
			a = signf(_gaze_yaw) * GAZE_TURN
		want = clampf(a, -GAZE_TURN, GAZE_TURN)
	_gaze_yaw = move_toward(_gaze_yaw, want, GAZE_RATE * dt)
	pose_gaze(rad_to_deg(_gaze_yaw))

## The skull turned yaw degrees, tilting over as it passes what a neck allows (also the screenshot tool).
func pose_gaze(deg: float) -> void:
	if head == null:
		return
	var yaw := deg_to_rad(deg)
	head.rotation.y = yaw
	head.rotation.z = -signf(yaw) * GAZE_TILT * smoothstep(deg_to_rad(80.0), deg_to_rad(150.0), absf(yaw))

func _pose_hostile(dt: float) -> void:
	super._pose_hostile(dt)
	if horror != "split" or _face_l == null:
		return
	var want := 0.0
	if brain.state == "alert":
		want = 0.12 + 0.04 * sin(_t * 7.0)   # a crack of light
	elif brain.state == "chase":
		match brain.phase:
			"windup":
				want = 0.35 + 0.65 * brain.telegraph()
			"strike":
				want = 1.0
			"recover":
				want = 0.3
			_:
				want = 0.06
	var rate := 9.0 if want > _open else 3.0
	pose_open(move_toward(_open, want, rate * dt))

## The face at openness o (0 shut .. 1 wide; also the screenshot tool): each half, hinged at the top of
## the brow, parts like a jaw (swings out, rolls its jaw edge outward and up, lifts its snout) and the
## inner face pushes forward into the gap.
func pose_open(o: float) -> void:
	_open = o
	if _face_l == null or _face_r == null:
		return
	_face_l.basis = Basis.from_euler(Vector3(-FACE_LIFT * o, FACE_SWING * o, FACE_ROLL * o))
	_face_r.basis = Basis.from_euler(Vector3(-FACE_LIFT * o, -FACE_SWING * o, -FACE_ROLL * o))
	if _inner:
		_inner.position = _inner_rest + Vector3(0.0, 0.0, INNER_PUSH * o)

## A face half moved from the model root to the Head (it turns with it), keeping its place.
func _hinge(nm: String) -> Node3D:
	var f := _model.find_child(nm, true, false) as Node3D
	if f == null or head == null or f.get_parent() == head:
		return f
	var xf := head.transform.affine_inverse() * f.transform
	f.get_parent().remove_child(f)
	head.add_child(f)
	f.transform = xf
	return f

# ------------------------------------------------------------------ gaze: the blink
## Surface materials whose model material is named prefix* (near and far model).
func _materials_named(prefix: String) -> Array:
	var out := []
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var base: Material = mi.mesh.surface_get_material(s)
			var m := mi.get_surface_override_material(s) as StandardMaterial3D
			if base and base.resource_name.begins_with(prefix) and m and not out.has(m):
				if not m.has_meta("horror_energy"):
					m.set_meta("horror_energy", m.emission_energy_multiplier * EYE_GLOW)
					m.set_meta("horror_albedo", m.albedo_color)
				out.append(m)
	return out

## How open the eyes are (1 open, 0 shut) at time t.
static func eye_open(t: float) -> float:
	var ph := fposmod(t, BLINK_EVERY)
	if ph >= BLINK_LEN:
		return 1.0
	if ph < 0.4:
		return 1.0 - smoothstep(0.0, 0.4, ph)
	if ph < 0.6:
		return 0.0
	return smoothstep(0.6, BLINK_LEN, ph)

func _blink() -> void:
	var o := eye_open(now())
	if _eyes_now.get(species["id"], -1.0) == o:
		return   # the species shares its materials: set once per change (the eyes are open most of the time)
	_eyes_now[species["id"]] = o
	for m in _blink_mats:
		var mat := m as StandardMaterial3D
		mat.emission_energy_multiplier = float(mat.get_meta("horror_energy")) * o
		var a: Color = mat.get_meta("horror_albedo")
		mat.albedo_color = Color(a.r * (0.12 + 0.88 * o), a.g * (0.12 + 0.88 * o), a.b * (0.12 + 0.88 * o), a.a)

# ------------------------------------------------------------------ hides and glow (H2)
## Skin* materials in the species' hide colour instead of a tint of its glow colour: bone, ash,
## bruise violet. A copy per material and colour; only uniform values change (same shader).
func _dress(hide: Color) -> void:
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var base: Material = mi.mesh.surface_get_material(s)
			var m := mi.get_surface_override_material(s) as StandardMaterial3D
			if base == null or m == null or not base.resource_name.begins_with("Skin"):
				continue
			var key := [m, hide]
			if not _dressed.has(key):
				var d := m.duplicate() as StandardMaterial3D
				d.albedo_color = Color(hide, m.albedo_color.a)
				_dressed[key] = d
			mi.set_surface_override_material(s, _dressed[key])

## Glow* materials (but the blinking eyes) burn k times brighter (the herd's chest light).
func _boost_glow(k: float) -> void:
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var base: Material = mi.mesh.surface_get_material(s)
			var m := mi.get_surface_override_material(s) as StandardMaterial3D
			if base == null or m == null or not base.resource_name.begins_with("Glow") or base.resource_name.begins_with("GlowEye"):
				continue
			var key := [m, k]
			if not _dressed.has(key):
				var d := m.duplicate() as StandardMaterial3D
				d.emission_energy_multiplier = m.emission_energy_multiplier * k
				_dressed[key] = d
			mi.set_surface_override_material(s, _dressed[key])

# ------------------------------------------------------------------ ultra black
func _ultra_black() -> void:
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var base: Material = mi.mesh.surface_get_material(s)
			var m := mi.get_surface_override_material(s) as StandardMaterial3D
			if base == null or m == null or not base.resource_name.begins_with("Skin"):
				continue
			if not _black.has(m):
				var b := m.duplicate() as StandardMaterial3D
				b.albedo_color = Color(ULTRA_BLACK, m.albedo_color.a)
				b.roughness = 1.0
				b.metallic_specular = 0.0
				b.next_pass = null   # no rim light round the silhouette
				_black[m] = b
			mi.set_surface_override_material(s, _black[m])

# ------------------------------------------------------------------ unison: one body
func _join_herd() -> void:
	var parent := get_parent()
	_herd_key = "%d|%s" % [parent.get_instance_id() if parent else 0, species["id"]]
	if not _herds.has(_herd_key):
		_herds[_herd_key] = {"members": [], "seg": -1, "dir": Vector3.ZERO, "walk": false}
	var h: Dictionary = _herds[_herd_key]
	h["members"] = h["members"].filter(func(m): return is_instance_valid(m) and not m.is_queued_for_deletion())   # a map being replaced
	var k: int = h["members"].size()
	h["members"].append(self)
	tree_exiting.connect(_leave_herd)
	if k == 0:
		return
	var anchor: Creature = h["members"][0]
	var row := (k + 1) / 2
	var side := 1.0 if k % 2 == 1 else -1.0
	var slot := anchor.home + Vector3(side * HERD_GAP * (0.6 + 0.4 * (row % 2)), 0.0, -HERD_GAP * 0.9 * row)
	if _walkable(slot.x, slot.z) and not _near_landing(slot):
		slot.y = hf.height_at(slot.x, slot.z)
		home = slot
		position = slot
		_target = slot

func _leave_herd() -> void:
	if _herds.has(_herd_key):
		var h: Dictionary = _herds[_herd_key]
		h["members"].erase(self)
		if h["members"].is_empty():
			_herds.erase(_herd_key)

## The landing's safe ring (CreatureSpawner keeps animals 30 m off it).
func _near_landing(p: Vector3) -> bool:
	var L = get_parent().get("layout") if get_parent() else null
	if not (L is Dictionary) or not L.has("landing"):
		return false
	return Vector2(p.x, p.z).distance_to(Layout.v2(L["landing"])) < 30.0

## The herd's plan for this segment of the shared clock: a heading every member can walk for
## HERD_WALK_FOR s (checked for every member), or none (it stands).
func _herd_plan() -> Dictionary:
	var h: Dictionary = _herds[_herd_key]
	var seg := int(floor(now() / HERD_SEG))
	if h["seg"] == seg:
		return h
	h["seg"] = seg
	var members: Array = h["members"]
	var centre := Vector3.ZERO
	for m in members:
		centre += (m as Node3D).position
	centre /= maxf(1.0, members.size())
	var anchor: Creature = members[0]
	var a0 := fposmod(seg * 2.39996 + float(hash(species["id"]) % 1000) * 0.01, TAU)
	var reach := 8.0 + 8.0 * fposmod(seg * 0.618, 1.0)
	var goal := anchor.home + Vector3(cos(a0), 0.0, sin(a0)) * reach
	var dir := goal - centre
	dir.y = 0.0
	h["walk"] = false
	if dir.length() < 1.0:
		return h
	dir = dir.normalized()
	var run := HERD_SPEED * HERD_WALK_FOR
	for turn in [0.0, 0.6, -0.6, 1.2, -1.2, PI]:
		var d := dir.rotated(Vector3.UP, turn)
		var ok := true
		for m in members:
			for k in range(1, 5):
				var p: Vector3 = (m as Node3D).position + d * run * k / 4.0
				if not (m as Creature)._walkable(p.x, p.z):
					ok = false
		if ok:
			h["dir"] = d
			h["walk"] = true
			break
	return h

func _herd_walk(dt: float) -> void:
	var h := _herd_plan()
	var ph := fposmod(now(), HERD_SEG)
	var spd := 0.0
	if h["walk"] and ph < HERD_WALK_FOR:
		spd = HERD_SPEED * smoothstep(0.0, 0.5, ph) * (1.0 - smoothstep(HERD_WALK_FOR - 0.5, HERD_WALK_FOR, ph))
	var d: Vector3 = h["dir"]
	if spd > 0.0:
		var step := d * spd * dt
		position.x += step.x   # the plan was checked for every member: all of them take the same step
		position.z += step.z
		_face(d)
	position.y = hf.height_at(position.x, position.z)
	_model.position.y = _rest_y

func _herd_pose(dt: float) -> void:
	var t := now()
	var h: Dictionary = _herds.get(_herd_key, {})
	var ph := fposmod(t, HERD_SEG)
	var walking: bool = h.get("walk", false) and ph < HERD_WALK_FOR
	for i in _legs.size():
		(_legs[i] as Node3D).rotation.x = sin(t * 4.2 + (PI if i % 3 == 0 else 0.0)) * 0.32 if walking else 0.0
	if head:
		var want := 0.0
		if not walking and player != null:
			var centre := Vector3.ZERO
			var members: Array = h.get("members", [self])
			for m in members:
				centre += (m as Node3D).global_position
			centre /= maxf(1.0, members.size())
			var to := player.global_position - centre
			if Vector2(to.x, to.z).length() < GAZE_R:
				want = clampf(wrapf(atan2(to.x, to.z) - rotation.y, -PI, PI), -Creature.HEAD_TURN_MAX, Creature.HEAD_TURN_MAX)
		var k := smoothstep(HERD_WALK_FOR, HERD_WALK_FOR + 0.6, ph) * (1.0 - smoothstep(HERD_SEG - 0.6, HERD_SEG, ph))
		head.rotation.y = want * k if not walking else 0.0
	if _pulse:
		_pulse.scale = Vector3.ONE * (1.0 + 0.12 * sin(t * 1.8))

# ------------------------------------------------------------------ mimic: the footsteps
func _mimic_walk(dt: float, dist_p: float) -> void:
	var heard: int = Audio.footsteps
	if heard > _heard and player != null and dist_p < FOLLOW_SENSE and player.get("swimming") != true:
		for i in mini(heard - _heard, 2):
			_echoes.append(_t + ECHO_DELAY + 0.06 * i)
	_heard = heard
	if not _echoes.is_empty() and _t >= _echoes[0]:
		_echoes.pop_front()
		_echo_step()
	if _stride_t >= 0.0:
		_stride_t += dt
		var u := clampf(_stride_t / STRIDE_TIME, 0.0, 1.0)
		var p := _stride_from.lerp(_stride_to, u)
		position.x = p.x
		position.z = p.z
		if u >= 1.0:
			_stride_t = -1.0
	position.y = hf.height_at(position.x, position.z)
	if player != null and dist_p < FOLLOW_SENSE:
		_face(player.global_position - global_position)   # it faces the explorer, even walking backwards

## One stride toward FOLLOW_D m from the explorer (closer: away from them), drifting round behind
## them, and the explorer's own footstep sound from here.
func _echo_step() -> void:
	echo_steps += 1
	_cue("step")
	if player == null:
		return
	var me := Vector2(position.x, position.z)
	var them := Vector2(player.global_position.x, player.global_position.z)
	var bearing := (me - them).normalized() if me.distance_to(them) > 0.1 else Vector2(1, 0)
	var back := Vector2(sin(player.rotation.y), cos(player.rotation.y))   # behind the explorer (they look along -Z)
	bearing = bearing.lerp(back, 0.15).normalized()
	var goal := them + bearing * FOLLOW_D
	if goal.distance_to(Vector2(home.x, home.z)) > FOLLOW_LEASH:
		return   # too far from its ruins: it copies the step where it stands
	var step := goal - me
	if step.length() > STRIDE_MAX:
		step = step.normalized() * STRIDE_MAX
	var to := me + step
	if not _walkable(to.x, to.y):
		return
	_stride_from = position
	_stride_to = Vector3(to.x, 0.0, to.y)
	_stride_t = 0.0

func _mimic_pose(dt: float, dist_p: float) -> void:
	for i in _legs.size():
		var a := 0.0
		if _stride_t >= 0.0 and i == echo_steps % 2:
			a = sin(PI * clampf(_stride_t / STRIDE_TIME, 0.0, 1.0)) * 0.5
		(_legs[i] as Node3D).rotation.x = a
	if head:
		var tilt := 0.35 if player != null and dist_p < FOLLOW_SENSE else 0.0   # the head cocked to listen
		head.rotation.z = lerpf(head.rotation.z, tilt, clampf(dt * 3.0, 0.0, 1.0))
