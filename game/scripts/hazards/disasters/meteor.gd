class_name MeteorShower
extends Disaster
## Meteor impacts (spec v4 §4). Data: "disaster": "meteor" on a "strikes" event with
## "strike_every", "strike_radius" (the marked danger circle) and "crater_r".
##  WARNING  fireballs streak across the sky far away; their sonic booms arrive seconds later
##           (light travels at once, sound at 343 m/s).
##  ACTIVE   each strike of the event comes in as a fireball on a slanted path over its marker;
##           on impact: a flash, a shockwave that shoves (out to 3 × strike_radius), a new crater
##           left on the ground, a spray of debris, and the boom after d / 343 s.
## The strikes fall in a cluster (v4.1): Gaussian around a centre that wanders slowly and turns
## back when it strays too far from the explorer — a fragmenting swarm, not an even sprinkle.
## Since v4.2 (N9) the centre is also pulled toward where the explorer is heading, so running
## away does not leave the swarm behind. Impact points keep clear of the landing pod and the cave mouth.

const SHOCK_R := 3.0          # × strike_radius: how far the shockwave shoves
const SHOCK_PUSH := 12.0      # m/s at the centre, falling off linearly
const ENTRY_DIST := 260.0     # m from the impact where a fireball comes into view
const ENTRY_ELEV := 50.0      # degrees above the horizon it comes from
const CLEAR := 22.0           # m around the pod and the cave mouth no meteor lands
const CRATERS := 16
const CRATERS_LOW := 8
const STREAK_EVERY := [1.5, 3.0]
const CLUSTER_SIGMA := 2.0    # × strike_radius: spread (1 σ) of the impacts around the cluster centre
const DRIFT := 1.2            # m/s the cluster centre wanders
const TURN := 0.5             # rad/s at most its heading turns
const LEASH := 45.0           # m: a centre farther than this from the explorer heads back
const SLACK := 12.0           # m: this close to its aim point the centre only wanders (v4.2 N9)
const PULL := 0.6             # 1/s: farther, it closes on the aim point at PULL × the distance beyond SLACK
const CHASE := 16.0           # m/s at most (a sprint is about 11)
const LEAD := 2.5             # s: it aims where the explorer will be then (about a strike's warning time)
const TELEPORT := 40.0        # m in one tick: a respawn or a cave exit, not a run

var craters: Array = []       # [{node, pos: Vector3, r}]
var cluster := Vector2.INF    # centre of the falling cluster (set by the shower's first strike)
var _heading := 0.0
var _seen := Vector2.INF      # the explorer's last position, for its ground velocity (_vel)
var _vel := Vector2.ZERO
var _streak_t := 0.5
var _streaks: Array = []      # [{node, from, to, t, dur}]
var _rng := RandomNumberGenerator.new()

static func boom_delay(d: float) -> float:
	return maxf(d, 0.0) / AudioRules.SPEED_OF_SOUND

## Shockwave shove (m/s) at distance d from an impact whose marker radius is r.
static func shock_push(d: float, r: float) -> float:
	var reach := r * SHOCK_R
	return 0.0 if d >= reach else SHOCK_PUSH * (1.0 - d / reach)

## An impact point moved out of the keep-clear circles (avoid: [{"c": Vector2, "r": float}]).
static func safe_site(p: Vector2, avoid: Array) -> Vector2:
	var q := p
	for a in avoid:
		var c: Vector2 = a["c"]
		var r := float(a["r"])
		var d := q.distance_to(c)
		if d < r:
			var dir := (q - c).normalized() if d > 0.01 else Vector2.RIGHT
			q = c + dir * r
	return q

func _build() -> void:
	_rng.seed = hash(String(def["id"])) + GameState.run_seed + 7

func crater_r() -> float:
	return float(def.get("crater_r", float(def.get("strike_radius", 4.0)) * 1.2))

func _avoid() -> Array:
	var out := [{"c": pod_xz(), "r": CLEAR}]
	var cv = cave_xz()
	if cv != null:
		out.append({"c": cv, "r": CLEAR})
	return out

## The impact point of the next strike: the shower's first one falls where the director aims (near
## the explorer) and starts the cluster; every strike lands around the cluster's centre.
func place_strike(p: Vector2) -> Vector2:
	if cluster == Vector2.INF:
		cluster = p
		_heading = _rng.randf() * TAU
	var s := float(def.get("strike_radius", 4.0)) * CLUSTER_SIGMA
	return safe_site(cluster + Vector2(_rng.randfn(0.0, s), _rng.randfn(0.0, s)), _avoid())

## The cluster centre wanders slowly, turning back toward the explorer past LEASH; beyond SLACK
## it is pulled toward the explorer's position LEAD seconds ahead (v4.2 N9: at a sprint it keeps
## up instead of falling behind at DRIFT).
func drift_cluster(dt: float, toward: Vector2) -> void:
	if cluster == Vector2.INF or dt <= 0.0:
		return
	if _seen != Vector2.INF and _seen.distance_to(toward) < TELEPORT:
		var v := ((toward - _seen) / dt).limit_length(CHASE)
		_vel = _vel.lerp(v, 1.0 - exp(-dt / 0.6))   # smoothed: a sidestep is not a new course
	else:
		_vel = Vector2.ZERO
	_seen = toward
	var aim := toward + _vel * LEAD
	_heading += _rng.randf_range(-TURN, TURN) * minf(dt, 4.0)
	var dir := Vector2(cos(_heading), sin(_heading))
	var back := aim - cluster
	if back.length() > LEASH:
		dir = (dir + back.normalized() * 2.0).normalized()
		_heading = dir.angle()
	cluster += dir * DRIFT * dt
	var d := back.length()
	if d > SLACK:
		cluster += back / d * minf(minf((d - SLACK) * PULL, CHASE) * dt, d - SLACK)

## Meteor shelter context: in_strike = the explorer is inside an impact's reach (its marked circle
## and shockwave, SHOCK_R × strike_radius) — of `at` when given, else of any strike now marked.
func shelter_ctx(pl: Node3D, at = null) -> Dictionary:
	var ctx := super.shelter_ctx(pl, at)
	if pl == null:
		return ctx
	var me := Vector2(pl.global_position.x, pl.global_position.z)
	var reach := float(def.get("strike_radius", 4.0)) * SHOCK_R
	var pts := []
	if at is Vector3:
		pts.append(at)
	elif director != null and director.get("_strikes") is Array:
		for s in director._strikes:
			if s["def"]["id"] == def["id"]:
				pts.append(s["pos"])
	ctx["in_strike"] = pts.any(func(q: Vector3): return Vector2(q.x, q.z).distance_to(me) < reach)
	return ctx

## The falling body of a strike becomes a fireball on a slanted path with a burning trail.
func dress_strike(s: Dictionary) -> void:
	var pos: Vector3 = s["pos"]
	var az := _rng.randf() * TAU
	var el := deg_to_rad(ENTRY_ELEV)
	var from := pos + Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el)) * ENTRY_DIST
	s["from"] = from
	s["line"] = true
	var bomb: Node3D = s.get("bomb")
	if bomb != null:
		bomb.position = from
		if bomb is MeshInstance3D and (bomb as MeshInstance3D).mesh is SphereMesh:
			var hot := StandardMaterial3D.new()
			hot.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			hot.albedo_color = Color(1.0, 0.85, 0.6)
			((bomb as MeshInstance3D).mesh as SphereMesh).material = hot
		var trail := particles(90, 0.9, Color(1.0, 0.65, 0.3, 0.8), 1.8, 4.0)
		trail.local_coords = false
		trail.spread = 6.0
		trail.initial_velocity_min = 0.5
		trail.initial_velocity_max = 2.0
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
		g.colors = PackedColorArray([Color(1, 0.95, 0.75, 1), Color(1, 0.45, 0.15, 0.7), Color(0.3, 0.25, 0.25, 0)])
		trail.color_ramp = g
		bomb.add_child(trail)
		trail.emitting = true

func on_state(s: int) -> void:
	super.on_state(s)
	if s == HazardEvent.WARNING:
		_streak_t = 0.8
	if s == HazardEvent.ACTIVE:
		cluster = Vector2.INF   # each shower starts a new cluster
		_seen = Vector2.INF
		_vel = Vector2.ZERO

func tick(dt: float, pl: Player, sheltered: bool) -> void:
	super.tick(dt, pl, sheltered)
	if pl != null and phase == HazardEvent.ACTIVE:
		drift_cluster(dt, Vector2(pl.global_position.x, pl.global_position.z))
	if pl != null and phase == HazardEvent.WARNING:
		_streak_t -= dt
		if _streak_t <= 0.0:
			_streak_t = _rng.randf_range(STREAK_EVERY[0], STREAK_EVERY[1])
			_far_streak(pl.global_position)
	for st in _streaks.duplicate():
		st["t"] += dt
		var k: float = clampf(st["t"] / st["dur"], 0.0, 1.0)
		(st["node"] as Node3D).global_position = (st["from"] as Vector3).lerp(st["to"], k)
		if k >= 1.0:
			st["node"].queue_free()
			_streaks.erase(st)

## A fireball crossing the sky 0.8–1.8 km away; its boom follows after d / 343 s.
func _far_streak(at: Vector3) -> void:
	var az := _rng.randf() * TAU
	var d := _rng.randf_range(800.0, 1800.0)
	var to := at + Vector3(cos(az) * d, _rng.randf_range(120.0, 260.0), sin(az) * d)
	var sweep := Vector3(cos(az + PI * 0.5), 0.0, sin(az + PI * 0.5)) * _rng.randf_range(-300.0, 300.0)
	var from := to + sweep + Vector3(0, _rng.randf_range(250.0, 400.0), 0)
	var node := Node3D.new()
	add_child(node)
	var ball := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 4.0
	sm.height = 8.0
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.85, 0.55)
	sm.material = m
	ball.mesh = sm
	node.add_child(ball)
	var trail := particles(50, 1.2, Color(1.0, 0.6, 0.25, 0.7), 4.0, 9.0)
	trail.local_coords = false
	node.add_child(trail)
	node.global_position = from
	trail.emitting = true
	_streaks.append({"node": node, "from": from, "to": to, "t": 0.0, "dur": 1.6})
	Audio.boom_at("meteor_boom", to, -10.0)

## Impact: flash, shockwave shove, crater, debris, delayed boom.
func on_impact(s: Dictionary, ppos: Vector3, sheltered: bool) -> void:
	var at: Vector3 = s["pos"]
	var r := float(def["strike_radius"])
	add_crater(at)
	var flash := OmniLight3D.new()
	flash.light_color = Color(1.0, 0.8, 0.55)
	flash.omni_range = 60.0
	flash.light_energy = 12.0
	flash.shadow_enabled = false
	add_child(flash)
	flash.global_position = at + Vector3(0, 4, 0)
	var tw := create_tween()
	tw.tween_property(flash, "light_energy", 0.0, 0.7)
	tw.tween_callback(flash.queue_free)
	var dust := particles(36, 2.6, Color(0.85, 0.88, 0.92, 0.6), 4.0, 9.0)
	dust.one_shot = true
	dust.explosiveness = 0.9
	dust.spread = 80.0
	dust.initial_velocity_min = 5.0
	dust.initial_velocity_max = 12.0
	dust.damping_min = 3.0
	dust.damping_max = 5.0
	dust.gravity = Vector3(0, 0.5, 0)
	add_child(dust)
	dust.global_position = at + Vector3(0, 1.0, 0)
	dust.emitting = true
	get_tree().create_timer(3.0).timeout.connect(dust.queue_free)
	var debris := particles(60, 1.6, Color(0.3, 0.25, 0.22, 1.0), 0.5, 1.3, false)
	debris.one_shot = true
	debris.explosiveness = 0.95
	debris.spread = 60.0
	debris.initial_velocity_min = 8.0
	debris.initial_velocity_max = 18.0
	debris.gravity = Vector3(0, -22.0, 0)
	add_child(debris)
	debris.global_position = at + Vector3(0, 0.5, 0)
	debris.emitting = true
	get_tree().create_timer(2.5).timeout.connect(debris.queue_free)
	var d := Vector2(ppos.x - at.x, ppos.z - at.z).length()
	Audio.boom_at("meteor_boom", at, 0.0)
	if d > 120.0:
		Events.sky_flash.emit(Color(1.0, 0.85, 0.6), 0.15)
	note_once("meteor_terms")
	if sheltered or world == null or world.get("player") == null:
		return
	if Disaster.safe("meteor", shelter_ctx(world.player, at)):
		return   # under cover, or out of this impact's reach
	var push := shock_push(d, r)
	if push > 0.0:
		var away := Vector3(ppos.x - at.x, 0.0, ppos.z - at.z).normalized() if d > 0.1 else Vector3.RIGHT
		world.player.add_impulse((away + Vector3(0, 0.3, 0)).normalized() * push * director.resist("push"))

## A fresh crater on the ground: a dark scorched floor inside a raised rim.
func add_crater(at: Vector3) -> Node3D:
	var cr := crater_r()
	var root := Node3D.new()
	root.name = "Crater%d" % craters.size()
	add_child(root)
	var g := ground(Vector2(at.x, at.z))
	root.global_position = Vector3(at.x, g, at.z)
	var floor_mi := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = cr * 0.92
	disc.bottom_radius = cr * 0.92
	disc.height = 0.08
	disc.radial_segments = 24
	disc.material = flat_mat(Color(0.07, 0.06, 0.055), Color(0.5, 0.18, 0.05) if not low else Color.BLACK)
	floor_mi.mesh = disc
	floor_mi.position.y = 0.06
	floor_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(floor_mi)
	var rim := MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = cr * 0.8
	tor.outer_radius = cr * 1.15
	tor.rings = 24
	tor.ring_segments = 6
	tor.material = flat_mat(Color(0.26, 0.22, 0.2))
	rim.mesh = tor
	rim.scale = Vector3(1.0, 0.35, 1.0)
	rim.position.y = 0.1
	root.add_child(rim)
	craters.append({"node": root, "pos": root.global_position, "r": cr})
	var cap := CRATERS_LOW if low else CRATERS
	while craters.size() > cap:
		var old: Dictionary = craters.pop_front()
		if is_instance_valid(old["node"]):
			old["node"].queue_free()
	return root

func status_lines() -> Array:
	match phase:
		HazardEvent.WARNING:
			return ["▲ 하늘에 화구 — 폭음은 늦게 옴"]
		HazardEvent.ACTIVE:
			var out := []
			if world != null and world.get("player") != null and not Disaster.safe("meteor", shelter_ctx(world.player)):
				out.append("▲ 충돌 예상 원 안 — 바깥으로")
			out.append("● 운석 — 붉은 원 밖으로 (충격파 %d m)" % int(float(def["strike_radius"]) * SHOCK_R))
			return out
	return []
