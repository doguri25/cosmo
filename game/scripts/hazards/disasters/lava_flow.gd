class_name LavaFlow
extends Node3D
## A lava flow on a 64 × 64 cell grid (32 × 32 on low quality, same ground) around a vent (spec v4 §4): a cellular flow in which each
## cell passes part of its lava above a yield thickness (lava's stiffness) to neighbours whose
## lava surface is lower, weighted by the square of the drop, so it runs down the fall line in a
## channel and fans out where the ground flattens. A crater around the vent is first filled to
## its spill point (the lowest notch of the rim: a lava lake), so the flow leaves through the
## notch. Cells near the cave mouth and the landing pod are blocked (shelters stay safe), and
## nothing reaches farther than flow_len from the vent. Drawn as a glowing band of quads that
## hug the terrain; hot lava hurts on contact and cools after the eruption.

const N_HIGH := 64          # cells per side (high quality)
const N_LOW := 32           # phones: a quarter of the cells over the same ground
const YIELD := 1.0          # m of lava that stays put (it stiffens as it cools)
const SHARE := 0.7          # share of the movable lava passed on per step
const EMIT := 2.0           # m of lava added at the vent per step while erupting
const STEP_SEC := 0.2       # simulation steps 5 times a second
const SHOW := 0.05          # thinner lava is not drawn and does not hurt
const CAVE_CLEAR := 40.0    # m around the cave mouth the lava never enters
const POD_CLEAR := 30.0     # nor the landing pod
const DPS := 35.0           # suit damage per second in hot lava (heat channel), like the lava sea
const NEIGHBOURS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]

var origin := Vector2.ZERO  # world xz of the grid's corner
var cell := 8.0             # m per cell
var h := PackedFloat32Array()        # terrain height at cell centres
var t := PackedFloat32Array()        # lava thickness
var blocked := PackedByteArray()
var vent := 0
var vent_xz := Vector2.ZERO
var spill := 0.0            # lava-lake level of the crater (terrain height at the vent if none)
var heat := 1.0             # 1 hot .. 0 cooled crust
var low := false
var N := N_HIGH             # cells per side of this flow's grid
var rebuild_every := 1      # simulation steps per mesh rebuild (phones rebuild half as often)
var _steps := 0
var _hf
var _mesh: MeshInstance3D = null
var _mat: Material = null

## Builds the grid. avoid: [{"c": Vector2, "r": float}] circles the lava must not enter.
func setup(hf, at: Vector2, flow_len: float, crater_r: float, avoid: Array, low_quality: bool = false) -> void:
	_hf = hf
	low = low_quality
	N = N_LOW if low else N_HIGH
	rebuild_every = 2 if low else 1
	vent_xz = at
	cell = maxf(2.0, flow_len * 2.2 / N)
	origin = at - Vector2.ONE * cell * N * 0.5
	h.resize(N * N)
	t.resize(N * N)
	blocked.resize(N * N)
	t.fill(0.0)
	for iz in N:
		for ix in N:
			var c := centre(ix, iz)
			var i := iz * N + ix
			h[i] = hf.height_at(c.x, c.y)
			var b := c.distance_to(at) > flow_len
			for a in avoid:
				if c.distance_to(a["c"]) < float(a["r"]):
					b = true
			blocked[i] = 1 if b else 0
	vent = (N / 2) * N + N / 2
	blocked[vent] = 0
	spill = h[vent]
	if crater_r > 0.0:
		_fill_crater(crater_r)

func centre(ix: int, iz: int) -> Vector2:
	return origin + (Vector2(ix, iz) + Vector2.ONE * 0.5) * cell

func index_at(p: Vector2) -> int:
	var ix := int(floor((p.x - origin.x) / cell))
	var iz := int(floor((p.y - origin.y) / cell))
	if ix < 0 or iz < 0 or ix >= N or iz >= N:
		return -1
	return iz * N + ix

## Fills the crater around the vent to its spill level: the highest level whose flood from the
## vent stays inside 0.6 of the crater radius (found by bisection).
func _fill_crater(crater_r: float) -> void:
	var lo := h[vent]
	var hi := h[vent] + 80.0
	for k in 20:
		var mid := (lo + hi) * 0.5
		if _flood(mid, crater_r * 0.6).is_empty():
			hi = mid
		else:
			lo = mid
	spill = lo
	for i in _flood(lo, crater_r * 0.6):
		t[i] = maxf(0.0, spill - h[i] + 0.05)

## Cells reachable from the vent below level; empty when the flood escapes past `escape` m.
func _flood(level: float, escape: float) -> PackedInt32Array:
	var seen := PackedByteArray()
	seen.resize(N * N)
	seen[vent] = 1
	var q := PackedInt32Array([vent])
	var head := 0
	while head < q.size():
		var c := q[head]
		head += 1
		if centre(c % N, c / N).distance_to(vent_xz) > escape:
			return PackedInt32Array()
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = c % N + d.x
			var nz: int = c / N + d.y
			if nx < 0 or nz < 0 or nx >= N or nz >= N:
				continue
			var o := nz * N + nx
			if seen[o] == 0 and h[o] < level:
				seen[o] = 1
				q.append(o)
	return q

## One simulation step; emit: lava added at the vent (m).
func step(emit: float) -> void:
	t[vent] += emit
	var dt := PackedFloat32Array()
	dt.resize(N * N)
	for i in N * N:
		var ti := t[i]
		if ti <= YIELD:
			continue
		var ix := i % N
		var iz := i / N
		var s := h[i] + ti
		var tot := 0.0
		var best := 0.0
		var idx := PackedInt32Array()
		var wts := PackedFloat32Array()
		for d in NEIGHBOURS:
			var nx: int = ix + d.x
			var nz: int = iz + d.y
			if nx < 0 or nz < 0 or nx >= N or nz >= N:
				continue
			var o := nz * N + nx
			if blocked[o] == 1:
				continue
			var drop := s - (h[o] + t[o])
			if d.x != 0 and d.y != 0:
				drop *= 0.7071
			if drop > 0.0:
				idx.append(o)
				wts.append(drop * drop)
				tot += drop * drop
				best = maxf(best, drop)
		if tot <= 0.0:
			continue
		var mv := minf((ti - YIELD) * SHARE, best * 0.5)
		for k in idx.size():
			dt[idx[k]] += mv * wts[k] / tot
		dt[i] -= mv
	for i in N * N:
		t[i] += dt[i]

## Lava thickness under a world point (0 outside the grid).
func thickness_at(p: Vector2) -> float:
	var i := index_at(p)
	return t[i] if i >= 0 else 0.0

## Number of cells carrying lava.
func covered() -> int:
	var n := 0
	for i in N * N:
		if t[i] > SHOW:
			n += 1
	return n

## Farthest lava from the vent (m).
func front() -> float:
	var f := 0.0
	for i in N * N:
		if t[i] > SHOW:
			f = maxf(f, centre(i % N, i / N).distance_to(vent_xz))
	return f

## Distance (m) from a point to the nearest lava (INF when there is none).
func distance_to_lava(p: Vector2) -> float:
	var best := INF
	for i in N * N:
		if t[i] > SHOW:
			best = minf(best, centre(i % N, i / N).distance_to(p))
	return best

## Suit damage per second for feet standing at `feet` (hot lava only).
func dps_at(feet: Vector3) -> float:
	var i := index_at(Vector2(feet.x, feet.z))
	if i < 0 or t[i] <= SHOW or heat < 0.25:
		return 0.0
	if feet.y > h[i] + t[i] + 1.2:
		return 0.0   # on a rock or a ledge above it
	return DPS * heat

# ------------------------------------------------------------------ look
## Rebuilds the glowing band: one quad per lava cell, its corners on the terrain or on the lava
## surface (a lake stays flat), coloured from bright yellow (thick, fresh) to dark red edges.
func rebuild_mesh() -> void:
	if _hf == null:
		return
	if _mesh == null:
		_mesh = MeshInstance3D.new()
		_mesh.name = "LavaBand"
		_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mesh)
	if _mat == null:
		_mat = _material()
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var corner := {}
	for i in N * N:
		if t[i] <= SHOW:
			continue
		var ix := i % N
		var iz := i / N
		var q := [Vector2i(ix, iz), Vector2i(ix + 1, iz), Vector2i(ix + 1, iz + 1), Vector2i(ix, iz + 1)]
		var p := []
		for c in q:
			if not corner.has(c):
				corner[c] = _corner(c)
			p.append(corner[c])
		var hot := clampf(t[i] / 2.5, 0.0, 1.0)
		var col := Color(1.0, 0.25 + 0.55 * hot, 0.05 + 0.15 * hot).lerp(Color(0.12, 0.06, 0.05), 1.0 - heat)
		for k in [0, 1, 2, 0, 2, 3]:
			verts.append(p[k])
			cols.append(col)
	if verts.is_empty():
		_mesh.mesh = null
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_COLOR] = cols
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arr[Mesh.ARRAY_NORMAL] = normals
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	am.surface_set_material(0, _mat)
	_mesh.mesh = am
	_apply_heat()

## A corner of the band. Inside the flow it sits on the mean lava surface of the cells around it
## (a lake stays flat); on the edge it drops onto the ground and pulls in toward the lava, with
## a little jitter, so the band tapers into the terrain with a ragged, not stepped, outline.
func _corner(c: Vector2i) -> Vector3:
	var xz: Vector2 = origin + Vector2(c) * cell
	var sum := 0.0
	var n := 0
	var pull := Vector2.ZERO
	for d in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 0)]:
		var nx: int = c.x + d.x
		var nz: int = c.y + d.y
		if nx < 0 or nz < 0 or nx >= N or nz >= N:
			continue
		var i := nz * N + nx
		if t[i] > SHOW:
			sum += (h[i] + minf(t[i], 1.2)) if t[i] < 3.0 else (h[i] + t[i])
			pull += centre(nx, nz) - xz
			n += 1
	if n < 4:
		var j := float(hash(c) % 1000) / 1000.0
		xz += pull / maxf(1.0, float(n)) * (0.3 + 0.25 * j)
		return Vector3(xz.x, _hf.height_at(xz.x, xz.y) + 0.12, xz.y)
	var ground: float = _hf.height_at(xz.x, xz.y)
	return Vector3(xz.x, clampf(sum / float(n), ground + 0.25, ground + 8.0), xz.y)

## High quality: the lava river shader (moving crust, glow). Phones: a flat, unshaded colour.
func _material() -> Material:
	if low:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.vertex_color_use_as_albedo = true
		return m
	return Water.material(Color("#ff5a14"), Color("#ff3d00"), "lava", 1.8, 1.0)

func _apply_heat() -> void:
	if _mat is ShaderMaterial:
		(_mat as ShaderMaterial).set_shader_parameter("emission_strength", 0.2 + 1.6 * heat)
		(_mat as ShaderMaterial).set_shader_parameter("liquid_color", Color("#ff5a14").lerp(Color("#2a1712"), 1.0 - heat))
	elif _mat is StandardMaterial3D:
		(_mat as StandardMaterial3D).albedo_color = Color.WHITE.lerp(Color(0.35, 0.3, 0.3), 1.0 - heat)

func set_heat(v: float) -> void:
	heat = clampf(v, 0.0, 1.0)
	_apply_heat()
