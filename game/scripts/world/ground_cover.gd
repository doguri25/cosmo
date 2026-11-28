class_name GroundCover
extends Node3D
## Ground cover around the player (spec v3.2 §2.4): grass blades, moss tufts, pebbles, shards
## or metal grit (STYLES, per planet) within RADIUS m, high quality only.
##
## The ground near the player is split into CELL x CELL m cells. Each cover kind is ONE
## MultiMesh (one draw call) whose instances are grouped in slots of `per cell`; a slot holds
## one cell. When the player crosses into a new cell, cells that fell out of range give
## their slots to the new ones, which are rebuilt nearest first within BUDGET_MS per frame.
## A cell is seeded by its coordinates, so the same ground always grows the same cover.
## Nothing grows on water, rivers, sea, lakes, craters, the cave mouth, hazard zones, steep
## slopes, the landing pad or Nova Terra's city (its market paths); plants also avoid beaches,
## the tidal day/night bands and snowy high ground. The wind follows the weather.

const RADIUS := 45.0
const CELL := 9.0
const FADE := 12.0               # instances shrink to nothing over the last FADE m (shader)
const BUDGET_MS := 1.5
const POD_CLEAR := 16.0          # landing pad, gravity lab and beacon
const LANDING_R := 45.0          # the baked landing clearing: plants thin out from POD_CLEAR to here

## Share of plants kept at distance d from the pod (no hard ring at the pad's edge).
static func landing_density(d: float) -> float:
	return smoothstep(POD_CLEAR, LANDING_R, d)
const CAVE_CLEAR := 24.0
const MAX_SLOPE_Y := 0.82        # normal.y below this is too steep
const KINDS := ["grass", "moss", "pebble", "shard", "grit"]
## per planet: [kind, per cell, min scale, max scale, colour, rule ("plant" / "any"), glow]
const STYLES := {
	"novaterra": [["grass", 34, 0.6, 1.0, "#5a8c45", "plant", 0.0], ["pebble", 8, 0.5, 1.1, "#8a8f94", "any", 0.0]],
	"aether": [["grass", 34, 0.5, 0.9, "#3a9488", "plant", 0.0], ["shard", 3, 0.5, 1.0, "#5eead4", "any", 0.6]],
	"verdant": [["grass", 60, 0.9, 1.7, "#3f7d33", "plant", 0.0], ["moss", 12, 0.7, 1.4, "#2d6a2a", "plant", 0.0]],
	"solaris": [["pebble", 16, 0.6, 1.5, "#a8683c", "any", 0.0], ["grass", 6, 0.5, 0.9, "#c9a35e", "plant", 0.0]],
	"pyro": [["pebble", 20, 0.5, 1.3, "#2b2220", "any", 0.0], ["shard", 2, 0.3, 0.7, "#ff6b2b", "any", 1.2]],
	"glacies": [["shard", 9, 0.5, 1.4, "#d4ecfb", "any", 0.25], ["pebble", 6, 0.5, 1.0, "#9db6ca", "any", 0.0]],
	"architect": [["grit", 14, 1.0, 2.0, "#9a8fc4", "any", 0.35]],
	"mnemosyne": [["pebble", 16, 0.6, 1.5, "#b8946a", "any", 0.0], ["grass", 5, 0.5, 0.8, "#c9a86a", "plant", 0.0]],
	"abyssia": [["moss", 16, 0.7, 1.5, "#4a1f6a", "plant", 0.5], ["pebble", 8, 0.5, 1.2, "#2a2140", "any", 0.0]],
	"terminus": [["pebble", 14, 0.6, 1.4, "#6e4c3a", "any", 0.0], ["grass", 10, 0.5, 0.9, "#b8642a", "plant", 0.0]],
	"lumen": [["shard", 8, 0.5, 1.4, "#a5b4fc", "any", 0.8], ["pebble", 6, 0.5, 1.0, "#3f3a8a", "any", 0.0]],
	"thalassia": [["grass", 30, 0.5, 0.9, "#4f9a6a", "plant", 0.0], ["pebble", 10, 0.5, 1.1, "#7a8590", "any", 0.0]],
	"meteora": [["pebble", 22, 0.5, 1.4, "#6a5e56", "any", 0.0], ["shard", 4, 0.4, 0.9, "#e0b070", "any", 0.5]],
	"nyx": [["moss", 18, 0.7, 1.5, "#5a2a6a", "plant", 0.6], ["shard", 3, 0.4, 0.9, "#f0abfc", "any", 0.9]],
}
## wind strength per weather (SkyWeather.weather)
const WIND := {"clear": 0.3, "rain": 0.75, "dust": 1.0, "spore": 0.5}
const BAD_BIOMES := [HeightField.BIOME_RIVER, HeightField.BIOME_OCEAN, HeightField.BIOME_LAKE,
	HeightField.BIOME_CRATER, HeightField.BIOME_CAVE, HeightField.BIOME_ZONE]
const PLANT_BAD := [HeightField.BIOME_BEACH, HeightField.BIOME_DAY, HeightField.BIOME_NIGHT]
## per kind: how much the instance leans with the ground (0 upright .. 1 on the normal), how
## deep it sinks (fraction of its scale), shader sway / up-normal / roughness / metallic
const KIND_LOOK := {
	"grass": {"tilt": 0.25, "sink": 0.02, "sway": 1.0, "up": 0.75, "rough": 0.8, "metal": 0.0},
	"moss": {"tilt": 0.9, "sink": 0.03, "sway": 0.25, "up": 0.45, "rough": 0.95, "metal": 0.0},
	"pebble": {"tilt": 1.0, "sink": 0.04, "sway": 0.0, "up": 0.0, "rough": 0.88, "metal": 0.0},
	"shard": {"tilt": 0.5, "sink": 0.03, "sway": 0.0, "up": 0.45, "rough": 0.35, "metal": 0.0},
	"grit": {"tilt": 1.0, "sink": 0.01, "sway": 0.0, "up": 0.0, "rough": 0.45, "metal": 0.7},
}
const HIDDEN := Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), Vector3.ZERO)

var world: Node = null
var hf: HeightField
var kinds: Array = []            # {node: MultiMeshInstance3D, mm: MultiMesh, mat: ShaderMaterial, per: int, spec: Array}
var wind := 0.3
var _wind_sent := -1.0
var _offsets: Array[Vector2i] = []
var _slot_cell: Array = []       # slot -> Vector2i, or null when free
var _cell_slot := {}             # Vector2i -> slot
var _positions: Array = []       # slot -> PackedVector3Array of the live instance origins
var _free: Array[int] = []
var _queue: Array[Vector2i] = []
var _centre := Vector2i(1 << 30, 1 << 30)
var _pad := Vector2.ZERO
var _cave := Vector2(1e6, 1e6)
var _city := Vector2.ZERO
var _city_r := 0.0
var _zones: Array = []           # [Vector2 centre, radius]
var _plants_avoid_high := false

func setup(w: Node) -> void:
	world = w
	hf = w.hf
	name = "GroundCover"
	var style: Array = STYLES.get(w.planet_id, [])
	if GameState.quality != "high" or style.is_empty():
		return   # phones: no ground cover
	var layout: Dictionary = w.layout
	_pad = Layout.v2(layout["landing"])
	if layout.get("cave", {}).has("entrance"):
		_cave = Layout.v2(layout["cave"]["entrance"])
	if layout.has("city"):
		_city = Layout.v2(layout["city"].get("c", [0, 0]))
		_city_r = float(layout["city"]["r"])
	for z in layout.get("hazard_zones", []):
		_zones.append([Layout.v2(z["c"]), float(z["r"])])
	_plants_avoid_high = GroundLook.snow_for(w.planet) > 0.0
	var reach := int(ceil((RADIUS + CELL) / CELL))
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			if Vector2(dx, dz).length() * CELL <= RADIUS + CELL * 0.75:
				_offsets.append(Vector2i(dx, dz))
	_offsets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.length_squared() < b.length_squared())
	var slots := _offsets.size()
	for s in slots:
		_slot_cell.append(null)
		_positions.append(PackedVector3Array())
		_free.append(s)
	var wa := float(hash(w.planet_id + ":wind") % 628) / 100.0
	var shader: Shader = load("res://shaders/ground_cover.gdshader")
	for i in style.size():
		var spec: Array = style[i]
		var look: Dictionary = KIND_LOOK[spec[0]]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = make_mesh(spec[0], hash(w.planet_id) + i)
		mm.instance_count = slots * int(spec[1])
		var buf := PackedFloat32Array()
		buf.resize(mm.instance_count * 16)   # zero transforms: every instance hidden
		mm.buffer = buf
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("radius", RADIUS)
		mat.set_shader_parameter("fade", FADE)
		mat.set_shader_parameter("wind_dir", Vector2(cos(wa), sin(wa)))
		mat.set_shader_parameter("sway", look["sway"])
		mat.set_shader_parameter("up_normal", look["up"])
		mat.set_shader_parameter("rough", look["rough"])
		mat.set_shader_parameter("metal", look["metal"])
		mat.set_shader_parameter("glow", float(spec[6]))
		mat.set_shader_parameter("glow_color", Color(spec[4]))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Cover_" + spec[0]
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
		kinds.append({"node": mmi, "mm": mm, "mat": mat, "per": int(spec[1]), "spec": spec})
	sync_wind(100.0)

func _process(dt: float) -> void:
	if kinds.is_empty() or world == null or world.player == null:
		return
	update(world.player.global_position, BUDGET_MS)
	sync_wind(dt)

## Follows the player: re-targets the cells when they enter a new cell, then rebuilds queued
## cells nearest first until budget_ms is spent.
func update(pos: Vector3, budget_ms: float) -> void:
	if kinds.is_empty():
		return
	var c := Vector2i(floori(pos.x / CELL), floori(pos.z / CELL))
	if c != _centre:
		_retarget(c)
	var t0 := Time.get_ticks_usec()
	while not _queue.is_empty() and not _free.is_empty():
		var cell: Vector2i = _queue.pop_front()
		if _cell_slot.has(cell):
			continue
		_build_cell(_free.pop_back(), cell)
		if (Time.get_ticks_usec() - t0) / 1000.0 > budget_ms:
			break

## Builds every cell around pos now (tests, teleports).
func fill_all(pos: Vector3) -> void:
	update(pos, 1e9)

func _retarget(c: Vector2i) -> void:
	_centre = c
	_update_aabb(Vector3((c.x + 0.5) * CELL, hf.height_at((c.x + 0.5) * CELL, (c.y + 0.5) * CELL), (c.y + 0.5) * CELL))
	var want := {}
	for o in _offsets:
		want[c + o] = true
	for s in _slot_cell.size():
		var cell = _slot_cell[s]
		if cell != null and not want.has(cell):
			# the slot keeps its old instances until reused: they are out of RADIUS, the shader
			# has shrunk them to nothing already
			_cell_slot.erase(cell)
			_slot_cell[s] = null
			_positions[s] = PackedVector3Array()
			_free.append(s)
	_queue.clear()
	for o in _offsets:
		if not _cell_slot.has(c + o):
			_queue.append(c + o)

func _build_cell(slot: int, cell: Vector2i) -> void:
	_slot_cell[slot] = cell
	_cell_slot[cell] = slot
	var pts := PackedVector3Array()
	for ki in kinds.size():
		var k: Dictionary = kinds[ki]
		var spec: Array = k["spec"]
		var look: Dictionary = KIND_LOOK[spec[0]]
		var per: int = k["per"]
		var mm: MultiMesh = k["mm"]
		var plant: bool = spec[5] == "plant"
		var col := Color(spec[4])
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([world.planet_id, cell.x, cell.y, ki])
		var base := slot * per
		for i in per:
			var x := (cell.x + rng.randf()) * CELL
			var z := (cell.y + rng.randf()) * CELL
			var s := rng.randf_range(spec[2], spec[3])
			var yaw := rng.randf() * TAU
			var tone := rng.randf_range(0.8, 1.15)
			var hue := rng.randf_range(-0.025, 0.025)
			var keep := rng.randf()
			var n := _ground(x, z, plant)
			if plant and n != Vector3.ZERO and keep > landing_density(Vector2(x, z).distance_to(_pad)):
				n = Vector3.ZERO   # thinning across the landing clearing
			if n == Vector3.ZERO:
				mm.set_instance_transform(base + i, HIDDEN)
				continue
			var y := hf.height_at(x, z)
			var up := Vector3.UP.lerp(n, look["tilt"]).normalized()
			var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, yaw)
			mm.set_instance_transform(base + i, Transform3D(basis.scaled(Vector3(s, s, s)), Vector3(x, y - float(look["sink"]) * s, z)))
			var tint := Color.from_hsv(fposmod(col.h + hue, 1.0), col.s, clampf(col.v * tone, 0.0, 1.0))
			mm.set_instance_color(base + i, tint)
			pts.append(Vector3(x, y, z))
	_positions[slot] = pts

## Ground normal where cover may grow at (x, z), Vector3.ZERO where nothing may.
func _ground(x: float, z: float, plant: bool) -> Vector3:
	var p := Vector2(x, z)
	if p.distance_squared_to(_pad) < POD_CLEAR * POD_CLEAR or p.distance_squared_to(_cave) < CAVE_CLEAR * CAVE_CLEAR:
		return Vector3.ZERO
	if _city_r > 0.0 and p.distance_squared_to(_city) < _city_r * _city_r:
		return Vector3.ZERO
	for zn in _zones:
		if p.distance_squared_to(zn[0]) < zn[1] * zn[1]:
			return Vector3.ZERO
	if hf.height_at(x, z) < hf.water_level + 0.35:
		return Vector3.ZERO
	var b := hf.biome_at(x, z)
	if BAD_BIOMES.has(b):
		return Vector3.ZERO
	if plant and (PLANT_BAD.has(b) or (_plants_avoid_high and b == HeightField.BIOME_HIGH)):
		return Vector3.ZERO
	var n := hf.normal_at(x, z)
	return n if n.y >= MAX_SLOPE_Y else Vector3.ZERO

func _update_aabb(pos: Vector3) -> void:
	var r := RADIUS + CELL * 2.0
	var box := AABB(Vector3(pos.x - r, pos.y - 120.0, pos.z - r), Vector3(r * 2.0, 240.0, r * 2.0))
	for k in kinds:
		(k["mm"] as MultiMesh).custom_aabb = AABB(box.position, box.size)

## Eases the wind toward the current weather's strength.
func sync_wind(dt: float) -> void:
	var sky = world.sky if world != null else null
	var target := float(WIND.get(sky.weather if sky != null else "clear", 0.4))
	wind = lerpf(wind, target, 1.0 - exp(-dt * 0.8))
	if absf(_wind_sent - wind) > 0.004:
		_wind_sent = wind
		for k in kinds:
			(k["mat"] as ShaderMaterial).set_shader_parameter("wind", wind)

# ------------------------------------------------------------------ queries (tests, HUD)
func instance_count() -> int:
	var n := 0
	for s in _slot_cell.size():
		if _slot_cell[s] != null:
			n += (_positions[s] as PackedVector3Array).size()
	return n

func live_positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	for s in _slot_cell.size():
		if _slot_cell[s] != null:
			out.append_array(_positions[s])
	return out

func active_cells() -> Array:
	return _cell_slot.keys()

func slot_count() -> int:
	return _offsets.size() if not kinds.is_empty() else 0

func capacity() -> int:
	var n := 0
	for k in kinds:
		n += (k["mm"] as MultiMesh).instance_count
	return n

func pending() -> int:
	var n := 0
	for c in _queue:
		if not _cell_slot.has(c):
			n += 1
	return n

# ------------------------------------------------------------------ meshes
## Small procedural mesh of a cover kind (about 1 m at scale 1 for grass, 0.1..0.3 m for the
## rest). Vertex colour rgb = shade (the instance colour tints it), alpha = sway weight.
static func make_mesh(kind: String, seed_value: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	match kind:
		"grass":
			_grass(st, rng)
		"moss":
			for i in 3:
				var a := rng.randf() * TAU
				_dome(st, rng, Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.09), rng.randf_range(0.07, 0.12), rng.randf_range(0.04, 0.08))
		"pebble":
			_pebble(st, rng, Vector3.ZERO, 0.12)
		"shard":
			for i in 3:
				var a := rng.randf() * TAU
				var lean := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.1, 0.45)
				_shard(st, Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.05), (Vector3.UP + lean).normalized(), rng.randf_range(0.15, 0.32), rng.randf_range(0.022, 0.04))
		"grit":
			for i in 5:
				var a := rng.randf() * TAU
				var p := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.22)
				_box(st, p, Vector3(rng.randf_range(0.02, 0.06), rng.randf_range(0.006, 0.02), rng.randf_range(0.02, 0.06)), rng.randf() * TAU, rng.randf_range(0.6, 1.0))
	return st.commit()

## One flat triangle facing `n` (default: its upward side). Godot's front faces wind
## clockwise, i.e. (b - a) x (c - a) points away from the visible side: swap b, c if needed.
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color, n = null) -> void:
	var cr := (b - a).cross(c - a)
	var nn: Vector3 = n if n != null else (cr if cr.y >= 0.0 else -cr).normalized()
	if cr.dot(nn) > 0.0:
		var t := b
		b = c
		c = t
		var tc := cb
		cb = cc
		cc = tc
	for v in [[a, ca], [b, cb], [c, cc]]:
		st.set_normal(nn)
		st.set_color(v[1])
		st.add_vertex(v[0])

## A tuft of 7..9 curved blades: base quad + tapering tip, leaning outward.
static func _grass(st: SurfaceTool, rng: RandomNumberGenerator) -> void:
	for i in rng.randi_range(7, 9):
		var a := rng.randf() * TAU
		var r := rng.randf_range(0.0, 0.16)
		var base := Vector3(cos(a) * r, 0.0, sin(a) * r)
		var face := rng.randf() * TAU
		var side := Vector3(cos(face), 0.0, sin(face))
		var lean_dir := (Vector3(cos(a), 0.0, sin(a)) * 0.7 + Vector3(-side.z, 0.0, side.x) * rng.randf_range(-0.5, 0.5)).normalized()
		var h := rng.randf_range(0.32, 0.62)
		var lean := rng.randf_range(0.15, 0.45) * h
		var w := rng.randf_range(0.03, 0.05)
		var mid := base + Vector3.UP * h * 0.55 + lean_dir * lean * 0.3
		var top := base + Vector3.UP * h + lean_dir * lean
		var c0 := Color(0.36, 0.36, 0.34, 0.0)
		var c1 := Color(0.7, 0.7, 0.66, 0.3)
		var c2 := Color(0.95, 0.97, 0.85, 1.0)
		var n := (Vector3.UP * 0.6 + lean_dir.cross(side).normalized() * 0.4).normalized()
		var bl := base - side * w * 0.5
		var br := base + side * w * 0.5
		var ml := mid - side * w * 0.38
		var mr := mid + side * w * 0.38
		_tri(st, bl, br, mr, c0, c0, c1, n)
		_tri(st, bl, mr, ml, c0, c1, c1, n)
		_tri(st, ml, mr, top, c1, c1, c2, n)

## A low lumpy dome (moss cushion).
static func _dome(st: SurfaceTool, rng: RandomNumberGenerator, c: Vector3, r: float, h: float) -> void:
	var seg := 7
	var ring1: Array = []
	var ring2: Array = []
	for i in seg:
		var a := i * TAU / seg
		var j := rng.randf_range(0.85, 1.15)
		ring2.append(c + Vector3(cos(a) * r * j, 0.0, sin(a) * r * j))
		ring1.append(c + Vector3(cos(a + 0.4) * r * 0.6 * j, h * 0.75, sin(a + 0.4) * r * 0.6 * j))
	var top := c + Vector3(0, h, 0)
	var cb := Color(0.55, 0.55, 0.55, 0.0)
	var cm := Color(0.85, 0.85, 0.85, 0.5)
	var ct := Color(1.0, 1.0, 1.0, 1.0)
	for i in seg:
		var k := (i + 1) % seg
		_tri(st, ring1[i], top, ring1[k], cm, ct, cm)
		_tri(st, ring2[i], ring1[i], ring2[k], cb, cm, cb)
		_tri(st, ring2[k], ring1[i], ring1[k], cb, cm, cm)

## A flattened, faceted pebble (perturbed octahedron, subdivided once, flat shaded).
static func _pebble(st: SurfaceTool, rng: RandomNumberGenerator, c: Vector3, r: float) -> void:
	var v := [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]
	var faces := [[0, 2, 4], [4, 2, 1], [1, 2, 5], [5, 2, 0], [4, 3, 0], [1, 3, 4], [5, 3, 1], [0, 3, 5]]
	var mids := {}
	var pts: Array = v.duplicate()
	var tris: Array = []
	for f in faces:
		var m := []
		for e in 3:
			var a: int = f[e]
			var b: int = f[(e + 1) % 3]
			var key := Vector2i(mini(a, b), maxi(a, b))
			if not mids.has(key):
				mids[key] = pts.size()
				pts.append(((pts[a] + pts[b]) * 0.5).normalized())
			m.append(mids[key])
		tris.append_array([[f[0], m[0], m[2]], [m[0], f[1], m[1]], [m[2], m[1], f[2]], [m[0], m[1], m[2]]])
	var flat := rng.randf_range(0.45, 0.65)
	for i in pts.size():
		var p: Vector3 = pts[i] * rng.randf_range(0.78, 1.12)
		pts[i] = c + Vector3(p.x * r, (p.y * flat + 0.25) * r, p.z * r * rng.randf_range(0.8, 1.0))
	for t in tris:
		var a: Vector3 = pts[t[0]]
		var b: Vector3 = pts[t[1]]
		var cc: Vector3 = pts[t[2]]
		var n := (b - a).cross(cc - a).normalized()
		var shade := clampf(0.75 + 0.25 * n.y, 0.5, 1.0) * rng.randf_range(0.9, 1.05)
		var col := Color(shade, shade, shade, 0.0)
		_tri(st, a, cc, b, col, col, col, -n if n.dot((a + b + cc) / 3.0 - c) < 0.0 else n)

## A hexagonal crystal / ice shard along `axis`, pointed tip, flat shaded.
static func _shard(st: SurfaceTool, base: Vector3, axis: Vector3, length: float, r: float) -> void:
	var side := axis.cross(Vector3.FORWARD if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
	var other := axis.cross(side).normalized()
	var top := base + axis * length
	var tip := base + axis * (length * 1.3)
	var lo: Array = []
	var hi: Array = []
	for i in 6:
		var a := i * TAU / 6.0
		var o := (side * cos(a) + other * sin(a)) * r
		lo.append(base + o - axis * 0.03)
		hi.append(top + o * 0.85)
	var cb := Color(0.75, 0.78, 0.82, 0.0)
	var ct := Color(1.0, 1.0, 1.0, 0.0)
	for i in 6:
		var k := (i + 1) % 6
		var n: Vector3 = ((lo[i] + lo[k]) * 0.5 - base).normalized()
		_tri(st, lo[i], hi[i], hi[k], cb, ct, ct, n)
		_tri(st, lo[i], hi[k], lo[k], cb, ct, cb, n)
		var nt: Vector3 = (((hi[i] + hi[k]) * 0.5 - top).normalized() + axis * 0.6).normalized()
		_tri(st, hi[i], tip, hi[k], ct, ct, ct, nt)

## A small flat box (metal grit plate).
static func _box(st: SurfaceTool, c: Vector3, size: Vector3, yaw: float, shade: float) -> void:
	var b := Basis(Vector3.UP, yaw)
	var hx := b.x * size.x * 0.5
	var hy := Vector3.UP * size.y
	var hz := b.z * size.z * 0.5
	var col := Color(shade, shade, shade, 0.0)
	var corners := [c - hx - hz, c + hx - hz, c + hx + hz, c - hx + hz]
	var tops: Array = []
	for p in corners:
		tops.append(p + hy)
	_tri(st, tops[0], tops[2], tops[1], col, col, col, Vector3.UP)
	_tri(st, tops[0], tops[3], tops[2], col, col, col, Vector3.UP)
	for i in 4:
		var k := (i + 1) % 4
		var n: Vector3 = ((corners[i] + corners[k]) * 0.5 - c).normalized()
		var dark := Color(shade * 0.7, shade * 0.7, shade * 0.7, 0.0)
		_tri(st, corners[i], tops[k], tops[i], dark, dark, dark, n)
		_tri(st, corners[i], corners[k], tops[k], dark, dark, dark, n)
