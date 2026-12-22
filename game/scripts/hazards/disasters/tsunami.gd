class_name Tsunami
extends Disaster
## Tsunami (spec v4 §4). Data: "disaster": "tsunami", "flood_h" (m above the sea that floods),
## "from_deg" (bearing of the open sea, 0 = north, clockwise; else toward the layout's ocean).
##  WARNING  an offshore quake (a faint tremor), then the sea draws back: the shoreline
##           retreats as the trough of the wave arrives first. The HUD gives the height to
##           reach and your own height above the sea.
##  ACTIVE   a wall of water runs in from the sea; when it reaches you the sea stands flood_h
##           higher: below that height it shoves and hurts you and you have to swim.
##  COOLDOWN the water drains back out to sea (a backwash pulls seaward).
## Caves and the pod are no shelter here: only height is.

const RECEDE_MAX := 4.0       # m the sea draws back at most
const TREMOR := 0.03          # view shake of the offshore quake (first seconds of the warning)
const START_DIST := 380.0     # m seaward of the explorer where the wave front starts
const ARRIVE_AT := 0.35       # share of the active time when it reaches the explorer
const HIT_SUIT := 18.0        # burst damage of the wave front (push channel)
const HIT_PUSH := 13.0        # m/s shove along the wave
const CURRENT := 4.0          # m/s flood current after the front, decaying over CURRENT_SEC
const CURRENT_SEC := 6.0
const BACKWASH := 2.5         # m/s seaward while it drains
const DRAIN_SEC := 15.0       # s for the flood to run back out
const FLOOD_RISE_SEC := 6.0   # s for the sea to climb from drawn back to the full flood after the front

var from_deg := 0.0
var travel := Vector2.ZERO    # unit xz direction the wave moves (from the sea inland)
var front_d := START_DIST     # m from the explorer to the wave front (seaward)
var arrived := false
var hit_count := 0
var wall: Node3D = null
var _wall_mat: Material = null

static func flooded(h_above_sea: float, flood_h: float) -> bool:
	return h_above_sea < flood_h

## Sea level offset from the baked level over the event: drawn back in the warning, the flood
## after the front arrives (rising over FLOOD_RISE_SEC from the front: since_arrival in s), draining
## in the cooldown. progress: 0..1 through the phase.
static func level_offset(phase_now: int, progress: float, flood_h: float, arrived_now: bool, since_arrival: float = INF) -> float:
	var recede := minf(RECEDE_MAX, flood_h * 0.4)
	var e := clampf(progress, 0.0, 1.0)
	match phase_now:
		HazardEvent.WARNING:
			return -recede * e * e * (3.0 - 2.0 * e)
		HazardEvent.ACTIVE:
			if not arrived_now:
				return -recede
			var r := clampf(since_arrival / FLOOD_RISE_SEC, 0.0, 1.0)
			return lerpf(-recede, flood_h, r * r * (3.0 - 2.0 * r))
		HazardEvent.COOLDOWN:
			return flood_h * (1.0 - e)
	return 0.0

## Bearing (0 = north / -z, clockwise) from `from` to `to`.
static func bearing(from: Vector2, to: Vector2) -> float:
	return fposmod(rad_to_deg(atan2(to.x - from.x, -(to.y - from.y))), 360.0)

static func dir_of(bearing_deg: float) -> Vector2:
	var a := deg_to_rad(bearing_deg)
	return Vector2(sin(a), -cos(a))

func flood_h() -> float:
	return float(def.get("flood_h", 8.0))

func _build() -> void:
	# from_deg is the bearing of the open sea on the planet's main map; a region map has its own
	# coast, so there the wave comes from that map's ocean
	var region: String = String(world.get("region_id")) if world != null and world.get("region_id") != null else "main"
	if def.has("from_deg") and region in ["", "main"]:
		from_deg = float(def["from_deg"])
	else:
		var oc: Dictionary = layout().get("ocean", {})
		var c := Layout.v2(oc["c"]) if oc.has("c") else Vector2(0, -600)
		from_deg = bearing(Layout.v2(layout().get("landing", [0, 0])), c)
	travel = -dir_of(from_deg)
	# the wave: a dark wall of water, a paler crest, white foam and spray along the top
	wall = Node3D.new()
	wall.name = "WaveWall"
	var col := Color(world.planet["liquid"]["color"]) if world != null and world.get("planet") != null else Color("#0e586e")
	var hgt := wall_height()
	var mi := MeshInstance3D.new()
	mi.name = "Wave"
	mi.mesh = wave_mesh(hgt, col, 32 if low else 72)
	_wall_mat = StandardMaterial3D.new()
	var m := _wall_mat as StandardMaterial3D
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	# unshaded: the face of a breaking wave glows with the light scattered through it, so its
	# colours (deep foot, pale face, white crest) read whichever way the sun stands
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = _wall_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	wall.add_child(mi)
	var spray := particles(160, 2.2, Color(0.95, 0.98, 1.0, 0.75), 3.0, 7.0)
	spray.name = "Spray"
	spray.position = Vector3(0, hgt * 1.02, hgt * 0.35)
	spray.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	spray.emission_box_extents = Vector3(380.0, 0.5, 2.0)
	spray.initial_velocity_min = 3.0
	spray.initial_velocity_max = 8.0
	spray.direction = Vector3(0, 1, 0.6)
	spray.gravity = Vector3(0, -6.0, 0)
	wall.add_child(spray)
	wall.visible = false
	add_child(wall)

## Height of the wave wall above the drawn-back sea (m).
func wall_height() -> float:
	return flood_h() + minf(RECEDE_MAX, flood_h() * 0.4) + 3.0

## Cross-section of the breaking wave (x: back -> front, y: up; × the wave's height): back slope,
## rounded top, the crest (index CREST) curling forward over a concave face.
const PROFILE := [Vector2(-1.4, 0.0), Vector2(-0.6, 0.55), Vector2(-0.1, 0.95), Vector2(0.25, 1.05), Vector2(0.55, 0.82),
	Vector2(0.36, 0.7), Vector2(0.13, 0.55), Vector2(0.03, 0.22), Vector2(0.0, 0.0)]
const CREST := 3
const PROFILE_SUB := 3        # points per profile segment: the colours can change within a few metres
const FOAM_M := 4.0           # m of foam down from the crest on a big wave (v4.1)...
const FOAM_SHARE := 0.3       # ...and at most this share of a small wave's crest height
const FOAM := Color(0.93, 0.97, 1.0)

## The breaking wave as one mesh: the cross-section swept along 900 m of front with a gently
## varying height, coloured from deep water at the foot through pale water up the face, with a
## band of white foam on the crest whose depth is in metres (FOAM_M, FOAM_SHARE), so a 60 m wave
## does not turn white down its face. Colours stay in 0..1 for any height or liquid colour.
static func wave_mesh(h: float, col: Color, samples: int) -> ArrayMesh:
	var prof: Array[Vector2] = []
	var face: Array[bool] = []   # on the curl and the face (after the crest)
	for i in PROFILE.size() - 1:
		for s in PROFILE_SUB:
			prof.append((PROFILE[i] as Vector2).lerp(PROFILE[i + 1], float(s) / PROFILE_SUB))
			face.append(i >= CREST)
	prof.append(PROFILE[PROFILE.size() - 1])
	face.append(true)
	var mid := _clamp01(col)
	var deep := mid.darkened(0.15)
	var pale := mid.lightened(0.45)
	var top_y: float = (PROFILE[CREST] as Vector2).y
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var np := prof.size()
	for i in samples + 1:
		var x := -450.0 + 900.0 * i / samples
		var k := h * (1.0 + 0.1 * sin(x / 37.0) + 0.06 * sin(x / 13.0 + 1.3))
		var top := maxf(top_y * k, 0.001)
		var band := minf(FOAM_M, FOAM_SHARE * top)
		for j in np:
			var y := prof[j].y * k
			st.set_color(wave_colour(y / top, top - y, band, face[j], deep, mid, pale))
			st.add_vertex(Vector3(x, y, prof[j].x * k))
	for i in samples:
		for j in np - 1:
			var a := i * np + j
			var b := a + np
			st.add_index(a)
			st.add_index(b)
			st.add_index(a + 1)
			st.add_index(a + 1)
			st.add_index(b)
			st.add_index(b + 1)
	st.generate_normals()
	return st.commit()

## Colour of a wave vertex: u = its height / the crest's (0 foot .. 1 crest), below = metres under
## the crest, band = foam depth (m), face = on the curl or face (paler: light shines through).
static func wave_colour(u: float, below: float, band: float, face: bool, deep: Color, mid: Color, pale: Color) -> Color:
	var body := deep.lerp(mid, smoothstep(0.0, 0.45, u))
	body = body.lerp(pale, smoothstep(0.35, 1.0, u) * (0.75 if face else 0.45))
	var f := 1.0 - smoothstep(0.0, maxf(band, 0.01), below)
	return _clamp01(body.lerp(FOAM, f))

static func _clamp01(c: Color) -> Color:
	return Color(clampf(c.r, 0.0, 1.0), clampf(c.g, 0.0, 1.0), clampf(c.b, 0.0, 1.0), 1.0)

func on_state(s: int) -> void:
	super.on_state(s)
	match s:
		HazardEvent.WARNING:
			arrived = false
			Audio.play("quake_rumble", -18.0)
			note_once("tsunami_recede")
		HazardEvent.ACTIVE:
			arrived = false
			front_d = START_DIST
			wall.visible = true
			(wall.get_node("Spray") as CPUParticles3D).emitting = true
			Audio.boom_at("wave_crash", _front_pos(), -2.0, 2000.0)
		HazardEvent.COOLDOWN:
			wall.visible = false
		HazardEvent.IDLE:
			wall.visible = false
			_set_level(0.0)

func _front_pos() -> Vector3:
	var pp: Vector3 = world.player.global_position if world != null and world.get("player") != null else Vector3.ZERO
	var p := Vector2(pp.x, pp.z) - travel * front_d
	return Vector3(p.x, base_sea(), p.y)

func _phase_len() -> float:
	match phase:
		HazardEvent.WARNING: return maxf(1.0, float(def["warn_sec"]))
		HazardEvent.ACTIVE: return float(def["active_sec"])
		HazardEvent.COOLDOWN: return minf(DRAIN_SEC, maxf(5.0, float(def["period_sec"]) * 0.2))
	return 1.0

func _set_level(off: float) -> void:
	if world != null and world.has_method("set_sea_level"):
		world.set_sea_level(base_sea() + off)

func tick(dt: float, pl: Player, sheltered: bool) -> void:
	super.tick(dt, pl, sheltered)
	if phase == HazardEvent.IDLE or pl == null:
		return
	var prog := t / _phase_len()
	if phase == HazardEvent.ACTIVE and not arrived:
		var speed := START_DIST / maxf(1.0, float(def["active_sec"]) * ARRIVE_AT)
		front_d = maxf(0.0, START_DIST - speed * t)
		if front_d <= 0.0:
			_arrive(pl)
	_set_level(level_offset(phase, prog, flood_h(), arrived, t - _arrive_t))
	if wall.visible:
		var fp := _front_pos()
		wall.global_position = Vector3(fp.x, base_sea() - minf(RECEDE_MAX, flood_h() * 0.4), fp.z)
		wall.global_basis = Basis(Vector3.UP, atan2(travel.x, travel.y))
	var feet := pl.global_position.y - Player.CAPSULE_HALF_HEIGHT
	var under: bool = feet < world.hf.water_level - 0.2
	if under and phase == HazardEvent.ACTIVE and arrived and t < _arrive_t + CURRENT_SEC:
		push_now = Vector3(travel.x, 0, travel.y) * CURRENT * (1.0 - (t - _arrive_t) / CURRENT_SEC)
	elif under and phase == HazardEvent.COOLDOWN and prog < 1.0:
		push_now = Vector3(-travel.x, 0, -travel.y) * BACKWASH * (1.0 - prog)

var _arrive_t := 0.0

## Tsunami shelter context: only height counts (h above the sea as baked, against flood_h).
func shelter_ctx(pl: Node3D, at = null) -> Dictionary:
	var ctx := super.shelter_ctx(pl, at)
	ctx["flood_h"] = flood_h()
	ctx["h"] = pl.global_position.y - Player.CAPSULE_HALF_HEIGHT - base_sea() if pl != null else 0.0
	return ctx

func _arrive(pl: Player) -> void:
	arrived = true
	_arrive_t = t
	wall.visible = false
	Audio.play("wave_crash", 0.0)
	if not Disaster.safe("tsunami", shelter_ctx(pl)):
		hit_count += 1
		GameState.apply_damage(HIT_SUIT * director.resist("push"), 0.0, def["name"], true)
		pl.add_impulse(Vector3(travel.x, 0.25, travel.y).normalized() * HIT_PUSH)
		Events.screen_flash.emit(Color(0.6, 0.85, 1.0), 0.5)

func height_above_sea() -> float:
	if world == null or world.get("player") == null:
		return 0.0
	return world.player.global_position.y - Player.CAPSULE_HALF_HEIGHT - base_sea()

func status_lines() -> Array:
	var need := int(ceil(flood_h()))
	var now := int(floor(height_above_sea()))
	var tail := "해발 %d m 이상 (지금 %d m)" % [need, now]
	if world != null and world.get("player") != null and Disaster.safe("tsunami", shelter_ctx(world.player)):
		tail += " · 안전"
	match phase:
		HazardEvent.WARNING:
			return ["▲ 바닷물이 빠집니다 — 해일 경보", "▲ " + tail]
		HazardEvent.ACTIVE:
			if not arrived:
				return ["▲ 해일 %d m 앞 — %s" % [int(front_d), tail]]
			return ["● 침수 — " + tail]
		HazardEvent.COOLDOWN:
			return ["■ 물 빠지는 중 — 바다 쪽 물살 주의"]
	return []

func warn_text(base: String) -> String:
	return "%s · 해발 %d m 이상으로" % [base, int(ceil(flood_h()))]
