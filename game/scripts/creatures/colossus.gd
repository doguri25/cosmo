class_name Colossus
extends Creature
## v4 §5: cosmic-horror colossi, each 100x the 1.75 m explorer or more (species "colossal").
##   horizon_strider  walks a loop near the map edge at about 300 m a minute on six needle legs
##                    (two tripods, two-bone IK, feet planted on the terrain). Every footfall is a
##                    small quake: world.quake_at(pos, magnitude) when the world provides it (the
##                    v4 disaster system), otherwise a camera shake; a low drone near it.
##   tide_chorister   rises out of the sea at set times (SONG_PERIOD) and sings; signal sang(pos).
##   eye_cluster      drifts under the clouds; its eyes follow the explorer, looking at it glitches
##                    the HUD, and it casts a shadow on the ground.
## Rendering: a near and a far model (2-step LOD; 'low' quality loads only the far one), a material
## that skips the planet fog and fogs itself much less (shaders/colossus.gdshader), and beyond the
## camera's far plane the model is drawn as a copy scaled about the camera (the same apparent size),
## so it is seen from VIEW_RANGE. Not hostile: lasers do nothing (LASER_TEXT), no capture; the
## scanner reaches SCAN_RANGE (tools.gd). Behaviour is step(dt), drawing update_view(cam, far).

signal sang(pos: Vector3)

const VIEW_RANGE := 4500.0       # drawn up to 4.5 km
const NEAR_RANGE := 1100.0       # the detailed model inside this distance (not at 'low' quality)
const SCAN_RANGE := 1500.0       # v4 §5: the scanner reaches colossi up to 1.5 km
const FOG_KEEP := 0.22           # share of the planet's fog density on a colossus
const FOG_MAX := 0.78
const FAR_FRACTION := 0.9        # the drawn copy stays inside this share of the camera far plane
const LASER_TEXT := "거리 측정 불가"
const SHADER := preload("res://shaders/colossus.gdshader")
# horizon strider
const STRIDER_SPEED := 5.0       # m/s, about 300 m a minute
const STRIDER_LOOP := 600.0      # half size of its rounded-square loop around the map centre
const STRIDE := 46.0             # how far a foot moves in one step (m)
const STEP_TIME := 3.2           # s a foot is in the air
const STEP_ARC := 30.0           # m a foot is lifted
const QUAKE_RANGE := 1600.0      # footfalls are felt (and heard) within this distance
const TRIPODS := [[0, 3, 4], [1, 2, 5]]
# tide chorister
const SONG_PERIOD := 200.0
const SONG_PHASES := [["rising", 25.0], ["singing", 55.0], ["sinking", 25.0], ["submerged", 95.0]]
const SINK_DEPTH := 130.0
# eye cluster
const HOVER := 430.0             # height of the centre of the mass above the ground
const DRIFT_R := 300.0
const DRIFT_SPEED := 1.6
const GLITCH_RANGE := 3500.0
const SHADOW_ELEV := deg_to_rad(55.0)   # the shadow is cast as if the sun stood at least this high

var kind := ""
var world: Node = null
var lod := "hidden"
var view_k := 1.0
var shadow: MeshInstance3D = null
var _lods := {}                  # "near" / "far" -> Node3D (top-level copy of the model)
var _parts := {}                 # lod -> {part name -> Node3D}
var _mats := {}                  # material name -> ShaderMaterial (shared by both models)
var _bound := 150.0              # radius around view_centre()
var _centre := Vector3.ZERO      # view centre in model space
var _xf := Transform3D.IDENTITY  # true transform of the model root (world)
var _cam := Vector3.ZERO
var _yaw := 0.0
var _base_y := 0.0
var _fog_cd := 0.0
var _call_t := 20.0
# strider
var _loop := PackedVector2Array()
var _loop_len := 0.0
var _s := 0.0
var _hips: Array = []            # model space
var _rest_u: Array = []          # rest directions of the upper / lower leg segments
var _rest_l: Array = []
var _len_u: Array = []
var _len_l: Array = []
var _foot_rest: Array = []       # model space
var _feet: Array = []            # world, planted or in the air
var _knees: Array = []           # world, from the IK
var _from: Array = []
var _to: Array = []
var _group := 0
var _step_t := -1.0
# chorister
var _song_t := 0.0
var _state := "submerged"
var _sing_cd := 0.0
# eye cluster
var _drift_c := Vector3.ZERO
var _drift_a := 0.0
var _eyes := {}                  # lod -> {"mm": MultiMesh, "pos": [Vector3], "scale": [float]}
var _eye_dirs: Array = []        # model space, per eye of the drawn model
var _glitching := false
var _shadow_at := Vector3(INF, 0, INF)

# ------------------------------------------------------------------ setup
## Where a colossus starts on a planet: the strider on its loop, the chorister out at sea,
## the eye cluster on its drift circle (seeded per run like the other creatures).
static func start_position(sp: Dictionary, field: HeightField, L: Dictionary) -> Vector3:
	var rng := RandomNumberGenerator.new()
	rng.seed = GameState.seed_for("%s:colossus:%s" % [field.planet_id, sp["id"]])
	var a := rng.randf() * TAU
	match String(sp["archetype"]):
		"horizon_strider":
			var p := loop_point(a)
			return Vector3(p.x, field.height_at(p.x, p.y), p.y)
		"tide_chorister":
			var best := Vector2(0.62, 0.0) * HeightField.HALF
			if L.has("ocean"):
				best = Layout.v2(L["ocean"]["c"])
			else:
				var deep := INF
				for ix in range(-6, 7):
					for iz in range(-6, 7):
						var q := Vector2(ix, iz) * 100.0
						var h := field.height_at(q.x, q.y)
						if h < deep:
							deep = h
							best = q
			return Vector3(best.x, field.water_level, best.y)
		_:
			var c := Vector2(cos(a), sin(a)) * 250.0
			return Vector3(c.x, field.height_at(c.x, c.y) + HOVER, c.y)

## A point of the strider's rounded-square loop at angle a (|x|^4 + |z|^4 = R^4).
static func loop_point(a: float) -> Vector2:
	var c := cos(a)
	var s := sin(a)
	var r := STRIDER_LOOP / pow(pow(absf(c), 4.0) + pow(absf(s), 4.0), 0.25)
	return Vector2(c, s) * r

func setup(sp: Dictionary, pos: Vector3, field, wl: float, phase: float) -> void:
	species = sp
	kind = sp["archetype"]
	hf = field
	water_level = wl
	home = pos
	hp = float(sp["max_hp"])
	_phase = phase
	world = get_parent()
	radius = 30.0
	var low: bool = GameState.quality == "low"
	for l in (["far"] if low else ["near", "far"]):
		var path := MODEL_DIR % (kind + ("_far" if l == "far" else ""))
		if not ResourceLoader.exists(path):
			continue
		var root: Node3D = (load(path) as PackedScene).instantiate()
		root.name = "LOD_" + l
		root.top_level = true
		root.visible = false
		add_child(root)
		_lods[l] = root
		_parts[l] = {}
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			_parts[l][String(mi.name)] = mi
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.visibility_range_end = VIEW_RANGE * 1.2   # LOD and distance are chosen in update_view()
			for s in mi.mesh.get_surface_count():
				mi.set_surface_override_material(s, _material_for(mi.mesh.surface_get_material(s)))
	match kind:
		"horizon_strider":
			_init_strider(pos)
		"tide_chorister":
			_init_chorister(pos)
		"eye_cluster":
			_init_cluster(pos)
	_update_fog()

func _material_for(base: Material) -> ShaderMaterial:
	var nm := base.resource_name if base else "Skin"
	if _mats.has(nm):
		return _mats[nm]
	var col: Color = (base as BaseMaterial3D).albedo_color if base is BaseMaterial3D else Color(0.4, 0.38, 0.45)
	var m := ShaderMaterial.new()
	m.shader = SHADER
	if nm.begins_with("Glow"):
		m.set_shader_parameter("albedo", col.darkened(0.6))
		m.set_shader_parameter("glow_color", col)
		m.set_shader_parameter("glow", 1.0)
	else:
		m.set_shader_parameter("albedo", col)
		m.set_shader_parameter("glow", 0.0)
	m.set_shader_parameter("fog_keep", FOG_KEEP)
	m.set_shader_parameter("fog_max", FOG_MAX)
	m.set_shader_parameter("pulse", 0.0)
	_mats[nm] = m
	return m

func body_material() -> ShaderMaterial:
	return _mats.get("Skin", null)

func lod_root(l: String) -> Node3D:
	return _lods.get(l, null)

func _any_parts() -> Dictionary:
	return _parts.get("near", _parts.get("far", {}))

# ------------------------------------------------------------------ queries
func is_giant() -> bool:
	return true

func view_centre() -> Vector3:
	return _xf * _centre

func drawn_centre() -> Vector3:
	return _cam + (view_centre() - _cam) * view_k

func bound_radius() -> float:
	return _bound

func aim_point() -> Vector3:
	return view_centre()

func feet() -> Array:
	return _feet

func song_state() -> String:
	return _state

## [[world position, world direction], ...] of the eyes (eye cluster).
func eye_directions() -> Array:
	var out := []
	var e: Dictionary = _eyes.get(lod if _eyes.has(lod) else ("near" if _eyes.has("near") else "far"), {})
	for i in _eye_dirs.size():
		out.append([_xf * (e["pos"][i] as Vector3), (_xf.basis * (_eye_dirs[i] as Vector3)).normalized()])
	return out

## Distance along a ray (origin, unit dir) to the colossus' body, or -1 when it misses within max_d.
func hit_distance(origin: Vector3, dir: Vector3, max_d: float) -> float:
	var best := INF
	for cap in _capsules():
		var r := _ray_segment(origin, dir, cap[0], cap[1])
		if r.y <= cap[2] and r.x > 0.0:
			best = minf(best, maxf(0.0, r.x - sqrt(maxf(0.0, cap[2] * cap[2] - r.y * r.y))))
	return best if best <= max_d else -1.0

## Body volumes as capsules [a, b, radius] in world space.
func _capsules() -> Array:
	match kind:
		"horizon_strider":
			var out := [[_xf * Vector3(0, 138, -30), _xf * Vector3(0, 138, 40), 24.0],
				[_xf * Vector3(0, 150, 32), _xf * Vector3(0, 250, 36), 12.0]]
			for i in _feet.size():
				var hp_w: Vector3 = _xf * (_hips[i] as Vector3)
				out.append([hp_w, _knees[i], 5.0])
				out.append([_knees[i], _feet[i], 4.0])
			return out
		"tide_chorister":
			return [[_xf * Vector3(0, -90, 0), _xf * Vector3(0, 122, 0), 18.0]]
		_:
			return [[view_centre(), view_centre(), _bound * 0.75]]

## (distance along the ray, distance between ray and segment) of their closest approach.
static func _ray_segment(o: Vector3, d: Vector3, a: Vector3, b: Vector3) -> Vector2:
	var u := b - a
	var w0 := o - a
	var bb := d.dot(u)
	var cc := u.dot(u)
	var dd := d.dot(w0)
	var ee := u.dot(w0)
	var den := cc - bb * bb
	var tc := 0.0
	if cc > 1e-6:
		tc = clampf((ee - bb * dd) / den, 0.0, 1.0) if absf(den) > 1e-6 else clampf(ee / cc, 0.0, 1.0)
	var q := a + u * tc
	var sc := maxf(0.0, (q - o).dot(d))
	var p := o + d * sc
	if cc > 1e-6:   # refine the segment point for the clamped ray point
		tc = clampf((p - a).dot(u) / cc, 0.0, 1.0)
		q = a + u * tc
		sc = maxf(0.0, (q - o).dot(d))
		p = o + d * sc
	return Vector2(sc, p.distance_to(q))

# ------------------------------------------------------------------ tools
func receive_laser(_dmg: float) -> bool:
	return false   # far too big: the laser's rangefinder cannot even measure it

func resists_capture() -> bool:
	return true

func receive_capture(_amount: float) -> bool:
	return false

func revive() -> void:
	pass

func refresh_label() -> void:
	pass

# ------------------------------------------------------------------ frame
func _process(dt: float) -> void:
	if not visible:
		return
	_t += dt
	step(dt)
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	update_view(cam.global_position if cam else _player_pos(), cam.far if cam else 1400.0)
	_sounds(dt)

## Behaviour for dt seconds (walking, singing, drifting); tests drive this directly.
func step(dt: float) -> void:
	match kind:
		"horizon_strider":
			_step_strider(dt)
		"tide_chorister":
			_step_chorister(dt)
		"eye_cluster":
			_step_cluster(dt)
	position = _xf.origin

## Picks the model for the camera distance and places it (scaled about the camera beyond its far plane).
func update_view(cam: Vector3, far: float) -> void:
	_cam = cam
	var d := cam.distance_to(view_centre())
	var want := "hidden"
	if d <= VIEW_RANGE:
		want = "near" if d < NEAR_RANGE and _lods.has("near") else "far"
		if not _lods.has(want):
			want = "near" if _lods.has("near") else "hidden"
	lod = want
	view_k = minf(1.0, far * FAR_FRACTION / maxf(d + _bound, 1.0))
	for l in _lods:
		(_lods[l] as Node3D).visible = l == lod
	if lod != "hidden":
		var root: Node3D = _lods[lod]
		root.global_transform = Transform3D(_xf.basis.scaled(Vector3.ONE * view_k), cam + (_xf.origin - cam) * view_k)
		match kind:
			"horizon_strider":
				_pose_strider(lod)
			"eye_cluster":
				_pose_eyes(lod)
			"tide_chorister":
				_pose_chorister(lod)
	for m in _mats.values():
		(m as ShaderMaterial).set_shader_parameter("dist_scale", 1.0 / view_k)

func _player_pos() -> Vector3:
	if player and is_instance_valid(player):
		var cam = player.get("camera")
		if cam is Camera3D and (cam as Camera3D).is_inside_tree():
			return (cam as Camera3D).global_position
		return player.global_position
	return Vector3(1e6, 0, 1e6)

## The planet's fog colour and density, re-read twice a second (weather changes them).
func _update_fog() -> void:
	var env: Environment = null
	if world and world.get("sky") != null and world.sky.get("world_env") != null:
		env = (world.sky.world_env as WorldEnvironment).environment
	for m in _mats.values():
		if env:
			(m as ShaderMaterial).set_shader_parameter("fog_color", env.fog_light_color)
			(m as ShaderMaterial).set_shader_parameter("fog_density", env.fog_density)

func _sounds(dt: float) -> void:
	_fog_cd -= dt
	if _fog_cd <= 0.0:
		_fog_cd = 0.5
		_update_fog()
	var c := view_centre()
	var d := _player_pos().distance_to(c)
	if kind != "tide_chorister" and d < 2200.0:   # infrasound drone (strider, eye cluster)
		Audio.spot("colossus:" + kind, "colossus_drone_loop", c, 4.0, 2200.0, _bound)
	_call_t -= dt
	if _call_t <= 0.0:
		_call_t = randf_range(28.0, 55.0)
		if kind != "tide_chorister" and d < 3000.0:
			Audio.play_at("colossus_call", c, _far_db(d), 3200.0)

## A boost so a colossus carries for kilometres but never clips close up (Audio.play_at attenuates).
static func _far_db(d: float) -> float:
	return minf(30.0, 20.0 * log(maxf(d, 3.0) / 3.0) / log(10.0) - 3.0)

# ------------------------------------------------------------------ horizon strider
func _init_strider(pos: Vector3) -> void:
	_bound = 200.0
	_centre = Vector3(0, 150, 0)
	var P := _any_parts()
	for i in 6:
		var up: Node3D = P.get("LegUpper_%d" % i)
		var lo: Node3D = P.get("LegLower_%d" % i)
		var hip: Vector3 = up.position if up else Vector3.ZERO
		var knee: Vector3 = lo.position if lo else Vector3.ZERO
		var foot := knee + _lowest(lo) if lo else Vector3.ZERO
		_hips.append(hip)
		_rest_u.append((knee - hip).normalized())
		_rest_l.append((foot - knee).normalized())
		_len_u.append(knee.distance_to(hip))
		_len_l.append(foot.distance_to(knee))
		_foot_rest.append(foot)
	for k in 96:
		_loop.append(loop_point(k / 96.0 * TAU))
	_loop_len = 0.0
	for k in _loop.size():
		_loop_len += _loop[k].distance_to(_loop[(k + 1) % _loop.size()])
	var a := atan2(pos.z, pos.x)
	_s = fposmod(a, TAU) / TAU * _loop_len
	var at := _loop_at(_s)
	_yaw = atan2(at[1].x, at[1].y)
	_base_y = hf.height_at(at[0].x, at[0].y)
	_xf = Transform3D(Basis(Vector3.UP, _yaw), Vector3(at[0].x, _base_y, at[0].y))
	for i in 6:
		var f: Vector3 = _xf * (_foot_rest[i] as Vector3)
		f.y = hf.height_at(f.x, f.z)
		_feet.append(f)
		_knees.append(_xf * (_hips[i] as Vector3))
		_from.append(f)
		_to.append(f)
	_solve_knees()
	position = _xf.origin

static func _lowest(mi: Node3D) -> Vector3:
	var best := Vector3(0, INF, 0)
	if mi is MeshInstance3D:
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			for v in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
				if v.y < best.y:
					best = v
	return best

## [position, unit direction] at distance s along the loop.
func _loop_at(s: float) -> Array:
	s = fposmod(s, _loop_len)
	var n := _loop.size()
	for k in n:
		var a := _loop[k]
		var b := _loop[(k + 1) % n]
		var seg := a.distance_to(b)
		if s <= seg or k == n - 1:
			var d := (b - a) / maxf(seg, 0.001)
			return [a + d * minf(s, seg), d]
		s -= seg
	return [_loop[0], Vector2(0, 1)]

func _step_strider(dt: float) -> void:
	_s += STRIDER_SPEED * dt
	var at := _loop_at(_s)
	var want := atan2(at[1].x, at[1].y)
	_yaw = lerp_angle(_yaw, want, clampf(dt * 0.6, 0.0, 1.0))
	var g := 0.0
	for f in _feet:
		g += (f as Vector3).y
	_base_y = lerpf(_base_y, g / maxf(1.0, _feet.size()), clampf(dt * 0.4, 0.0, 1.0))
	_phase += dt
	var bob := sin(_phase * 0.9) * 2.0
	_xf = Transform3D(Basis(Vector3.UP, _yaw), Vector3(at[0].x, _base_y + bob, at[0].y))
	var fwd := Vector3(sin(_yaw), 0, cos(_yaw))
	if _step_t < 0.0:
		var lag := 0.0
		for i in TRIPODS[_group]:
			var home_i: Vector3 = _xf * (_foot_rest[i] as Vector3)
			lag = maxf(lag, Vector2(home_i.x - _feet[i].x, home_i.z - _feet[i].z).length())
		if lag > STRIDE * 0.5:
			_step_t = 0.0
			for i in TRIPODS[_group]:
				var target: Vector3 = _xf * (_foot_rest[i] as Vector3) + fwd * (STRIDE * 0.5 + STRIDER_SPEED * STEP_TIME * 0.5)
				target.y = hf.height_at(target.x, target.z)
				_from[i] = _feet[i]
				_to[i] = target
	if _step_t >= 0.0:
		_step_t = minf(1.0, _step_t + dt / STEP_TIME)
		var e := _step_t * _step_t * (3.0 - 2.0 * _step_t)
		for i in TRIPODS[_group]:
			var f: Vector3 = (_from[i] as Vector3).lerp(_to[i], e)
			f.y += sin(PI * _step_t) * STEP_ARC
			_feet[i] = f
		if _step_t >= 1.0:
			var mid := Vector3.ZERO
			for i in TRIPODS[_group]:
				_feet[i] = _to[i]
				mid += _to[i]
			_footfall(mid / float(TRIPODS[_group].size()))   # the tripod lands as one blow
			_step_t = -1.0
			_group = 1 - _group
	_solve_knees()

func _solve_knees() -> void:
	for i in _feet.size():
		var side := 1.0 if (_hips[i] as Vector3).x > 0.0 else -1.0
		var hip_w: Vector3 = _xf * (_hips[i] as Vector3)
		var pole := _xf.basis * Vector3(side, 1.3, 0.0)
		_knees[i] = _ik(hip_w, _feet[i], _len_u[i], _len_l[i], pole.normalized())

## Two-bone IK: the knee for a hip, a foot, segment lengths and a bend direction.
static func _ik(h: Vector3, f: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var d := f - h
	var dist := clampf(d.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.01)
	var dir := d.normalized() if d.length() > 0.001 else Vector3.DOWN
	var a := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var hh := sqrt(maxf(0.0, l1 * l1 - a * a))
	var p := pole - dir * pole.dot(dir)
	p = p.normalized() if p.length() > 0.001 else Vector3.UP
	return h + dir * a + p * hh

func _footfall(pos: Vector3) -> void:
	var pp := _player_pos()
	var d := Vector2(pp.x - pos.x, pp.z - pos.z).length()
	if d >= QUAKE_RANGE:
		return
	var mag := clampf(0.6 * pow(1.0 - d / QUAKE_RANGE, 2.0) + 0.05, 0.0, 1.0)
	if world and world.has_method("quake_at"):
		world.quake_at(pos, mag)
	elif player and is_instance_valid(player) and "shake" in player:
		player.shake = maxf(float(player.shake), 0.35 * mag)
	Audio.play_at("colossus_step", pos, _far_db(d), QUAKE_RANGE + 400.0)
	for m in _mats.values():
		(m as ShaderMaterial).set_shader_parameter("pulse", 0.5)

func _pose_strider(l: String) -> void:
	var P: Dictionary = _parts[l]
	var inv := _xf.affine_inverse()
	for i in _feet.size():
		var up: Node3D = P.get("LegUpper_%d" % i)
		var lo: Node3D = P.get("LegLower_%d" % i)
		if up == null or lo == null:
			continue
		var h: Vector3 = _hips[i]
		var k: Vector3 = inv * (_knees[i] as Vector3)
		var f: Vector3 = inv * (_feet[i] as Vector3)
		up.transform = Transform3D(Basis(Quaternion(_rest_u[i], (k - h).normalized())), h)
		lo.transform = Transform3D(Basis(Quaternion(_rest_l[i], (f - k).normalized())), k)
	var neck: Node3D = P.get("Neck")
	if neck:
		neck.basis = Basis(Vector3.FORWARD, sin(_phase * 0.31) * 0.035) * Basis(Vector3.RIGHT, sin(_phase * 0.22) * 0.03)
	for j in 8:
		var t: Node3D = P.get("Tentacle_%d" % j)
		if t:
			t.basis = Basis(Vector3.RIGHT, sin(_phase * 0.7 + j) * 0.12) * Basis(Vector3.FORWARD, cos(_phase * 0.5 + j * 1.7) * 0.1)
	for m in _mats.values():
		var pv = (m as ShaderMaterial).get_shader_parameter("pulse")
		var pu: float = pv if pv != null else 0.0
		if pu > 0.0:
			(m as ShaderMaterial).set_shader_parameter("pulse", maxf(0.0, pu - 0.02))

# ------------------------------------------------------------------ tide chorister
func _init_chorister(pos: Vector3) -> void:
	_bound = 140.0
	_centre = Vector3(0, 15, 0)
	_base_y = pos.y
	_song_t = fposmod(_phase * 37.0, SONG_PERIOD)
	_xf = Transform3D(Basis(Vector3.UP, _phase), pos)
	_step_chorister(0.0)

func _step_chorister(dt: float) -> void:
	_song_t = fposmod(_song_t + dt, SONG_PERIOD)
	var t := _song_t
	var state := "submerged"
	var into := 0.0
	for ph in SONG_PHASES:
		if t < float(ph[1]):
			state = ph[0]
			into = t / float(ph[1])
			break
		t -= float(ph[1])
	var y := -SINK_DEPTH
	match state:
		"rising":
			y = -SINK_DEPTH * (1.0 - into * into * (3.0 - 2.0 * into))
		"singing":
			y = sin(into * TAU * 2.0) * 0.8
		"sinking":
			y = -SINK_DEPTH * into * into * (3.0 - 2.0 * into)
	if state == "singing" and _state != "singing":
		_sing_cd = 0.0
		sang.emit(_xf * Vector3(0, 120, 0))
	_state = state
	_phase += dt * 0.05
	_xf = Transform3D(Basis(Vector3.UP, _phase) * Basis(Vector3.RIGHT, sin(_song_t * 0.07) * 0.03), Vector3(home.x, _base_y + y, home.z))
	var pulse := 0.0
	if state == "singing":
		pulse = 0.7 + 0.5 * sin(_song_t * 3.1)
		_sing_cd -= dt
		if _sing_cd <= 0.0:
			_sing_cd = 11.0
			var top := _xf * Vector3(0, 115, 0)
			var d := _player_pos().distance_to(top)
			if d < 4000.0:
				Audio.play_at("chorister_song", top, _far_db(d), 4200.0)
	for m in _mats.values():
		(m as ShaderMaterial).set_shader_parameter("pulse", pulse)

func _pose_chorister(l: String) -> void:
	var crown: Node3D = _parts[l].get("Crown")
	if crown:
		crown.basis = Basis(Vector3.UP, sin(_song_t * 0.2) * 0.2) * Basis(Vector3.RIGHT, sin(_song_t * 0.5) * (0.06 if _state == "singing" else 0.02))

# ------------------------------------------------------------------ eye cluster
func _init_cluster(pos: Vector3) -> void:
	_bound = 175.0
	_centre = Vector3.ZERO
	_drift_c = Vector3(pos.x, 0, pos.z)
	_drift_a = _phase
	_base_y = hf.height_at(pos.x, pos.z)
	for l in _parts:
		var P: Dictionary = _parts[l]
		var tmpl: MeshInstance3D = P.get("EyeTemplate")
		if tmpl == null:
			continue
		var r0 := tmpl.get_aabb().size.x * 0.5
		var pos_l := []
		var scl := []
		for nm in P:
			if String(nm).begins_with("Eye_"):
				var mk: MeshInstance3D = P[nm]
				pos_l.append(mk.position)
				scl.append(mk.get_aabb().size.x * 0.5 / maxf(r0, 0.001))
				mk.queue_free()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _with_materials(tmpl)   # the colossus materials set in setup()
		mm.instance_count = pos_l.size()
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Eyes"
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_lods[l].add_child(mmi)
		tmpl.queue_free()
		_eyes[l] = {"mm": mm, "pos": pos_l, "scale": scl}
	shadow = MeshInstance3D.new()
	shadow.name = "Shadow"
	shadow.top_level = true
	shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shadow.visibility_range_end = VIEW_RANGE * 1.2
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.vertex_color_use_as_albedo = true
	sm.albedo_color = Color(0, 0, 0, 1)
	sm.cull_mode = BaseMaterial3D.CULL_DISABLED
	shadow.material_override = sm
	add_child(shadow)
	_step_cluster(0.0)

## A copy of a mesh with the colossus materials baked into its surfaces (for the eye MultiMesh).
func _with_materials(mi: MeshInstance3D) -> Mesh:
	var m: Mesh = mi.mesh.duplicate()
	for s in m.get_surface_count():
		m.surface_set_material(s, mi.get_surface_override_material(s))
	return m

func _step_cluster(dt: float) -> void:
	_drift_a += DRIFT_SPEED / DRIFT_R * dt
	_phase += dt
	var p := _drift_c + Vector3(cos(_drift_a), 0, sin(_drift_a)) * DRIFT_R
	p.x = clampf(p.x, -HeightField.HALF + 200.0, HeightField.HALF - 200.0)
	p.z = clampf(p.z, -HeightField.HALF + 200.0, HeightField.HALF - 200.0)
	var g: float = hf.height_at(p.x, p.z)
	_base_y = g if dt <= 0.0 else lerpf(_base_y, g, clampf(dt * 0.1, 0.0, 1.0))
	_xf = Transform3D(Basis(Vector3.UP, _phase * 0.01) * Basis(Vector3.RIGHT, sin(_phase * 0.13) * 0.05),
		Vector3(p.x, _base_y + HOVER + sin(_phase * 0.2) * 10.0, p.z))
	_aim_eyes()
	_check_gaze()
	if _shadow_at.distance_to(p) > 12.0:
		_shadow_at = p
		_build_shadow()

func _aim_eyes() -> void:
	var e: Dictionary = _eyes.get("near", _eyes.get("far", {}))
	if e.is_empty():
		return
	var pp := _player_pos()
	var inv := _xf.basis.inverse()
	_eye_dirs.resize((e["pos"] as Array).size())
	for i in _eye_dirs.size():
		_eye_dirs[i] = (inv * (pp - _xf * (e["pos"][i] as Vector3))).normalized()

func _pose_eyes(l: String) -> void:
	var e: Dictionary = _eyes.get(l, {})
	if e.is_empty() or _eye_dirs.size() != (e["pos"] as Array).size():
		return
	var mm: MultiMesh = e["mm"]
	for i in _eye_dirs.size():
		var d: Vector3 = _eye_dirs[i]
		var up := Vector3.UP if absf(d.y) < 0.98 else Vector3.BACK
		var b := Basis.looking_at(d, up, true).scaled(Vector3.ONE * float(e["scale"][i]))
		mm.set_instance_transform(i, Transform3D(b, e["pos"][i]))

## Looking at the mass glitches the HUD; looking away gives the hazards back their say.
func _check_gaze() -> void:
	var on := false
	var cam = player.get("camera") if player and is_instance_valid(player) else null
	if cam is Camera3D and (cam as Camera3D).is_inside_tree():
		var c3: Camera3D = cam
		var to := view_centre() - c3.global_position
		var d := to.length()
		if d < GLITCH_RANGE and d > 1.0:
			var fwd := -c3.global_transform.basis.z
			on = fwd.angle_to(to) < atan(_bound * 0.8 / d) + deg_to_rad(4.0)
	if on == _glitching:
		return
	_glitching = on
	if on:
		Events.hud_glitch.emit(true)
	else:
		var hd = world.find_child("HazardDirector", true, false) if world else null
		Events.hud_glitch.emit(bool(hd.get("_glitch")) if hd != null else false)

## A soft round shadow on the terrain under the mass (cast as if by a high sun).
func _build_shadow() -> void:
	var c := view_centre()
	var dir := Vector3.DOWN
	if world and world.get("sky") != null and world.sky.get("sun") != null:
		dir = -(world.sky.sun as Node3D).global_transform.basis.z
	var horiz := Vector2(dir.x, dir.z)
	var elev := maxf(atan2(-dir.y, maxf(horiz.length(), 0.0001)), SHADOW_ELEV)
	var drop: float = c.y - hf.height_at(c.x, c.z)
	var off: Vector2 = horiz.normalized() * (drop / tan(elev)) if horiz.length() > 0.001 else Vector2.ZERO
	var sc: Vector2 = Vector2(c.x, c.z) + off
	var R := _bound * 0.95
	var rings := 6
	var segs := 20
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	verts.append(Vector3(sc.x, hf.height_at(sc.x, sc.y) + 1.5, sc.y))
	cols.append(Color(0, 0, 0, 0.42))
	for r in range(1, rings + 1):
		var rr := R * r / rings
		for k in segs:
			var a := k / float(segs) * TAU
			var q: Vector2 = sc + Vector2(cos(a), sin(a)) * rr
			verts.append(Vector3(q.x, hf.height_at(q.x, q.y) + 1.5, q.y))
			cols.append(Color(0, 0, 0, 0.42 * (1.0 - pow(float(r) / rings, 2.0))))
	for k in segs:
		idx.append_array([0, 1 + k, 1 + (k + 1) % segs])
	for r in range(1, rings):
		var a0 := 1 + (r - 1) * segs
		var a1 := 1 + r * segs
		for k in segs:
			var k1 := (k + 1) % segs
			idx.append_array([a0 + k, a1 + k, a1 + k1, a0 + k, a1 + k1, a0 + k1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	shadow.mesh = m
	shadow.global_transform = Transform3D.IDENTITY
