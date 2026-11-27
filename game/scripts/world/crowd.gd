class_name Crowd
extends Node3D
## Market crowd (spec v3 §9): citizens walk closed paths, pause at stalls and wait for the
## player. Drawn with one MultiMesh per citizen type and body part (Body, Leg_L, Leg_R,
## Arm_L, Arm_R — origins at the joints, see tools/blender/gen_v3_assets.py), so 60 people
## cost ~20 draw calls. Limbs swing in code; Skin is tinted per person through instance colour.

const TYPES := ["colonist", "trader", "alien", "porter"]
const TYPE_WEIGHT := [0.36, 0.28, 0.2, 0.16]
const PARTS := ["Body", "Leg_L", "Leg_R", "Arm_L", "Arm_R"]
const MODEL := "res://assets/models/citizens/citizen_%s.glb"
const MAX_OFFSET := 1.4          # lateral spread around the path centre line (m)
const SKINS := ["#f1c27d", "#c68642", "#8d5524", "#e0ac69", "#a7f3d0", "#c4b5fd", "#93c5fd", "#fca5a5", "#fde68a"]

var paths: Array = []            # Array of PackedVector2Array (closed loops)
var people: Array = []           # {type, path, s, speed, offset, pause, phase, pos, yaw, color}
var hf = null
var player: Node3D = null
var _len: Array = []             # path lengths
var _parts := {}                 # type -> {part -> {"xform": Transform3D}}
var _mm := {}                    # type -> {part -> MultiMesh}
var _index := {}                 # person index -> instance index within its type
var _stops: Array = []           # Vector2 stall fronts where people like to pause

func count() -> int:
	return people.size()

static func distance_to_path(p: Vector2, path: PackedVector2Array) -> float:
	var best := INF
	for i in path.size():
		var a := path[i]
		var b := path[(i + 1) % path.size()]
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)))
	return best

func setup(loops: Array, n: int, field, pl: Node3D, stops: Array = [], seed_value: int = 77) -> void:
	paths = loops
	hf = field
	player = pl
	_stops = stops
	for path in paths:
		var L := 0.0
		for i in path.size():
			L += path[i].distance_to(path[(i + 1) % path.size()])
		_len.append(L)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var per_type := {}
	for i in n:
		var t := _pick_type(rng)
		_index[i] = per_type.get(t, 0)
		per_type[t] = per_type.get(t, 0) + 1
		var pi := i % paths.size()
		people.append({"type": t, "path": pi, "s": rng.randf() * float(_len[pi]),
			"speed": rng.randf_range(1.0, 1.6) * (0.8 if t == "porter" else 1.0) * (1.15 if t == "alien" else 1.0),
			"offset": rng.randf_range(-MAX_OFFSET, MAX_OFFSET), "pause": 0.0, "phase": rng.randf() * TAU,
			"pos": Vector3.ZERO, "yaw": 0.0, "color": Color(SKINS[rng.randi() % SKINS.size()]),
			"rng": rng.randi()})
	for t in per_type:
		_build_type(t, int(per_type[t]))
	_process(0.0)

func _pick_type(rng: RandomNumberGenerator) -> String:
	var x := rng.randf()
	for i in TYPES.size():
		x -= TYPE_WEIGHT[i]
		if x <= 0.0:
			return TYPES[i]
	return TYPES[-1]

## Loads one citizen model and makes a MultiMesh per part with `n` instances.
func _build_type(t: String, n: int) -> void:
	var path := MODEL % t
	if not ResourceLoader.exists(path):
		return
	var root: Node3D = (load(path) as PackedScene).instantiate()
	_parts[t] = {}
	_mm[t] = {}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var part := _part_name(mi)
		if part == "":
			continue
		var xf := Transform3D.IDENTITY
		var node: Node = mi
		while node != root and node is Node3D:
			xf = (node as Node3D).transform * xf
			node = node.get_parent()
		_parts[t][part] = {"xform": xf}
		var mesh: Mesh = mi.mesh.duplicate()
		for s in mesh.get_surface_count():
			mesh.surface_set_material(s, _material(mesh.surface_get_material(s)))
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
		mm.instance_count = n
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%s" % [t, part]
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
		_mm[t][part] = mm
	root.free()

func _part_name(mi: Node) -> String:
	for n in [mi, mi.get_parent()]:
		if n:
			for p in PARTS:
				if String(n.name).begins_with(p):
					return p
	return ""

## Skin follows the per-person instance colour; glow stays emissive; others keep their colour.
func _material(base: Material) -> Material:
	var nm := base.resource_name if base else ""
	var m := StandardMaterial3D.new()
	m.roughness = 0.75
	if nm.begins_with("Skin"):
		m.albedo_color = Color.WHITE
		m.vertex_color_use_as_albedo = true
	elif nm.begins_with("Glow"):
		m.albedo_color = Color("#7dd3fc")
		m.emission_enabled = true
		m.emission = Color("#7dd3fc")
		m.emission_energy_multiplier = 1.4
	elif base is BaseMaterial3D:
		m.albedo_color = (base as BaseMaterial3D).albedo_color
	return m

func _point(pi: int, s: float, offset: float) -> Array:
	var path: PackedVector2Array = paths[pi]
	var L: float = _len[pi]
	s = fposmod(s, L)
	for i in path.size():
		var a := path[i]
		var b := path[(i + 1) % path.size()]
		var seg := a.distance_to(b)
		if s <= seg or i == path.size() - 1:
			var dir := (b - a).normalized()
			var side := Vector2(-dir.y, dir.x)
			return [a + dir * clampf(s, 0.0, seg) + side * offset, dir]
		s -= seg
	return [path[0], Vector2(0, 1)]

func _process(dt: float) -> void:
	var pp := player.global_position if player and is_instance_valid(player) else Vector3(1e6, 0, 1e6)
	for i in people.size():
		var p: Dictionary = people[i]
		var moving := true
		if p["pause"] > 0.0:
			p["pause"] = maxf(0.0, p["pause"] - dt)
			moving = false
		# wait for the player standing just ahead
		var fwd := Vector3(sin(p["yaw"]), 0, cos(p["yaw"]))
		var to_pl := Vector3(pp.x - p["pos"].x, 0, pp.z - p["pos"].z)
		if to_pl.length() < 1.8 and to_pl.normalized().dot(fwd) > 0.3:
			moving = false
		if moving:
			p["s"] = p["s"] + p["speed"] * dt
			p["phase"] = p["phase"] + dt * p["speed"] * 4.2
			# browse: sometimes stop in front of a stall
			for st in _stops:
				if Vector2(p["pos"].x, p["pos"].z).distance_to(st) < 1.2 and (int(p["s"] * 7.0 + p["rng"]) % 9) == 0:
					p["pause"] = 2.0 + float(p["rng"] % 4)
					break
		var at: Array = _point(p["path"], p["s"], p["offset"])
		var xz: Vector2 = at[0]
		var dir: Vector2 = at[1]
		var y: float = hf.height_at(xz.x, xz.y) if hf else 0.0
		p["pos"] = Vector3(xz.x, y, xz.y)
		p["yaw"] = lerp_angle(p["yaw"], atan2(dir.x, dir.y), clampf(dt * 6.0, 0.0, 1.0)) if dt > 0.0 else atan2(dir.x, dir.y)
		_draw(i, p, moving)

func _draw(i: int, p: Dictionary, moving: bool) -> void:
	var t: String = p["type"]
	if not _mm.has(t):
		return
	var k: int = _index[i]
	var swing := sin(p["phase"]) * (0.6 if moving else 0.0)
	var bob := absf(sin(p["phase"])) * (0.05 if moving else 0.0)
	var root := Transform3D(Basis(Vector3.UP, p["yaw"] + PI), p["pos"] + Vector3(0, bob, 0))
	for part in _mm[t]:
		var rest: Transform3D = _parts[t][part]["xform"]
		var a := 0.0
		match part:
			"Leg_L": a = swing
			"Leg_R": a = -swing
			"Arm_L": a = -swing * 0.7
			"Arm_R": a = swing * 0.7
		var xf := root * rest * Transform3D(Basis(Vector3.RIGHT, a), Vector3.ZERO)
		var mm: MultiMesh = _mm[t][part]
		mm.set_instance_transform(k, xf)
		mm.set_instance_color(k, p["color"])
