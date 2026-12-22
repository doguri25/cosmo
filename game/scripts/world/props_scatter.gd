class_name PropsScatter
extends Node3D
## Deterministic scatter of rocks/plants/crystals as MultiMeshes, grouped into 4x4 regions
## (384 m) so distant regions are culled with visibility ranges. Also returns collision
## circles for big props so the player can't walk through trees and pillars.
##
## v4.1 trees (spec v4.1 §5): a tree entry of SETS places its VARIANTS (picked by their own
## seeded rng, so the placement itself is unchanged). The detailed model is drawn within
## LOD_NEAR m of the camera from 8x8 cells (192 m), the *_lod.glb model beyond it from the 4x4
## regions: the tree_sway shaders keep or drop each instance by its distance to the camera,
## visibility ranges cut whole cells. Jungle planets get fern bushes under their jungle trees
## (no colliders). The wind follows the weather, like the ground cover.
##
## v4.2:
##  * rocks (spec v4.2 §4): rock_a/b/c mix their Blender shape variants (ROCK_VARIANTS, their own
##    rng stream, so the placement is unchanged); high quality draws the detailed model within
##    ROCK_NEAR m and the *_lod.glb beyond, low quality the LOD model only (rock.gdshader, RockLook);
##  * N3: the parts of a tree model are merged into one multi-surface mesh (one node per cell, not
##    three); low quality uses the 384 m regions only and the LOD trees only (no switch to pop);
##    at high quality the near / LOD switch cross-fades with a dither over LOD_BAND m;
##  * N8: every value of a placement is drawn before the river test, and a spot in a river still
##    uses its turn, so everything off the rivers stands where v4.0 put it;
##  * grounding: every prop sits on the lowest ground under its footprint (FOOT x scale);
##  * basalt column props on the layout's "columns" fields (their own rng stream).

const REGIONS := 4
const REGION_SIZE := HeightField.SIZE / REGIONS
const P := "res://assets/models/props/"
const TREE_CELLS := 8
const TREE_CELL := HeightField.SIZE / TREE_CELLS
const TREE_REACH := TREE_CELL * 0.7072 + 8.0      # cell centre to its farthest instance, plus slack
const REGION_REACH := REGION_SIZE * 0.7072 + 8.0
const TREE_FAR := 520.0                           # like the other props: cells beyond are culled
const LOD_BAND := 10.0                            # m over which the near and LOD models cross-fade
## v4.2 rock shape variants: [model, weight]
const ROCK_VARIANTS := {
	"rock_a": [["rock_a", 0.4], ["rock_a_2", 0.3], ["rock_a_3", 0.3]],
	"rock_b": [["rock_b", 0.4], ["rock_b_2", 0.3], ["rock_b_3", 0.3]],
	"rock_c": [["rock_c", 0.4], ["rock_c_2", 0.3], ["rock_c_3", 0.3]],
}
const ROCK_NEAR := 70.0    # high quality: detailed rocks within this distance
const COLUMNS := "basalt_columns"
## footprint radius (m, before scaling) a prop is grounded over (Placement.ground_y); others 1 m
const FOOT := {"rock_a": 1.1, "rock_b": 1.8, "rock_c": 0.9, "crystal_cluster": 0.9, "cactus_prism": 0.5, "obsidian_pillar": 1.4,
	"ice_spire": 1.6, "monolith": 1.1, "obelisk_glyph": 1.0, "rib_fossil": 3.5, "alien_tree_jungle": 0.8, "alien_tree_mushroom": 0.7,
	"basalt_columns": 2.0}
## v4.8: models whose "Glow" surface is crystal: [foot (object y), metres it darkens over, light held inside]
const CRYSTAL := {"crystal_cluster": [-0.6, 0.9, 1.3], "cactus_prism": [-2.0, 1.4, 0.7]}
## how deep a model already reaches below its origin (m, before scaling): rocks are sunk ~22% in
## their own model, so they only go lower where the ground falls away more than that
const BURY := {"rock_a": 0.4, "rock_b": 0.6, "rock_c": 0.75}
## variants of a SETS tree model: [model, weight]
const VARIANTS := {
	"alien_tree_jungle": [["alien_tree_jungle", 0.4], ["alien_tree_jungle_b", 0.33], ["alien_tree_jungle_c", 0.27]],
	"alien_tree_mushroom": [["alien_tree_mushroom", 0.6], ["alien_tree_mushroom_b", 0.4]],
}
const FERN := "fern_bush"
const FERN_PLANETS := ["verdant", "novaterra", "thalassia"]
## per quality: detailed model within LOD_NEAR m, ferns per jungle tree and how far ferns show
const LOD_NEAR := {"high": 150.0, "low": 60.0}
const FERNS_PER_TREE := {"high": 3, "low": 1}
const FERN_RANGE := {"high": 110.0, "low": 50.0}
## stiffness per model (tree_sway sway_scale)
const SWAY := {"alien_tree_mushroom": 0.3, "alien_tree_mushroom_b": 0.35, "fern_bush": 1.6}
const TEX := "res://assets/textures/trees/"

# per planet: [model, count, min_scale, max_scale, rule, collide_radius]
# rules: "land" (above water, not river/landing), "slope" (rocky slopes), "zone" (hazard zones), "flat"
const SETS := {
	"novaterra": [["rock_a", 160, 0.6, 1.6, "land", 0.0], ["alien_tree_jungle", 120, 0.6, 1.0, "flat", 0.8], ["rock_b", 60, 0.8, 2.0, "slope", 1.5]],
	"aether": [["rock_a", 320, 0.6, 1.8, "land", 0.0], ["rock_b", 140, 1.0, 3.0, "slope", 2.0], ["crystal_cluster", 160, 0.8, 2.2, "zone", 0.0],
		["crystal_cluster", 80, 0.6, 1.4, "land", 0.0], ["alien_tree_mushroom", 90, 0.6, 1.2, "flat", 0.6]],
	"verdant": [["alien_tree_jungle", 520, 0.7, 1.5, "flat", 0.9], ["alien_tree_mushroom", 200, 0.6, 1.4, "land", 0.7], ["rock_a", 200, 0.6, 1.6, "land", 0.0], ["rock_b", 80, 1.0, 2.6, "slope", 2.0]],
	"solaris": [["rock_b", 220, 1.0, 3.2, "land", 2.0], ["rock_c", 200, 0.8, 2.4, "slope", 1.2], ["cactus_prism", 260, 0.7, 1.6, "flat", 0.4], ["monolith", 14, 0.8, 1.2, "flat", 1.2]],
	"pyro": [["obsidian_pillar", 200, 0.8, 2.2, "land", 1.4], ["rock_a", 300, 0.6, 2.0, "land", 0.0], ["rock_b", 140, 1.0, 3.0, "slope", 2.0], ["crystal_cluster", 70, 0.6, 1.4, "land", 0.0]],
	"glacies": [["ice_spire", 260, 0.6, 2.0, "land", 1.4], ["rock_c", 200, 0.6, 2.0, "land", 0.0], ["crystal_cluster", 120, 0.6, 1.6, "land", 0.0], ["rock_b", 90, 1.0, 2.6, "slope", 2.0]],
	"architect": [["crystal_cluster", 260, 0.8, 2.6, "land", 0.0], ["monolith", 40, 0.8, 1.6, "flat", 1.2], ["rock_b", 160, 1.0, 2.8, "slope", 2.0], ["alien_tree_mushroom", 90, 0.8, 1.6, "flat", 0.7]],
	"mnemosyne": [["rock_b", 200, 1.0, 3.2, "land", 2.0], ["rock_c", 220, 0.8, 2.4, "slope", 1.2], ["cactus_prism", 120, 0.6, 1.3, "flat", 0.4], ["obelisk_glyph", 18, 0.6, 1.0, "flat", 1.0]],
	"abyssia": [["obsidian_pillar", 160, 0.8, 2.4, "land", 1.4], ["rock_a", 260, 0.6, 2.0, "land", 0.0], ["crystal_cluster", 120, 0.8, 2.0, "land", 0.0], ["alien_tree_mushroom", 140, 0.8, 1.8, "flat", 0.7], ["rib_fossil", 10, 0.7, 1.2, "flat", 3.0]],
	"terminus": [["rock_b", 220, 1.0, 3.0, "land", 2.0], ["rock_c", 180, 0.8, 2.2, "slope", 1.2], ["ice_spire", 160, 0.6, 1.8, "land", 1.4], ["obsidian_pillar", 80, 0.6, 1.6, "land", 1.2]],
	"lumen": [["crystal_cluster", 320, 0.8, 2.8, "land", 0.0], ["ice_spire", 160, 0.6, 2.0, "land", 1.4], ["monolith", 30, 0.8, 1.4, "flat", 1.2], ["rock_c", 140, 0.6, 1.8, "slope", 1.0]],
	"thalassia": [["rock_a", 260, 0.6, 1.8, "land", 0.0], ["rock_b", 150, 1.0, 3.0, "slope", 2.0], ["alien_tree_jungle", 190, 0.6, 1.2, "flat", 0.8], ["alien_tree_mushroom", 80, 0.6, 1.2, "land", 0.6]],
	"meteora": [["rock_b", 240, 0.8, 2.8, "land", 2.0], ["rock_c", 260, 0.6, 2.2, "slope", 1.2], ["crystal_cluster", 120, 0.5, 1.4, "land", 0.0], ["obsidian_pillar", 60, 0.5, 1.3, "land", 1.0], ["monolith", 18, 0.8, 1.2, "flat", 1.2]],
	"nyx": [["obsidian_pillar", 170, 0.8, 2.4, "land", 1.4], ["alien_tree_mushroom", 200, 0.8, 1.9, "flat", 0.7], ["rock_a", 220, 0.6, 2.0, "land", 0.0], ["crystal_cluster", 90, 0.6, 1.6, "land", 0.0], ["monolith", 16, 0.8, 1.4, "flat", 1.2]],
}

# skin (main) and glow colours of props per planet
const STYLE := {
	"novaterra": {"rock": "#7d8590", "plant": "#4caf6a", "glow": "#38e0f8"},
	"aether": {"rock": "#7b8794", "plant": "#3fb6a8", "glow": "#5eead4"},
	"verdant": {"rock": "#5b6b5c", "plant": "#4f9148", "glow": "#a3e635"},
	"solaris": {"rock": "#a35a32", "plant": "#e8c070", "glow": "#fde047"},
	"pyro": {"rock": "#2e2220", "plant": "#3a2a2a", "glow": "#ff6b2b"},
	"glacies": {"rock": "#6f8fb0", "plant": "#bcd7ee", "glow": "#7dd3fc"},
	"architect": {"rock": "#4a3a6a", "plant": "#8b5cf6", "glow": "#c084fc"},
	"mnemosyne": {"rock": "#9a7b55", "plant": "#c9a86a", "glow": "#fbbf24"},
	"abyssia": {"rock": "#2a2140", "plant": "#7e22ce", "glow": "#e879f9"},
	"terminus": {"rock": "#5a3f36", "plant": "#b45309", "glow": "#fb923c"},
	"lumen": {"rock": "#3730a3", "plant": "#93c5fd", "glow": "#a5f3fc"},
	"thalassia": {"rock": "#4a5560", "plant": "#3f9a72", "glow": "#5eead4"},
	"meteora": {"rock": "#5a4f48", "plant": "#9a8a74", "glow": "#fbbf24"},
	"nyx": {"rock": "#22152a", "plant": "#7e3a8a", "glow": "#f0abfc"},
}

var colliders: Array = []    # [{x, z, r, model}]
var feet: Array = []         # v4.8: [x, z, footprint radius, SETS model] of every prop (ContactShadows)
var instance_count := 0
var fern_count := 0
var placed_by_model := {}    # model (tree variants apart) -> instances placed
var lod_near := 150.0        # detailed tree models within this many metres (LOD_NEAR)
var fern_range := 110.0
var wind := 0.35
var wind_dir := Vector2(0.8, 0.6)
var sway_materials: Array = []    # tree_sway materials, given the wind
var river_exclusion := true  # false: the v4.0 placement (tests compare against it)
var record := false          # true: keep every placement in `placements` (tests)
static var record_all := false   # tests: every PropsScatter records (the world builds its own)
var placements: Array = []   # [{"model": SETS model, "x", "z", "y"}] when `record`
var wet_dropped := {}        # SETS model -> spots skipped because they lie in a river
var grounded: Array = []     # [{"model", "c": Vector2, "r", "y"}] when `record`: props' feet (grounding test)
var _wind_sent := -1.0
var _mats := {}

static var _textures := {}

## seed_key: the map's run-seed key (Regions.seed_key: the planet id for its main map);
## mult: per-model count multipliers of a region (v4 §7, regions.gd "props").
func build(planet_id: String, hf: HeightField, layout: Dictionary, density: float, seed_key: String = "", mult: Dictionary = {}) -> void:
	var rng := RandomNumberGenerator.new()
	var key := seed_key if seed_key != "" else planet_id
	rng.seed = GameState.seed_for("%s:props" % key)   # spec v3.1 §2: new layout each run
	var vrng := RandomNumberGenerator.new()           # tree variants and ferns: their own streams,
	vrng.seed = GameState.seed_for("%s:props:variants" % key)   # so the placement above is unchanged
	var frng := RandomNumberGenerator.new()
	frng.seed = GameState.seed_for("%s:props:ferns" % key)
	if record_all:
		record = true
	var rrng := RandomNumberGenerator.new()           # v4.2 rock variants: their own stream too
	rrng.seed = GameState.seed_for("%s:props:rocks" % key)
	var q: String = GameState.quality if LOD_NEAR.has(GameState.quality) else "high"
	lod_near = LOD_NEAR[q]
	fern_range = FERN_RANGE[q]
	var rock_opts := RockLook.planet_opts(planet_id, Color(STYLE.get(planet_id, STYLE["aether"])["plant"]))
	var wa := float(hash(planet_id + ":wind") % 628) / 100.0   # the ground cover's wind direction
	wind_dir = Vector2(cos(wa), sin(wa))
	var style: Dictionary = STYLE.get(planet_id, STYLE["aether"])
	var zones: Array = layout.get("hazard_zones", [])
	var land: Vector2 = Layout.v2(layout["landing"])
	var cave: Vector2 = Layout.v2(layout["cave"]["entrance"]) if layout["cave"].has("entrance") else Vector2(99999, 99999)
	var city_r: float = float(layout["city"]["r"]) if layout.has("city") else 0.0
	var fern_list: Array = []   # Transform3D
	_setup_rivers(hf, layout)
	for entry in SETS.get(planet_id, []):
		var model: String = entry[0]
		var count := int(entry[1] * density * float(mult.get(model, 1.0)))
		var rule: String = entry[4]
		var is_plant := model.begins_with("alien_tree") or model == "cactus_prism"
		var skin := Color(style["plant"] if is_plant else style["rock"])
		var glow := Color(style["glow"])
		var variants: Array = VARIANTS.get(model, [])
		var rock_variants: Array = ROCK_VARIANTS.get(model, [])
		var ferns: int = FERNS_PER_TREE[q] if model == "alien_tree_jungle" and planet_id in FERN_PLANETS else 0
		var tree_lists := {}   # variant -> Array[Transform3D]
		var rock_lists := {}   # rock variant -> Array[Transform3D]
		var buckets := {}  # region -> Array[Transform3D]
		var foot := float(FOOT.get(model, 1.0))
		var tries := 0
		var placed := 0
		var kept := 0
		while placed < count and tries < count * 12:
			tries += 1
			var x := rng.randf_range(-700, 700)
			var z := rng.randf_range(-700, 700)
			if rule == "zone":
				if zones.is_empty():
					continue
				var zz: Dictionary = zones[rng.randi() % zones.size()]
				var a := rng.randf() * TAU
				var d := sqrt(rng.randf()) * float(zz["r"])
				x = zz["c"][0] + cos(a) * d
				z = zz["c"][1] + sin(a) * d
			var p2 := Vector2(x, z)
			if p2.distance_to(land) < 40.0 or p2.distance_to(cave) < 30.0 or (city_r > 0.0 and p2.length() < city_r + 10.0):
				continue
			var h := hf.height_at(x, z)
			if h < hf.water_level + 0.4:
				continue
			var b := hf.biome_at(x, z)
			if b == HeightField.BIOME_RIVER or b == HeightField.BIOME_LANDING or b == HeightField.BIOME_CAVE:
				continue
			var n := hf.normal_at(x, z)
			if rule == "slope" and n.y > 0.85:
				continue
			if rule == "flat" and n.y < 0.9:
				continue
			if rule == "zone" and b != HeightField.BIOME_ZONE:
				continue
			var s := rng.randf_range(entry[2], entry[3])
			var yaw := rng.randf() * TAU
			var stretch := rng.randf_range(0.85, 1.2)
			# N8: the variant too is drawn before the river test, and a spot in a river keeps its turn
			# (and its share of the count), so every placement after it stays where v4.0 had it
			var placed_model := model
			if not variants.is_empty():
				placed_model = _pick(variants, vrng)
			elif not rock_variants.is_empty():
				placed_model = _pick(rock_variants, rrng)
			placed += 1
			if river_exclusion and _wet(x, z, h):
				wet_dropped[model] = int(wet_dropped.get(model, 0)) + 1
				continue
			# grounding: the prop's base on the lowest ground under its footprint
			var bury := float(BURY.get(model, 0.0)) * s * stretch
			var y := minf(h, Placement.ground_y(hf, Vector2(x, z), foot * s) + bury) - 0.15 * s
			var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s * stretch, s)), Vector3(x, y, z))
			if record:
				placements.append({"model": model, "x": x, "z": z, "y": y})
				grounded.append({"model": placed_model, "c": Vector2(x, z), "r": foot * s, "y": y - bury})
			if not variants.is_empty():
				if not tree_lists.has(placed_model):
					tree_lists[placed_model] = []
				tree_lists[placed_model].append(xf)
				for k in ferns:
					_fern_near(x, z, s, entry[5], hf, frng, land, cave, city_r, fern_list)
			elif not rock_variants.is_empty():
				if not rock_lists.has(placed_model):
					rock_lists[placed_model] = []
				rock_lists[placed_model].append(xf)
			else:
				var rk := Vector2i(clampi(int((x + HeightField.HALF) / REGION_SIZE), 0, REGIONS - 1), clampi(int((z + HeightField.HALF) / REGION_SIZE), 0, REGIONS - 1))
				if not buckets.has(rk):
					buckets[rk] = []
				buckets[rk].append(xf)
			placed_by_model[placed_model] = int(placed_by_model.get(placed_model, 0)) + 1
			feet.append([x, z, foot * s, model])
			kept += 1
			if entry[5] > 0.0:
				colliders.append({"x": x, "z": z, "r": float(entry[5]) * s, "model": placed_model})
		if not variants.is_empty():
			_emit_tree_family(variants, tree_lists, skin, glow)
		elif not rock_variants.is_empty():
			_emit_rock_family(rock_variants, rock_lists, skin, glow, rock_opts)
		else:
			_emit(model, buckets, skin, glow)
		instance_count += kept
	if not fern_list.is_empty():
		_emit_trees(FERN, fern_list, Color(style["plant"]), Color(style["glow"]))
	_scatter_columns(key, hf, layout, density, Color(style["rock"]).darkened(0.25), Color(style["glow"]), rock_opts)

## v4.2 basalt columns on the layout's "columns" fields (the stepped lava sheets of the baker):
## clusters stand along the sheets' risers and over their tops; their own rng stream.
func _scatter_columns(key: String, hf: HeightField, layout: Dictionary, density: float, skin: Color, glow: Color, ropts: Dictionary) -> void:
	var fields: Array = layout.get("columns", [])
	if fields.is_empty():
		return
	var r := RandomNumberGenerator.new()
	r.seed = GameState.seed_for("%s:props:columns" % key)
	var list := []
	for f in fields:
		var c := Layout.v2(f["c"])
		var rad := float(f["r"])
		var e := float(f.get("e", 1.0))
		var a := deg_to_rad(float(f.get("a", 0.0)))
		var want := int(rad * rad * e * 0.012 * density)
		var tries := 0
		var got := 0
		while got < want and tries < want * 10:
			tries += 1
			var u := r.randf_range(-1.0, 1.0)
			var v := r.randf_range(-1.0, 1.0)
			var s := r.randf_range(0.6, 1.35)
			var yaw := r.randf() * TAU
			if u * u + v * v > 1.0:
				continue
			var off := Vector2(u * rad, v * rad * e).rotated(a)
			var p := c + off
			var h := hf.height_at(p.x, p.y)
			if h < hf.water_level + 0.5 or hf.biome_at(p.x, p.y) in [HeightField.BIOME_RIVER, HeightField.BIOME_LANDING, HeightField.BIOME_CAVE]:
				continue
			var n := hf.normal_at(p.x, p.y)
			# most along the steps (the risers), some on the sheets
			if n.y > 0.97 and r.randf() < 0.65:
				continue
			var y := Placement.ground_y(hf, p, FOOT[COLUMNS] * s) - 0.35 * s
			list.append(Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s * r.randf_range(0.8, 1.25), s)), Vector3(p.x, y, p.y)))
			colliders.append({"x": p.x, "z": p.y, "r": 1.9 * s, "model": COLUMNS})
			feet.append([p.x, p.y, FOOT[COLUMNS] * s, COLUMNS])
			if record:
				grounded.append({"model": COLUMNS, "c": p, "r": FOOT[COLUMNS] * s, "y": y})
			got += 1
	placed_by_model[COLUMNS] = list.size()
	instance_count += list.size()
	if not list.is_empty():
		_emit_rocks(COLUMNS, list, skin, glow, ropts)

## Weighted pick of a tree variant ([model, weight] pairs).
static func _pick(variants: Array, r: RandomNumberGenerator) -> String:
	var total := 0.0
	for v in variants:
		total += float(v[1])
	var x := r.randf() * total
	for v in variants:
		x -= float(v[1])
		if x <= 0.0:
			return v[0]
	return variants[-1][0]

## Transforms grouped into an n x n grid of the map: {Vector2i cell: Array[Transform3D]}.
static func _grid(list: Array, n: int) -> Dictionary:
	var size := HeightField.SIZE / n
	var cells := {}
	for xf in list:
		var o: Vector3 = xf.origin
		var ck := Vector2i(clampi(int((o.x + HeightField.HALF) / size), 0, n - 1), clampi(int((o.z + HeightField.HALF) / size), 0, n - 1))
		if not cells.has(ck):
			cells[ck] = []
		cells[ck].append(xf)
	return cells

## One fern bush in the shade of a jungle tree at (x, z) of scale s (trunk radius r0 * s).
func _fern_near(x: float, z: float, s: float, r0: float, hf: HeightField, r: RandomNumberGenerator, land: Vector2, cave: Vector2, city_r: float, out: Array) -> void:
	var a := r.randf() * TAU
	var d := r0 * s + r.randf_range(0.8, 5.5) * s
	var fs := r.randf_range(0.9, 1.5)
	var yaw := r.randf() * TAU
	var stretch := r.randf_range(0.85, 1.15)
	var fx := x + cos(a) * d
	var fz := z + sin(a) * d
	var p2 := Vector2(fx, fz)
	if p2.distance_to(land) < 40.0 or p2.distance_to(cave) < 30.0 or (city_r > 0.0 and p2.length() < city_r + 10.0):
		return
	var h := hf.height_at(fx, fz)
	if h < hf.water_level + 0.5:
		return
	var b := hf.biome_at(fx, fz)
	if b == HeightField.BIOME_RIVER or b == HeightField.BIOME_LANDING or b == HeightField.BIOME_CAVE or b == HeightField.BIOME_BEACH:
		return
	if _wet(fx, fz, h):
		return
	var n := hf.normal_at(fx, fz)
	if n.y < 0.78:
		return
	var tilt := Basis(Quaternion(Vector3.UP, Vector3.UP.lerp(n, 0.6).normalized()))
	var basis := tilt * Basis(Vector3.UP, yaw).scaled(Vector3(fs, fs * stretch, fs))
	out.append(Transform3D(basis, Vector3(fx, h - 0.06 * fs, fz)))
	fern_count += 1

## Material for one surface of a tree model (by its Blender material name): bark / stalk / cap
## and glow use tree_sway.gdshader, leaves tree_sway_leaf.gdshader. lod_mode / lod_dist: see the
## shader (1 near model, 2 far model, 3 fade out).
static func tree_material(surface: String, skin: Color, glow: Color, lod_mode: int = 0, lod_dist: float = 150.0, sway: float = 1.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	if surface.begins_with("Leaf"):
		m.shader = load("res://shaders/tree_sway_leaf.gdshader")
		m.set_shader_parameter("leaf_tex", _tex("leaf_atlas"))
	else:
		m.shader = load("res://shaders/tree_sway.gdshader")
		if surface.begins_with("Glow"):
			m.set_shader_parameter("part", 1)
		else:
			var stalk := surface.begins_with("BarkStalk")
			m.set_shader_parameter("part", 0)
			m.set_shader_parameter("albedo_tex", _tex("stalk_albedo" if stalk else "bark_albedo"))
			m.set_shader_parameter("normal_tex", _tex("stalk_normal" if stalk else "bark_normal"))
			m.set_shader_parameter("rough", 0.82 if stalk else 0.93)
	m.set_shader_parameter("skin", skin)
	m.set_shader_parameter("glow_color", glow)
	m.set_shader_parameter("sway_scale", sway)
	m.set_shader_parameter("lod_mode", lod_mode)
	m.set_shader_parameter("lod_near", lod_dist)
	return m

static func _tex(name: String) -> Texture2D:
	if not _textures.has(name):
		_textures[name] = load(TEX + name + ".png")
	return _textures[name]

## v4.2 N3: a tree family (a SETS tree and its variants). High quality: each variant's detailed
## model in 192 m cells near the camera; beyond, the LOD models of all the variants share one mesh
## (each instance shows its own variant) in the 384 m regions, cross-fading over LOD_BAND m.
## Low quality: only that shared LOD mesh, in the regions.
func _emit_tree_family(variants: Array, lists: Dictionary, skin: Color, glow: Color) -> void:
	var names := []
	var paths := []
	for v in variants:
		names.append(v[0])
		paths.append(P + v[0] + "_lod.glb")
		if not ResourceLoader.exists(paths[-1]):
			for vm in lists:
				_emit_trees(vm, lists[vm], skin, glow)
			return
	var low := GameState.quality == "low"
	if not low:
		for vm in lists:
			_emit_trees(vm, lists[vm], skin, glow, true)
	var mode := 0 if low else 2
	var fam: String = names[0]
	var mesh := _variant_mesh(paths, func(sname: String) -> Material: return _tree_mat(sname, mode, fam, skin, glow, lod_near, true))
	_emit_family(names, lists, mesh, mode, lod_near, false)

## Tree MultiMeshes of one model, one node per cell with the model's parts merged (one surface
## each). High quality: the detailed model in 192 m cells near the camera, the LOD model beyond in
## the 384 m regions; they cross-fade over LOD_BAND m (the shaders dither and drop instances).
## Low quality (N3): the regions only and the LOD model only (ferns: their own model, fading out).
## near_only: the detailed tier only (a family draws its LOD models together).
func _emit_trees(model: String, list: Array, skin: Color, glow: Color, near_only: bool = false) -> void:
	var fern := model == FERN
	var low := GameState.quality == "low"
	var lod_path := P + model + "_lod.glb"
	var has_lod := not fern and ResourceLoader.exists(lod_path)
	var near_dist := fern_range if fern else lod_near
	var tiers := []
	if fern:
		tiers.append([P + model + ".glb", 3, "", REGIONS if low else TREE_CELLS])
	elif low and has_lod:
		tiers.append([lod_path, 0, "_lod", REGIONS])
	else:
		tiers.append([P + model + ".glb", 1 if has_lod else 0, "", TREE_CELLS if has_lod else REGIONS])
		if has_lod and not near_only:
			tiers.append([lod_path, 2, "_lod", REGIONS])
	for tier in tiers:
		var mode: int = tier[1]
		var cells := _grid(list, tier[3])
		var cell_size := HeightField.SIZE / float(tier[3])
		var reach := cell_size * 0.7072 + 8.0
		var mesh := _merged(tier[0], func(sname: String) -> Material: return _tree_mat(sname, mode, model, skin, glow, near_dist))
		for ck in cells:
			var in_cell: Array = cells[ck]
			var c := Vector3(-HeightField.HALF + (ck.x + 0.5) * cell_size, 0, -HeightField.HALF + (ck.y + 0.5) * cell_size)
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = in_cell.size()
			for i in in_cell.size():
				var t: Transform3D = in_cell[i]
				t.origin -= c
				mm.set_instance_transform(i, t)
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.name = "%s%s_%d_%d" % [model, tier[2], ck.x, ck.y]
			mmi.position = c   # visibility ranges are measured from the cell centre
			if mode == 2:
				mmi.visibility_range_begin = maxf(0.0, near_dist - LOD_BAND * 0.5 - reach)
				mmi.visibility_range_end = TREE_FAR
			elif mode == 0:
				mmi.visibility_range_end = TREE_FAR
			else:
				mmi.visibility_range_end = near_dist + LOD_BAND * 0.5 + reach
			mmi.visibility_range_end_margin = 40.0 if mode != 3 else 10.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if mode <= 1 and not (low and mode == 0) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mmi)

## The tree_sway material of one surface of a tree model at a LOD mode (shared, given the wind).
func _tree_mat(sname: String, mode: int, model: String, skin: Color, glow: Color, near_dist: float, pick: bool = false) -> Material:
	var mk := "%s|%d|%s|%s" % [sname, mode, model, pick]
	if not _mats.has(mk):
		var m := tree_material(sname, skin, glow, mode, near_dist, float(SWAY.get(model, 1.0)))
		m.set_shader_parameter("wind_dir", wind_dir)
		m.set_shader_parameter("wind", wind)
		m.set_shader_parameter("lod_band", LOD_BAND)
		m.set_shader_parameter("pick_variant", pick)
		_mats[mk] = m
		sway_materials.append(m)
	return _mats[mk]

## One mesh with every part of a model (in model space), each surface with mat_for(its Blender
## material name): one MultiMesh node draws the whole model.
func _merged(path: String, mat_for: Callable) -> ArrayMesh:
	return _mesh_of(_merged_surfaces(path), mat_for)

## v4.2 §8: the merged geometry ([[surface arrays, Blender material name], ...]) is the same on every
## planet; it is worked out once a session per model file (or variant set) and only the materials differ.
static var _geometry := {}
static var geometry_builds := 0   # merges actually computed (tests: a second build is a cache hit)

static func _mesh_of(surfaces: Array, mat_for: Callable) -> ArrayMesh:
	var am := ArrayMesh.new()
	for sf in surfaces:
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sf[0])
		am.surface_set_material(am.get_surface_count() - 1, mat_for.call(sf[1]))
	return am

static func _merged_surfaces(path: String) -> Array:
	if _geometry.has(path):
		return _geometry[path]
	geometry_builds += 1
	var out := []
	for part in ModelLib.parts(path):
		var mesh: Mesh = part["mesh"]
		var xf: Transform3D = part["xform"]
		for s in mesh.get_surface_count():
			var arr: Array = mesh.surface_get_arrays(s)
			if xf != Transform3D.IDENTITY:
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				for i in v.size():
					v[i] = xf * v[i]
				arr[Mesh.ARRAY_VERTEX] = v
				var nb := xf.basis.inverse().transposed()
				var nr = arr[Mesh.ARRAY_NORMAL]
				if nr is PackedVector3Array:
					for i in nr.size():
						nr[i] = (nb * nr[i]).normalized()
					arr[Mesh.ARRAY_NORMAL] = nr
				var tg = arr[Mesh.ARRAY_TANGENT]
				if tg is PackedFloat32Array:
					for i in range(0, tg.size(), 4):
						var t3: Vector3 = (xf.basis * Vector3(tg[i], tg[i + 1], tg[i + 2])).normalized()
						tg[i] = t3.x
						tg[i + 1] = t3.y
						tg[i + 2] = t3.z
					arr[Mesh.ARRAY_TANGENT] = tg
			var base := mesh.surface_get_material(s)
			out.append([arr, base.resource_name if base else ""])
	_geometry[path] = out
	return out

## v4.2 a rock family (rock_a and its shape variants): high quality draws each variant's detailed
## model within ROCK_NEAR m (192 m cells); the LOD models of all the variants share one mesh (the
## instance's custom data picks its variant, rock.gdshader drops the others), drawn beyond
## ROCK_NEAR (high) or everywhere (low) from the 384 m regions: one node and one draw per region,
## like a single rock model.
func _emit_rock_family(variants: Array, lists: Dictionary, skin: Color, glow: Color, ropts: Dictionary) -> void:
	var low := GameState.quality == "low"
	var names := []
	for v in variants:
		names.append(v[0])
	var all_lod := true
	for nm in names:
		all_lod = all_lod and ResourceLoader.exists(P + nm + "_lod.glb")
	if not all_lod:
		for vm in lists:
			_emit_rocks(vm, lists[vm], skin, glow, ropts)
		return
	if not low:
		for vm in lists:
			_emit_rocks(vm, lists[vm], skin, glow, ropts, true)
	var mode := 0 if low else 2
	var mat := RockLook.material(skin, glow, ropts.merged({"lod_mode": mode, "lod_near": ROCK_NEAR, "pick": true}))
	var paths := []
	for nm in names:
		paths.append(P + nm + "_lod.glb")
	_emit_family(names, lists, _variant_mesh(paths, func(_s: String) -> Material: return mat), mode, ROCK_NEAR, false)

## The LOD models of a family's variants in one mesh (_variant_mesh), drawn from the 384 m regions
## with each instance's variant in its custom data: one node per region. mode 2: beyond near_dist
## (cross-fading), 0: everywhere.
func _emit_family(names: Array, lists: Dictionary, mesh: ArrayMesh, mode: int, near_dist: float, shadow: bool) -> void:
	var cell_size := REGION_SIZE
	var reach := cell_size * 0.7072 + 8.0
	var cells := {}
	for k in names.size():
		for xf in lists.get(names[k], []):
			var o: Vector3 = xf.origin
			var ck := Vector2i(clampi(int((o.x + HeightField.HALF) / cell_size), 0, REGIONS - 1), clampi(int((o.z + HeightField.HALF) / cell_size), 0, REGIONS - 1))
			if not cells.has(ck):
				cells[ck] = []
			cells[ck].append([xf, k])
	for ck in cells:
		var in_cell: Array = cells[ck]
		var c := Vector3(-HeightField.HALF + (ck.x + 0.5) * cell_size, 0, -HeightField.HALF + (ck.y + 0.5) * cell_size)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		# v4.8: white instance colours. With custom data alone the Compatibility renderer multiplies the vertex
		# colour (ambient shade, sway, tint) by zero: flat glowing leaves and black trunks, everywhere on phones
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = in_cell.size()
		for i in in_cell.size():
			var t: Transform3D = in_cell[i][0]
			t.origin -= c
			mm.set_instance_transform(i, t)
			mm.set_instance_color(i, Color.WHITE)
			mm.set_instance_custom_data(i, Color(float(in_cell[i][1]), 0.0, 0.0, 0.0))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.name = "%s_lod_%d_%d" % [names[0], ck.x, ck.y]
		mmi.position = c
		mmi.visibility_range_begin = maxf(0.0, near_dist - LOD_BAND * 0.5 - reach) if mode == 2 else 0.0
		mmi.visibility_range_end = TREE_FAR
		mmi.visibility_range_end_margin = 40.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)

## Several variants' models in one mesh: their surfaces are joined by material name (Bark with
## Bark, Leaf with Leaf, ...), UV2.x holding the variant's index (the shaders keep the instance's
## own variant). mat_for(material name) gives each surface its material. The joined geometry is
## worked out once a session (_geometry).
func _variant_mesh(paths: Array, mat_for: Callable) -> ArrayMesh:
	var key := "|".join(paths)
	if not _geometry.has(key):
		_geometry[key] = _variant_surfaces(paths)
	return _mesh_of(_geometry[key], mat_for)

static func _variant_surfaces(paths: Array) -> Array:
	geometry_builds += 1
	var groups := {}   # material name -> {v, n, t, c, uv, uv2, i}
	var order := []
	for k in paths.size():
		for part in ModelLib.parts(paths[k]):
			var mesh: Mesh = part["mesh"]
			var xf: Transform3D = part["xform"]
			for s in mesh.get_surface_count():
				var base := mesh.surface_get_material(s)
				var sname := base.resource_name if base else ""
				if not groups.has(sname):
					groups[sname] = {"v": PackedVector3Array(), "n": PackedVector3Array(), "t": PackedFloat32Array(), "c": PackedColorArray(),
						"uv": PackedVector2Array(), "uv2": PackedVector2Array(), "i": PackedInt32Array(), "tan": true}
					order.append(sname)
				var g: Dictionary = groups[sname]
				var arr: Array = mesh.surface_get_arrays(s)
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var first: int = g["v"].size()
				for p in v:
					g["v"].append(xf * p)
				for nn in arr[Mesh.ARRAY_NORMAL]:
					g["n"].append((xf.basis * nn).normalized())
				var tg = arr[Mesh.ARRAY_TANGENT]
				if tg is PackedFloat32Array and tg.size() == v.size() * 4:
					for i in range(0, tg.size(), 4):
						var t3: Vector3 = (xf.basis * Vector3(tg[i], tg[i + 1], tg[i + 2])).normalized()
						g["t"].append_array(PackedFloat32Array([t3.x, t3.y, t3.z, tg[i + 3]]))
				else:
					g["tan"] = false
				var cc = arr[Mesh.ARRAY_COLOR]
				for i in v.size():
					g["c"].append(cc[i] if cc is PackedColorArray and cc.size() == v.size() else Color.WHITE)
				g["uv"].append_array(arr[Mesh.ARRAY_TEX_UV])
				for i in v.size():
					g["uv2"].append(Vector2(float(k), 0.0))
				for i in arr[Mesh.ARRAY_INDEX]:
					g["i"].append(first + i)
	var surfaces := []
	for sname in order:
		var g: Dictionary = groups[sname]
		var out := []
		out.resize(Mesh.ARRAY_MAX)
		out[Mesh.ARRAY_VERTEX] = g["v"]
		out[Mesh.ARRAY_NORMAL] = g["n"]
		if g["tan"]:
			out[Mesh.ARRAY_TANGENT] = g["t"]
		out[Mesh.ARRAY_COLOR] = g["c"]
		out[Mesh.ARRAY_TEX_UV] = g["uv"]
		out[Mesh.ARRAY_TEX_UV2] = g["uv2"]
		out[Mesh.ARRAY_INDEX] = g["i"]
		surfaces.append([out, sname])
	return surfaces

## v4.2 rock MultiMeshes of one model (rock.gdshader, RockLook): high quality the detailed model in
## 192 m cells within ROCK_NEAR m and the *_lod.glb model beyond in the regions, cross-fading over
## LOD_BAND m; low quality the LOD model only, in the regions. near_only: the detailed tier only
## (a rock family draws its LOD models together).
func _emit_rocks(model: String, list: Array, skin: Color, glow: Color, ropts: Dictionary, near_only: bool = false) -> void:
	var low := GameState.quality == "low"
	var lod_path := P + model + "_lod.glb"
	var has_lod := ResourceLoader.exists(lod_path)
	var tiers := []
	if low or not has_lod:
		tiers.append([lod_path if has_lod else P + model + ".glb", 0, "_lod" if has_lod else "", REGIONS])
	else:
		tiers.append([P + model + ".glb", 1, "", TREE_CELLS])
		if not near_only:
			tiers.append([lod_path, 2, "_lod", REGIONS])
	for tier in tiers:
		var mode: int = tier[1]
		var cells := _grid(list, tier[3])
		var cell_size := HeightField.SIZE / float(tier[3])
		var reach := cell_size * 0.7072 + 8.0
		var mat := RockLook.material(skin, glow, ropts.merged({"lod_mode": mode, "lod_near": ROCK_NEAR}))
		var mesh := _merged(tier[0], func(_s: String) -> Material: return mat)
		for ck in cells:
			var in_cell: Array = cells[ck]
			var c := Vector3(-HeightField.HALF + (ck.x + 0.5) * cell_size, 0, -HeightField.HALF + (ck.y + 0.5) * cell_size)
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = in_cell.size()
			for i in in_cell.size():
				var t: Transform3D = in_cell[i]
				t.origin -= c
				mm.set_instance_transform(i, t)
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.name = "%s%s_%d_%d" % [model, tier[2], ck.x, ck.y]
			mmi.position = c
			if mode == 1:
				mmi.visibility_range_end = ROCK_NEAR + LOD_BAND * 0.5 + reach
			else:
				mmi.visibility_range_begin = maxf(0.0, ROCK_NEAR - LOD_BAND * 0.5 - reach) if mode == 2 else 0.0
				mmi.visibility_range_end = TREE_FAR
			mmi.visibility_range_end_margin = 40.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if mode == 1 and not model.begins_with("rock_a") else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mmi)

## Eases the trees' wind toward the weather's strength (the ground cover's table).
func _process(dt: float) -> void:
	if sway_materials.is_empty():
		return
	var w := get_parent()
	var sky = w.get("sky") if w != null else null
	var target := float(GroundCover.WIND.get(sky.weather if sky != null else "clear", 0.4))
	wind = lerpf(wind, target, 1.0 - exp(-dt * 0.8))
	if absf(_wind_sent - wind) > 0.004:
		_wind_sent = wind
		for m in sway_materials:
			(m as ShaderMaterial).set_shader_parameter("wind", wind)

func _emit(model: String, buckets: Dictionary, skin: Color, glow: Color) -> void:
	var parts := ModelLib.parts(P + model + ".glb")
	for part in parts:
		var mesh: Mesh = part["mesh"]
		var pxf: Transform3D = part["xform"]
		var mats := []
		for s in mesh.get_surface_count():
			var base := mesh.surface_get_material(s)
			if CRYSTAL.has(model) and base != null and base.resource_name.begins_with("Glow"):   # v4.8 §G8: light held inside
				mats.append(CaveLook.crystal(glow, CRYSTAL[model][0], CRYSTAL[model][1], CRYSTAL[model][2]))
			else:
				mats.append(ModelLib.tinted(base, skin, glow))
		for rk in buckets:
			var list: Array = buckets[rk]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = list.size()
			for i in list.size():
				mm.set_instance_transform(i, list[i] * pxf)
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.name = "%s_%d_%d" % [model, rk.x, rk.y]
			if mats.size() == 1:
				mmi.material_override = mats[0]
			mmi.visibility_range_end = 520.0
			mmi.visibility_range_end_margin = 40.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if model.begins_with("alien_tree") or model == "obsidian_pillar" or model == "ice_spire" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			# visibility range is measured from the node origin: put it at the region centre
			var c := Vector3(-HeightField.HALF + (rk.x + 0.5) * REGION_SIZE, 0, -HeightField.HALF + (rk.y + 0.5) * REGION_SIZE)
			mmi.position = c
			for i in list.size():
				var t: Transform3D = list[i] * pxf
				t.origin -= c
				mm.set_instance_transform(i, t)
			add_child(mmi)


# ------------------------------------------------------------------ rivers (v4.1)
## The drawn river surface fills its valley up to EDGE_REACH m past the channel (RiverSystem):
## nothing grows or stands in it. A coarse mask of WET_CELL cells near a centreline keeps the
## exact River test to the few spots near water.
const WET_CELL := 16.0
const WET_N := 96
var _rivers: Array = []            # River (rules only; never dry) for the river and the creek
var _wet_mask := PackedByteArray()
var _sea := -INF

func _setup_rivers(hf: HeightField, layout: Dictionary) -> void:
	_free_rivers()
	_sea = hf.water_level
	for pair in [["river_line", "river"], ["creek_line", "creek"]]:
		var line: Array = hf.get(pair[0])
		var lay = layout.get(pair[1], {})
		if line.size() >= 2 and lay is Dictionary and lay.has("width"):
			var r := River.new()
			r.setup(line, float(lay["width"]), "tidal")
			_rivers.append(r)
	_wet_mask.resize(WET_N * WET_N)
	_wet_mask.fill(0)
	for r in _rivers:
		var reach: float = r.width * 0.5 + River.EDGE_REACH + WET_CELL
		var k := int(ceil(reach / WET_CELL))
		for p in r.pts:
			var cx := int(floor((p.x + HeightField.HALF) / WET_CELL))
			var cz := int(floor((p.z + HeightField.HALF) / WET_CELL))
			for iz in range(maxi(0, cz - k), mini(WET_N, cz + k + 1)):
				for ix in range(maxi(0, cx - k), mini(WET_N, cx + k + 1)):
					_wet_mask[iz * WET_N + ix] = 1

## True when (x, z) with ground h is in a river's channel or under its drawn surface.
func _wet(x: float, z: float, h: float) -> bool:
	if _rivers.is_empty():
		return false
	var ix := int(floor((x + HeightField.HALF) / WET_CELL))
	var iz := int(floor((z + HeightField.HALF) / WET_CELL))
	if ix < 0 or iz < 0 or ix >= WET_N or iz >= WET_N or _wet_mask[iz * WET_N + ix] == 0:
		return false
	var p := Vector3(x, h, z)
	for r in _rivers:
		if r.is_inside(p) or r.in_edge(p, h, _sea):
			return true
	return false

func _free_rivers() -> void:
	for r in _rivers:
		if is_instance_valid(r):
			r.free()
	_rivers.clear()

func _exit_tree() -> void:
	_free_rivers()

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_free_rivers()
