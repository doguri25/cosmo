class_name TerrainAO
extends RefCounted
## Vertex ambient occlusion from the height field (spec v3.2 §2.3).
## For points every STRIDE height samples (6 m) the mean horizon angle over 8 directions is
## measured: in each direction the steepest rise to the samples 12 m and 24 m away (diagonals
## 12.7 m / 25.5 m). Positive = enclosed (valley, crevice), negative = exposed (ridge).
## The grid is computed once per planet in rows (TerrainChunks spreads them over frames)
## and kept for later landings; vertices read it bilinearly and store color() in COLOR.
## v4.2 §8: a computed grid is also written to user://cache (keyed by the map and a fingerprint of
## its heights, the exact floats), so later sessions read it instead of computing it again.

const STRIDE := 2
const M := (HeightField.N - 1) / STRIDE + 1          # 257 x 257 grid points
const DX := [1, -1, 0, 0, 1, -1, 1, -1]
const DZ := [0, 0, 1, -1, 1, 1, -1, -1]
const NEAR_STEP := [4, 4, 4, 4, 3, 3, 3, 3]          # samples to the near ring (12 m / 12.7 m)
const OCCLUDED_AT := 0.32    # mean horizon angle (rad) that counts as fully enclosed
const RIDGE_AT := 0.26       # mean angle below the horizon that counts as a full ridge

static var _cache := {}      # map (HeightField.cache_key: planet or planet__region) -> PackedFloat32Array
const DISK_VERSION := 1      # bump when the grid's maths change: older files are then ignored
static var disk_dir := "user://cache"   # "" switches the disk cache off (the test runner does)
static var disk_reads := 0   # grids read from disk (tests)
const DISK_KEEP := 12        # v4.3 (#16): the latest maps' files kept on disk (each 264 KB)

static func cached(id: String) -> bool:
	return _cache.has(id)

static func clear_cache() -> void:
	_cache.clear()

## Grid for the planet if it was computed before (this session, or on disk), else an empty array.
static func cached_grid(hf: HeightField) -> PackedFloat32Array:
	if hf.cache_key() == "":
		return PackedFloat32Array()
	if _cache.has(hf.cache_key()):
		return _cache[hf.cache_key()]
	var path := disk_path(hf)
	if path != "" and FileAccess.file_exists(path):
		var b := FileAccess.get_file_as_bytes(path)
		if b.size() == M * M * 4:
			var g := b.to_float32_array()
			_cache[hf.cache_key()] = g
			disk_reads += 1
			return g
	return PackedFloat32Array()

static func remember(hf: HeightField, g: PackedFloat32Array) -> void:
	if hf.cache_key() == "":
		return
	_cache[hf.cache_key()] = g
	var path := disk_path(hf)
	if path != "":
		DirAccess.make_dir_recursive_absolute(disk_dir)
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_buffer(g.to_byte_array())
			f.close()
		prune_disk(path)

## Keeps the latest DISK_KEEP grid files of this format (by modification time; `keep` always stays) and
## none of an older one (v4.3, #16: every map and seed left a 264 KB file for good).
static func prune_disk(keep: String = "") -> void:
	if disk_dir == "":
		return
	var mine := []
	for f in DirAccess.get_files_at(disk_dir):
		if not (f.begins_with("ao") and f.ends_with(".bin")):
			continue
		var p := disk_dir + "/" + f
		if not f.begins_with("ao%d_" % DISK_VERSION):
			DirAccess.remove_absolute(p)
		elif p != keep:
			mine.append([FileAccess.get_modified_time(p), p])
	mine.sort_custom(func(a, b): return a[0] > b[0])
	for i in range(DISK_KEEP - 1, mine.size()):
		DirAccess.remove_absolute(mine[i][1])

## The disk cache file of hf's grid ("" when the disk cache is off): the map, the heights' fingerprint.
static func disk_path(hf: HeightField) -> String:
	if disk_dir == "" or hf.cache_key() == "":
		return ""
	return "%s/ao%d_%s_%08x.bin" % [disk_dir, DISK_VERSION, hf.cache_key(), hash(hf.heights) & 0xffffffff]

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
