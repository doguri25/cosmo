class_name TerrainChunks
extends Node3D
## Builds the planet terrain as 8x8 chunks of 192 m from a HeightField.
## All chunks are built once (no streaming), nearest-first, within a per-frame
## time budget so loading stays responsive. Collision is one HeightMapShape3D.
## Each chunk has two LODs (v1 §4.4) switched by GeometryInstance3D visibility ranges:
## near = full resolution up to LOD_DISTANCE from the chunk centre, far = every 2nd vertex
## beyond it, with a skirt hanging from its edges to hide the seams to full-detail neighbours.
## quality "high": 3 m vertex spacing (65x65 per chunk, far 33x33); "low": 6 m (33x33, far 17x17).
## v3.2 §2.3: every vertex carries ambient occlusion (TerrainAO.color) in COLOR; the planet's
## AO grid is computed first, in rows within the same time budget, and cached per planet.
## v4.2 §8: the chunk meshes of the last map are kept, so landing there again builds no mesh — back
## from its cave, or a warp back when no other map was loaded in between (a warp to another planet
## and back builds them again): one map only, its vertex buffers stay in memory while away.

signal chunk_built(cx: int, cz: int)
signal finished

const CHUNKS := 8
const CHUNK_CELLS := 64           # grid cells per chunk edge (64 * 3 m = 192 m)
const CHUNK_SIZE := CHUNK_CELLS * HeightField.STEP
const LOD_DISTANCE := 300.0       # chunk-centre distance where the far mesh takes over (> 1.5 chunks)
const SKIRT := 16.0               # depth of the far mesh's edge skirt (m), > any seam (test_terrain)

var chunk_budget_ms := 4.0
var hf: HeightField
var material: Material
var quality := "high"
var _queue: Array[Vector2i] = []
var _built := {}                 # Vector2i -> near MeshInstance3D
var _far := {}                   # Vector2i -> far MeshInstance3D
var _focus := Vector3.ZERO
var _indices := PackedInt32Array()
var _indices_far := PackedInt32Array()
var _stride := 1
var _body: StaticBody3D
var _shape: HeightMapShape3D
var _ao := PackedFloat32Array()
var _ao_row := 0                 # AO grid rows computed so far (TerrainAO.M = done)
static var _kept_key := ""       # v4.2 §8: the map (and quality, heights) of the kept meshes
static var _kept := {}           # Vector2i -> [near ArrayMesh, far ArrayMesh]
static var meshes_built := 0     # chunk meshes actually built (tests: a landing again builds none)
var keep_meshes := false         # the planet world keeps them (a bare TerrainChunks, as in tests, does not)

func setup(field: HeightField, mat: Material, q: String = "high") -> void:
	hf = field
	material = mat
	quality = q
	_stride = 1 if quality == "high" else 2
	_indices = _grid_indices(CHUNK_CELLS / _stride + 1)
	_indices_far = _grid_indices(CHUNK_CELLS / (_stride * 2) + 1)
	var key := "%s|%s|%d" % [hf.cache_key(), quality, hash(hf.heights)] if keep_meshes and hf.cache_key() != "" else ""
	if key != _kept_key or not TerrainAO.cached(hf.cache_key()):   # another map (or a cold one): they go
		_kept.clear()
		_kept_key = key
	_ao = TerrainAO.cached_grid(hf)
	_ao_row = TerrainAO.M
	if _ao.is_empty() and _kept.size() < CHUNKS * CHUNKS:   # (kept meshes carry their AO already)
		_ao = TerrainAO.new_grid()
		_ao_row = 0
	_queue.clear()
	for cz in CHUNKS:
		for cx in CHUNKS:
			_queue.append(Vector2i(cx, cz))
	_build_collision()

func update_focus(pos: Vector3) -> void:
	_focus = pos
	_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _chunk_center(a).distance_squared_to(Vector2(pos.x, pos.z)) < _chunk_center(b).distance_squared_to(Vector2(pos.x, pos.z)))

func _process(_dt: float) -> void:
	if not _queue.is_empty():
		build_step()

## Builds chunks until the time budget is spent (the AO grid rows first). Returns true when
## everything is built.
func build_step() -> bool:
	var t0 := Time.get_ticks_usec()
	while _ao_row < TerrainAO.M:
		TerrainAO.compute_row(hf, _ao, _ao_row)
		_ao_row += 1
		if _ao_row == TerrainAO.M:
			TerrainAO.remember(hf, _ao)
		elif (Time.get_ticks_usec() - t0) / 1000.0 > chunk_budget_ms:
			return false
	while not _queue.is_empty():
		var c: Vector2i = _queue.pop_front()
		_build_chunk(c)
		if (Time.get_ticks_usec() - t0) / 1000.0 > chunk_budget_ms:
			break
	if _queue.is_empty():
		finished.emit()
		set_process(false)
		return true
	return false

func is_complete() -> bool:
	return _queue.is_empty() and _built.size() == CHUNKS * CHUNKS

func is_ready_around(pos: Vector3, radius: float = 200.0) -> bool:
	for cz in CHUNKS:
		for cx in CHUNKS:
			var c := Vector2i(cx, cz)
			if _chunk_center(c).distance_to(Vector2(pos.x, pos.z)) < radius + CHUNK_SIZE * 0.71 and not _built.has(c):
				return false
	return true

func progress() -> float:
	return 0.25 * float(_ao_row) / TerrainAO.M + 0.75 * float(_built.size()) / float(CHUNKS * CHUNKS)

## Lets the kept meshes go (test runner exit).
static func release_kept() -> void:
	_kept.clear()
	_kept_key = ""

func ao_ready() -> bool:
	return _ao_row >= TerrainAO.M

func chunk_count() -> int:
	return _built.size()

func collision_shape() -> HeightMapShape3D:
	return _shape

## [near, far] MeshInstance3D of a built chunk ([] if not built yet).
func lods(c: Vector2i) -> Array:
	return [_built[c], _far[c]] if _built.has(c) else []

func _chunk_center(c: Vector2i) -> Vector2:
	return Vector2(-HeightField.HALF + (c.x + 0.5) * CHUNK_SIZE, -HeightField.HALF + (c.y + 0.5) * CHUNK_SIZE)

static func _grid_indices(n: int) -> PackedInt32Array:
	var idx := PackedInt32Array()
	idx.resize((n - 1) * (n - 1) * 6)
	var k := 0
	for z in n - 1:
		for x in n - 1:
			var i := z * n + x
			idx[k] = i; idx[k + 1] = i + 1; idx[k + 2] = i + n
			idx[k + 3] = i + 1; idx[k + 4] = i + n + 1; idx[k + 5] = i + n
			k += 6
	return idx

func _build_chunk(c: Vector2i) -> void:
	var pair: Array = _kept.get(c, [])
	if pair.is_empty():
		pair = [_chunk_mesh(c, _stride, _indices, false), _chunk_mesh(c, _stride * 2, _indices_far, true)]
		meshes_built += 2
		if _kept_key != "":
			_kept[c] = pair
	else:
		for m in pair:   # this landing's terrain material (the planet's colours and textures)
			(m as ArrayMesh).surface_set_material(0, material)
	var near: ArrayMesh = pair[0]
	var box := near.get_aabb()
	var mi := _instance(near, "Chunk_%d_%d" % [c.x, c.y], box)
	mi.visibility_range_end = LOD_DISTANCE
	var far := _instance(pair[1], "Chunk_%d_%d_far" % [c.x, c.y], box)
	far.visibility_range_begin = LOD_DISTANCE
	_built[c] = mi
	_far[c] = far
	chunk_built.emit(c.x, c.y)

## Both LODs share `box` as custom AABB so their visibility ranges are measured from the
## same centre: exactly one of them is drawn at any distance.
func _instance(mesh: ArrayMesh, n: String, box: AABB) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.name = n
	mi.custom_aabb = box
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	add_child(mi)
	return mi

## Grid mesh of chunk c sampling every `stride` height cells; `skirt` adds a strip hanging
## SKIRT m below each edge (facing outward) that covers cracks to a finer neighbour.
func _chunk_mesh(c: Vector2i, stride: int, indices: PackedInt32Array, skirt: bool) -> ArrayMesh:
	var n := CHUNK_CELLS / stride + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	verts.resize(n * n)
	norms.resize(n * n)
	cols.resize(n * n)
	var gx0 := c.x * CHUNK_CELLS
	var gz0 := c.y * CHUNK_CELLS
	var step := HeightField.STEP
	# hot loop: heights read directly (= hf.sample's clamping, chunk vertices are inside the
	# grid) and the AO grid read inline (= TerrainAO.color(TerrainAO.sample(...)), test_terrain_v32)
	var hts := hf.heights
	var nn := HeightField.N
	var last := nn - 1
	var am := TerrainAO.M
	var ao := _ao
	var inv_occ := 1.0 / TerrainAO.OCCLUDED_AT
	var inv_ridge := 1.0 / TerrainAO.RIDGE_AT
	var k := 0
	for vz in n:
		var gz := gz0 + vz * stride
		var row := gz * nn
		var row_d := maxi(gz - 1, 0) * nn
		var row_u := mini(gz + 1, last) * nn
		var arow := (gz >> 1) * am
		var odd_z := gz & 1 == 1
		for vx in n:
			var gx := gx0 + vx * stride
			verts[k] = Vector3(-HeightField.HALF + gx * step, hts[row + gx], -HeightField.HALF + gz * step)
			norms[k] = Vector3(hts[row + maxi(gx - 1, 0)] - hts[row + mini(gx + 1, last)], 2.0 * step,
				hts[row_d + gx] - hts[row_u + gx]).normalized()
			var i := arow + (gx >> 1)
			var a: float = ao[i]
			if gx & 1 == 1:
				a = (a + ao[i + 1] + ao[i + am] + ao[i + am + 1]) * 0.25 if odd_z else (a + ao[i + 1]) * 0.5
			elif odd_z:
				a = (a + ao[i + am]) * 0.5
			cols[k] = Color(1.0 - clampf(a * inv_occ, 0.0, 1.0), 1.0 - clampf(-a * inv_ridge, 0.0, 1.0), 1.0)
			k += 1
	if skirt:
		indices = indices.duplicate()
		var centre := verts[(n / 2) * n + n / 2]
		# edges as runs of grid indices: -Z, +X, +Z, -X sides
		for side in 4:
			var base := verts.size()
			var run := PackedInt32Array()
			for i in n:
				match side:
					0: run.append(i)
					1: run.append(i * n + n - 1)
					2: run.append((n - 1) * n + i)
					3: run.append(i * n)
			for i in run:
				verts.append(verts[i] - Vector3(0, SKIRT, 0))
				norms.append(norms[i])
				cols.append(cols[i])
			for i in n - 1:
				var a := run[i]
				var b := run[i + 1]
				var qa := base + i
				var qb := base + i + 1
				# front faces wind clockwise: flip if the strip would face the chunk centre
				var out := verts[a] - centre
				var face := (verts[b] - verts[a]).cross(verts[qa] - verts[a])
				if face.dot(Vector3(out.x, 0, out.z)) > 0.0:
					indices.append_array(PackedInt32Array([a, qa, b, b, qa, qb]))
				else:
					indices.append_array(PackedInt32Array([a, b, qa, b, qb, qa]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh

func _build_collision() -> void:
	_shape = HeightMapShape3D.new()
	_shape.map_width = HeightField.N
	_shape.map_depth = HeightField.N
	_shape.map_data = hf.heights
	_body = StaticBody3D.new()
	_body.name = "TerrainBody"
	var cs := CollisionShape3D.new()
	cs.shape = _shape
	# HeightMapShape3D is centred and has 1 m spacing; scale to 3 m.
	cs.scale = Vector3(HeightField.STEP, 1.0, HeightField.STEP)
	_body.add_child(cs)
	add_child(_body)
