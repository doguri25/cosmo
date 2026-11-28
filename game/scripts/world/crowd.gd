class_name Crowd
extends Node3D
## Market crowd (spec v3 §9, v4 §3): citizens walk closed paths, pause at stalls and step aside
## around the player (a smooth lateral dodge that never leaves the path band, then back).
## v4: the citizens are jointed figures (tools/blender/gen_v4_characters.py) with the parts
## Body, Head, Thigh_L/R, Shin_L/R, UpperArm_L/R, Forearm_L/R (+ Tail), each with its origin at
## the joint. A walk cycle bends the knees and elbows, lifts the swinging foot and bobs the head;
## the body is lowered so the lowest foot always rests on the ground. Every part is one merged
## surface in one MultiMesh per type (about 11 draw calls per type); the crowd shader tints skin
## or fur per person and picks clothing and hair colours from per-type palettes.

const TYPES := ["colonist", "trader", "alien", "porter", "raccoon", "fox", "rabbit"]
const TYPE_WEIGHT := [0.25, 0.2, 0.14, 0.11, 0.11, 0.1, 0.09]   # v3.2 §5.3: about 30 % animal-folk
const SPEED := {"porter": 0.8, "alien": 1.15, "raccoon": 0.85, "rabbit": 1.1}
const PARTS := ["Body", "Head", "Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "UpperArm_L", "UpperArm_R",
	"Forearm_L", "Forearm_R", "Tail"]
const MODEL := "res://assets/models/citizens/citizen_%s.glb"
const SHADER := preload("res://shaders/crowd.gdshader")
const MAX_OFFSET := 1.4          # lateral spread around the path centre line (m)
const UPDATE_RANGE := 120.0      # spec v3 §12: citizens only update within 120 m of the player
const DRAW_RANGE := 160.0
const CLEAR := 1.0               # lateral distance kept from the player's centre while passing (m)
const LOOK_AHEAD := 3.2          # start stepping aside when the player stands this far ahead
const BLOCK := 1.8               # closer than this and not yet clear: wait (old yield rule)
const DODGE_SPEED := 1.1         # lateral speed of a sidestep (m/s)
const DODGE_MARGIN := 0.15       # a dodge may reach MAX_OFFSET + this from the path centre line
const DODGE_TURN := 1.6          # the dodge's side direction follows a turning lane at this rate (rad/s)
## Walk cycle (v4 §3). Angles in radians; + on a thigh / shin / upper arm swings it backward
## (about the model's +X axis), + on a forearm bends the elbow (hand forward).
const STEP := 0.8                # step length / leg length; the hip swing follows from it
const KNEE_SWING := 1.0          # knee bend in mid-swing
const KNEE_STANCE := 0.06
const ARM_SWING := 0.34
const ELBOW_REST := 0.14
const ELBOW_SWING := 0.36
## Fur palettes of the animal-folk (their "Skin" material is the fur).
const FUR := {
	"raccoon": ["#8a8d93", "#6f7278", "#a3a29e", "#7d746a"],
	"fox": ["#e0782f", "#c8551e", "#d99a5b", "#b9bcc4"],
	"rabbit": ["#e9e1d4", "#c9a98a", "#8f7a66", "#f4f1ec"],
}
## Human skin tones (colonist, trader, porter) and the visitors' skins (alien).
const SKINS := ["#f6d1b5", "#eebb99", "#e0ac69", "#c68642", "#a5683f", "#8d5524", "#6b3e26", "#f1c27d", "#d9a47a"]
const ALIEN_SKINS := ["#a7f3d0", "#c4b5fd", "#93c5fd", "#fca5a5", "#fde68a", "#99f6e4"]
## Clothing palettes per type: A = the main garment ("Cloth"), B = the second one ("ClothB").
const CLOTH_A := {
	"colonist": ["#2f6f8f", "#3b7d5a", "#8a5a2b", "#5a5f8f", "#9b3b3b", "#2f7f7a", "#6b6b6b", "#b07a2a"],
	"trader": ["#7a2a30", "#5a3a6a", "#2f4f6f", "#6b4a2a", "#3f5f3a", "#8a6a2a", "#4a2a3a", "#2a4a4a"],
	"alien": ["#4a4a7a", "#3a6a6a", "#6a3a6a", "#2f4f7f", "#5a6a3a", "#7a5a3a", "#3a3a5a", "#6a4a8a"],
	"porter": ["#f97316", "#facc15", "#a3e635", "#fb923c", "#fde047", "#f59e0b", "#84cc16", "#ef4444"],
	"raccoon": ["#52603a", "#6b5a3a", "#3a5a6b", "#7a3a2a", "#5a5a5a", "#3a6b4a", "#8a6a3a", "#4a4a6b"],
	"fox": ["#29576a", "#6a2f2f", "#3f3f6a", "#2f6a4a", "#6a5a2f", "#4a2f5a", "#2f4a6a", "#5a3a2a"],
	"rabbit": ["#3b82f6", "#ef4444", "#10b981", "#f59e0b", "#8b5cf6", "#ec4899", "#14b8a6", "#64748b"],
}
const CLOTH_B := {
	"colonist": ["#3a3d44", "#4a4238", "#2f3a4a", "#5a5248", "#2a2d33", "#4a4a40", "#3a4a3f", "#544a5a"],
	"trader": ["#c8a050", "#a85a3a", "#d8c8a0", "#6a8a9a", "#9a6aa0", "#c87a3a", "#7aa070", "#e0d0b0"],
	"alien": ["#9a80d8", "#80d0c0", "#d8a0c0", "#a0c0e8", "#e0c080", "#c0e090", "#d090a0", "#90a0d0"],
	"porter": ["#3a3f46", "#2f3540", "#4a4438", "#33403a", "#45404a", "#2a2a2e", "#504840", "#3a4450"],
	"raccoon": ["#5c4d38", "#4a4a40", "#3d4a5a", "#6a5a48", "#45403a", "#5a4a3a", "#3a3a3a", "#6a6050"],
	"fox": ["#f2b33a", "#e05a3a", "#e8d8b0", "#6ac0c0", "#c06ad0", "#f0e060", "#80c060", "#f08aa0"],
	"rabbit": ["#333a4d", "#2a2a2a", "#4a3a5a", "#3a4a3a", "#5a4040", "#404a5a", "#3a3a4a", "#4a4a4a"],
}
const HAIR := ["#1a120d", "#3b2414", "#5a3a1e", "#8a6a3a", "#b0905a", "#2a2a2a", "#6a6a6a", "#8a3a1e"]

var paths: Array = []            # Array of PackedVector2Array (closed loops)
var people: Array = []           # {type, path, loop, len, s, speed, offset, pause, phase, pos, yaw, color,
                                 #  dress (packed palette indices), dir (path heading), lat (own lane),
                                 #  side (dodge, m), n (dodge direction), dodge (= n * side),
                                 #  walk (0 standing .. 1 walking), joints {part: angle}, feet (L, R heights),
                                 #  xf (root transform drawn), tail}
var hf = null
var player: Node3D = null
var _len: Array = []             # path lengths
var _parts := {}                 # type -> {part -> {"xform": Transform3D}}
var _rig := {}                   # type -> joint offsets, foot points, step rate (see _build_rig)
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
		var tones: Array = skin_palette(t)
		people.append({"type": t, "path": pi, "loop": loop, "len": L, "s": rng.randf() * L,
			"speed": rng.randf_range(1.0, 1.6) * float(SPEED.get(t, 1.0)),
			"offset": off, "pause": 0.0, "phase": rng.randf() * TAU,
			"pos": Vector3.ZERO, "yaw": 0.0, "color": Color(tones[rng.randi() % tones.size()]),
			"dress": rng.randi() % 8 + 8 * (rng.randi() % 8) + 64 * (rng.randi() % 8),
			"rng": rng.randi(), "dir": Vector2(0, 1), "lat": 0.0, "side": 0.0, "n": Vector2(-1, 0), "dodge": Vector2.ZERO,
			"walk": 1.0, "joints": {}, "feet": Vector2.ZERO})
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

static func skin_palette(t: String) -> Array:
	if FUR.has(t):
		return FUR[t]
	return ALIEN_SKINS if t == "alien" else SKINS

## Loads one citizen model and makes a MultiMesh per part with `n` instances.
func _build_type(t: String, n: int) -> void:
	var path := MODEL % t
	if not ResourceLoader.exists(path):
		return
	var root: Node3D = (load(path) as PackedScene).instantiate()
	_parts[t] = {}
	_mm[t] = {}
	var skin_ref := _skin_reference(root)
	var mat := _material(t)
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
		if part.begins_with("Shin"):
			_parts[t][part]["foot"] = foot_points(mi.mesh)
		var mesh := merge_surfaces(mi.mesh, skin_ref)
		mesh.surface_set_material(0, mat)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.use_colors = true   # white: COLOR keeps the vertex colours (instance colour multiplies them)
		mm.mesh = mesh
		mm.instance_count = n
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%s" % [t, part]
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = DRAW_RANGE
		add_child(mmi)
		_mm[t][part] = mm
		for i in people.size():   # tints never change: set them once
			if people[i]["type"] == t:
				var c: Color = (people[i]["color"] as Color).srgb_to_linear()
				mm.set_instance_custom_data(_index[i], Color(c.r, c.g, c.b, float(people[i]["dress"])))
				mm.set_instance_color(_index[i], Color.WHITE)
	root.free()
	_build_rig(t)

## Joint offsets of a type from its part origins, the step rate and the hip swing for its legs.
func _build_rig(t: String) -> void:
	var P: Dictionary = _parts[t]
	if not (P.has("Thigh_L") and P.has("Shin_L") and P.has("Body")):
		return
	var o := func(k: String) -> Vector3: return (P[k]["xform"] as Transform3D).origin if P.has(k) else Vector3.ZERO
	var pelvis: Vector3 = o.call("Body")
	var r := {"pelvis": pelvis}
	for sd in ["L", "R"]:
		r["hip_" + sd] = o.call("Thigh_" + sd)
		r["knee_" + sd] = o.call("Shin_" + sd) - o.call("Thigh_" + sd)
		r["shoulder_" + sd] = o.call("UpperArm_" + sd) - pelvis
		r["elbow_" + sd] = o.call("Forearm_" + sd) - o.call("UpperArm_" + sd)
		r["foot_" + sd] = P["Shin_" + sd].get("foot", [Vector3.ZERO, Vector3.ZERO])
	r["neck"] = o.call("Head") - pelvis
	r["tail"] = o.call("Tail") - pelvis
	var leg: float = maxf(0.3, (r["hip_L"] as Vector3).y)
	r["swing"] = asin(clampf(STEP * 0.5, 0.0, 0.9))   # half a step each way: the stance foot stays planted
	r["rate"] = PI / (STEP * leg)                       # gait phase per metre walked (one step = half a cycle)
	_rig[t] = r

## Heel and toe of a shin part (lowest vertices at the back and the front), relative to the knee.
static func foot_points(mesh: Mesh) -> Array:
	var lo := INF
	var verts := []
	for s in mesh.get_surface_count():
		for v in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			verts.append(v)
			lo = minf(lo, v.y)
	var heel := Vector3(0, lo, INF)
	var toe := Vector3(0, lo, -INF)
	for v in verts:
		if v.y < lo + 0.012:
			if v.z < heel.z:
				heel = v
			if v.z > toe.z:
				toe = v
	return [heel, toe]

## Albedo of the model's "Skin" material: other Skin* materials (lips, ears) keep their ratio to it.
static func _skin_reference(root: Node) -> Color:
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var m: Material = mi.mesh.surface_get_material(s)
			if m is BaseMaterial3D and m.resource_name == "Skin":
				return (m as BaseMaterial3D).albedo_color.srgb_to_linear()
	return Color(0.8, 0.8, 0.8)

## Vertex colour of a surface for the crowd shader: linear base colour + material class in alpha.
static func surface_code(m: Material, skin_ref: Color) -> Color:
	var nm := m.resource_name if m else ""
	var alb: Color = (m as BaseMaterial3D).albedo_color.srgb_to_linear() if m is BaseMaterial3D else Color(0.8, 0.8, 0.8)
	if nm.begins_with("Glow"):
		return Color(alb.r, alb.g, alb.b, 0.0)
	if nm.begins_with("Hair"):
		return Color(1, 1, 1, 0.2)
	if nm.begins_with("Skin"):
		var f := Color(clampf(alb.r / maxf(skin_ref.r, 0.01), 0.0, 1.3), clampf(alb.g / maxf(skin_ref.g, 0.01), 0.0, 1.3),
			clampf(alb.b / maxf(skin_ref.b, 0.01), 0.0, 1.3))
		return Color(f.r, f.g, f.b, 0.4)
	if nm.begins_with("ClothB"):
		return Color(1, 1, 1, 0.6)
	if nm.begins_with("Cloth"):
		var k := 0.62 if nm.contains("Dark") else 1.0
		return Color(k, k, k, 0.8)
	return Color(alb.r, alb.g, alb.b, 1.0)

## One surface from all surfaces of a part (one draw call), the material classes in the colours.
static func merge_surfaces(mesh: Mesh, skin_ref: Color) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	for s in mesh.get_surface_count():
		var a: Array = mesh.surface_get_arrays(s)
		var sv: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var base := verts.size()
		verts.append_array(sv)
		var sn = a[Mesh.ARRAY_NORMAL]
		if sn == null or (sn as PackedVector3Array).size() != sv.size():
			sn = PackedVector3Array()
			sn.resize(sv.size())
			sn.fill(Vector3.UP)
		norms.append_array(sn)
		var seg := PackedColorArray()
		seg.resize(sv.size())
		seg.fill(surface_code(mesh.surface_get_material(s), skin_ref))
		cols.append_array(seg)
		var si = a[Mesh.ARRAY_INDEX]
		if si == null:
			for i in sv.size():
				idx.append(base + i)
		else:
			for i in si:
				idx.append(base + i)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return out

func _part_name(mi: Node) -> String:
	for n in [mi, mi.get_parent()]:
		if n:
			for p in PARTS:
				if String(n.name).begins_with(p):
					return p
	return ""

## The crowd shader with the type's clothing and hair palettes (linear colours).
func _material(t: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	for key in ["pal_a", "pal_b", "pal_h"]:
		var src: Array = HAIR if key == "pal_h" else (CLOTH_A if key == "pal_a" else CLOTH_B).get(t, HAIR)
		var arr := PackedVector3Array()
		for hex in src:
			var c := Color(hex).srgb_to_linear()
			arr.append(Vector3(c.r, c.g, c.b))
		m.set_shader_parameter(key, arr)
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
			p["phase"] = p["phase"] + dt * p["speed"] * float(_rig.get(p["type"], {}).get("rate", 4.2))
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
				p["phase"] = p["phase"] + dt * 3.0   # shuffling sideways
		var side_v := (new_side - side) / maxf(dt, 0.001)
		p["side"] = new_side
		p["n"] = n
		p["dodge"] = at - _pt
		p["dir"] = _dir
		var y: float = hf.height_at(at.x, at.y) if hf else 0.0
		p["pos"] = Vector3(at.x, y, at.y)
		var head := atan2(_dir.x, _dir.y) - clampf(side_v * 0.35, -0.45, 0.45)   # lean into the sidestep
		p["yaw"] = lerp_angle(p["yaw"], head, clampf(dt * 6.0, 0.0, 1.0)) if dt > 0.0 else head
		_draw(i, p, moving or absf(side_v) > 0.05, dt)

## Joint angles of the walk cycle at gait phase `phase`; walk = 0 standing .. 1 walking.
## Thighs swing half a step each way; a knee bends most just after its foot leaves the ground;
## the arms swing against the legs with the elbows bending as the arm comes forward.
static func pose(phase: float, walk: float, swing: float, out: Dictionary) -> void:
	var sn := sin(phase)
	out["Thigh_L"] = swing * sn * walk
	out["Thigh_R"] = -swing * sn * walk
	out["Shin_L"] = (KNEE_STANCE + KNEE_SWING * pow(maxf(0.0, -cos(phase + 0.3)), 1.5)) * walk
	out["Shin_R"] = (KNEE_STANCE + KNEE_SWING * pow(maxf(0.0, cos(phase + 0.3)), 1.5)) * walk
	out["UpperArm_L"] = -ARM_SWING * sn * walk
	out["UpperArm_R"] = ARM_SWING * sn * walk
	out["Forearm_L"] = ELBOW_REST + ELBOW_SWING * maxf(0.0, sn) * walk
	out["Forearm_R"] = ELBOW_REST + ELBOW_SWING * maxf(0.0, -sn) * walk
	out["Head"] = 0.04 * sin(phase * 2.0) * walk
	out["twist"] = 0.06 * sn * walk
	out["lean"] = 0.05 * walk

func _draw(i: int, p: Dictionary, moving: bool, dt: float = 0.0) -> void:
	var t: String = p["type"]
	p["walk"] = move_toward(float(p["walk"]), 1.0 if moving else 0.0, dt * 4.0)
	var r: Dictionary = _rig.get(t, {})
	var J: Dictionary = p["joints"]
	pose(p["phase"], p["walk"], float(r.get("swing", 0.4)), J)
	# the models face +Z, so the walking heading is the yaw itself (v3.2 §5.2: no extra half turn)
	var basis := Basis(Vector3.UP, p["yaw"])
	# tails swish with the stride, and slowly while standing (animal-folk)
	p["tail"] = sin(p["phase"] * 0.5) * 0.45 if moving else sin(_clock * 1.6 + i) * 0.18
	if r.is_empty():
		p["xf"] = Transform3D(basis, p["pos"])
		return
	# legs in model space; then lower the body so the lowest heel or toe rests on the ground
	var thigh_l := Transform3D(Basis(Vector3.RIGHT, J["Thigh_L"]), r["hip_L"])
	var thigh_r := Transform3D(Basis(Vector3.RIGHT, J["Thigh_R"]), r["hip_R"])
	var shin_l := thigh_l * Transform3D(Basis(Vector3.RIGHT, J["Shin_L"]), r["knee_L"])
	var shin_r := thigh_r * Transform3D(Basis(Vector3.RIGHT, J["Shin_R"]), r["knee_R"])
	var fl: Array = r["foot_L"]
	var fr: Array = r["foot_R"]
	var yl := minf((shin_l * (fl[0] as Vector3)).y, (shin_l * (fl[1] as Vector3)).y)
	var yr := minf((shin_r * (fr[0] as Vector3)).y, (shin_r * (fr[1] as Vector3)).y)
	var lift := -minf(yl, yr)
	p["feet"] = Vector2(yl + lift, yr + lift)
	var root := Transform3D(basis, p["pos"] + Vector3(0, lift, 0))
	p["xf"] = root
	if not _mm.has(t):
		return
	var k: int = _index[i]
	var body := Transform3D(Basis(Vector3.UP, J["twist"]) * Basis(Vector3.RIGHT, J["lean"]), r["pelvis"])
	var mm: Dictionary = _mm[t]
	_put(mm, "Body", k, root * body)
	_put(mm, "Thigh_L", k, root * thigh_l)
	_put(mm, "Thigh_R", k, root * thigh_r)
	_put(mm, "Shin_L", k, root * shin_l)
	_put(mm, "Shin_R", k, root * shin_r)
	var look := sin(_clock * 0.5 + i * 1.7) * 0.35 * (1.0 - float(p["walk"]))   # standing: looks around the stalls
	_put(mm, "Head", k, root * body * Transform3D(Basis(Vector3.UP, look) * Basis(Vector3.RIGHT, J["Head"]), r["neck"]))
	for sd in ["L", "R"]:
		var up := body * Transform3D(Basis(Vector3.RIGHT, J["UpperArm_" + sd]), r["shoulder_" + sd])
		_put(mm, "UpperArm_" + sd, k, root * up)
		_put(mm, "Forearm_" + sd, k, root * up * Transform3D(Basis(Vector3.RIGHT, -float(J["Forearm_" + sd])), r["elbow_" + sd]))
	if mm.has("Tail"):
		_put(mm, "Tail", k, root * body * Transform3D(Basis(Vector3.UP, p["tail"]), r["tail"]))

func _put(mm: Dictionary, part: String, k: int, xf: Transform3D) -> void:
	if mm.has(part):
		(mm[part] as MultiMesh).set_instance_transform(k, xf)
