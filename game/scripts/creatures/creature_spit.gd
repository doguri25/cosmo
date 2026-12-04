extends Node3D
## v4.2 §6.3: the glob a spitter launches when its strike begins (after its windup). It flies a
## ballistic arc toward where the explorer stood at launch — it does not home in, so stepping aside
## dodges it — and hurts only if it reaches the explorer. It bursts on the ground, in water or after
## LIFE seconds.

const LIFE := 3.0
const HIT_R := 0.95             # m from the explorer's capsule centre
const MIN_T := 0.55             # flight time to the target (s): close shots are quick, far ones slower
const MAX_T := 1.25
const SPEED := 15.0

static var _mesh: SphereMesh = null

var velocity := Vector3.ZERO
var gravity := 22.0
var damage := 6.0
var cause := ""
var player: Node3D = null
var hf = null
var hit := false
var done := false
var _t := 0.0
var _mi: MeshInstance3D

## Launch from `from` toward the explorer's position now, with gravity g (game units).
func launch(from: Vector3, target: Vector3, g: float, color: Color) -> void:
	position = from
	gravity = g
	var flight := clampf(from.distance_to(target) / SPEED, MIN_T, MAX_T)
	velocity = (target - from) / flight + Vector3.UP * 0.5 * g * flight
	if _mesh == null:
		_mesh = SphereMesh.new()
		_mesh.radius = 0.16
		_mesh.height = 0.32
		_mesh.radial_segments = 10
		_mesh.rings = 6
	_mi = MeshInstance3D.new()
	_mi.mesh = _mesh
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color.lightened(0.35)
	_mi.material_override = m
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mi)

func step(dt: float) -> void:
	if done:
		return
	_t += dt
	velocity.y -= gravity * dt
	position += velocity * dt
	scale = Vector3.ONE * (1.0 + 0.15 * sin(_t * 30.0))
	if player != null and is_instance_valid(player) and position.distance_to(player.global_position) < HIT_R:
		var w := player.get_parent()
		if w != null and w.get("ui_open") == true:   # a menu is open: the explorer cannot see or dodge it
			_burst()
			return
		hit = true
		GameState.apply_damage(damage, 0.0, cause, true)
		Events.screen_flash.emit(Color(1.0, 0.45, 0.15), 0.3)
		_burst()
		return
	var below: bool = hf != null and position.y < hf.height_at(position.x, position.z)
	var wet: bool = hf != null and position.y < hf.water_level
	if below or wet or _t > LIFE:
		_burst()

func _burst() -> void:
	done = true
	visible = false
	queue_free()

func _process(dt: float) -> void:
	step(dt)
