class_name GravityLab
extends Node3D
## Drop experiment next to every landing pod (spec v3 §6.7): a ball falls 10 m in real
## time under the planet's gravity; the fall time gives g = 2h/t². Results go to
## GameState.experiments and the academy's experiment log.

const HEIGHT := 10.0          # metres
const EARTH_G := 9.81         # m/s²
const PERSON_KG := 70.0

var planet: Dictionary = {}
var running := false
var _t := 0.0
var _fall := 0.0
var _ball: MeshInstance3D
var _label: Label3D

## Weight on a world of g (G) for a 70 kg person, in kilogram-force.
static func weight_kg(g: float) -> int:
	return int(round(PERSON_KG * g))

## Seconds to fall h metres at g (G).
static func fall_time(h: float, g: float) -> float:
	return sqrt(2.0 * h / (EARTH_G * maxf(g, 0.001)))

## Gravity in m/s² from a drop of h metres taking t seconds.
static func measured_g(h: float, t: float) -> float:
	return 2.0 * h / (t * t)

func setup(p: Dictionary, base: Vector3) -> void:
	planet = p
	position = base
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#94a3b8")
	mat.metallic = 0.6
	mat.roughness = 0.35
	var pole := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.12
	cm.bottom_radius = 0.16
	cm.height = HEIGHT + 1.0
	cm.material = mat
	pole.mesh = cm
	pole.position = Vector3(-0.9, (HEIGHT + 1.0) * 0.5, 0)
	add_child(pole)
	var arm := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.2, 0.15, 0.15)
	bm.material = mat
	arm.mesh = bm
	arm.position = Vector3(-0.35, HEIGHT + 0.45, 0)
	add_child(arm)
	var pad := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.9
	pm.bottom_radius = 1.0
	pm.height = 0.12
	var padm := StandardMaterial3D.new()
	padm.albedo_color = Color("#fbbf24")
	padm.emission_enabled = true
	padm.emission = Color("#fbbf24")
	padm.emission_energy_multiplier = 0.6
	pm.material = padm
	pad.mesh = pm
	pad.position = Vector3(0, 0.06, 0)
	add_child(pad)
	_ball = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.25
	sm.height = 0.5
	var ballm := StandardMaterial3D.new()
	ballm.albedo_color = Color("#38e0f8")
	ballm.emission_enabled = true
	ballm.emission = Color("#38e0f8")
	ballm.emission_energy_multiplier = 1.4
	sm.material = ballm
	_ball.mesh = sm
	add_child(_ball)
	_label = ModelLib.label3d("중력 실험기\n높이 10 m", 32, Color("#fde68a"))
	_label.position = Vector3(0, HEIGHT + 1.6, 0)
	_label.visibility_range_end = 70.0
	Legible.read_from(_label, 35.0)   # (over the tower)
	add_child(_label)
	_reset_ball()

func _g() -> float:
	return float(planet.get("gravity_g", 1.0))

func _reset_ball() -> void:
	_ball.position = Vector3(0, HEIGHT + 0.25, 0)

func start() -> void:
	if running:
		return
	running = true
	_t = 0.0
	_fall = fall_time(HEIGHT, _g())
	_reset_ball()
	_label.text = "낙하 중…"
	Audio.play("ui_click", -6.0)

func _process(dt: float) -> void:
	if not running:
		return
	_t += dt
	var y := HEIGHT - 0.5 * EARTH_G * _g() * _t * _t
	if _t >= _fall:
		y = 0.0
		running = false
		_finish()
	_ball.position.y = maxf(y, 0.0) + 0.25

func _finish() -> void:
	var g_meas := measured_g(HEIGHT, _fall)
	var pid: String = planet.get("id", GameState.current_planet)
	GameState.experiments[pid] = {"t": _fall, "g": g_meas}
	_label.text = "낙하 %.2f초\ng = 2h/t² = %.2f m/s²" % [_fall, g_meas]
	Audio.play("hit", -10.0)
	Events.notify("중력 실험: 10 m 낙하 %.2f초 → g = %.2f m/s² (지구의 %.2f배)" % [_fall, g_meas, g_meas / EARTH_G])
	var tw := create_tween()
	tw.tween_interval(2.5)
	tw.tween_callback(func():
		if not running:
			_reset_ball())
