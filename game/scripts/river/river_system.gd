class_name RiverSystem
extends Node3D
## World hook: builds the planet's dangerous river (ribbon mesh, crossings, bank dressing) and applies
## current / fluid damage to the player. Frees itself on planets without a river.
##
## v4.1 look (spec §4): a 7-point cross-section that meets its banks, the river shader (flow-mapped
## ripples, fresnel sky, clear shallows, foam at the waterline, fords and rapids), water-worn stones
## and reeds along the banks. The rules (River) are unchanged.

const Planets = preload("res://data/planets.gd")
const Items = preload("res://data/items.gd")
const Regions = preload("res://data/regions.gd")

const LIQUID := {
	"tidal": ["#1aa3b8", "#0e7490", 0.35],
	"blackwater": ["#2a1d0c", "#3f5212", 0.4],
	"flashflood": ["#8a6a3a", "#3a2a14", 0.1],
	"lava": ["#ff5a14", "#ff3d00", 1.6],
	"acid": ["#c9d43a", "#7f8b10", 0.6],
	"methane": ["#7aa8e8", "#3b6fd0", 0.5],
	"plasma": ["#c084fc", "#a855f7", 1.4],
}
const SHADER_KIND := {"tidal": 0, "blackwater": 4, "flashflood": 0, "lava": 1, "acid": 5, "methane": 2, "plasma": 3}
## v4.1 look per kind: how clear the shallows are and the colour of the foam.
const CLARITY := {"tidal": 0.75, "flashflood": 0.08, "blackwater": 0.3, "methane": 0.45, "acid": 0.3, "plasma": 0.2, "lava": 0.0}
const FOAM := {"tidal": "#eef5f4", "flashflood": "#d6c2a0", "blackwater": "#9d9a6a", "methane": "#dceaff", "acid": "#eef7a0", "plasma": "#f2dcff", "lava": "#ffd27a"}
const LAVA_LOOK := "res://scripts/fx/lava_look.gd"   # T2 (v4.1 §3): LavaLook.river_material(low), when present
## Methane bubbles rise from the blackwater where the air is rich enough to burn them
## (Verdant, O₂ 29%); the laser ignites a spot (spec §4.5).
const BUBBLE_PLANETS := ["verdant"]
const BUBBLE_SPACING := 70.0   # m along the river between spots
const BUBBLE_HIT_R := 2.2      # the laser line must pass this close to a spot
const BUBBLE_REGROW := 25.0    # s until a spent spot bubbles again
const BLAST_R := 7.0
const BLAST_SUIT := 25.0       # suit damage at the centre (heat channel), half at the edge
const BLAST_PUSH := 12.0
## Natural rock arch (spec §4.5 "자연 아치"): a walkable stone span from bank to bank.
const ARCH_WIDTH := 5.0
const ARCH_MAX_SLOPE := 0.9    # steepest walkway (rise/run), under the player's 52° floor limit
const ARCH_CLEARANCE := 3.0    # m above the flood level
const FORD_SLOW := 0.85        # extra wading slow-down in a ford; the "shallow" surface (v4) adds × 0.6
const WATER_RIVER_SLOW := 1.0  # v4: water-like rivers slow you through their "shallow" surface (× 0.6)
const HOT_RIVER_SLOW := 0.6    # lava and plasma are no surface you wade on: they slow you here

# ------------------------------------------------------------------ v4.1 ribbon (spec §4.3)
## Seven points across: edge, waterline, channel edge, centre, channel edge, waterline, edge.
const RIBBON_POINTS := 7
## Every liquid finds its level: the surface spreads flat until it meets the bank (the baked valley is
## wider than the current); the shader keeps the main current (the part that pushes and hurts) the
## lively one and calms the margins.
const SURGE_KINDS := ["tidal", "flashflood"]   # these rise by River.SURGE_HEIGHT: the hidden edge reaches past that
const FILL_REACH := 30.0       # m past the channel edge the surface may spread to meet its bank
const SHORE_TURN := 1.0        # m the waterline may swing out per metre along the river
const EDGE_CALM := 3.0         # m past the waterline the hidden edge may run to tuck under the bank
const EDGE_SURGE := 9.0        # ... for a river that rises in a surge (so the risen edge stays hidden)
const TUCK := 0.25             # m the outer edge sits under the ground
const SHORE_STEP := 0.75       # m between ground samples when looking for the bank
const CROWN := 0.006           # the centre stands this much (× width) above the edges
const DEEP_M := 2.5            # m of liquid that reads as fully deep
const RAPIDS_SLOPE := Vector2(0.012, 0.09)   # channel slope where rapids start .. are full
const CHURN_R := 16.0          # m around a ford / stepping stones where the water churns
## Approach stones: where thin water spreads past a stepping-stone crossing or a ford, a line of
## tall stones carries the path on to the bank (spec §4.5 crossings stay walkable).
const APPROACH_KINDS := ["tidal", "blackwater"]
const APPROACH_STEP := 2.6

# ------------------------------------------------------------------ v4.1 bank dressing (spec §4.4)
const ROCKS := ["river_rock_a", "river_rock_b", "river_rock_c"]
const ROCK_WEIGHTS := [0.42, 0.33, 0.25]
const REED_KINDS := ["tidal", "flashflood", "blackwater"]   # reeds only grow by water
const MOSS := {"tidal": 1.0, "blackwater": 1.0, "flashflood": 0.3}
const CLEAR_R := {"bridge": 30.0, "arch": 34.0, "stones": 18.0, "ford": 20.0}
const BANK_RANGE := {"rocks": 300.0, "reeds": 150.0}
const BANK_GRID := 8           # 192 m cells, culled by distance like the terrain chunks
const LOW_DENSITY := 0.4

var world: Node = null
var river: River
var mesh_inst: MeshInstance3D
var mat: Material
var bubbles: Array = []        # [{pos: Vector3 (surface), fx: CPUParticles3D, regrow: float}]
var arches: Array = []         # [{centre: Vector3 (river surface), nrm: Vector3 (across), half: float, top: float}]
var crossings: Array = []      # {c, kind, centre, nrm} of every crossing built (tests, v4.1)
var creek: River = null         # a planet's second, small river (layout "creek": Pyro's acid creek)
var creek_mat: Material
var creek_name := ""
var creek_note := ""
var sections: Array = []        # the river's cross-sections (ribbon_sections)
var creek_sections: Array = []
var bank_counts := {}           # model -> instances placed along the banks
var _was_inside := false
var _was_edge := false
var _was_wading := false
var _in_creek := false
var _noted := false
var _sky_t := 0.0

## crossing plan: deadly rivers only get bridges (no wading, no open rock span)
static func crossing_type(layout_type: String, kind: String) -> String:
	if kind in ["lava", "methane", "plasma"]:
		return "bridge"
	return layout_type

func setup(w: Node) -> void:
	world = w
	var hf: HeightField = w.hf
	if hf.river_line.size() < 2:
		queue_free()
		return
	name = "RiverSystem"
	var kind: String = Planets.get_planet(w.planet_id)["river"]["kind"]
	var lay: Dictionary = w.layout["river"]
	river = River.new()
	river.name = "River"
	river.setup(hf.river_line, float(lay["width"]), kind)
	add_child(river)
	var plan := []   # [[Vector2 centre, crossing type]]
	for c in lay["crossings"]:
		plan.append([Vector2(c[0], c[1]), crossing_type(c[2], kind)])
	_build_mesh(plan)
	for c in plan:
		_build_crossing(c[0], c[1])
	if kind == "blackwater" and w.planet_id in BUBBLE_PLANETS:
		_build_bubbles(lay["crossings"])
	w.set_meta("river", river)
	var cl: Dictionary = w.layout.get("creek", {})
	if hf.creek_line.size() >= 2 and not cl.is_empty():
		creek = River.new()
		creek.name = "Creek"
		creek.setup(hf.creek_line, float(cl["width"]), cl["kind"])
		add_child(creek)
		creek_name = cl.get("name", "개울")
		creek_note = cl.get("note", "")
		creek_sections = cached_sections(creek, hf, 1.5)
		creek.set_ribbon(creek_sections)   # v4.2 N7: its edge is where its ribbon is drawn
		var cm := _ribbon(creek, 1.5, "CreekMesh", creek_sections)
		creek_mat = cm.mesh.surface_get_material(0)
		w.set_meta("creek", creek)
	_build_banks(plan)
	_update_sky(true)

func _build_mesh(plan: Array = []) -> void:
	sections = cached_sections(river, world.hf, 1.5)
	river.set_ribbon(sections)   # v4.2 N7: its edge is where its ribbon is drawn
	mesh_inst = _ribbon(river, 1.5, "RiverMesh", sections, churn_points(plan))
	mat = mesh_inst.mesh.surface_get_material(0)
	var l: Array = LIQUID[river.kind]
	var n := river.pts.size()
	if river.kind in ["lava", "plasma"]:
		# glow lights along the river
		for i in range(0, n, 24):
			var ol := OmniLight3D.new()
			ol.light_color = Color(l[1])
			ol.omni_range = 26.0
			ol.light_energy = 1.4
			ol.position = river.pts[i] + Vector3(0, 3, 0)
			add_child(ol)

## Centres of the crossings whose water churns (stepping stones and fords).
static func churn_points(plan: Array) -> Array:
	var out := []
	for c in plan:
		if c[1] in ["stones", "ford"]:
			out.append(c[0])
	return out

# ------------------------------------------------------------------ v4.2 §8 per-map cache
## The cross-sections and the bank plan depend only on the map (its baked ground and river line) and
## the run seed: worked out once a session per map, a landing there again (the cave and back, a warp
## back) reuses them. Keys cover everything the results are made of; the results are read only.
static var _cache := {}
static var computed := 0         # sections / bank plans actually worked out (tests: a hit skips the work)

static func _river_key(r: River, hf: HeightField, margin: float) -> String:
	return "%s|%s|%.3f|%.3f|%d|%d" % [hf.cache_key(), r.kind, r.width, margin, hash(r.pts), hash(hf.heights)]

static func cached_sections(r: River, hf: HeightField, margin: float) -> Array:
	var key := "secs|" + _river_key(r, hf, margin)
	if not _cache.has(key):
		computed += 1
		_cache[key] = ribbon_sections(r, hf, margin)
	return _cache[key]

static func cached_bank_plan(r: River, secs: Array, hf: HeightField, plan: Array, layout: Dictionary, density: float, seed: int) -> Dictionary:
	var key := "banks|%s|%d|%.3f|%d|%d|%d" % [_river_key(r, hf, 1.5), secs.size(), density, seed, hash(plan),
		hash([layout.get("landing"), layout.get("cave", {}).get("entrance")])]
	if not _cache.has(key):
		computed += 1
		_cache[key] = bank_plan(r, secs, hf, plan, layout, density, seed)
	return _cache[key]

static func clear_cache() -> void:
	_cache.clear()

# ------------------------------------------------------------------ cross-sections
## How much a channel slope (drop per metre) churns into rapids, 0..1.
static func rapids_for_slope(slope: float) -> float:
	return clampf((slope - RAPIDS_SLOPE.x) / (RAPIDS_SLOPE.y - RAPIDS_SLOPE.x), 0.0, 1.0)

## Cross-sections of r's ribbon (pure: the centreline and the ground). One per centreline point:
## {p (centre, y = surface), t (downstream), acr (across, the way UV.x grows), along (m),
##  lat (7 signed offsets, m), y (7 heights), depth (7, 0..1), rapids (0..1), slope}.
## The surface is flat at the river's level with a slight crown. On each side it runs out to where it
## meets the bank (the baked valley is wider than the current) and its outer edge tucks under the
## ground. The waterline may only swing out by SHORE_TURN per metre along the river: where the bank is
## farther (a plain just under the surface, a lake, the mouth) the surface stops there and rounds off
## into the ground instead of flooding out in a spike. Offsets are measured on a smoothed normal and
## clamped on the inside of a bend, so the width holds and the mesh never folds.
## `margin`: the least distance past the channel the surface reaches.
static func ribbon_sections(r: River, hf: HeightField, margin: float) -> Array:
	var out := []
	var n := r.pts.size()
	if n < 2:
		return out
	var half := r.width * 0.5
	var lift := River.SURGE_HEIGHT if r.kind in SURGE_KINDS else 0.0
	var reach := half + FILL_REACH
	var crown := clampf(r.width * CROWN, 0.03, 0.12)
	var tans := []
	for i in n:
		var a := r.pts[maxi(i - 2, 0)]
		var b := r.pts[mini(i + 2, n - 1)]
		var tv := Vector3(b.x - a.x, 0, b.z - a.z)
		tans.append(tv.normalized() if tv.length() > 0.001 else Vector3.FORWARD)
	# pass 1: where each side meets its bank (reach when it never does), within the bend limit
	var caps := {-1: [], 1: []}         # per side: the bend limit (m) at each section
	var shores := {-1: [], 1: []}       # per side: the waterline (m) at each section
	var seg := PackedFloat32Array([0.0])
	for i in n:
		if i > 0:
			seg.append(Vector2(r.pts[i].x - r.pts[i - 1].x, r.pts[i].z - r.pts[i - 1].z).length())
		var bend_r := 1e9
		var inside := 0
		if i > 0 and i < n - 1:
			var ang := (tans[i - 1] as Vector3).signed_angle_to(tans[i + 1], Vector3.UP)
			var run := Vector2(r.pts[i + 1].x - r.pts[i - 1].x, r.pts[i + 1].z - r.pts[i - 1].z).length()
			if absf(ang) > 0.0005:
				bend_r = run / absf(ang)
				inside = int(signf(ang))    # a turn about +Y (ang > 0) bends toward +acr
		var t: Vector3 = tans[i]
		var acr := Vector3(t.z, 0, -t.x)
		for s: int in [-1, 1]:
			var cap := bend_r * 0.9 if s == inside else 1e9
			caps[s].append(cap)
			var rch := minf(reach, cap)
			var found := _find_bank(r.pts[i], acr * s, minf(half, cap * 0.5) + 0.5, rch, hf)
			shores[s].append(maxf(found if found > 0.0 else rch, minf(half + margin, rch)))
	# pass 2: the waterline swings out at most SHORE_TURN per metre (forward, then back)
	for s: int in [-1, 1]:
		var sh: Array = shores[s]
		for i in range(1, n):
			sh[i] = minf(sh[i], sh[i - 1] + seg[i] * SHORE_TURN)
		for i in range(n - 2, -1, -1):
			sh[i] = minf(sh[i], sh[i + 1] + seg[i + 1] * SHORE_TURN)
	# pass 3: the seven points
	var along := 0.0
	for i in n:
		var p := r.pts[i]
		along += seg[i]
		var t: Vector3 = tans[i]
		var acr := Vector3(t.z, 0, -t.x)
		var lat := PackedFloat32Array()
		var ys := PackedFloat32Array()
		var dep := PackedFloat32Array()
		lat.resize(RIBBON_POINTS)
		ys.resize(RIBBON_POINTS)
		dep.resize(RIBBON_POINTS)
		lat[3] = 0.0
		ys[3] = p.y + crown
		dep[3] = clampf((p.y - hf.height_at(p.x, p.z)) / DEEP_M, 0.0, 1.0)
		for s: int in [-1, 1]:
			var h := minf(half, float(caps[s][i]) * 0.5)
			var side := _side(p, acr * s, maxf(float(shores[s][i]), h + 0.5), lift, hf)
			var k0 := 3 + s            # channel edge
			var k1 := 3 + s * 2        # waterline
			var k2 := 3 + s * 3        # outer edge
			lat[k0] = h * s
			ys[k0] = p.y
			var g0 := hf.height_at(p.x + acr.x * h * s, p.z + acr.z * h * s)
			dep[k0] = clampf((p.y - g0) / DEEP_M, 0.0, 1.0)
			lat[k1] = side["shore"] * s
			ys[k1] = side["shore_y"]
			dep[k1] = side["shore_depth"]
			lat[k2] = side["edge"] * s
			ys[k2] = side["edge_y"]
			dep[k2] = 0.0
		var j0 := maxi(i - 2, 0)
		var j1 := mini(i + 2, n - 1)
		var dist := 0.0
		for j in range(j0 + 1, j1 + 1):
			dist += seg[j]
		var slope := (r.pts[j0].y - r.pts[j1].y) / maxf(dist, 0.5)
		out.append({"p": p, "t": t, "acr": acr, "along": along, "lat": lat, "y": ys, "depth": dep,
			"rapids": rapids_for_slope(slope), "slope": slope})
	return out

## Distance along dir from p (from `start` out to `reach`) where the ground first reaches p's surface,
## or -1 when it never does.
static func _find_bank(p: Vector3, dir: Vector3, start: float, reach: float, hf: HeightField) -> float:
	var d := start
	while d <= reach + 0.001:
		if hf.height_at(p.x + dir.x * d, p.z + dir.z * d) >= p.y:
			return d
		d += SHORE_STEP
	return -1.0

## One side of a cross-section with its waterline at `shore` m: on the bank the hidden edge runs on
## until it is under the ground (past the surge height for a surging river); short of the bank the
## surface rounds off and a 45° face takes it down into the ground.
static func _side(p: Vector3, dir: Vector3, shore: float, lift: float, hf: HeightField) -> Dictionary:
	var gs := hf.height_at(p.x + dir.x * shore, p.z + dir.z * shore)
	if gs < p.y:
		var e := shore + clampf(p.y - gs, 0.8, 4.0)
		var ge := hf.height_at(p.x + dir.x * e, p.z + dir.z * e)
		return {"shore": shore, "shore_y": p.y - 0.05, "shore_depth": clampf((p.y - gs) / DEEP_M, 0.0, 1.0) * 0.4,
			"edge": e, "edge_y": minf(p.y, ge) - TUCK}
	var stop := shore + (EDGE_SURGE if lift > 0.0 else EDGE_CALM)
	var edge := stop
	var d := shore + SHORE_STEP
	while d <= stop + 0.001:
		if hf.height_at(p.x + dir.x * d, p.z + dir.z * d) >= p.y + lift + TUCK:
			edge = d
			break
		d += SHORE_STEP
	var ge2 := hf.height_at(p.x + dir.x * edge, p.z + dir.z * edge)
	return {"shore": shore, "shore_y": p.y, "shore_depth": 0.0, "edge": edge, "edge_y": minf(p.y - 0.02, ge2 - TUCK)}

## Mesh arrays for the sections (see river.gdshader for the attribute layout).
static func ribbon_arrays(secs: Array, churn: Array = []) -> Array:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var m := RIBBON_POINTS
	for i in secs.size():
		var s: Dictionary = secs[i]
		var p: Vector3 = s["p"]
		var acr: Vector3 = s["acr"]
		var lat: PackedFloat32Array = s["lat"]
		var ys: PackedFloat32Array = s["y"]
		var dep: PackedFloat32Array = s["depth"]
		var c := 0.0
		for q in churn:
			c = maxf(c, smoothstep(CHURN_R, CHURN_R * 0.35, Vector2(p.x, p.z).distance_to(q)))
		var lo: float = lat[0]
		var span := maxf(lat[m - 1] - lo, 0.01)
		for k in m:
			verts.append(Vector3(p.x + acr.x * lat[k], ys[k], p.z + acr.z * lat[k]))
			var kl := maxi(k - 1, 0)
			var kr := mini(k + 1, m - 1)
			var slope := (ys[kr] - ys[kl]) / maxf(lat[kr] - lat[kl], 0.01)
			normals.append((Vector3.UP - acr * slope).normalized())
			tangents.append_array([acr.x, acr.y, acr.z, 1.0])
			uvs.append(Vector2((lat[k] - lo) / span, float(s["along"]) / 10.0))
			uv2s.append(Vector2(lat[k] / 10.0, float(s["along"]) / 10.0))
			cols.append(Color(float(s["rapids"]), dep[k], c, 1.0))
		if i < secs.size() - 1:
			var b := i * m
			for k in m - 1:
				idx.append_array([b + k, b + k + 1, b + k + m, b + k + 1, b + k + m + 1, b + k + m])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays

## Flowing liquid ribbon along r's centreline, drawn with the river shader in r.kind's colours
## (or LavaLook's lava when T2's look is present).
func _ribbon(r: River, margin: float, mesh_name: String, secs: Array = [], churn: Array = []) -> MeshInstance3D:
	if secs.is_empty():
		secs = ribbon_sections(r, world.hf, margin)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ribbon_arrays(secs, churn))
	am.surface_set_material(0, liquid_material(r, GameState.quality == "low", world.get("planet")))
	var mi := MeshInstance3D.new()
	mi.name = mesh_name
	mi.mesh = am
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi

## The ribbon's material: LavaLook's lava river (if T2's script exists) or the river shader.
static func liquid_material(r: River, low: bool, planet = null) -> Material:
	if r.kind == "lava" and ResourceLoader.exists(LAVA_LOOK):
		var look = load(LAVA_LOOK)
		if look != null and look.get_script_method_list().any(func(md): return md["name"] == "river_material"):
			var lm = look.call("river_material", low)
			if lm is Material:
				return lm
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/river.gdshader")
	var l: Array = LIQUID[r.kind]
	m.set_shader_parameter("liquid_color", Color(l[0]))
	m.set_shader_parameter("emissive_color", Color(l[1]))
	m.set_shader_parameter("emission_strength", l[2])
	m.set_shader_parameter("kind", SHADER_KIND[r.kind])
	m.set_shader_parameter("noise_tex", Water.noise_tex())
	m.set_shader_parameter("normal_tex", Warmup.load_shared("res://assets/textures/water/water_normal.png"))   # v4.2 §8: once a session
	m.set_shader_parameter("foam_tex", Warmup.load_shared("res://assets/textures/water/water_foam.png"))
	m.set_shader_parameter("channel_half", r.width * 0.5)
	m.set_shader_parameter("clarity", CLARITY[r.kind])
	m.set_shader_parameter("foam_color", Color(FOAM[r.kind]))
	m.set_shader_parameter("low_quality", low)
	var ground: Dictionary = planet.get("ground", {}) if planet is Dictionary else {}
	m.set_shader_parameter("bed_color", Color(ground.get("sand", ground.get("low", "#6b6252"))))
	var wx: Dictionary = planet.get("weather", {}).get("clear", {}) if planet is Dictionary else {}
	if not wx.is_empty():
		m.set_shader_parameter("sky_color", Color(wx.get("sky_mid", wx["sky_top"])))
		m.set_shader_parameter("horizon_color", Color(wx["sky_bot"]))
	return m

static func _is_river_shader(m: Material) -> bool:
	return m is ShaderMaterial and (m as ShaderMaterial).shader != null and (m as ShaderMaterial).shader.resource_path == "res://shaders/river.gdshader"

## The water mirrors the sky SkyWeather draws (it changes with the weather and the time of day).
func _update_sky(force: bool = false) -> void:
	var sky = world.get("sky") if world != null else null
	if sky == null or sky.get("sky_mat") == null:
		return
	var sm: ShaderMaterial = sky.sky_mat
	var top = sm.get_shader_parameter("mid_color")
	var hor = sm.get_shader_parameter("horizon_color")
	if not (top is Color and hor is Color):
		return
	for m in [mat, creek_mat]:
		if _is_river_shader(m):
			m.set_shader_parameter("sky_color", top)
			m.set_shader_parameter("horizon_color", hor)

# ------------------------------------------------------------------ crossings
## Distance (m from the centreline, along nrm·side, starting at `from`) to the first ground at or
## above the river's surface: where a crossing must reach to set the explorer down out of the drawn
## edge (v4.1 review). Capped at the edge's reach.
static func bank_distance(r: River, hf: HeightField, centre: Vector3, nrm: Vector3, side: float, from: float) -> float:
	var d := from
	var cap := r.width * 0.5 + River.EDGE_REACH + 2.0
	while d < cap:
		var g := hf.height_at(centre.x + nrm.x * d * side, centre.z + nrm.z * d * side)
		if g >= centre.y + 0.05:
			return d
		d += 1.0
	return cap

func _build_crossing(c: Vector2, kind: String) -> void:
	var cl := river.closest(Vector3(c.x, 0, c.y))
	var t: Vector3 = cl["tangent"]
	var nrm := Vector3(-t.z, 0, t.x)
	var centre: Vector3 = cl["point"]
	var hf: HeightField = world.hf
	crossings.append({"c": c, "kind": kind, "centre": centre, "nrm": nrm})
	var style: Dictionary = PropsScatter.STYLE.get(world.planet_id, PropsScatter.STYLE["aether"])
	if kind == "bridge":
		var span := river.width + 16.0
		var bl := hf.height_at(centre.x + nrm.x * span * 0.5, centre.z + nrm.z * span * 0.5)
		var br := hf.height_at(centre.x - nrm.x * span * 0.5, centre.z - nrm.z * span * 0.5)
		var deck_y := maxf(centre.y + river.SURGE_HEIGHT + 1.2, (bl + br) * 0.5 + 0.3)
		var b := ModelLib.instance_tinted("res://assets/models/props/bridge_architect.glb", Color(style["rock"]).lightened(0.2), Color(style["glow"]))
		b.position = Vector3(centre.x, deck_y, centre.z)
		# deck runs along local Z: align it with the river normal
		b.rotation.y = atan2(nrm.x, nrm.z)
		add_child(b)
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(4.0, 0.6, 34.0)
		cs.shape = sh
		body.add_child(cs)
		body.position = b.position
		body.rotation.y = b.rotation.y
		add_child(body)
		# ramps down to the banks: out past the drawn edge to dry ground (v4.1), a stone causeway
		var slab := StandardMaterial3D.new()
		slab.albedo_color = Color(style["rock"]).lightened(0.2)
		slab.roughness = 0.95
		for side in [-1, 1]:
			var end: Vector3 = b.position + nrm * side * 17.0
			var bank := bank_distance(river, hf, centre, nrm, side, 17.0)
			var run := maxf(8.0, bank + 1.0 - 17.0)
			var foot: Vector3 = end + nrm * side * run
			var ground := hf.height_at(foot.x, foot.z)
			if deck_y - ground > 0.4 or bank > 17.0:   # down to the bank, or across a strip of edge
				var ramp := StaticBody3D.new()
				ramp.name = "BridgeRamp"
				var rcs := CollisionShape3D.new()
				var rsh := BoxShape3D.new()
				var ramp_len := sqrt(run * run + pow(deck_y - ground, 2))
				rsh.size = Vector3(4.0, 0.4, ramp_len)
				rcs.shape = rsh
				ramp.add_child(rcs)
				ramp.position = (end + nrm * side * run * 0.5)
				ramp.position.y = (deck_y + ground) * 0.5
				ramp.rotation.y = b.rotation.y
				ramp.rotate_object_local(Vector3.RIGHT, side * atan2(deck_y - ground, run))
				add_child(ramp, true)
				if run > 8.5:   # longer than the bridge model's own ramp: draw the causeway
					var mi := MeshInstance3D.new()
					var bm := BoxMesh.new()
					bm.size = Vector3(4.2, 0.7, ramp_len)
					bm.material = slab
					mi.mesh = bm
					mi.transform = ramp.transform.translated_local(Vector3(0, -0.15, 0))
					add_child(mi)
		var tag := ModelLib.label3d("설계자 다리", 34, Color(style["glow"]))
		tag.position = b.position + Vector3(0, 4, 0)
		tag.visibility_range_end = 90.0
		add_child(tag)
	elif kind == "arch":
		_build_arch(centre, nrm, t, style)
	elif kind == "ford":
		_build_ford(centre, nrm, t, style)
		_build_approach(centre, nrm, (river.width + 4.0) * 0.5, style)
	else:
		var count := 7
		for k in count:
			var off := (float(k) / (count - 1) - 0.5) * (river.width + 4.0)
			var p := centre + nrm * off
			var top := centre.y + 0.35
			var s := ModelLib.instance_tinted("res://assets/models/props/stepping_stone.glb", Color(style["rock"]), Color(style["glow"]))
			s.position = Vector3(p.x, top - 0.6, p.z)
			add_child(s)
			var body := StaticBody3D.new()
			var cs := CollisionShape3D.new()
			var sh := CylinderShape3D.new()
			sh.radius = 1.3
			sh.height = 1.2
			cs.shape = sh
			body.add_child(cs)
			body.position = Vector3(p.x, top - 0.6, p.z)
			add_child(body)
		_build_approach(centre, nrm, (river.width + 4.0) * 0.5 + APPROACH_STEP, style)

## Offsets (m from the centreline, both sides) of the tall stones that carry a crossing from `from`
## out to the bank across water that is still deeper than a step (empty for other kinds).
static func approach_offsets(r: River, hf: HeightField, centre: Vector3, nrm: Vector3, from: float) -> Array:
	var out := []
	if not r.kind in APPROACH_KINDS:
		return out
	for side in [-1.0, 1.0]:
		var d := from
		while d < r.width * 0.5 + FILL_REACH:
			var g := hf.height_at(centre.x + nrm.x * d * side, centre.z + nrm.z * d * side)
			if g > centre.y - 0.5:
				break   # the bank: shallow enough to step ashore
			out.append(d * side)
			d += APPROACH_STEP
	return out

func _build_approach(centre: Vector3, nrm: Vector3, from: float, style: Dictionary) -> void:
	var hf: HeightField = world.hf
	var top := centre.y + 0.35
	for off in approach_offsets(river, hf, centre, nrm, from):
		var p: Vector3 = centre + nrm * float(off)
		var g := hf.height_at(p.x, p.z)
		var tall := maxf(top - g + 0.4, 1.2)
		var s := ModelLib.instance_tinted("res://assets/models/props/stepping_stone.glb", Color(style["rock"]), Color(style["glow"]))
		s.name = "ApproachStone"
		s.scale = Vector3(0.85, tall / 1.2, 0.85)
		s.position = Vector3(p.x, top - tall * 0.5, p.z)
		add_child(s, true)
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var sh := CylinderShape3D.new()
		sh.radius = 1.1
		sh.height = tall
		cs.shape = sh
		body.add_child(cs)
		body.position = s.position
		add_child(body)

## Height of the arch walkway at s in [-1, 1] (bank to bank): rising from the bank ground g0/g1
## by `rise` at the middle; past |s| > 1 it dips into the ground so the ends meet the bank.
static func arch_height(g0: float, g1: float, rise: float, s: float) -> float:
	return lerpf(g0, g1, (s + 1.0) * 0.5) + rise * (1.0 - s * s)

func _build_arch(centre: Vector3, nrm: Vector3, t: Vector3, style: Dictionary) -> void:
	var hf: HeightField = world.hf
	# the feet stand on dry ground past the drawn edge (v4.1)
	var half := maxf(river.width * 0.5 + 10.0, maxf(bank_distance(river, hf, centre, nrm, -1.0, river.width * 0.5), bank_distance(river, hf, centre, nrm, 1.0, river.width * 0.5)) + 1.0)
	var g0 := 0.0
	var g1 := 0.0
	var top := 0.0
	var rise := 0.0
	for _pass in 4:
		# the walkway never dips under the river's surface, even where a bank lies far out
		g0 = maxf(hf.height_at(centre.x - nrm.x * half, centre.z - nrm.z * half), centre.y + 0.3)
		g1 = maxf(hf.height_at(centre.x + nrm.x * half, centre.z + nrm.z * half), centre.y + 0.3)
		top = maxf(centre.y + River.SURGE_HEIGHT + ARCH_CLEARANCE, maxf(g0, g1) + 2.0)
		rise = top - (g0 + g1) * 0.5
		var need := (2.0 * rise + absf(g1 - g0) * 0.5) / ARCH_MAX_SLOPE
		if need <= half:
			break
		half = need
	var rock := StandardMaterial3D.new()
	rock.albedo_color = Color(style["rock"]).lightened(0.12)
	rock.roughness = 1.0
	var body := StaticBody3D.new()
	body.name = "NaturalArch"
	add_child(body)
	var n_seg := 16
	for k in n_seg:
		var s0 := -1.12 + 2.24 * k / n_seg
		var s1 := -1.12 + 2.24 * (k + 1) / n_seg
		var p0 := Vector3(centre.x, 0, centre.z) + nrm * half * s0
		var p1 := Vector3(centre.x, 0, centre.z) + nrm * half * s1
		p0.y = arch_height(g0, g1, rise, s0)
		p1.y = arch_height(g0, g1, rise, s1)
		var dir := p1 - p0
		var mid := (p0 + p1) * 0.5
		var basis := Basis.looking_at(dir.normalized(), Vector3.UP)
		var seg_len := dir.length() + 0.4
		# collision slab: its top face lies on the walkway line
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(ARCH_WIDTH, 1.0, seg_len)
		cs.shape = sh
		cs.transform = Transform3D(basis, mid - basis.y * 0.5)
		body.add_child(cs)
		# rock mass, thicker toward the feet like a weathered sandstone arch
		var thick := lerpf(1.8, 5.0, clampf(absf(s0 + s1) * 0.5, 0.0, 1.0))
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(ARCH_WIDTH + 0.8, thick, seg_len)
		bm.material = rock
		mi.mesh = bm
		mi.transform = Transform3D(basis, mid - basis.y * thick * 0.5)
		add_child(mi)
	for side in [-1.0, 1.0]:
		var foot: Vector3 = Vector3(centre.x, 0, centre.z) + nrm * half * side + t * (ARCH_WIDTH * 0.5 + 2.5)
		var r := ModelLib.instance_tinted("res://assets/models/props/rock_b.glb", Color(style["rock"]), Color(style["glow"]))
		r.position = Vector3(foot.x, hf.height_at(foot.x, foot.z) - 0.3, foot.z)
		r.scale = Vector3.ONE * 2.2
		add_child(r)
	var tag := ModelLib.label3d("자연 아치", 34, Color(style["glow"]))
	tag.position = Vector3(centre.x, top + 3.5, centre.z)
	tag.visibility_range_end = 90.0
	add_child(tag)
	arches.append({"centre": centre, "nrm": nrm, "half": half, "top": top})

func _build_ford(centre: Vector3, nrm: Vector3, t: Vector3, style: Dictionary) -> void:
	river.fords.append(Vector2(centre.x, centre.z))
	# low flat stones mark the up- and downstream edges of the wading stretch
	for edge in [-1.0, 1.0]:
		for k in 4:
			var off := (float(k) / 3.0 - 0.5) * (river.width - 2.0)
			var p: Vector3 = centre + t * edge * (River.FORD_R - 1.0) + nrm * off
			var s := ModelLib.instance_tinted("res://assets/models/props/stepping_stone.glb", Color(style["rock"]), Color(style["glow"]))
			s.position = Vector3(p.x, world.hf.height_at(p.x, p.z) - 0.35, p.z)
			s.scale = Vector3(0.8, 0.4, 0.8)
			add_child(s)
	var tag := ModelLib.label3d("얕은 여울 · 걸어서 건널 수 있음", 30, Color(style["glow"]))
	tag.position = centre + Vector3(0, 3.0, 0)
	tag.visibility_range_end = 70.0
	add_child(tag)

# ------------------------------------------------------------------ bank dressing (v4.1 §4.4)
## Where the stones and reeds go along one river (pure: river, its sections, the ground, the crossing
## plan, the map layout and a seed). Returns {model: [Transform3D]} for ROCKS and "reeds".
## Rules: only in the bank band (past the channel, around the waterline or the channel's rim), none
## near a crossing, the landing or the cave, none in the sea; reeds only by water (REED_KINDS), on
## gentle ground from a little under the surface to a little above it.
static func bank_plan(r: River, secs: Array, hf: HeightField, plan: Array, layout: Dictionary, density: float, seed: int) -> Dictionary:
	var out := {"reeds": []}
	for m in ROCKS:
		out[m] = []
	if secs.is_empty():
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var half := r.width * 0.5
	var reeds_ok := r.kind in REED_KINDS
	var land: Vector2 = Layout.v2(layout["landing"]) if layout.has("landing") else Vector2(1e6, 1e6)
	var cave: Vector2 = Layout.v2(layout["cave"]["entrance"]) if layout.get("cave", {}).has("entrance") else Vector2(1e6, 1e6)
	var small := r.width < 12.0
	for s in secs:
		var p: Vector3 = s["p"]
		var t: Vector3 = s["t"]
		var acr: Vector3 = s["acr"]
		var lat: PackedFloat32Array = s["lat"]
		var dep: PackedFloat32Array = s["depth"]
		for side: int in [-1, 1]:
			var k1 := 3 + side * 2
			# the visible waterline: where the surface meets the bank, or the rim of a thick liquid
			var shore: float = absf(lat[k1]) if dep[k1] == 0.0 else absf(lat[3 + side * 3])
			var tries := 2 if small else 3
			for _k in tries:
				var want_reed := reeds_ok and rng.randf() < 0.55
				var off: float
				if want_reed:
					off = shore + rng.randf_range(-2.2, 1.6)
				else:
					off = shore + rng.randf_range(-1.2, 4.5 if not small else 2.5)
				if rng.randf() > density * (0.45 if want_reed else 0.32):
					continue
				off = maxf(off, half + (1.0 if want_reed else 0.6))
				var q := p + acr * off * side + t * rng.randf_range(-3.0, 3.0)
				var q2 := Vector2(q.x, q.z)
				if not bank_clear(q2, plan, land, cave, hf):
					continue
				var g := hf.height_at(q.x, q.z)
				var nrm := hf.normal_at(q.x, q.z)
				if want_reed:
					# the river's surface here (it falls along the channel by the section's slope)
					var sy := p.y - float(s["slope"]) * (q - p).dot(t)
					if g < sy - 0.6 or g > sy + 1.1 or nrm.y < 0.8:
						continue
					var colony := rng.randi_range(1, 3)
					for _c in colony:
						var cq := q + Vector3(rng.randf_range(-1.6, 1.6), 0, rng.randf_range(-1.6, 1.6))
						if absf((cq - p).dot(acr)) < half + 0.8 or not bank_clear(Vector2(cq.x, cq.z), plan, land, cave, hf):
							continue
						var cg := hf.height_at(cq.x, cq.z)
						var csy := p.y - float(s["slope"]) * (cq - p).dot(t)
						if cg < csy - 0.6 or cg > csy + 1.1:
							continue
						var sc := rng.randf_range(0.75, 1.3)
						var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.85, 1.2), sc))
						out["reeds"].append(Transform3D(b, Vector3(cq.x, cg - 0.05, cq.z)))
				else:
					if nrm.y < 0.55 or g < hf.water_level - 0.3:
						continue
					var pick := rng.randf()
					var mi := 0
					var acc := 0.0
					for j in ROCKS.size():
						acc += ROCK_WEIGHTS[j]
						if pick <= acc:
							mi = j
							break
					var sc := rng.randf_range(0.55, 1.7) * (0.7 if small else 1.0)
					var up := Vector3.UP.lerp(nrm, 0.6).normalized()
					var b := Basis(Vector3.UP, rng.randf() * TAU)
					b = Basis(Quaternion(Vector3.UP, up)) * b
					b = b.scaled(Vector3(sc, sc * rng.randf_range(0.8, 1.15), sc))
					out[ROCKS[mi]].append(Transform3D(b, Vector3(q.x, g, q.z)))
	return out

## A bank spot stays clear of crossings (bridges, arches, stepping stones, fords), the landing pad and
## the cave mouth, and of hazard zones and the sea.
static func bank_clear(q: Vector2, plan: Array, land: Vector2, cave: Vector2, hf: HeightField) -> bool:
	for c in plan:
		if q.distance_to(c[0]) < float(CLEAR_R.get(c[1], 24.0)):
			return false
	if q.distance_to(land) < 40.0 or q.distance_to(cave) < 30.0:
		return false
	var b := hf.biome_at(q.x, q.y)
	return b != HeightField.BIOME_LANDING and b != HeightField.BIOME_CAVE and b != HeightField.BIOME_ZONE and b != HeightField.BIOME_OCEAN

func _build_banks(plan: Array) -> void:
	var hf: HeightField = world.hf
	var low := GameState.quality == "low"
	var density := LOW_DENSITY if low else 1.0
	var key := Regions.seed_key(world.planet_id, Regions.region_of(world))
	var lists := cached_bank_plan(river, sections, hf, plan, world.layout, density, GameState.seed_for("%s:river_banks" % key)).duplicate(true)
	if creek != null:
		var more := cached_bank_plan(creek, creek_sections, hf, plan, world.layout, density, GameState.seed_for("%s:creek_banks" % key))
		for m in more:
			lists[m].append_array(more[m])
	var style: Dictionary = PropsScatter.STYLE.get(world.planet_id, PropsScatter.STYLE["aether"])
	var root := Node3D.new()
	root.name = "RiverBanks"
	add_child(root)
	var grain: Texture2D = Warmup.load_shared("res://assets/textures/water/water_foam.png")
	var rock_mat := ShaderMaterial.new()
	rock_mat.shader = load("res://shaders/river_rock.gdshader")
	rock_mat.set_shader_parameter("rock_color", Color(style["rock"]).lightened(0.08))
	rock_mat.set_shader_parameter("moss_color", Color(style["plant"]).darkened(0.35))
	rock_mat.set_shader_parameter("moss_amount", MOSS.get(river.kind, 0.0))
	rock_mat.set_shader_parameter("grain_tex", grain)
	var reed_mat := ShaderMaterial.new()
	reed_mat.shader = load("res://shaders/river_reeds.gdshader")
	reed_mat.set_shader_parameter("atlas", Warmup.load_shared("res://assets/textures/water/reed_atlas.png"))
	reed_mat.set_shader_parameter("tint", Color(style["plant"]))
	var head_mat: ShaderMaterial = reed_mat.duplicate()
	head_mat.set_shader_parameter("is_head", true)
	var far := BANK_RANGE["rocks"] * (0.75 if low else 1.0)
	for m in ROCKS:
		_emit_bank(root, "res://assets/models/props/%s.glb" % m, lists[m], [rock_mat], far, m)
	_emit_bank(root, "res://assets/models/props/reeds.glb", lists["reeds"], [reed_mat, head_mat], BANK_RANGE["reeds"] * (0.7 if low else 1.0), "reeds")
	bank_counts = {}
	for m in lists:
		bank_counts[m] = lists[m].size()

## MultiMeshes per 192 m cell (one per model part), drawn out to `far` metres from the cell.
func _emit_bank(root: Node3D, path: String, xforms: Array, mats: Array, far: float, label: String) -> void:
	if xforms.is_empty():
		return
	var parts := ModelLib.parts(path)
	var cell := HeightField.SIZE / BANK_GRID
	var buckets := {}
	for xf in xforms:
		var o: Vector3 = xf.origin
		var key := Vector2i(clampi(int((o.x + HeightField.HALF) / cell), 0, BANK_GRID - 1), clampi(int((o.z + HeightField.HALF) / cell), 0, BANK_GRID - 1))
		if not buckets.has(key):
			buckets[key] = []
		buckets[key].append(xf)
	for pi in parts.size():
		var mesh: Mesh = parts[pi]["mesh"]
		var pxf: Transform3D = parts[pi]["xform"]
		var m: Material = mats[mini(pi, mats.size() - 1)]
		if mats.size() > 1:   # reeds: the cattail part (plain geometry) takes the head material
			var nm: String = mesh.surface_get_material(0).resource_name if mesh.surface_get_material(0) else ""
			m = mats[1] if nm.begins_with("ReedHead") else mats[0]
		for k in buckets:
			var list: Array = buckets[k]
			var c := Vector3(-HeightField.HALF + (k.x + 0.5) * cell, 0, -HeightField.HALF + (k.y + 0.5) * cell)
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = list.size()
			for i in list.size():
				var t: Transform3D = list[i] * pxf
				t.origin -= c
				mm.set_instance_transform(i, t)
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_%d_%d_%d" % [label, pi, k.x, k.y]
			mmi.multimesh = mm
			mmi.material_override = m
			mmi.position = c
			mmi.visibility_range_end = far + cell * 0.5
			mmi.visibility_range_end_margin = 20.0
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if label == "reeds" else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			root.add_child(mmi)

# ------------------------------------------------------------------ methane bubbles
func _build_bubbles(crossings: Array) -> void:
	var n := river.pts.size()
	var total := 0.0
	for i in range(1, n):
		total += Vector2(river.pts[i].x - river.pts[i - 1].x, river.pts[i].z - river.pts[i - 1].z).length()
	var along := 0.0
	var next := BUBBLE_SPACING * 0.5
	var side := 1.0
	for i in range(1, n - 1):
		var p := river.pts[i]
		along += Vector2(p.x - river.pts[i - 1].x, p.z - river.pts[i - 1].z).length()
		if along < next or along < total * 0.08 or along > total * 0.92:
			continue
		var clear := true
		for c in crossings:
			if Vector2(p.x, p.z).distance_to(Vector2(float(c[0]), float(c[1]))) < 22.0:
				clear = false
		if not clear:
			continue
		next = along + BUBBLE_SPACING
		var a := river.pts[i - 1]
		var b := river.pts[i + 1]
		var tan := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var pos := p + Vector3(-tan.z, 0, tan.x) * side * river.width * 0.25
		pos.y = river.surface_at(pos)
		side = -side
		var fx := CPUParticles3D.new()
		fx.position = pos
		fx.amount = 16
		fx.lifetime = 1.4
		fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		fx.emission_sphere_radius = 1.4
		fx.direction = Vector3.UP
		fx.spread = 10.0
		fx.gravity = Vector3(0, 1.2, 0)
		fx.initial_velocity_min = 0.2
		fx.initial_velocity_max = 0.6
		fx.scale_amount_min = 0.6
		fx.scale_amount_max = 1.4
		var sm := SphereMesh.new()
		sm.radius = 0.12
		sm.height = 0.24
		sm.radial_segments = 8
		sm.rings = 4
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.75, 0.8, 0.45, 0.7)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.roughness = 0.1
		sm.material = m
		fx.mesh = sm
		fx.visibility_range_end = 120.0
		add_child(fx)
		bubbles.append({"pos": pos, "fx": fx, "regrow": 0.0})

## The laser beam runs from..to: the first live bubble spot on the line (with clear terrain in
## between) ignites. Returns true when something exploded.
func on_laser(from: Vector3, to: Vector3) -> bool:
	for b in bubbles:
		if b["regrow"] > 0.0:
			continue
		var p: Vector3 = b["pos"]
		var q := Geometry3D.get_closest_point_to_segment(p, from, to)
		if q.distance_to(p) > BUBBLE_HIT_R or not _clear_line(from, q):
			continue
		explode(b)
		return true
	return false

func _clear_line(from: Vector3, to: Vector3) -> bool:
	var hf: HeightField = world.hf
	for k in range(1, 8):
		var s := from.lerp(to, k / 8.0)
		if s.y < hf.height_at(s.x, s.z) - 0.5:
			return false
	return true

func explode(b: Dictionary) -> void:
	var p: Vector3 = b["pos"]
	b["regrow"] = BUBBLE_REGROW
	(b["fx"] as CPUParticles3D).emitting = false
	var flash := OmniLight3D.new()
	flash.name = "MethaneBlast"
	flash.light_color = Color(1.0, 0.65, 0.25)
	flash.omni_range = 22.0
	flash.light_energy = 9.0
	flash.position = p + Vector3(0, 1.5, 0)
	add_child(flash)
	var ball := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(1.0, 0.6, 0.2, 0.85)
	sm.material = m
	ball.mesh = sm
	ball.position = p + Vector3(0, 1.0, 0)
	add_child(ball)
	var tw := create_tween()
	tw.tween_property(flash, "light_energy", 0.0, 0.7)
	tw.parallel().tween_property(ball, "scale", Vector3.ONE * 4.5, 0.5)
	tw.parallel().tween_property(m, "albedo_color:a", 0.0, 0.6)
	tw.tween_callback(func(): flash.queue_free(); ball.queue_free())
	var pl: Player = world.player
	var d := pl.global_position.distance_to(p)
	if d < 80.0:
		Audio.play_at("hit", p, 2.0, 120.0)
	if d < BLAST_R:
		var item := Items.resist_item_for("heat")
		var resist := Items.RESIST_FACTOR if item != "" and GameState.has_item(item) else 1.0
		GameState.apply_damage(BLAST_SUIT * (1.0 - 0.5 * d / BLAST_R) * resist, 0.0, "메탄 폭발")
		var away := Vector3(pl.global_position.x - p.x, 0, pl.global_position.z - p.z)
		away = away.normalized() if away.length() > 0.1 else Vector3.FORWARD
		pl.add_impulse(away * BLAST_PUSH + Vector3(0, 6.0, 0))
		pl.shake = maxf(pl.shake, 0.12)
		Events.screen_flash.emit(Color(1.0, 0.6, 0.2), 0.5)
	Events.notify("메탄 거품 폭발!")
	if not GameState.seen_notes.has("methane_bubble"):
		GameState.seen_notes["methane_bubble"] = true
		Events.science_note.emit("methane_bubble")

func _tick_bubbles(dt: float) -> void:
	for b in bubbles:
		if b["regrow"] > 0.0:
			b["regrow"] -= dt
			if b["regrow"] <= 0.0:
				(b["fx"] as CPUParticles3D).emitting = true

func _process(dt: float) -> void:
	_sky_t -= dt
	if _sky_t <= 0.0:
		_sky_t = 0.5
		_update_sky()

func _physics_process(dt: float) -> void:
	if world == null or world.player == null or river == null:
		return
	_tick_bubbles(dt)
	mesh_inst.visible = not river.is_dry()
	mesh_inst.position.y = river.surge * River.SURGE_HEIGHT
	var sp := float(river.spec()["push"]) if river.surge < 0.5 else float(river.spec()["surge_push"])
	if _is_river_shader(mat):
		mat.set_shader_parameter("speed", sign(sp) * clampf(absf(sp) * 0.12, 0.15, 1.6))
		mat.set_shader_parameter("surge", river.surge)
	var pl: Player = world.player
	var feet := pl.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
	if not river.is_dry():   # the river is heard along its whole bank, louder in a surge
		Audio.spot("river", Audio.river_sound(river.kind), river.closest(feet)["point"], 6.0 * river.surge, 110.0, river.width * 0.5)
	var inside := river.is_inside(feet)
	var wading := inside and river.in_ford(feet)
	if wading:
		# shallow ford: slow going and a gentle current, but no fluid damage
		pl.slow_factor = minf(pl.slow_factor, FORD_SLOW)
		pl.push(river.flow_force(feet) * 0.25)
		if not _was_wading:
			Events.notify("얕은 여울 — 천천히 걸어서 건너세요")
		inside = false
	_was_wading = wading
	if inside:
		var fx := river.effects(feet)
		pl.push(fx["push"])
		pl.slow_factor = minf(pl.slow_factor, HOT_RIVER_SLOW if river.kind in ["lava", "plasma"] else WATER_RIVER_SLOW)
		var drown := 0.0
		if pl.camera.global_position.y < river.surface_at(feet) and river.kind in ["tidal", "blackwater", "flashflood"]:
			drown = 8.0
		GameState.apply_damage(fx["suit"] * dt, (fx["o2"] + drown) * dt, Planets.get_planet(world.planet_id)["river"]["name"])
		if river.spec().has("lift"):
			pl.push(Vector3(0, river.spec()["lift"], 0))
		if not _was_inside:
			Events.notify("%s 진입 — 위험!" % Planets.get_planet(world.planet_id)["river"]["name"])
			if not GameState.seen_notes.has("river_" + river.kind):
				GameState.seen_notes["river_" + river.kind] = true
				Events.science_note.emit("river_" + river.kind)
	_was_inside = inside
	var ground: float = world.hf.height_at(feet.x, feet.z)
	var edge := not inside and not wading and river.in_edge(feet, ground, world.hf.water_level)
	if edge:
		_apply_edge(pl, river, feet, ground, dt, Planets.get_planet(world.planet_id)["river"]["name"])
	if edge and not _was_edge and river.kind in ["lava", "plasma", "acid", "methane"]:
		Events.notify("%s 가장자리 — 얕아도 위험합니다" % Planets.get_planet(world.planet_id)["river"]["name"])
	_was_edge = edge
	_apply_creek(pl, feet, dt)

## v4.1: the visible liquid past the channel (River.in_edge): the liquid's own harm scaled by its
## depth, a trickle of current, wading slow-down; the head under deep water still drowns.
func _apply_edge(pl: Player, r: River, feet: Vector3, ground: float, dt: float, label: String) -> void:
	var depth := r.surface_at(feet) - ground
	var fx := r.edge_effects(feet, depth)
	pl.push(fx["push"])
	pl.slow_factor = minf(pl.slow_factor, HOT_RIVER_SLOW if r.kind in ["lava", "plasma"] else WATER_RIVER_SLOW)
	var drown := 8.0 if pl.camera.global_position.y < r.surface_at(feet) and r.kind in ["tidal", "blackwater", "flashflood"] else 0.0
	GameState.apply_damage(float(fx["suit"]) * dt, (float(fx["o2"]) + drown) * dt, label)

## The second river is shallow: no drowning, just its fluid (acid: suit corrosion) and a current.
func _apply_creek(pl: Player, feet: Vector3, dt: float) -> void:
	if creek == null:
		return
	var in_creek := creek.is_inside(feet)
	if in_creek:
		var fx := creek.effects(feet)
		pl.push(fx["push"])
		pl.slow_factor = minf(pl.slow_factor, HOT_RIVER_SLOW if creek.kind in ["lava", "plasma"] else WATER_RIVER_SLOW)
		GameState.apply_damage(fx["suit"] * dt, fx["o2"] * dt, creek_name)
		if not _in_creek:
			Events.notify("%s 진입 — 슈트 부식!" % creek_name)
			if creek_note != "" and not GameState.seen_notes.has(creek_note):
				GameState.seen_notes[creek_note] = true
				Events.science_note.emit(creek_note)
	_in_creek = in_creek
	if not in_creek:
		var ground: float = world.hf.height_at(feet.x, feet.z)
		if creek.in_edge(feet, ground, world.hf.water_level):
			_apply_edge(pl, creek, feet, ground, dt, creek_name)
