extends Node3D
## Warp sequence: the Arcadia cruiser (3dassets.dev CC0) through star streaks toward
## the destination planet, then loads the planet surface.

const Planets = preload("res://data/planets.gd")

var target := "aether"
var _t := 0.0
var _dur := 4.0
var _ship: Node3D
var _planet: MeshInstance3D
var _streaks: CPUParticles3D
var _label: Label
var _bar: ProgressBar
var _done := false

func _ready() -> void:
	target = get_tree().get_meta("warp_target", "aether")
	_dur = Travel.duration()
	Audio.stop_all()
	Audio.warp_sequence(_dur)
	var p: Dictionary = Planets.get_planet(target)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.005, 0.02)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.4, 0.45, 0.55)
	env.glow_enabled = true
	env.glow_intensity = 0.8
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, 40, 0)
	add_child(sun)
	var cam := Camera3D.new()
	cam.position = Vector3(6, 3, 14)
	add_child(cam)
	cam.look_at_from_position(cam.position, Vector3(0, 0, -6))
	_ship = load("res://assets/thirdparty/cruiser_core.glb").instantiate()
	_ship.rotation.y = PI
	add_child(_ship)
	var engine := OmniLight3D.new()
	engine.light_color = Color("#7dd3fc")
	engine.omni_range = 12.0
	engine.light_energy = 4.0
	engine.position = Vector3(0, 0.5, 10)
	add_child(engine)
	_planet = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 40.0
	sm.height = 80.0
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(p["ground"]["mid"])
	pm.emission_enabled = true
	pm.emission = Color(p["weather"]["clear"]["sky_bot"]) * 0.35
	pm.albedo_texture = Water.noise_tex()
	sm.material = pm
	_planet.mesh = sm
	_planet.position = Vector3(0, -10, -900)
	add_child(_planet)
	_streaks = CPUParticles3D.new()
	_streaks.amount = 500
	_streaks.lifetime = 0.8
	_streaks.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_streaks.emission_box_extents = Vector3(60, 40, 10)
	_streaks.position = Vector3(0, 0, -120)
	_streaks.direction = Vector3(0, 0, 1)
	_streaks.spread = 0.0
	_streaks.gravity = Vector3.ZERO
	_streaks.initial_velocity_min = 180.0
	_streaks.initial_velocity_max = 260.0
	var q := QuadMesh.new()
	q.size = Vector2(0.08, 6.0)
	var qm := StandardMaterial3D.new()
	qm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	qm.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	qm.albedo_color = Color(0.75, 0.9, 1.0)
	q.material = qm
	_streaks.mesh = q
	_streaks.rotation_degrees = Vector3.ZERO
	add_child(_streaks)
	var ui := CanvasLayer.new()
	add_child(ui)
	var v := VBoxContainer.new()
	v.anchor_left = 0.5
	v.anchor_right = 0.5
	v.anchor_top = 1.0
	v.anchor_bottom = 1.0
	v.offset_left = -260
	v.offset_right = 260
	v.offset_top = -130
	ui.add_child(v)
	_label = UIStyle.label("아르카디아호 워프 중 · 목적지 %s (%.1f광년)" % [p["name"], p["science"]["dist_ly"]], 18, Color.WHITE)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_label)
	var sub := UIStyle.label(p["desc"], 13, UIStyle.MUTED)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.custom_minimum_size = Vector2(520, 0)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(sub)
	_bar = UIStyle.bar(UIStyle.VIOLET)
	v.add_child(_bar)

func _process(dt: float) -> void:
	_t += dt
	var f := clampf(_t / _dur, 0.0, 1.0)
	_bar.value = f * 100.0
	_ship.position.y = sin(_t * 3.0) * 0.15
	_ship.rotation.z = sin(_t * 1.7) * 0.05
	_planet.position.z = lerpf(-900.0, -140.0, f * f)
	_planet.rotation.y += dt * 0.2
	if f >= 1.0 and not _done:
		_done = true
		var t := get_tree()
		t.set_meta("next_planet", target)
		t.set_meta("spawn_at", "")
		t.change_scene_to_file("res://scenes/world.tscn")
