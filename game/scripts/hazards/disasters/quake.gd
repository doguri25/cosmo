class_name Quake
extends Disaster
## Earthquake (spec v4 §4). Data: "disaster": "quake", "magnitude" 0..1 (shaking), "rocks"
## (boulders shaken loose).
##  WARNING  the P wave arrives: a small shake. The S wave follows after the P–S gap, which
##           grows with the distance to the epicentre (d = Δt / (1/v_S - 1/v_P) ≈ 8.4 km/s × Δt):
##           the warning lasts exactly that gap and the banner gives both numbers.
##  ACTIVE   the S wave: strong shaking, cracks open in the ground, boulders break loose from
##           slopes above the explorer and roll down (Boulder), and the cave mouth may collapse
##           for a while (entry blocked, falling rock near it). Open flat ground is safe: with no
##           slope above you there is nothing to fall.

const VP := 6.0             # km/s, P waves in rock
const VS := 3.5             # km/s, S waves
const DIST_MIN := 45.0      # km, epicentre distance range (the gap is then 5.4 .. 13 s)
const DIST_MAX := 110.0
const P_SHAKE := 0.07       # × magnitude during the P wave
const S_SHAKE := 0.05       # base S-wave shake, + 0.2 × magnitude
const CRACKS := 6
const SOURCE_RISE := 6.0    # a boulder source is at least this much higher than the explorer
const SOURCE_MIN_DEG := 22.0
const SOURCE_R := [18.0, 60.0]
const SPAWN_EVERY := 0.5
const MOUTH_R := 16.0       # m around the cave mouth where rock falls during the S wave
const MOUTH_DPS := 5.0

var distance_km := 60.0
var gap := 7.0
var cracks: Array = []
var _to_spawn := 0
var _spawn_t := 0.0
var _rng := RandomNumberGenerator.new()
var spawned := 0
var safe_now := true          # Disaster.safe("quake", shelter_ctx) during the S wave, twice a second
var _ctx := {}
var _ctx_t := 0.0

## Seconds between the P and the S wave for an epicentre d km away.
static func ps_gap(d_km: float) -> float:
	return d_km * (1.0 / VS - 1.0 / VP)

## Epicentre distance (km) from the P–S gap (s).
static func distance_from_gap(dt_s: float) -> float:
	return dt_s / (1.0 / VS - 1.0 / VP)

static func warn_line(d_km: float, left_s: float) -> String:
	return "P파 감지 — S파까지 %d초 · 진앙 약 %d km (P–S %.1f초 × %.1f km/s)" % [int(ceil(left_s)), int(round(d_km)), ps_gap(d_km), 1.0 / (1.0 / VS - 1.0 / VP)]

func _build() -> void:
	_rng.seed = hash(String(def["id"])) + GameState.run_seed

func magnitude() -> float:
	return clampf(float(def.get("magnitude", 0.6)), 0.0, 1.0)

func on_state(s: int) -> void:
	super.on_state(s)
	var ev := event()
	match s:
		HazardEvent.WARNING:
			distance_km = _rng.randf_range(DIST_MIN, DIST_MAX)
			gap = maxf(5.0, ps_gap(distance_km))
			distance_km = distance_from_gap(gap)
			if ev != null:
				ev.timer = gap
			Audio.play("quake_rumble", -14.0)
			note_once("ps_waves")
		HazardEvent.ACTIVE:
			Audio.play("quake_rumble", -2.0)
			Audio.play("ground_crack", -4.0)
			_open_cracks()
			_to_spawn = int(def.get("rocks", 0))
			_spawn_t = 0.3
			_ctx = {}
			if world != null:
				world.set_meta("cave_blocked", true)
		HazardEvent.COOLDOWN:
			_to_spawn = 0
			if world != null:
				world.set_meta("cave_blocked", false)
		HazardEvent.IDLE:
			for c in cracks:
				if is_instance_valid(c):
					c.queue_free()
			cracks.clear()

func warn_text(_base: String) -> String:
	return warn_line(distance_km, gap)

func shake() -> float:
	var m := magnitude()
	match phase:
		HazardEvent.WARNING: return P_SHAKE * m
		HazardEvent.ACTIVE: return S_SHAKE + 0.2 * m
		HazardEvent.COOLDOWN: return maxf(0.0, 0.04 * m * (1.0 - t / 4.0))
	return 0.0

func tick(dt: float, pl: Player, sheltered: bool) -> void:
	super.tick(dt, pl, sheltered)
	if pl == null or phase != HazardEvent.ACTIVE:
		return
	_ctx_t -= dt
	if _ctx_t <= 0.0 or _ctx.is_empty():
		_ctx_t = 0.5
		_ctx = shelter_ctx(pl)
		safe_now = Disaster.safe("quake", _ctx)
	# open flat ground away from the cave mouth is safe: nothing falls there
	if _to_spawn > 0:
		_spawn_t -= dt
		if _spawn_t <= 0.0:
			_spawn_t = SPAWN_EVERY
			if _ctx.get("landing", false):
				pass   # inside the landing's shields: none comes loose now, the rest once the explorer leaves
			elif safe_now or not _ctx.get("steep_above", false) or spawn_rock(pl.global_position) == null:
				_to_spawn = 0   # no slope above: nothing (more) to fall here
			else:
				_to_spawn -= 1
	if not safe_now and _ctx.get("near_cave_mouth", false):
		GameState.apply_damage(MOUTH_DPS * director.resist("impact") * dt, 0.0, "동굴 입구 낙석")

## Quake shelter context: a slope above that could shed a boulder, the cave mouth close by.
func shelter_ctx(pl: Node3D, at = null) -> Dictionary:
	var ctx := super.shelter_ctx(pl, at)
	if pl == null:
		return ctx
	var cv = cave_xz()
	ctx["landing"] = world.has_method("at_landing") and world.at_landing(pl.global_position)
	ctx["steep_above"] = steep_above(pl.global_position)
	ctx["near_cave_mouth"] = cv != null and Vector2(pl.global_position.x, pl.global_position.z).distance_to(cv) < MOUTH_R
	return ctx

## A slope above `at` a boulder could roll down from: rock_source's test, without its random pick.
func steep_above(at: Vector3) -> bool:
	var f = hf()
	if f == null:
		return false
	for r in [SOURCE_R[0], 30.0, 42.0, SOURCE_R[1]]:
		for k in 16:
			var a: float = TAU * k / 16.0 + r * 0.1
			var p: Vector2 = Vector2(at.x, at.z) + Vector2(cos(a), sin(a)) * r
			var h: float = f.height_at(p.x, p.y)
			if h >= at.y + SOURCE_RISE and PlayerPhysics.slope_deg(f.normal_at(p.x, p.y)) >= SOURCE_MIN_DEG:
				return true
	return false

## A place on a slope above `at` from which a boulder can roll down, or null (open ground).
func rock_source(at: Vector3) -> Variant:
	var f = hf()
	if f == null:
		return null
	var best = null
	var best_score := -INF
	for r in [SOURCE_R[0], 30.0, 42.0, SOURCE_R[1]]:
		for k in 16:
			var a: float = TAU * k / 16.0 + r * 0.1
			var p: Vector2 = Vector2(at.x, at.z) + Vector2(cos(a), sin(a)) * r
			var h: float = f.height_at(p.x, p.y)
			if h < at.y + SOURCE_RISE:
				continue
			var deg := PlayerPhysics.slope_deg(f.normal_at(p.x, p.y))
			if deg < SOURCE_MIN_DEG:
				continue
			var score: float = (h - at.y) / r + _rng.randf() * 0.2
			if score > best_score:
				best_score = score
				best = Vector3(p.x, h, p.y)
	return best

func spawn_rock(at: Vector3) -> Boulder:
	var src = rock_source(at)
	if src == null or director == null:
		return null
	var f = hf()
	var n: Vector3 = f.normal_at(src.x, src.z)
	var down := PlayerPhysics.downhill(n)
	var r := _rng.randf_range(0.6, 1.3)
	var b := Boulder.spawn(director, world, src + Vector3(0, r + 0.4, 0), Vector3(down.x, -0.5, down.y) * 4.0, r)
	if b != null:
		spawned += 1
	return b

## Cracks open in the ground around the explorer: dark gashes lying on the terrain.
func _open_cracks() -> void:
	if world == null or world.get("player") == null:
		return
	var pp: Vector3 = world.player.global_position
	var mat := flat_mat(Color(0.02, 0.018, 0.016))
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED   # a gash reads dark in any light
	for i in (CRACKS / 2 if low else CRACKS):
		var a := _rng.randf() * TAU
		var r := _rng.randf_range(6.0, 26.0)
		var p := Vector2(pp.x, pp.z) + Vector2(cos(a), sin(a)) * r
		var heading := _rng.randf() * TAU
		var root := Node3D.new()
		root.name = "Crack%d" % i
		add_child(root)
		# a jagged line: short segments that zig-zag, widest in the middle, tapering to the tips
		var segs := _rng.randi_range(4, 7)
		for k in segs:
			heading += _rng.randf_range(-0.7, 0.7)
			var seg_len := _rng.randf_range(1.2, 2.8)
			var dir := Vector2(cos(heading), sin(heading))
			var mid := p + dir * seg_len * 0.5
			var w := lerpf(0.08, 0.32, sin(PI * (k + 0.5) / segs))
			var mi := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(w, 0.06, seg_len + 0.1)
			bm.material = mat
			mi.mesh = bm
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mi)
			var n: Vector3 = hf().normal_at(mid.x, mid.y)
			mi.global_position = Vector3(mid.x, ground(mid) + 0.02, mid.y)
			mi.global_basis = Basis(Quaternion(Vector3.UP, n.normalized())) * Basis(Vector3.UP, atan2(dir.x, dir.y))
			p += dir * seg_len
		cracks.append(root)

## The P–S countdown leads the hazard panel (v4.1: an early warning never hides it).
func countdown_lines() -> Array:
	if phase != HazardEvent.WARNING:
		return []
	var ev := event()
	return ["▲ P파 감지 — S파까지 %d초 · 진앙 %d km" % [int(ceil(ev.timer if ev != null else gap)), int(round(distance_km))]]

func status_lines() -> Array:
	match phase:
		HazardEvent.ACTIVE:
			var say := "■ S파 — 탁 트인 평지, 안전"
			if _ctx.get("landing", false):
				say = "■ S파 — 착륙지 보호막 안, 안전"
			elif not safe_now:
				say = "● S파 — 절벽 아래를 피해 평지로" if _ctx.get("steep_above", false) else "● S파 — 동굴 입구에서 떨어져 평지로"
			var out := [say]
			if cave_xz() != null:
				out.append("■ 동굴 입구 붕괴 위험 — 멎은 뒤 진입")
			return out
	return []
