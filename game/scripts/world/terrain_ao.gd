class_name TerrainAO
extends RefCounted
## Vertex ambient occlusion from the height field (spec v3.2 §2.3).
## For points every STRIDE height samples (6 m) the mean horizon angle over 8 directions is
## measured: in each direction the steepest rise to the samples 12 m and 24 m away (diagonals
## 12.7 m / 25.5 m). Positive = enclosed (valley, crevice), negative = exposed (ridge).
## The grid is computed once per planet in rows (TerrainChunks spreads them over frames)
## and kept for later landings; vertices read it bilinearly and store color() in COLOR.

const STRIDE := 2
const M := (HeightField.N - 1) / STRIDE + 1          # 257 x 257 grid points
const DX := [1, -1, 0, 0, 1, -1, 1, -1]
const DZ := [0, 0, 1, -1, 1, 1, -1, -1]
const NEAR_STEP := [4, 4, 4, 4, 3, 3, 3, 3]          # samples to the near ring (12 m / 12.7 m)
const OCCLUDED_AT := 0.32    # mean horizon angle (rad) that counts as fully enclosed
const RIDGE_AT := 0.26       # mean angle below the horizon that counts as a full ridge

static var _cache := {}      # map (HeightField.cache_key: planet or planet__region) -> PackedFloat32Array

static func cached(id: String) -> bool:
	return _cache.has(id)

static func clear_cache() -> void:
	_cache.clear()

## Grid for the planet if it was computed before, else an empty array.
static func cached_grid(hf: HeightField) -> PackedFloat32Array:
	return _cache.get(hf.cache_key(), PackedFloat32Array()) if hf.cache_key() != "" else PackedFloat32Array()

static func remember(hf: HeightField, g: PackedFloat32Array) -> void:
	if hf.cache_key() != "":
		_cache[hf.cache_key()] = g

## Whole grid at once (tests, tools); TerrainChunks computes it in budgeted rows instead.
static func grid(hf: HeightField) -> PackedFloat32Array:
	var g := cached_grid(hf)
	if not g.is_empty():
		return g
	g = new_grid()
	for row in M:
		compute_row(hf, g, row)
	remember(hf, g)
	return g

static func new_grid() -> PackedFloat32Array:
	var g := PackedFloat32Array()
	g.resize(M * M)
	return g

static func compute_row(hf: HeightField, g: PackedFloat32Array, row: int) -> void:
	var h := hf.heights
	var n := HeightField.N
	var gz := row * STRIDE
	var base := row * M
	for col in M:
		g[base + col] = horizon(h, n, col * STRIDE, gz)

## Mean horizon angle (rad) at height sample (gx, gz).
static func horizon(h: PackedFloat32Array, n: int, gx: int, gz: int) -> float:
	var c := h[gz * n + gx]
	var sum := 0.0
	var last := n - 1
	for d in 8:
		var k: int = NEAR_STEP[d]
		var dx: int = DX[d]
		var dz: int = DZ[d]
		var dist := HeightField.STEP * k * (1.4142136 if dx != 0 and dz != 0 else 1.0)
		var x1 := clampi(gx + dx * k, 0, last)
		var z1 := clampi(gz + dz * k, 0, last)
		var x2 := clampi(gx + dx * k * 2, 0, last)
		var z2 := clampi(gz + dz * k * 2, 0, last)
		var rise := maxf((h[z1 * n + x1] - c) / dist, (h[z2 * n + x2] - c) / (dist * 2.0))
		sum += atan(rise)
	return sum / 8.0

## AO of height sample (gx, gz) from the grid (bilinear between grid points).
static func sample(g: PackedFloat32Array, gx: int, gz: int) -> float:
	var ax := gx / STRIDE
	var az := gz / STRIDE
	var i := az * M + ax
	var odd_x := gx % STRIDE != 0 and ax < M - 1
	var odd_z := gz % STRIDE != 0 and az < M - 1
	if odd_x and odd_z:
		return (g[i] + g[i + 1] + g[i + M] + g[i + M + 1]) * 0.25
	if odd_x:
		return (g[i] + g[i + 1]) * 0.5
	if odd_z:
		return (g[i] + g[i + M]) * 0.5
	return g[i]

## AO at world position (x, z), nearest height sample.
static func at(g: PackedFloat32Array, _hf: HeightField, x: float, z: float) -> float:
	var gx := clampi(int(round((x + HeightField.HALF) / HeightField.STEP)), 0, HeightField.N - 1)
	var gz := clampi(int(round((z + HeightField.HALF) / HeightField.STEP)), 0, HeightField.N - 1)
	return sample(g, gx, gz)

## Vertex colour of a mean horizon angle: r = openness (1 open, 0 enclosed), g = 1 - ridge
## (1 flat, 0 crest). White is neutral, so meshes without colours render unchanged.
static func color(a: float) -> Color:
	return Color(1.0 - clampf(a / OCCLUDED_AT, 0.0, 1.0), 1.0 - clampf(-a / RIDGE_AT, 0.0, 1.0), 1.0, 1.0)
