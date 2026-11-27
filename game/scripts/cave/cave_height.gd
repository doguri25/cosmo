class_name CaveHeight
extends RefCounted
## Cave floor heightfield (2 m grid) built from per-cell depths, with the same query API
## the surface HeightField offers (height_at, normal_at, biome_at, water_level).

const CELL := 16.0
const STEP := 2.0
const DROP_PER_DEPTH := 0.8

var n := 0
var origin := Vector2.ZERO      # world x/z of sample (0, 0)
var heights := PackedFloat32Array()
var water_level := -1000.0
var cell_base := {}             # Vector2i -> floor height at cell centre

static func cell_center(c: Vector2i) -> Vector2:
	return Vector2((c.x - CaveGenerator.GRID / 2) * CELL, (c.y - (CaveGenerator.GRID - 1)) * CELL)

func build(layout: Dictionary, rng_seed: int) -> void:
	var cells: Dictionary = layout["cells"]
	var g := CaveGenerator.GRID
	# base height per cell, cave cells by depth, others copied from neighbours
	for k in cells:
		cell_base[k] = -float(cells[k]["depth"]) * DROP_PER_DEPTH
	for pass_i in g * 2:
		for z in g:
			for x in g:
				var c := Vector2i(x, z)
				if cell_base.has(c):
					continue
				var s := 0.0
				var cnt := 0
				for d in CaveGenerator.DIRS:
					if cell_base.has(c + d):
						s += cell_base[c + d]
						cnt += 1
				if cnt > 0:
					cell_base[c] = s / cnt
	var size := g * CELL
	n = int(size / STEP) + 1
	origin = cell_center(Vector2i(0, 0)) - Vector2(CELL * 0.5, CELL * 0.5)
	heights.resize(n * n)
	var noise := FastNoiseLite.new()
	noise.seed = rng_seed
	noise.frequency = 0.08
	for iz in n:
		for ix in n:
			var wx := origin.x + ix * STEP
			var wz := origin.y + iz * STEP
			heights[iz * n + ix] = _interp(wx, wz) + noise.get_noise_2d(wx, wz) * 0.35

func _interp(wx: float, wz: float) -> float:
	# bilinear between cell centres
	var fx := (wx - cell_center(Vector2i(0, 0)).x) / CELL
	var fz := (wz - cell_center(Vector2i(0, 0)).y) / CELL
	var g := CaveGenerator.GRID
	fx = clampf(fx, 0.0, g - 1.0001)
	fz = clampf(fz, 0.0, g - 1.0001)
	var ix := int(fx)
	var iz := int(fz)
	var tx := fx - ix
	var tz := fz - iz
	var a: float = cell_base.get(Vector2i(ix, iz), 0.0)
	var b: float = cell_base.get(Vector2i(ix + 1, iz), a)
	var c: float = cell_base.get(Vector2i(ix, iz + 1), a)
	var d: float = cell_base.get(Vector2i(ix + 1, iz + 1), a)
	return (a * (1 - tx) + b * tx) * (1 - tz) + (c * (1 - tx) + d * tx) * tz

func sample(ix: int, iz: int) -> float:
	return heights[clampi(iz, 0, n - 1) * n + clampi(ix, 0, n - 1)]

func height_at(x: float, z: float) -> float:
	var fx := clampf((x - origin.x) / STEP, 0.0, n - 1.0001)
	var fz := clampf((z - origin.y) / STEP, 0.0, n - 1.0001)
	var ix := int(fx)
	var iz := int(fz)
	var tx := fx - ix
	var tz := fz - iz
	var i := iz * n + ix
	return (heights[i] * (1 - tx) + heights[i + 1] * tx) * (1 - tz) + (heights[i + n] * (1 - tx) + heights[i + n + 1] * tx) * tz

func normal_at(x: float, z: float) -> Vector3:
	var hl := height_at(x - STEP, z)
	var hr := height_at(x + STEP, z)
	var hd := height_at(x, z - STEP)
	var hu := height_at(x, z + STEP)
	return Vector3(hl - hr, 2.0 * STEP, hd - hu).normalized()

func biome_at(_x: float, _z: float) -> int:
	return 0

func is_water(_x: float, _z: float) -> bool:
	return false
