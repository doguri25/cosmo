class_name PropsScatter
extends Node3D
## Deterministic scatter of rocks/plants/crystals as MultiMeshes, grouped into 4x4 regions
## (384 m) so distant regions are culled with visibility ranges. Also returns collision
## circles for big props so the player can't walk through trees and pillars.

const REGIONS := 4
const REGION_SIZE := HeightField.SIZE / REGIONS
const P := "res://assets/models/props/"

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
	"verdant": {"rock": "#5b6b5c", "plant": "#2f9e57", "glow": "#a3e635"},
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
var instance_count := 0

## seed_key: the map's run-seed key (Regions.seed_key: the planet id for its main map);
## mult: per-model count multipliers of a region (v4 §7, regions.gd "props").
func build(planet_id: String, hf: HeightField, layout: Dictionary, density: float, seed_key: String = "", mult: Dictionary = {}) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = GameState.seed_for("%s:props" % (seed_key if seed_key != "" else planet_id))   # spec v3.1 §2: new layout each run
	var style: Dictionary = STYLE.get(planet_id, STYLE["aether"])
	var zones: Array = layout.get("hazard_zones", [])
	var land: Vector2 = Layout.v2(layout["landing"])
	var cave: Vector2 = Layout.v2(layout["cave"]["entrance"]) if layout["cave"].has("entrance") else Vector2(99999, 99999)
	var city_r: float = float(layout["city"]["r"]) if layout.has("city") else 0.0
	for entry in SETS.get(planet_id, []):
		var model: String = entry[0]
		var count := int(entry[1] * density * float(mult.get(model, 1.0)))
		var rule: String = entry[4]
		var is_plant := model.begins_with("alien_tree") or model == "cactus_prism"
		var skin := Color(style["plant"] if is_plant else style["rock"])
		var glow := Color(style["glow"])
		var buckets := {}  # region -> Array[Transform3D]
		var tries := 0
		var placed := 0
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
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.85, 1.2), s))
			var xf := Transform3D(basis, Vector3(x, h - 0.15 * s, z))
			var rk := Vector2i(clampi(int((x + HeightField.HALF) / REGION_SIZE), 0, REGIONS - 1), clampi(int((z + HeightField.HALF) / REGION_SIZE), 0, REGIONS - 1))
			if not buckets.has(rk):
				buckets[rk] = []
			buckets[rk].append(xf)
			placed += 1
			if entry[5] > 0.0:
				colliders.append({"x": x, "z": z, "r": float(entry[5]) * s, "model": model})
		_emit(model, buckets, skin, glow)
		instance_count += placed

func _emit(model: String, buckets: Dictionary, skin: Color, glow: Color) -> void:
	var parts := ModelLib.parts(P + model + ".glb")
	for part in parts:
		var mesh: Mesh = part["mesh"]
		var pxf: Transform3D = part["xform"]
		var mats := []
		for s in mesh.get_surface_count():
			mats.append(ModelLib.tinted(mesh.surface_get_material(s), skin, glow))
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
