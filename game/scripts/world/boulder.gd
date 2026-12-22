class_name Boulder
extends RigidBody3D
## A rolling boulder (spec v4 §2): disasters shake them loose (quake rockfall). Mass follows the
## volume (basalt-like 2,600 kg/m³ × 4/3 π r³); it rolls down slopes under the planet's gravity
## and, when it runs into the explorer, hurts and pushes in proportion to its momentum m·v.
## At most CAP live at once (CAP_LOW on phones); each one sinks away after LIFE seconds.

const DENSITY := 2600.0         # kg/m³
const DMG_PER_MOMENTUM := 0.0006   # suit % per kg·m/s (a 0.8 m boulder at 4 m/s ≈ 13 %)
const MAX_DMG := 30.0
const MIN_HIT_SPEED := 2.0      # m/s relative: slower boulders only nudge
const EXPLORER_MASS := 120.0    # kg with the suit
const MAX_PUSH := 14.0          # m/s, the biggest shove a hit gives
const HIT_COOLDOWN := 0.8       # s between two hits of the same boulder
const LIFE := 24.0
const CAP := 12
const CAP_LOW := 6
const GROUP := "boulders"
const MODEL := "res://assets/models/props/boulder.glb"   # v4.2: its own worn, rounded Blender boulder

var radius := 0.8
var world: Node = null
var age := 0.0
var _hit_cd := 0.0
var _id := 0
static var _next_id := 0

static func mass_for(r: float) -> float:
	return DENSITY * 4.0 / 3.0 * PI * r * r * r

static func cap(quality: String) -> int:
	return CAP_LOW if quality == "low" else CAP

## Damage (suit %) and the explorer's change of speed (m/s) when a boulder of mass m hits at
## relative speed v: damage proportional to momentum; the shove is the momentum shared in a perfectly
## inelastic collision (m v / (m + M)), capped.
static func hit(m: float, v: float) -> Dictionary:
	if v < MIN_HIT_SPEED:
		return {"dmg": 0.0, "push": 0.0}
	var p := m * v
	return {"dmg": minf(p * DMG_PER_MOMENTUM, MAX_DMG), "push": minf(p / (m + EXPLORER_MASS), MAX_PUSH)}

static func live_count(tree: SceneTree) -> int:
	return tree.get_nodes_in_group(GROUP).size() if tree else 0

## Spawns a boulder of radius r at pos rolling with vel into world (under `parent`), unless the
## quality cap is reached (returns null then).
static func spawn(parent: Node, w: Node, pos: Vector3, vel: Vector3, r: float) -> Boulder:
	if parent == null or not parent.is_inside_tree():
		return null
	if live_count(parent.get_tree()) >= cap(GameState.quality):
		return null
	var b := Boulder.new()
	b.radius = r
	b.world = w
	parent.add_child(b)
	b.global_position = pos
	b.linear_velocity = vel
	b.angular_velocity = Vector3(vel.z, 0.0, -vel.x) / maxf(r, 0.1)
	return b

func _init() -> void:
	add_to_group(GROUP)
	_id = _next_id
	_next_id += 1

func _ready() -> void:
	name = "Boulder%d" % _id
	mass = mass_for(radius)
	var pm := PhysicsMaterial.new()
	pm.friction = 0.9
	pm.bounce = 0.15
	physics_material_override = pm
	continuous_cd = true
	angular_damp = 0.4
	var cs := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = radius
	cs.shape = sh
	add_child(cs)
	if ResourceLoader.exists(MODEL):
		var look := ModelLib.instance_tinted(MODEL, Color("#5b5048"), Color("#ff7a3d"))
		var aabb := AABB()
		for mi in look.find_children("*", "MeshInstance3D", true, false):
			aabb = aabb.merge((mi as MeshInstance3D).get_aabb()) if aabb.size != Vector3.ZERO else (mi as MeshInstance3D).get_aabb()
		var s := radius * 2.1 / maxf(aabb.size[aabb.get_longest_axis_index()], 0.01)
		look.scale = Vector3.ONE * s
		look.position = -aabb.get_center() * s
		add_child(look)

## How near its middle comes to somebody it hits.
func reach() -> float:
	return radius + Player.CAPSULE_RADIUS + 0.35

## The landing's shields turn a boulder back (v4.8.1: they rolled over the spot where the explorer wakes up
## again and carried them off, or killed them once more).
func _stop_at_landing() -> void:
	if world == null or not world.has_method("landing_shields"):
		return
	for s in world.landing_shields():
		var out: Vector2 = Vector2(global_position.x, global_position.z) - s[0]
		var d := out.length()
		if d >= float(s[1]) + reach() or d < 0.01:
			continue
		var n := out / d
		var inward := -Vector2(linear_velocity.x, linear_velocity.z).dot(n)
		if inward > -0.5:   # (one that is inside already is eased out)
			var v := (inward + maxf(inward * 0.25, 0.5)) * n
			linear_velocity += Vector3(v.x, 0.0, v.y)
			angular_velocity *= 0.5

## How fast the boulder itself comes at the explorer (m/s along the line to them): a resting or
## receding boulder hits with 0, however the explorer walks into it (a rock is not a weapon).
static func impact_speed(v: Vector3, to_pl: Vector3) -> float:
	if to_pl.length_squared() < 0.0001:
		return 0.0
	return maxf(0.0, v.dot(to_pl.normalized()))

func _physics_process(dt: float) -> void:
	age += dt
	_hit_cd = maxf(0.0, _hit_cd - dt)
	if age > LIFE:
		freeze = true
		position.y -= dt * 1.5
		if age > LIFE + 2.0:
			queue_free()
		return
	_stop_at_landing()
	var pl = world.get("player") if world else null
	if pl == null:
		return
	if linear_velocity.length() > 1.5:
		# three shared rumble voices for all boulders (each loop key keeps a player alive in Audio)
		Audio.spot("boulder_%d" % (_id % 3), "boulder_roll", global_position, -4.0 + minf(linear_velocity.length(), 10.0) * 0.6, 70.0)
	var to_pl: Vector3 = pl.global_position - global_position
	var sp := impact_speed(linear_velocity, to_pl)
	if _hit_cd <= 0.0 and to_pl.length() < reach() and sp > 0.0:
		var h := hit(mass, sp)
		if h["dmg"] > 0.0:
			_hit_cd = HIT_COOLDOWN
			# no suit resists a blow (v4.6: the armour plate cuts it in apply_damage)
			GameState.apply_damage(h["dmg"] * GameState.resist_factor("impact", true), 0.0, "굴러떨어지는 바위", true)
			Events.screen_flash.emit(Color(1, 0.35, 0.2), 0.5)
			var dir: Vector3 = to_pl.normalized()
			pl.add_impulse(Vector3(dir.x, 0.25, dir.z).normalized() * float(h["push"]))
			if pl.has_method("first_experience"):
				pl.first_experience("boulder", "momentum")
