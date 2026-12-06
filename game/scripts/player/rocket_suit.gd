class_name RocketSuit
extends Node3D
## Rocket suit (spec v3 §7): hold jump in the air to fire. Thrust is the same on every
## planet, so the thrust-to-weight ratio TWR = THRUST / gravity decides whether you climb
## (TWR > 1) or only slow your fall (TWR < 1, e.g. Terminus-b at 1.6 G).

const THRUST := 30.0          # game units (1 G = 22)
const FUEL_MAX := 100.0
const BURN := 28.0            # fuel per second while firing
const RECHARGE := 22.0        # fuel per second on the ground
const RECHARGE_DELAY := 0.4   # seconds after landing before refuelling
const MAX_RISE := 12.0        # m/s climb cap
const ARM_TIME := 0.12        # seconds airborne before the suit fires (a tap is still a jump)

var fuel := FUEL_MAX
var thrusting := false
var _ground_t := 0.0
var _air_t := 0.0
var _flame: CPUParticles3D
var _light: OmniLight3D
var _t := 0.0

## The suit's thrust now (v4.6: by its level, Lv4 = THRUST; 0 without a working suit).
static func thrust() -> float:
	return THRUST * GameState.gear("rocket_suit")

static func twr(gravity_accel: float) -> float:
	return thrust() / maxf(gravity_accel, 0.001)

## v4.6: a working suit fires; its thrust follows its level (Lv4 = THRUST).
static func enabled() -> bool:
	return GameState.gear("rocket_suit") > 0.0

## Advances fuel and returns the upward acceleration to apply this step (0 when idle).
func step(dt: float, jump_held: bool, on_floor: bool) -> float:
	thrusting = false
	if on_floor:
		_air_t = 0.0
		_ground_t += dt
		if _ground_t > RECHARGE_DELAY:
			fuel = minf(FUEL_MAX, fuel + RECHARGE * dt)
		return 0.0
	_ground_t = 0.0
	_air_t += dt
	if not enabled() or not jump_held or fuel <= 0.0 or _air_t < ARM_TIME:
		return 0.0
	fuel = maxf(0.0, fuel - BURN * dt)
	thrusting = true
	var power := thrust()
	GameState.wear("rocket_suit", dt)   # 1 % per 2 s of thrust at Lv1
	return power

func _ready() -> void:
	_flame = CPUParticles3D.new()
	_flame.amount = 48
	_flame.lifetime = 0.35
	_flame.emitting = false
	_flame.direction = Vector3(0, -1, 0)
	_flame.spread = 14.0
	_flame.initial_velocity_min = 6.0
	_flame.initial_velocity_max = 9.0
	_flame.gravity = Vector3.ZERO
	_flame.scale_amount_min = 0.6
	_flame.scale_amount_max = 1.1
	var q := QuadMesh.new()
	q.size = Vector2(0.18, 0.5)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	q.material = m
	_flame.mesh = q
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.4, 1.0])
	g.colors = PackedColorArray([Color(1, 0.95, 0.7, 1), Color(1, 0.5, 0.15, 0.8), Color(0.9, 0.2, 0.1, 0)])
	_flame.color_ramp = g
	add_child(_flame)
	_light = OmniLight3D.new()
	_light.light_color = Color("#ff8a3d")
	_light.omni_range = 6.0
	_light.light_energy = 0.0
	_light.visible = false
	_light.shadow_enabled = false
	add_child(_light)

func _process(dt: float) -> void:
	_t += dt
	if _flame:
		_flame.emitting = thrusting
	if _light:
		_light.visible = thrusting
		_light.light_energy = (2.2 + sin(_t * 47.0) * 0.6) if thrusting else 0.0
	Audio.rocket(thrusting)
