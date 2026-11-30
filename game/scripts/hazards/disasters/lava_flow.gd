class_name LavaFlow
extends Node3D
## A lava flow on a 64 × 64 cell grid (32 × 32 on low quality, same ground) around a vent (spec v4 §4): a cellular flow in which each
## cell passes part of its lava above a yield thickness (lava's stiffness) to neighbours whose
## lava surface is lower, weighted by the square of the drop, so it runs down the fall line in a
## channel and fans out where the ground flattens. A crater around the vent is first filled to
## its spill point (the lowest notch of the rim: a lava lake), so the flow leaves through the
## notch. Cells near the cave mouth and the landing pod are blocked (shelters stay safe), and
## nothing reaches farther than flow_len from the vent. Drawn (v4.1) as a smooth, rounded sheet
## of crusted lava with glowing cracks (LavaLook, lava.gdshader) that follows the terrain, with
## smoke and a heat shimmer at the advancing front; hot lava hurts on contact and cools after the
## eruption.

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
const SUB_HIGH := 2         # mesh nodes per cell side (corners and centres: 4.8 m apart at 280 m)
const SUB_LOW := 1          # phones: one node per cell centre (19 m apart: 1/16 of the vertices)
const RIM_LEVEL := 0.42     # presence level of the lava's outline
const RIM_JITTER := 0.2     # a ragged, lobed outline instead of the cell grid
const LIFT := 0.06          # m above the ground at the outline
const FRONT_POINTS := 16    # smoke / haze emission points along the advancing front
const FRONT_HEAT := 0.45    # the front smokes while the lava is this hot
const SLOWEST := 0.15       # relative crust speed of ponded lava (a crater lake creeps)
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
var revision := 0           # counts the lava's changes (step): callers cache what they measured on it
var distance_queries := 0   # distance_to_lava() calls (v4.2 N10: the eruption asks once per refresh)
var _hf
var _mesh: MeshInstance3D = null
var _mat: Material = null
var main_dir := Vector2(0, 1)       # mean flow direction (phones scroll the crust along it)
var smoke: CPUParticles3D = null    # front smoke and steam (high quality)
var haze: CPUParticles3D = null     # front heat shimmer (high quality)
var _front := PackedVector3Array()  # outline points where the lava advances
var _pres := PackedFloat32Array()   # per-cell presence 0..1 (rebuild scratch)
var _fvx := PackedFloat32Array()    # per-cell flow velocity (rebuild scratch)
var _fvz := PackedFloat32Array()
var _ground := PackedFloat32Array() # terrain height per mesh node (cached: the ground does not move)
# mesh build scratch: the node box (_a0, _b0 origin, _an × _bn nodes, _st m apart) and per node
# the outline value (inside >= 0), surface height, flow velocity, edge weight, shown thickness
var _a0 := 0
var _b0 := 0
var _an := 0
var _bn := 0
var _st := 1.0
var _no := 0.0                      # node offset: node ga sits (ga + _no) × _st from the grid corner
var sub := SUB_HIGH                 # mesh nodes per cell side
var _ng := PackedFloat32Array()
var _ny := PackedFloat32Array()
var _nfx := PackedFloat32Array()
var _nfz := PackedFloat32Array()
var _ne := PackedFloat32Array()
var _nt := PackedFloat32Array()
var _vid := PackedInt32Array()      # mesh vertex of each node (-1: none yet)
var _cut := {}                      # mesh vertex of each outline crossing (inside node, outside node)
var _mv := PackedVector3Array()
var _mn := PackedVector3Array()
var _mc := PackedColorArray()
var _mi := PackedInt32Array()
var _ni := 0                        # indices written to _mi
var _fr := PackedVector3Array()

## Builds the grid. avoid: [{"c": Vector2, "r": float}] circles the lava must not enter.
func setup(hf, at: Vector2, flow_len: float, crater_r: float, avoid: Array, low_quality: bool = false) -> void:
	_hf = hf
	low = low_quality
	N = N_LOW if low else N_HIGH
	rebuild_every = 2 if low else 1
	sub = SUB_LOW if low else SUB_HIGH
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
	revision += 1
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
	distance_queries += 1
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

# ------------------------------------------------------------------ look (v4.1)
## Rebuilds the lava surface (spec v4.1 §3.3): a smooth sheet over a mesh grid of `sub` nodes
## per cell side (the grid always includes the cell centres). Each node takes the cells' lava
## presence and thickness, interpolated between cell centres; the outline is where the
## (slightly jittered, so lobed) presence crosses RIM_LEVEL, cut exactly through the triangles
## so it is not stair-stepped. The sheet rises from the ground there with a rounded profile to
## its thickness inside and always sits on or above the terrain. Vertex colour (lava.gdshader
## mode 0): RG = flow velocity × 0.5 + 0.5 (the direction of each cell's downhill outflow,
## weighted as step() moves lava, times its relative speed), B = edge weight (cooled levees and
## the rounded front), A = shown thickness / 3 m. The advancing front gets smoke and heat haze.
func rebuild_mesh() -> void:
	if _hf == null:
		return
	if _mesh == null:
		_mesh = MeshInstance3D.new()
		_mesh.name = "LavaSurface"
		_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mesh)
	if _mat == null:
		_mat = LavaLook.flow_material(low)
		_apply_heat()
	var x0 := N
	var x1 := -1
	var z0 := N
	var z1 := -1
	for i in N * N:
		if t[i] > SHOW:
			var ix := i % N
			var iz := i / N
			x0 = mini(x0, ix)
			x1 = maxi(x1, ix)
			z0 = mini(z0, iz)
			z1 = maxi(z1, iz)
	if x1 < 0:
		_mesh.mesh = null
		_set_front(PackedVector3Array())
		return
	x0 = maxi(x0 - 1, 0)
	z0 = maxi(z0 - 1, 0)
	x1 = mini(x1 + 1, N - 1)
	z1 = mini(z1 + 1, N - 1)
	_cell_fields(x0, x1, z0, z1)
	_node_fields(x0, x1, z0, z1)
	# the triangles, clipped along the outline
	_mv = PackedVector3Array()
	_mn = PackedVector3Array()
	_mc = PackedColorArray()
	_mi = PackedInt32Array()
	_fr = PackedVector3Array()
	_cut = {}
	_vid.resize(_an * _bn)
	_vid.fill(-1)
	var nv := 0
	for n in _an * _bn:   # a vertex for every node inside the outline
		if _ng[n] >= 0.0:
			_vid[n] = nv
			nv += 1
	_mv.resize(nv)
	_mn.resize(nv)
	_mc.resize(nv)
	for n in _an * _bn:
		var k := _vid[n]
		if k >= 0:
			_mv[k] = Vector3(origin.x + (_a0 + n % _an + _no) * _st, _ny[n], origin.y + (_b0 + n / _an + _no) * _st)
			_mn[k] = _node_normal(n)
			_mc[k] = Color(_nfx[n] * 0.5 + 0.5, _nfz[n] * 0.5 + 0.5, _ne[n], clampf(_nt[n] / 3.0, 0.0, 1.0))
	_mi.resize((_an - 1) * (_bn - 1) * 12)   # at most two triangles per quad, each clipped into two
	_ni = 0
	for b in _bn - 1:
		for a in _an - 1:
			var n00 := b * _an + a
			var n10 := n00 + 1
			var n01 := n00 + _an
			var n11 := n01 + 1
			var v00 := _vid[n00]
			var v10 := _vid[n10]
			var v01 := _vid[n01]
			var v11 := _vid[n11]
			var even := (a + b) % 2 == 0   # alternate the diagonals: no directional grain
			if v00 >= 0 and v10 >= 0 and v01 >= 0 and v11 >= 0:
				_mi[_ni] = v00
				_mi[_ni + 1] = v10
				_mi[_ni + 2] = v11 if even else v01
				_mi[_ni + 3] = v00 if even else v10
				_mi[_ni + 4] = v11
				_mi[_ni + 5] = v01
				_ni += 6
				continue
			if v00 < 0 and v10 < 0 and v01 < 0 and v11 < 0:
				continue
			if even:
				_tri(n00, n10, n11)
				_tri(n00, n11, n01)
			else:
				_tri(n00, n10, n01)
				_tri(n10, n11, n01)
	_mi.resize(_ni)
	if _mi.is_empty():
		_mesh.mesh = null
		_set_front(PackedVector3Array())
		return
	var arrs := []
	arrs.resize(Mesh.ARRAY_MAX)
	arrs[Mesh.ARRAY_VERTEX] = _mv
	arrs[Mesh.ARRAY_NORMAL] = _mn
	arrs[Mesh.ARRAY_COLOR] = _mc
	arrs[Mesh.ARRAY_INDEX] = _mi
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
	am.surface_set_material(0, _mat)
	_mesh.mesh = am
	(_mat as ShaderMaterial).set_shader_parameter("main_dir", main_dir)
	_set_front(_fr)

## Per-cell lava presence (0..1, so the outline grows smoothly as a cell fills) and velocity:
## the direction of the cell's outflow as step() weights it (the terrain's fall line where the
## lava stands still; away from the vent on flat ground) times a relative speed from the
## outflow's strength (SLOWEST for ponded lava), inside the box x0..x1 × z0..z1.
func _cell_fields(x0: int, x1: int, z0: int, z1: int) -> void:
	if _pres.size() != N * N:
		_pres.resize(N * N)
		_fvx.resize(N * N)
		_fvz.resize(N * N)
	_pres.fill(0.0)
	var mx := 0.0
	var mz := 0.0
	for iz in range(z0, z1 + 1):
		for ix in range(x0, x1 + 1):
			var i := iz * N + ix
			if t[i] <= SHOW:
				continue
			_pres[i] = smoothstep(SHOW, SHOW + 0.6, t[i])
			var s := h[i] + t[i]
			var vx := 0.0
			var vz := 0.0
			for d in NEIGHBOURS:
				var nx: int = ix + d.x
				var nz: int = iz + d.y
				if nx < 0 or nz < 0 or nx >= N or nz >= N:
					continue
				var o := nz * N + nx
				if blocked[o] == 1:
					continue
				var diag: bool = d.x != 0 and d.y != 0
				var drop := s - (h[o] + t[o])
				if diag:
					drop *= 0.7071
				if drop > 0.0:
					var k := drop * drop * (0.7071 if diag else 1.0)
					vx += k * d.x
					vz += k * d.y
			# relative speed: the stronger the outflow, the faster the crust; ponded lava creeps
			var spd := clampf(1.0 - exp(-sqrt(vx * vx + vz * vz) / 0.8), SLOWEST, 1.0)
			if vx * vx + vz * vz < 1e-8:
				vx = h[iz * N + maxi(ix - 1, 0)] - h[iz * N + mini(ix + 1, N - 1)]
				vz = h[maxi(iz - 1, 0) * N + ix] - h[mini(iz + 1, N - 1) * N + ix]
			if vx * vx + vz * vz < 1e-8:
				var away := centre(ix, iz) - vent_xz
				vx = away.x
				vz = away.y
			var l := sqrt(vx * vx + vz * vz)
			_fvx[i] = vx / l * spd if l > 0.0 else 0.0
			_fvz[i] = vz / l * spd if l > 0.0 else SLOWEST
	# smooth the velocities once over the lava cells (3 × 3): sharp turns from cell to cell would
	# swirl the flow-mapped crust
	var sx := _fvx.duplicate()
	var sz := _fvz.duplicate()
	for iz in range(z0, z1 + 1):
		for ix in range(x0, x1 + 1):
			var i := iz * N + ix
			if _pres[i] <= 0.0:
				continue
			var ax := _fvx[i]
			var az := _fvz[i]
			var wsum := 1.0
			for d in NEIGHBOURS:
				var nx: int = ix + d.x
				var nz: int = iz + d.y
				if nx < x0 or nz < z0 or nx > x1 or nz > z1:
					continue
				var o := nz * N + nx
				if _pres[o] > 0.0:
					ax += _fvx[o] * 0.5
					az += _fvz[o] * 0.5
					wsum += 0.5
			sx[i] = ax / wsum
			sz[i] = az / wsum
			mx += sx[i] * t[i]
			mz += sz[i] * t[i]
	_fvx = sx
	_fvz = sz
	if mx * mx + mz * mz > 1e-6:
		main_dir = Vector2(mx, mz).normalized()

## Mesh nodes over the cells x0..x1 × z0..z1: outline value, surface height, flow, edge weight.
func _node_fields(x0: int, x1: int, z0: int, z1: int) -> void:
	var S := sub
	var M := N * S + 1
	if _ground.size() != M * M:
		_ground.resize(M * M)
		_ground.fill(NAN)
	# node ga sits (ga + _no) / S cells from the grid corner; an odd count per cell puts one on
	# each cell centre (_no = 0.5), an even count on the corners and centres (_no = 0)
	_no = 0.5 if S % 2 == 1 else 0.0
	_a0 = ceili(x0 * S - _no)
	_b0 = ceili(z0 * S - _no)
	_an = floori((x1 + 1) * S - _no) - _a0 + 1
	_bn = floori((z1 + 1) * S - _no) - _b0 + 1
	_st = cell / S
	_ng.resize(_an * _bn)
	_ny.resize(_an * _bn)
	_nfx.resize(_an * _bn)
	_nfz.resize(_an * _bn)
	_ne.resize(_an * _bn)
	_nt.resize(_an * _bn)
	# the two cell columns / rows each node lies between (index clamped into the grid; a weight
	# of 0 marks a side outside it) and its weights
	var col_i := PackedInt32Array()
	var col_w := PackedFloat32Array()
	col_i.resize(_an * 2)
	col_w.resize(_an * 2)
	for a in _an:
		var cx := (_a0 + a + _no) / S - 0.5
		var i0 := floori(cx)
		var ux := cx - i0
		col_i[a * 2] = clampi(i0, 0, N - 1)
		col_i[a * 2 + 1] = clampi(i0 + 1, 0, N - 1)
		col_w[a * 2] = (1.0 - ux) if i0 >= 0 else 0.0
		col_w[a * 2 + 1] = ux if i0 + 1 < N else 0.0
	for b in _bn:
		var gb := _b0 + b
		var cz := (gb + _no) / S - 0.5
		var j0 := floori(cz)
		var uz := cz - j0
		var r0 := clampi(j0, 0, N - 1) * N
		var r1 := clampi(j0 + 1, 0, N - 1) * N
		var wz0 := (1.0 - uz) if j0 >= 0 else 0.0
		var wz1 := uz if j0 + 1 < N else 0.0
		for a in _an:
			var ga := _a0 + a
			var n := b * _an + a
			var gk := gb * M + ga
			var ground := _ground[gk]
			if is_nan(ground):
				ground = _hf.height_at(origin.x + (ga + _no) * _st, origin.y + (gb + _no) * _st)
				_ground[gk] = ground
			var c00 := r0 + col_i[a * 2]
			var c10 := r0 + col_i[a * 2 + 1]
			var c01 := r1 + col_i[a * 2]
			var c11 := r1 + col_i[a * 2 + 1]
			var w00 := col_w[a * 2] * wz0 * _pres[c00]
			var w10 := col_w[a * 2 + 1] * wz0 * _pres[c10]
			var w01 := col_w[a * 2] * wz1 * _pres[c01]
			var w11 := col_w[a * 2 + 1] * wz1 * _pres[c11]
			var pp := w00 + w10 + w01 + w11
			if pp <= 1e-5:   # no lava around: outside the outline, on the ground
				_ng[n] = -1.0
				_ny[n] = ground + LIFT
				_nfx[n] = 0.0
				_nfz[n] = 1.0
				_ne[n] = 1.0
				_nt[n] = 0.0
				continue
			var pt := w00 * t[c00] + w10 * t[c10] + w01 * t[c01] + w11 * t[c11]
			var vx := w00 * _fvx[c00] + w10 * _fvx[c10] + w01 * _fvx[c01] + w11 * _fvx[c11]
			var vz := w00 * _fvz[c00] + w10 * _fvz[c10] + w01 * _fvz[c01] + w11 * _fvz[c11]
			var j := float(((ga * 73856093) ^ (gb * 19349663)) & 1023) / 1023.0
			var gv := pp + (j - 0.5) * RIM_JITTER - RIM_LEVEL
			var s := clampf(gv / (1.0 - RIM_LEVEL), 0.0, 1.0)
			var shown := _shown(pt / pp) * sqrt(s)
			_ng[n] = gv
			_ny[n] = ground + LIFT + shown
			var vl := sqrt(vx * vx + vz * vz) / pp      # mean velocity (direction × relative speed)
			var sp := clampf(vl, SLOWEST, 1.0) / maxf(vl, 1e-6) / pp
			_nfx[n] = vx * sp if vl > 1e-6 else 0.0
			_nfz[n] = vz * sp if vl > 1e-6 else SLOWEST
			_ne[n] = 1.0 - smoothstep(0.0, 0.55, s)
			_nt[n] = shown

## Shown thickness for lava tt m deep: thin sheets as they are, thick piles squashed (the cells
## pile lava up behind obstacles), a crater lake at its full depth so it stays level.
func _shown(tt: float) -> float:
	var soft := tt if tt < 1.2 else 1.2 + (tt - 1.2) * 0.35
	return lerpf(soft, tt, smoothstep(3.0, 5.0, tt))

## One mesh triangle of nodes p, q, r crossing the outline: clipped to its inside part (the
## nodes inside already have their vertices; the crossings get new ones on the ground).
func _tri(p: int, q: int, r: int) -> void:
	var tri := [p, q, r]
	var poly := PackedInt32Array()
	for k in 3:
		var u: int = tri[k]
		var v: int = tri[(k + 1) % 3]
		if _ng[u] >= 0.0:
			poly.append(_vid[u])
		if (_ng[u] >= 0.0) != (_ng[v] >= 0.0):
			poly.append(_cut_vertex(u, v) if _ng[u] >= 0.0 else _cut_vertex(v, u))
	for k in range(1, poly.size() - 1):
		_mi[_ni] = poly[0]
		_mi[_ni + 1] = poly[k]
		_mi[_ni + 2] = poly[k + 1]
		_ni += 3

func _node_xz(n: int) -> Vector2:
	return origin + Vector2(_a0 + n % _an + _no, _b0 + n / _an + _no) * _st

## Smooth normal of the sheet at node n (central differences of the surface heights).
func _node_normal(n: int) -> Vector3:
	var a := n % _an
	var b := n / _an
	var al := maxi(a - 1, 0)
	var ar := mini(a + 1, _an - 1)
	var bd := maxi(b - 1, 0)
	var bu := mini(b + 1, _bn - 1)
	var dx := (_ny[b * _an + ar] - _ny[b * _an + al]) / (_st * maxi(1, ar - al))
	var dz := (_ny[bu * _an + a] - _ny[bd * _an + a]) / (_st * maxi(1, bu - bd))
	return Vector3(-dx, 1.0, -dz).normalized()

## A vertex on the outline between an inside node u and an outside node v: on the ground,
## edge weight 1, thickness 0. Where the lava runs outward there, it is the advancing front.
func _cut_vertex(u: int, v: int) -> int:
	var key := u * 1000003 + v
	if _cut.has(key):
		return _cut[key]
	var f := _ng[u] / (_ng[u] - _ng[v])
	var pu := _node_xz(u)
	var pv := _node_xz(v)
	var xz := pu.lerp(pv, f)
	var y: float = _hf.height_at(xz.x, xz.y) + LIFT
	_mv.append(Vector3(xz.x, y, xz.y))
	_mn.append(_node_normal(u).lerp(_node_normal(v), f).normalized())
	_mc.append(Color(_nfx[u] * 0.5 + 0.5, _nfz[u] * 0.5 + 0.5, 1.0, 0.0))
	var fv := Vector2(_nfx[u], _nfz[u])
	if fv.length() > 0.3 and (pv - pu).normalized().dot(fv.normalized()) > 0.6:
		_fr.append(Vector3(xz.x, y, xz.y))
	_cut[key] = _mv.size() - 1
	return _cut[key]

## Smoke, steam and a heat shimmer where the lava advances (high quality only; made with the
## disaster's particle helper, so only when the flow belongs to one).
func _set_front(pts: PackedVector3Array) -> void:
	_front = pts
	if low:
		return
	var host := get_parent()
	if smoke == null and host != null and host.has_method("particles") and not pts.is_empty():
		_make_front_fx(host)
	if smoke == null:
		return
	# the farthest reaches of the front, spread along it
	var far := []
	for p in pts:
		far.append([Vector2(p.x, p.z).distance_to(vent_xz), p])
	far.sort_custom(func(x, y): return x[0] > y[0])
	var keep := PackedVector3Array()
	for e in far:
		var p: Vector3 = e[1]
		var ok := true
		for k in keep:
			if k.distance_to(p) < cell * 0.8:
				ok = false
				break
		if ok:
			keep.append(p + Vector3(0, 0.4, 0))
		if keep.size() >= FRONT_POINTS:
			break
	if not keep.is_empty():
		smoke.emission_points = keep
		haze.emission_points = keep
	_apply_heat()

func _make_front_fx(host: Node) -> void:
	# steam and smoke: lit warm from below, rising, swelling and greying
	smoke = host.particles(140, 5.0, Color(1, 1, 1, 0.5), 3.0, 6.0, false)
	smoke.name = "FrontSmoke"
	smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_POINTS
	smoke.spread = 18.0
	smoke.initial_velocity_min = 1.2
	smoke.initial_velocity_max = 2.6
	smoke.gravity = Vector3(0.35, 0.9, 0.15)
	smoke.damping_min = 0.3
	smoke.damping_max = 0.6
	var grow := Curve.new()
	grow.max_value = 3.0
	grow.add_point(Vector2(0.0, 0.35))
	grow.add_point(Vector2(0.4, 1.1))
	grow.add_point(Vector2(1.0, 2.4))
	smoke.scale_amount_curve = grow
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.1, 0.45, 1.0])
	ramp.colors = PackedColorArray([Color(0.95, 0.75, 0.6, 0.0), Color(0.82, 0.76, 0.72, 0.6),
		Color(0.56, 0.53, 0.51, 0.5), Color(0.4, 0.39, 0.38, 0.0)])
	smoke.color_ramp = ramp
	add_child(smoke)
	# heat haze: big, faint, fast-rising warm veils shimmering above the front (the
	# Compatibility renderer has no screen texture to refract, so the shimmer is drawn)
	haze = host.particles(30, 1.4, Color(1, 1, 1, 0.045), 3.0, 5.0)
	haze.name = "FrontHaze"
	(haze.mesh as QuadMesh).size = Vector2(1.0, 2.4)   # tall veils, not round puffs
	haze.emission_shape = CPUParticles3D.EMISSION_SHAPE_POINTS
	haze.spread = 6.0
	haze.initial_velocity_min = 3.0
	haze.initial_velocity_max = 4.5
	var hramp := Gradient.new()
	hramp.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
	hramp.colors = PackedColorArray([Color(1.0, 0.75, 0.55, 0.0), Color(1.0, 0.86, 0.72, 1.0), Color(1.0, 0.9, 0.8, 0.0)])
	haze.color_ramp = hramp
	add_child(haze)

## Front smoke on while the lava is hot and advancing.
func front_active() -> bool:
	return smoke != null and smoke.emitting

func _apply_heat() -> void:
	if _mat is ShaderMaterial:
		(_mat as ShaderMaterial).set_shader_parameter("heat", heat)
	if smoke != null:
		var on := heat > FRONT_HEAT and not _front.is_empty()
		if smoke.emitting != on:
			smoke.emitting = on
			haze.emitting = on

func set_heat(v: float) -> void:
	heat = clampf(v, 0.0, 1.0)
	_apply_heat()
