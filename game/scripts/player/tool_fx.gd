class_name ToolFX
extends Node3D
## Tool visuals (spec v3.2 §4.2–4.4), owned by ExplorerTools and added to the world with the
## tool lights. Laser: a bright core inside a soft glow (laser_beam.gdshader), a muzzle flare
## billboard, impact sparks and scorch marks that fade after a few seconds. Capture: a hexagon
## field around the target that tightens with capture_progress (capture_field.gdshader) and
## particles spiralling from the emitter to it. Scanner: a cone of cyan segments.
## Children are top_level (world space). 'low' quality: fewer particles, scorch marks, segments.

const BEAM_SHADER := preload("res://shaders/laser_beam.gdshader")
const FIELD_SHADER := preload("res://shaders/capture_field.gdshader")
const SCORCH_LIFE := 4.0          # seconds a scorch mark stays (it fades over the last FADE)
const SCORCH_FADE := 1.5
const SCORCH_STEP := 0.35         # a new mark once the impact moved this far
const FIELD_LOOSE := 1.6          # field radius / creature radius at 0 % ...
const FIELD_TIGHT := 1.0          # ... and at 100 % capture
const ROSE := Color("#F43F5E")
const CYAN := Color("#38E0F8")

var low := false
var beam: MeshInstance3D          # core layer (ExplorerTools._beam); the glow is its child
var glow: MeshInstance3D
var flare: MeshInstance3D
var hit_flare: MeshInstance3D     # glow where the beam lands
var sparks: CPUParticles3D
var field: MeshInstance3D
var spiral: MultiMeshInstance3D
var cone: MeshInstance3D
var impact_point := Vector3.ZERO
var _beam_mats: Array = []
var _field_mat: ShaderMaterial
var _cone_mat: ShaderMaterial
var _scorch: Array = []           # [{node, mat, age, creature, local}]
var _scorch_next := 0
var _last_scorch := Vector3.INF
var _t := 0.0

func _init() -> void:
	name = "ToolFX"
	low = GameState.quality == "low"
	_build_beam()
	_build_flare()
	_build_sparks()
	_build_scorch()
	_build_field()
	_build_spiral()
	_build_cone()
	for c in get_children():
		c.top_level = true
		c.visible = c == sparks   # sparks stay visible; `emitting` turns them on and off
		if c is GeometryInstance3D:
			c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

static func beam_material(core: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = BEAM_SHADER
	m.set_shader_parameter("core", 1.0 if core else 0.0)
	m.set_shader_parameter("width", 0.07 if core else 0.36)
	m.set_shader_parameter("edge_power", 1.4 if core else 2.2)
	m.set_shader_parameter("intensity", 1.0 if core else 0.85)
	m.set_shader_parameter("pulse", 0.12 if core else 0.22)
	return m

func _build_beam() -> void:
	# unit quads along local Y (ExplorerTools stretches the core from the emitter to the impact);
	# the shader turns them about the beam axis toward the camera
	beam = MeshInstance3D.new()
	beam.name = "LaserCore"
	var cm := QuadMesh.new()
	cm.size = Vector2(1, 1)
	cm.material = beam_material(true)
	beam.mesh = cm
	beam.extra_cull_margin = 2.0
	add_child(beam)
	glow = MeshInstance3D.new()
	glow.name = "LaserGlow"
	var gm := QuadMesh.new()
	gm.size = Vector2(1, 1)
	gm.material = beam_material(false)
	glow.mesh = gm
	glow.extra_cull_margin = 2.0
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.add_child(glow)   # follows the core's transform
	_beam_mats = [cm.material, gm.material]

## Soft round sprite: white centre, coloured ring, transparent edge.
static func radial_texture(inner: Color, outer: Color, size: int = 64) -> GradientTexture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.18, 0.55, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 1), inner, Color(outer, 0.35), Color(outer, 0.0)])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(0.5, 0.0)
	t.width = size
	t.height = size
	return t

static func sprite_material(inner: Color, outer: Color, billboard: bool = true) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.no_depth_test = false
	m.disable_fog = true
	m.albedo_texture = radial_texture(inner, outer)
	m.vertex_color_use_as_albedo = true
	if billboard:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	return m

func _build_flare() -> void:
	flare = MeshInstance3D.new()
	flare.name = "MuzzleFlare"
	var q := QuadMesh.new()
	q.size = Vector2(0.09, 0.09)   # 0.3 m from the eye: small in the world, big on screen
	q.material = sprite_material(Color("#FFB4C0"), ROSE)
	flare.mesh = q
	add_child(flare)
	hit_flare = MeshInstance3D.new()
	hit_flare.name = "ImpactFlare"
	var hq := QuadMesh.new()
	hq.size = Vector2(0.9, 0.9)
	var hm := sprite_material(Color("#FFD0B0"), ROSE)
	hm.no_depth_test = true   # a flash at the burn point, seen even where it sinks into a body
	hq.material = hm
	hit_flare.mesh = hq
	add_child(hit_flare)

func _build_sparks() -> void:
	sparks = CPUParticles3D.new()
	sparks.name = "ImpactSparks"
	sparks.amount = 14 if low else 42
	sparks.lifetime = 0.38
	sparks.emitting = false
	sparks.local_coords = false
	sparks.direction = Vector3.UP
	sparks.spread = 55.0
	sparks.initial_velocity_min = 2.5
	sparks.initial_velocity_max = 6.5
	sparks.gravity = Vector3(0, -16.0, 0)
	sparks.damping_min = 1.5
	sparks.damping_max = 4.0
	sparks.scale_amount_min = 0.5
	sparks.scale_amount_max = 1.1
	var shrink := Curve.new()
	shrink.add_point(Vector2(0.0, 1.0))
	shrink.add_point(Vector2(1.0, 0.15))
	sparks.scale_amount_curve = shrink
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.3, 0.65, 1.0])
	ramp.colors = PackedColorArray([Color(1, 1, 0.9, 1), Color("#FFC36B"), Color("#FB7185"), Color(0.6, 0.05, 0.15, 0)])
	sparks.color_ramp = ramp
	var q := QuadMesh.new()
	q.size = Vector2(0.11, 0.11)
	var m := sprite_material(Color("#FFE7B0"), Color("#FB7185"))
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	q.material = m
	sparks.mesh = q
	add_child(sparks)

func _build_scorch() -> void:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.35, 0.7, 1.0])
	g.colors = PackedColorArray([Color(0.02, 0.01, 0.01, 0.92), Color(0.05, 0.03, 0.03, 0.75), Color(0.08, 0.06, 0.05, 0.3), Color(0.1, 0.08, 0.06, 0.0)])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	var ember_tex := radial_texture(Color("#FFB070"), Color("#FF5A2A"), 32)
	for i in (5 if low else 10):
		var mi := MeshInstance3D.new()
		mi.name = "Scorch%d" % i
		var pm := PlaneMesh.new()
		pm.size = Vector2(0.75, 0.75)
		mi.mesh = pm
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_texture = tex
		m.roughness = 1.0
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		mi.material_override = m
		add_child(mi)
		# the hot centre: an unshaded additive glow that cools first (unshaded, so the world's
		# emissive pulse leaves it alone)
		var em := MeshInstance3D.new()
		var ep := PlaneMesh.new()
		ep.size = Vector2(0.32, 0.32)
		em.mesh = ep
		var emat := StandardMaterial3D.new()
		emat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		emat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		emat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		emat.albedo_texture = ember_tex
		emat.cull_mode = BaseMaterial3D.CULL_DISABLED
		emat.disable_fog = true
		em.material_override = emat
		em.position.y = 0.01
		em.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.add_child(em)
		_scorch.append({"node": mi, "mat": m, "ember": emat, "age": SCORCH_LIFE, "creature": null, "local": Vector3.ZERO})

func _build_field() -> void:
	field = MeshInstance3D.new()
	field.name = "CaptureField"
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 20 if low else 32
	sm.rings = 10 if low else 16
	_field_mat = ShaderMaterial.new()
	_field_mat.shader = FIELD_SHADER
	_field_mat.set_shader_parameter("field_color", CYAN)
	sm.material = _field_mat
	field.mesh = sm
	add_child(field)

func _build_spiral() -> void:
	spiral = MultiMeshInstance3D.new()
	spiral.name = "CaptureSpiral"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	q.material = sprite_material(Color("#A5F3FC"), CYAN, false)
	mm.mesh = q
	mm.instance_count = 12 if low else 30
	mm.visible_instance_count = 0
	spiral.multimesh = mm
	add_child(spiral)

func _build_cone() -> void:
	cone = MeshInstance3D.new()
	cone.name = "ScanCone"
	var cm := CylinderMesh.new()
	cm.top_radius = 0.02
	cm.bottom_radius = 1.0
	cm.height = 1.0
	cm.radial_segments = 16 if low else 28
	cm.rings = 1
	cm.cap_top = false
	cm.cap_bottom = false
	_cone_mat = ShaderMaterial.new()
	_cone_mat.shader = BEAM_SHADER
	_cone_mat.set_shader_parameter("beam_color", CYAN)
	_cone_mat.set_shader_parameter("segments", 0.9)
	_cone_mat.set_shader_parameter("pulse", 0.0)
	_cone_mat.set_shader_parameter("intensity", 0.6 if low else 1.0)
	cm.material = _cone_mat
	cone.mesh = cm
	add_child(cone)

## Places a unit cylinder (top = `from`) so it spans from -> to, radius scaled by r.
static func span(n: Node3D, from: Vector3, to: Vector3, r: float = 1.0) -> void:
	var dir := to - from
	if dir.length() < 0.01:   # pressed against a wall: keep look_at away from a zero direction
		dir = Vector3(0, 0, -0.01)
		to = from + dir
	var l := dir.length()
	n.global_position = (from + to) * 0.5
	n.scale = Vector3.ONE
	# (from the direction, not look_at: 600 m out two points a centimetre apart are the same to it)
	n.global_basis = Basis.looking_at(dir, Vector3.UP if absf(dir.normalized().y) < 0.99 else Vector3.RIGHT)
	n.rotate_object_local(Vector3.RIGHT, PI / 2)   # the cylinder's top (UV.y = 0) at `from`
	n.scale = Vector3(r, l, r)

# ------------------------------------------------------------------ per frame
## laser: {firing, from, to, normal, kind ("none" | "surface" | "creature"), creature}
func update_laser(s: Dictionary, cam: Camera3D, dt: float) -> void:
	_t += dt
	var firing: bool = s["firing"]
	var hit: bool = firing and s["kind"] != "none"
	impact_point = s["to"]
	glow.visible = firing
	flare.visible = firing
	if firing:
		var len_m: float = (s["to"] - s["from"]).length()
		for m in _beam_mats:
			(m as ShaderMaterial).set_shader_parameter("beam_len", len_m)
		var fwd := -cam.global_transform.basis.z
		flare.global_position = s["from"] + fwd * 0.03
		var k := 0.85 + 0.35 * sin(_t * 61.0) * sin(_t * 23.0)
		flare.scale = Vector3.ONE * k
	sparks.emitting = hit
	hit_flare.visible = hit
	if hit:
		hit_flare.global_position = s["to"] + (s["normal"] as Vector3) * 0.15
		hit_flare.scale = Vector3.ONE * (0.8 + 0.4 * absf(sin(_t * 37.0)))
		sparks.global_position = s["to"]
		var n: Vector3 = s["normal"]
		sparks.direction = n
		_leave_scorch(s)
	_age_scorch(dt)

func _leave_scorch(s: Dictionary) -> void:
	var p: Vector3 = s["mark"]
	if p.distance_to(_last_scorch) < SCORCH_STEP:
		var fresh := false
		for e in _scorch:   # still burning the same spot: keep that mark fresh
			if (e["node"] as Node3D).visible and (e["node"] as Node3D).global_position.distance_to(p) < SCORCH_STEP * 1.5:
				e["age"] = 0.0
				fresh = true
		if fresh:
			return
	_last_scorch = p
	var e: Dictionary = _scorch[_scorch_next]
	_scorch_next = (_scorch_next + 1) % _scorch.size()
	var n: Vector3 = s["normal"]
	var mi: MeshInstance3D = e["node"]
	var y := n.normalized()
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	var b := Basis(x, y, x.cross(y)).rotated(y, randf() * TAU)
	var size := 0.6 + randf() * 0.5
	# lifted off the surface: the visible terrain mesh can sit a little above its collider
	mi.global_transform = Transform3D(b.scaled(Vector3(size, 1, size)), p + y * 0.08)
	mi.visible = true
	e["age"] = 0.0
	e["creature"] = s["creature"]
	if s["creature"] != null:
		e["local"] = (s["creature"] as Node3D).global_transform.affine_inverse() * mi.global_transform.origin

func _age_scorch(dt: float) -> void:
	for e in _scorch:
		var mi: MeshInstance3D = e["node"]
		if not mi.visible:
			continue
		e["age"] += dt
		var c = e["creature"]
		if c != null:
			if not is_instance_valid(c) or not c.visible:
				mi.visible = false
				continue
			mi.global_position = (c as Node3D).global_transform * e["local"]
		var age: float = e["age"]
		if age >= SCORCH_LIFE:
			mi.visible = false
			continue
		var m: StandardMaterial3D = e["mat"]
		m.albedo_color.a = clampf((SCORCH_LIFE - age) / SCORCH_FADE, 0.0, 1.0)
		(e["ember"] as StandardMaterial3D).albedo_color.a = clampf(1.0 - age / 0.8, 0.0, 1.0)   # the ember cools first

## Visible scorch marks (tests).
func scorch_count() -> int:
	var n := 0
	for e in _scorch:
		if (e["node"] as Node3D).visible:
			n += 1
	return n

## capture: {on, from, creature, progress, resist}
func update_capture(s: Dictionary, cam: Camera3D, dt: float) -> void:
	var c = s["creature"]
	var on: bool = s["on"] and c != null
	field.visible = on
	spiral.visible = on
	spiral.multimesh.visible_instance_count = spiral.multimesh.instance_count if on else 0
	if not on:
		return
	var cr := c as Creature
	var prog: float = s["progress"]
	var resist: bool = s["resist"]
	var centre := cr.aim_point()
	var r := cr.radius * lerpf(FIELD_LOOSE, FIELD_TIGHT, prog) * (1.0 + 0.03 * sin(_t * 9.0))
	field.global_position = centre
	field.rotation.y = _t * 0.6
	field.scale = Vector3.ONE * r
	_field_mat.set_shader_parameter("progress", prog)
	_field_mat.set_shader_parameter("unstable", 1.0 if resist else 0.0)
	_field_mat.set_shader_parameter("field_color", ROSE if resist else CYAN)
	# spiral: sprites riding a helix from the emitter to the field's near side
	var from: Vector3 = s["from"]
	var to := centre + (from - centre).normalized() * r
	var axis := to - from
	var ax := axis.normalized()
	var side := ax.cross(Vector3.UP if absf(ax.y) < 0.95 else Vector3.RIGHT).normalized()
	var up := side.cross(ax)
	var cb := cam.global_transform.basis
	var mm := spiral.multimesh
	var n := mm.instance_count
	for i in n:
		var f := fmod(float(i) / n + _t * 0.9, 1.0)
		var ang := f * TAU * 3.0 + _t * 7.0 + float(i % 2) * PI
		var rad := (0.04 + 0.32 * sin(f * PI)) * (0.6 + 0.4 * (1.0 - prog)) * f
		var p := from + axis * f + (side * cos(ang) + up * sin(ang)) * rad
		var sz := 0.015 + 0.14 * f   # small by the emitter (right at the eye), larger toward the target
		mm.set_instance_transform(i, Transform3D(cb.scaled(Vector3.ONE * sz), p))

## scanner: {on, from, to, radius}
func update_scan(s: Dictionary) -> void:
	cone.visible = s["on"]
	if not cone.visible:
		return
	var from: Vector3 = s["from"]
	var to: Vector3 = s["to"]
	span(cone, from, to, s["radius"])
	_cone_mat.set_shader_parameter("beam_len", from.distance_to(to))

# ------------------------------------------------------------------ capture dissolve
## v4.2 §8: the dissolve's sprite (quad + soft material) per colour, made once a session (kept with
## Warmup's shared assets), so a capture creates no material: its shader is the capture spiral's,
## warm since the landing.
static func dissolve_quad(color: Color) -> QuadMesh:
	var key := "dissolve:" + color.to_html()
	if not Warmup.shared.has(key):
		var q := QuadMesh.new()
		q.size = Vector2(1, 1)
		q.material = sprite_material(color.lightened(0.5), color, false)
		Warmup.shared[key] = q
	return Warmup.shared[key]

## A captured creature breaks into particles that are drawn into the capture device
## (Creature._vanish for the "captured" state). sink() returns the device position.
static func dissolve(parent: Node, c: Creature, color: Color, sink: Callable) -> Dissolve:
	var d := Dissolve.new()
	d.name = "CaptureDissolve"
	parent.add_child(d, true)
	d.setup(c, color, sink, GameState.quality == "low")
	return d

class Dissolve extends MultiMeshInstance3D:
	var sink: Callable
	var _p: Array = []         # [{start, ctrl, delay, dur}]
	var _t := 0.0
	var _col := Color.WHITE
	var _fallback := Vector3.ZERO

	func setup(c: Creature, color: Color, sink_fn: Callable, low: bool) -> void:
		top_level = true
		global_transform = Transform3D.IDENTITY
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sink = sink_fn
		_col = color
		var centre := c.aim_point()
		_fallback = centre + Vector3(0, 6, 0)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = ToolFX.dissolve_quad(color)
		mm.instance_count = 16 if low else 44
		multimesh = mm
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		var target := _sink()
		for i in mm.instance_count:
			var dir := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.7, 1), rng.randf_range(-1, 1)).normalized()
			var start := centre + dir * c.radius * rng.randf_range(0.2, 0.95)
			var ctrl := start.lerp(target, 0.45) + Vector3(0, c.radius * rng.randf_range(0.4, 1.2), 0) + dir * c.radius * 0.4
			_p.append({"start": start, "ctrl": ctrl, "delay": rng.randf_range(0.0, 0.25), "dur": rng.randf_range(0.5, 0.8), "size": rng.randf_range(0.1, 0.2)})
		step(0.0)

	func _sink() -> Vector3:
		return sink.call() if sink.is_valid() else _fallback

	func _pos(p: Dictionary, target: Vector3) -> Vector3:
		var s := clampf((_t - float(p["delay"])) / float(p["dur"]), 0.0, 1.0)
		s *= s   # accelerates into the device
		var a: Vector3 = p["start"]
		var b: Vector3 = p["ctrl"]
		return a.lerp(b, s).lerp(b.lerp(target, s), s)

	func step(dt: float) -> void:
		_t += dt
		var target := _sink()
		var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
		var cb := cam.global_transform.basis if cam else Basis.IDENTITY
		var done := true
		for i in _p.size():
			var p: Dictionary = _p[i]
			var s := clampf((_t - float(p["delay"])) / float(p["dur"]), 0.0, 1.0)
			if s < 1.0:
				done = false
			var sz: float = float(p["size"]) * (1.0 - s * 0.8) * (0.0 if s >= 1.0 else 1.0)
			multimesh.set_instance_transform(i, Transform3D(cb.scaled(Vector3.ONE * maxf(sz, 0.0001)), _pos(p, target)))
			multimesh.set_instance_color(i, _col.lerp(ToolFX.CYAN, s))
		if done and dt > 0.0:
			queue_free()

	## Mean distance of the particles still flying to the device (tests).
	func mean_distance_to_sink() -> float:
		var target := _sink()
		var sum := 0.0
		for p in _p:
			sum += _pos(p, target).distance_to(target)
		return sum / maxf(1.0, float(_p.size()))

	func _process(dt: float) -> void:
		step(dt)
