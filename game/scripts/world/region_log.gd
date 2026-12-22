class_name RegionLog
extends Node3D
## World hook for the regions other than "main" (v4 §7): caves and cores stay in the main
## region, so here a region log (지역 탐사 기록) takes their place — the region's speciality
## (지역 특산물) to find and scan, and a one-time reward once every creature of the region is
## in the codex and the speciality is collected. Progress: Regions.log_progress.

const Regions = preload("res://data/regions.gd")
const SITE := {"r": 4.0, "gap": 60.0, "near": 90.0, "far": 430.0}

var world: Node = null
var region_key := ""
var site := Vector3.ZERO

func setup(w: Node) -> void:
	world = w
	var rid := Regions.region_of(w)
	var data: Dictionary = Regions.get_region(w.planet_id, rid)
	if rid == "main" or not data.has("speciality"):
		queue_free()
		return
	name = "RegionLog"
	region_key = Regions.key(w.planet_id, rid)
	var spec: Dictionary = data["speciality"]
	var taken := []
	var ruins = w.get_node_or_null("Ruins")
	if ruins != null:
		for s in ruins.sites:
			taken.append(s["c"])
	var rng := RandomNumberGenerator.new()
	rng.seed = GameState.seed_for(region_key + ":speciality")
	var f := Placement.find_site(w.hf, w.layout, SITE.merged({"fallback": Vector2(60, -60)}), taken, rng)
	var c: Vector2 = f["c"]
	site = Vector3(c.x, w.hf.height_at(c.x, c.y), c.y)
	_build_marker(spec["name"])
	w.poi_targets.append({"pos": site + Vector3(0, 1.5, 0), "radius": 5.0, "title": spec["name"], "sub": "지역 특산물 · 스캔하여 채집",
		"on_scan": func(): collect()})
	GameState.changed.connect(check)

func _build_marker(title: String) -> void:
	var style: Dictionary = PropsScatter.STYLE.get(world.planet_id, PropsScatter.STYLE["aether"])
	var glow := Color(style["glow"])
	var cr := ModelLib.instance_tinted("res://assets/models/props/crystal_cluster.glb", Color(style["rock"]).lightened(0.25), glow)
	cr.position = site
	cr.scale = Vector3.ONE * 1.3
	add_child(cr)
	var light := OmniLight3D.new()
	light.light_color = glow
	light.omni_range = 9.0
	light.light_energy = 1.4
	light.position = site + Vector3(0, 2.0, 0)
	add_child(light)
	var tag := ModelLib.label3d("%s · 지역 특산물" % title, 36, glow.lightened(0.35))
	tag.position = site + Vector3(0, 4.5, 0)
	tag.visibility_range_end = 70.0
	Legible.read_from(tag, 30.0)
	add_child(tag)

## Scanning the speciality: SP once, a journal line, then the log may be complete.
func collect() -> void:
	var data: Dictionary = Regions.get_region(world.planet_id, Regions.region_of(world))
	var spec: Dictionary = data["speciality"]
	if GameState.seen_notes.has("speciality:" + region_key):
		Events.notify("이미 채집한 특산물입니다.")
		return
	GameState.seen_notes["speciality:" + region_key] = true
	var g := GameState.add_rewards(0, Regions.SPECIALITY_SP)
	GameState.add_journal("지역 특산물 · " + spec["name"], "%s (+%d SP)" % [spec["desc"], g.y])
	Events.notify("지역 특산물 채집: %s · +%d SP" % [spec["name"], g.y])
	Events.say(spec["desc"])
	check()

## Pays the region log once every creature of the region is recorded and the speciality is in.
func check() -> void:
	if region_key == "" or GameState.seen_notes.has("region_log:" + region_key):
		return
	var pr := Regions.log_progress(world.planet_id, Regions.region_of(world))
	if not pr["speciality"] or pr["found"] < pr["total"]:
		return
	GameState.seen_notes["region_log:" + region_key] = true
	var g := GameState.add_rewards(int(Regions.LOG_SP * 1.5), Regions.LOG_SP)
	var name_ := Regions.full_name(world.planet_id, Regions.region_of(world))
	GameState.add_journal("지역 탐사 기록 완성", "%s의 생물 %d종과 특산물을 모두 기록했다. (+%d CR · +%d SP)" % [name_, pr["total"], g.x, g.y])
	Events.notify("지역 탐사 기록 완성 · %s (%s)" % [name_, GameState.reward_text(g)])
