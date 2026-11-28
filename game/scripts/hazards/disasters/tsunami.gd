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

var from_deg := 0.0
var travel := Vector2.ZERO    # unit xz direction the wave moves (from the sea inland)
var front_d := START_DIST     # m from the explorer to the wave front (seaward)
var arrived := false
var hit_count := 0
var wall: MeshInstance3D = null
var _wall_mat: Material = null

static func flooded(h_above_sea: float, flood_h: float) -> bool:
	return h_above_sea < flood_h

## Sea level offset from the baked level over the event: drawn back in the warning, the flood
## after the front arrives, draining in the cooldown. progress: 0..1 through the phase.
static func level_offset(phase_now: int, progress: float, flood_h: float, arrived_now: bool) -> float:
	var recede := minf(RECEDE_MAX, flood_h * 0.4)
	var e := clampf(progress, 0.0, 1.0)
	match phase_now:
		HazardEvent.WARNING:
			return -recede * e * e * (3.0 - 2.0 * e)
		HazardEvent.ACTIVE:
			return flood_h if arrived_now else -recede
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
	if def.has("from_deg"):
		from_deg = float(def["from_deg"])
	else:
		var oc: Dictionary = layout().get("ocean", {})
		var c := Layout.v2(oc["c"]) if oc.has("c") else Vector2(0, -600)
		from_deg = bearing(Layout.v2(layout().get("landing", [0, 0])), c)
	travel = -dir_of(from_deg)
	wall = MeshInstance3D.new()
	wall.name = "WaveWall"
	var bm := BoxMesh.new()
	bm.size = Vector3(900.0, 1.0, 14.0)
	wall.mesh = bm
	var col := Color(world.planet["liquid"]["color"]) if world != null and world.get("planet") != null else Color("#0e586e")
	if low:
		var m := StandardMaterial3D.new()
		m.albedo_color = col.lightened(0.15)
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_wall_mat = m
	else:
		_wall_mat = Water.material(col.lightened(0.1), col, "water", 0.35, 0.9)
	bm.material = _wall_mat
	var foam := MeshInstance3D.new()
	foam.name = "Foam"
	var fm := BoxMesh.new()
	fm.size = Vector3(900.0, 1.4, 16.0)
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(0.92, 0.96, 1.0)
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.material = fmat
	foam.mesh = fm
	wall.add_child(foam)
	wall.visible = false
	add_child(wall)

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
	_set_level(level_offset(phase, prog, flood_h(), arrived))
	if wall.visible:
		var fp := _front_pos()
		var hgt := flood_h() + minf(RECEDE_MAX, flood_h() * 0.4) + 3.0
		wall.scale = Vector3(1.0, hgt, 1.0)
		wall.global_position = Vector3(fp.x, base_sea() - minf(RECEDE_MAX, flood_h() * 0.4) + hgt * 0.5, fp.z)
		wall.global_basis = Basis(Vector3.UP, atan2(travel.x, travel.y))
		(wall.get_node("Foam") as Node3D).position = Vector3(0, 0.5, 0.6)
		(wall.get_node("Foam") as Node3D).scale = Vector3(1.0, 1.0 / hgt, 1.0)
	var feet := pl.global_position.y - Player.CAPSULE_HALF_HEIGHT
	var under: bool = feet < world.hf.water_level - 0.2
	if under and phase == HazardEvent.ACTIVE and arrived and t < _arrive_t + CURRENT_SEC:
		pl.push(Vector3(travel.x, 0, travel.y) * CURRENT * (1.0 - (t - _arrive_t) / CURRENT_SEC))
	elif under and phase == HazardEvent.COOLDOWN and prog < 1.0:
		pl.push(Vector3(-travel.x, 0, -travel.y) * BACKWASH * (1.0 - prog))

var _arrive_t := 0.0

func _arrive(pl: Player) -> void:
	arrived = true
	_arrive_t = t
	wall.visible = false
	Audio.play("wave_crash", 0.0)
	var h := pl.global_position.y - Player.CAPSULE_HALF_HEIGHT - base_sea()
	if flooded(h, flood_h()):
		hit_count += 1
		GameState.apply_damage(HIT_SUIT * director.resist("push"), 0.0, def["name"])
		pl.add_impulse(Vector3(travel.x, 0.25, travel.y).normalized() * HIT_PUSH)
		Events.screen_flash.emit(Color(0.6, 0.85, 1.0), 0.5)

func height_above_sea() -> float:
	if world == null or world.get("player") == null:
		return 0.0
	return world.player.global_position.y - Player.CAPSULE_HALF_HEIGHT - base_sea()

func status_lines() -> Array:
	var need := int(ceil(flood_h()))
	var now := int(floor(height_above_sea()))
	var tail := "해발 %d m 이상으로 (지금 %d m)" % [need, now]
	match phase:
		HazardEvent.WARNING:
			return ["▲ 해일 — 바닷물이 빠집니다! " + tail]
		HazardEvent.ACTIVE:
			if not arrived:
				return ["▲ 해일 접근 %d m — %s" % [int(front_d), tail]]
			return ["● 침수 — " + tail]
		HazardEvent.COOLDOWN:
			return ["■ 물이 빠지는 중 — 바다 쪽으로 끌려갈 수 있습니다"]
	return []

func warn_text(base: String) -> String:
	return "%s · 해발 %d m 이상으로" % [base, int(ceil(flood_h()))]
