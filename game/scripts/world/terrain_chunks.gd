class_name TerrainChunks
extends Node3D
## Builds the planet terrain as 8x8 chunks of 192 m from a HeightField.
## All chunks are built once (no streaming), nearest-first, within a per-frame
## time budget so loading stays responsive. Collision is one HeightMapShape3D.
## quality "high": 3 m vertex spacing (65x65 per chunk); "low": 6 m (33x33).

signal chunk_built(cx: int, cz: int)
signal finished

const CHUNKS := 8
const CHUNK_CELLS := 64           # grid cells per chunk edge (64 * 3 m = 192 m)
const CHUNK_SIZE := CHUNK_CELLS * HeightField.STEP

var chunk_budget_ms := 4.0
var hf: HeightField
var material: Material
var quality := "high"
var _queue: Array[Vector2i] = []
var _built := {}
var _focus := Vector3.ZERO
var _indices := PackedInt32Array()
var _stride := 1
var _body: StaticBody3D
var _shape: HeightMapShape3D

func setup(field: HeightField, mat: Material, q: String = "high") -> void:
	hf = field
	material = mat
	quality = q
	_stride = 1 if quality == "high" else 2
	var verts_per_edge := CHUNK_CELLS / _stride + 1
	_indices = _grid_indices(verts_per_edge)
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

## Builds chunks until the time budget is spent. Returns true when everything is built.
func build_step() -> bool:
	var t0 := Time.get_ticks_usec()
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
	return float(_built.size()) / float(CHUNKS * CHUNKS)

func chunk_count() -> int:
	return _built.size()

func collision_shape() -> HeightMapShape3D:
	return _shape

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
	var n := CHUNK_CELLS / _stride + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	verts.resize(n * n)
	norms.resize(n * n)
	var gx0 := c.x * CHUNK_CELLS
	var gz0 := c.y * CHUNK_CELLS
	var step := HeightField.STEP
	var k := 0
	for vz in n:
		var gz := gz0 + vz * _stride
		for vx in n:
			var gx := gx0 + vx * _stride
			var h := hf.sample(gx, gz)
			verts[k] = Vector3(-HeightField.HALF + gx * step, h, -HeightField.HALF + gz * step)
			var hl := hf.sample(gx - 1, gz)
			var hr := hf.sample(gx + 1, gz)
			var hd := hf.sample(gx, gz - 1)
			var hu := hf.sample(gx, gz + 1)
			norms[k] = Vector3(hl - hr, 2.0 * step, hd - hu).normalized()
			k += 1
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = _indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.name = "Chunk_%d_%d" % [c.x, c.y]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_built[c] = mi
	chunk_built.emit(c.x, c.y)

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
