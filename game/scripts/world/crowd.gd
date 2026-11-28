class_name Crowd
extends Node3D
## Market crowd (spec v3 §9): citizens walk closed paths, pause at stalls and step aside
## around the player (a smooth lateral dodge that never leaves the path band, then back).
## Drawn with one MultiMesh per citizen type and body part (Body, Leg_L, Leg_R,
## Arm_L, Arm_R — origins at the joints, see tools/blender/gen_v3_assets.py), so 60 people
## cost ~20 draw calls. Limbs swing in code; Skin is tinted per person through instance colour.

const TYPES := ["colonist", "trader", "alien", "porter", "raccoon", "fox", "rabbit"]
const TYPE_WEIGHT := [0.25, 0.2, 0.14, 0.11, 0.11, 0.1, 0.09]   # v3.2 §5.3: about 30 % animal-folk
const SPEED := {"porter": 0.8, "alien": 1.15, "raccoon": 0.85, "rabbit": 1.1}
const PARTS := ["Body", "Leg_L", "Leg_R", "Arm_L", "Arm_R", "Tail"]
const MODEL := "res://assets/models/citizens/citizen_%s.glb"
const MAX_OFFSET := 1.4          # lateral spread around the path centre line (m)
const UPDATE_RANGE := 120.0      # spec v3 §12: citizens only update within 120 m of the player
const DRAW_RANGE := 160.0
const CLEAR := 1.0               # lateral distance kept from the player's centre while passing (m)
const LOOK_AHEAD := 3.2          # start stepping aside when the player stands this far ahead
const BLOCK := 1.8               # closer than this and not yet clear: wait (old yield rule)
const DODGE_SPEED := 1.1         # lateral speed of a sidestep (m/s)
const DODGE_MARGIN := 0.15       # a dodge may reach MAX_OFFSET + this from the path centre line
const DODGE_TURN := 1.6          # the dodge's side direction follows a turning lane at this rate (rad/s)
## Fur palettes of the animal-folk (their "Skin" material is the fur).
const FUR := {
	"raccoon": ["#8a8d93", "#6f7278", "#a3a29e", "#7d746a"],
	"fox": ["#e0782f", "#c8551e", "#d99a5b", "#b9bcc4"],
	"rabbit": ["#e9e1d4", "#c9a98a", "#8f7a66", "#f4f1ec"],
}
const SKINS := ["#f1c27d", "#c68642", "#8d5524", "#e0ac69", "#a7f3d0", "#c4b5fd", "#93c5fd", "#fca5a5", "#fde68a"]

var paths: Array = []            # Array of PackedVector2Array (closed loops)
var people: Array = []           # {type, path, loop, len, s, speed, offset, pause, phase, pos, yaw, color,
                                 #  dir (path heading), lat (own lane vs centre line),
                                 #  side (dodge, m), n (dodge direction), dodge (= n * side)}
var hf = null
var player: Node3D = null
var _len: Array = []             # path lengths
var _parts := {}                 # type -> {part -> {"xform": Transform3D}}
var _mm := {}                    # type -> {part -> MultiMesh}
var _index := {}                 # person index -> instance index within its type
var _stops: Array = []           # Vector2 stall fronts where people like to pause
var _area := Rect2()             # bounding box of all paths (for the update range)
var _pt := Vector2.ZERO          # _walk() results (no per-frame allocation)
var _dir := Vector2(0, 1)
var _clock := 0.0                # seconds, for idle motions (tails)

func count() -> int:
	return people.size()

## The loop `offset` metres outside (positive) or inside (negative) a closed path, with round
## corners so a citizen keeps the same distance from the centre line and never jumps at a corner.
static func offset_loop(path: PackedVector2Array, offset: float) -> PackedVector2Array:
	if absf(offset) < 0.01:
		return path
	var best := PackedVector2Array()
	var best_area := 0.0
	for poly in Geometry2D.offset_polygon(path, offset, Geometry2D.JOIN_ROUND):
		var r := Rect2(poly[0], Vector2.ZERO)
		for v in poly:
			r = r.expand(v)
		if r.get_area() > best_area:
			best_area = r.get_area()
			best = poly
	return best if best.size() >= 3 else path

static func loop_length(loop: PackedVector2Array) -> float:
	var L := 0.0
	for i in loop.size():
		L += loop[i].distance_to(loop[(i + 1) % loop.size()])
	return L

static func distance_to_path(p: Vector2, path: PackedVector2Array) -> float:
	return p.distance_to(_closest_on(path, p))

static func _closest_on(path: PackedVector2Array, p: Vector2) -> Vector2:
	var best := INF
	var out := p
	for i in path.size():
		var q := Geometry2D.get_closest_point_to_segment(p, path[i], path[(i + 1) % path.size()])
		if p.distance_squared_to(q) < best:
			best = p.distance_squared_to(q)
			out = q
	return out

## Signed offset of a citizen's own loop from the path centre line, + = left of its walking
## direction (measured at the middle of the loop's longest side, away from corners).
static func lane_offset(path: PackedVector2Array, loop: PackedVector2Array) -> float:
	var k := 0
	for i in loop.size():
		if loop[i].distance_squared_to(loop[(i + 1) % loop.size()]) > loop[k].distance_squared_to(loop[(k + 1) % loop.size()]):
			k = i
	var a := loop[k]
	var b := loop[(k + 1) % loop.size()]
	var m := (a + b) * 0.5
	var d := (b - a).normalized()
	return (m - _closest_on(path, m)).dot(Vector2(-d.y, d.x))

## Lateral dodge (along the walking direction's left normal) that leaves the player at least
## CLEAR to one side: away from the player's side if the path band allows, else the other
## side when the player is far enough ahead to cross in front. lat_p / ahead: the player
## relative to the citizen; cur: current dodge; lane: the citizen's own lane offset.
static func dodge_target(lat_p: float, ahead: float, cur: float, lane: float) -> float:
	var lim := MAX_OFFSET + DODGE_MARGIN
	var away := cur + lat_p - CLEAR * signf(lat_p if absf(lat_p) > 0.01 else 1.0)
	var across := cur + lat_p + CLEAR * signf(lat_p if absf(lat_p) > 0.01 else 1.0)
	for t in [away, across]:
		if absf(lane + t) <= lim and (t == away or ahead > CLEAR):
			return t
	return clampf(away, -lim - lane, lim - lane)   # cannot pass yet: lean aside and wait

func setup(loops: Array, n: int, field, pl: Node3D, stops: Array = [], seed_value: int = 77) -> void:
	paths = loops
	hf = field
	player = pl
	_stops = stops
	_area = Rect2(paths[0][0], Vector2.ZERO) if not paths.is_empty() else Rect2()
	for path in paths:
		_len.append(loop_length(path))
		for v in path:
			_area = _area.expand(v)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var per_type := {}
	for i in n:
		var t := _pick_type(rng)
		_index[i] = per_type.get(t, 0)
		per_type[t] = per_type.get(t, 0) + 1
		var pi := i % paths.size()
		var off := rng.randf_range(-MAX_OFFSET, MAX_OFFSET)
		var loop := offset_loop(paths[pi], off)
		var L := loop_length(loop)
		people.append({"type": t, "path": pi, "loop": loop, "len": L, "s": rng.randf() * L,
			"speed": rng.randf_range(1.0, 1.6) * float(SPEED.get(t, 1.0)),
			"offset": off, "pause": 0.0, "phase": rng.randf() * TAU,
			"pos": Vector3.ZERO, "yaw": 0.0, "color": Color((FUR[t] if FUR.has(t) else SKINS)[rng.randi() % (FUR[t] if FUR.has(t) else SKINS).size()]),
			"rng": rng.randi(), "dir": Vector2(0, 1), "lat": 0.0, "side": 0.0, "n": Vector2(-1, 0), "dodge": Vector2.ZERO})
		people[-1]["lat"] = lane_offset(paths[pi], loop)
	for t in per_type:
		_build_type(t, int(per_type[t]))
	_process(0.0, true)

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
		mmi.visibility_range_end = DRAW_RANGE
		add_child(mmi)
		_mm[t][part] = mm
		for i in people.size():   # skin colours never change: set them once
			if people[i]["type"] == t:
				mm.set_instance_color(_index[i], people[i]["color"])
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

## Position `s` metres along a citizen's own loop -> _pt, _dir.
func _walk(loop: PackedVector2Array, L: float, s: float) -> void:
	s = fposmod(s, L)
	var n := loop.size()
	for i in n:
		var a := loop[i]
		var b := loop[(i + 1) % n]
		var seg := a.distance_to(b)
		if s <= seg or i == n - 1:
			_dir = (b - a) / maxf(seg, 0.0001)
			_pt = a + _dir * clampf(s, 0.0, seg)
			return
		s -= seg

func _process(dt: float, force: bool = false) -> void:
	_clock += dt
	var pp := player.global_position if player and is_instance_valid(player) else Vector3(1e6, 0, 1e6)
	var near := _area.grow(UPDATE_RANGE).has_point(Vector2(pp.x, pp.z))
	if not near and not force:
		return
	var pl := Vector2(pp.x, pp.z)
	for i in people.size():
		var p: Dictionary = people[i]
		var moving := true
		if p["pause"] > 0.0:
			p["pause"] = maxf(0.0, p["pause"] - dt)
			moving = false
		# step aside for the player standing on (or near) the lane just ahead
		var dir: Vector2 = p["dir"]
		var nrm := Vector2(-dir.y, dir.x)
		var side: float = p["side"]
		var rp := pl - Vector2(p["pos"].x, p["pos"].z)
		var ahead := rp.dot(dir)
		var lat_p := rp.dot(nrm)
		var want := 0.0
		if rp.length() < LOOK_AHEAD + CLEAR and ahead > -0.8:
			# in our lane ahead: pick a side; beside us: hold the side until we are past
			want = dodge_target(lat_p, ahead, side, p["lat"]) if ahead < LOOK_AHEAD and absf(lat_p) < CLEAR else side
			if ahead > 0.0 and ahead < BLOCK and absf(lat_p) < CLEAR - 0.02:
				moving = false   # not clear yet: wait while sidestepping
		if moving:
			p["s"] = p["s"] + p["speed"] * dt
			p["phase"] = p["phase"] + dt * p["speed"] * 4.2
			# browse: sometimes stop in front of a stall
			for st in _stops:
				if Vector2(p["pos"].x, p["pos"].z).distance_to(st) < 1.2 and (int(p["s"] * 7.0 + p["rng"]) % 9) == 0:
					p["pause"] = 2.0 + float(p["rng"] % 4)
					break
		_walk(p["loop"], p["len"], p["s"])
		nrm = Vector2(-_dir.y, _dir.x)
		var n: Vector2 = p["n"]
		var new_side := move_toward(side, want, DODGE_SPEED * dt)
		if new_side == 0.0 and side == 0.0:
			n = nrm
		else:   # the side direction turns smoothly at lane corners: the dodge sweeps an arc
			n = n.rotated(clampf(n.angle_to(nrm), -DODGE_TURN * dt, DODGE_TURN * dt))
		var at := _pt + n * new_side
		if new_side != 0.0:
			var cp := _closest_on(paths[p["path"]], at)   # keep the dodge inside the path band
			var lim := MAX_OFFSET + DODGE_MARGIN
			if at.distance_to(cp) > lim:
				at = cp + (at - cp).normalized() * lim
			if not moving:
				p["phase"] = p["phase"] + dt * 4.2   # shuffling sideways
		var side_v := (new_side - side) / maxf(dt, 0.001)
		p["side"] = new_side
		p["n"] = n
		p["dodge"] = at - _pt
		p["dir"] = _dir
		var y: float = hf.height_at(at.x, at.y) if hf else 0.0
		p["pos"] = Vector3(at.x, y, at.y)
		var head := atan2(_dir.x, _dir.y) - clampf(side_v * 0.35, -0.45, 0.45)   # lean into the sidestep
		p["yaw"] = lerp_angle(p["yaw"], head, clampf(dt * 6.0, 0.0, 1.0)) if dt > 0.0 else head
		_draw(i, p, moving or absf(side_v) > 0.05)

func _draw(i: int, p: Dictionary, moving: bool) -> void:
	var t: String = p["type"]
	var swing := sin(p["phase"]) * (0.6 if moving else 0.0)
	var bob := absf(sin(p["phase"])) * (0.05 if moving else 0.0)
	# the models face +Z, so the walking heading is the yaw itself (v3.2 §5.2: no extra half turn)
	var root := Transform3D(Basis(Vector3.UP, p["yaw"]), p["pos"] + Vector3(0, bob, 0))
	p["xf"] = root
	# tails swish with the stride, and slowly while standing (animal-folk)
	p["tail"] = sin(p["phase"] * 0.5) * 0.45 if moving else sin(_clock * 1.6 + i) * 0.18
	if not _mm.has(t):
		return
	var k: int = _index[i]
	for part in _mm[t]:
		var rest: Transform3D = _parts[t][part]["xform"]
		var a := 0.0
		match part:
			"Leg_L": a = swing
			"Leg_R": a = -swing
			"Arm_L": a = -swing * 0.7
			"Arm_R": a = swing * 0.7
		var xf := root * rest * Transform3D(Basis(Vector3.RIGHT, a), Vector3.ZERO)
		if part == "Tail":
			xf = root * rest * Transform3D(Basis(Vector3.UP, p["tail"]), Vector3.ZERO)
		(_mm[t][part] as MultiMesh).set_instance_transform(k, xf)
