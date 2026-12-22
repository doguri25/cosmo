class_name Travel
extends RefCounted
## Planet-to-planet travel through the warp scene; between two regions of the same planet
## (v4 §7) the same scene flies a short hop from the pod.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const SHORT_FLIGHT := 1.8      # seconds of a region-to-region flight (× the Mk.II drive's level)
const WARP_TIME := 4.0         # seconds of a warp (× the Mk.II drive's level: 2.4 at Lv4)

static func can_go(target: String, region: String = "main") -> bool:
	if not Planets.ALL.has(target) or not Regions.has_region(target, region):
		return false
	return not route_locked(target)

## The route to a known planet is closed: its sector is not open yet, or it is a gate world whose
## sector cores are not all in. Never for the planet we stand on (its regions are always open), never in
## free exploration (v4.6 §F, Sectors.all_open). The warp tab shows its lock by this.
static func route_locked(target: String) -> bool:
	if target == GameState.current_planet or Sectors.all_open():
		return false
	var sec := Sectors.of_planet(target)
	if not Sectors.is_open(sec):
		return true
	return Sectors.is_gate(target) and not Progression.gate_unlocked(sec)

## A trip to another region of the planet we are on: a short flight, not a warp.
static func is_short(target: String) -> bool:
	return target == GameState.current_planet

static func duration(short: bool = false) -> float:
	return (SHORT_FLIGHT if short else WARP_TIME) * GameState.gear("warp_mk2")

## v4.6: a warp to another planet wears the Mk.II drive (5 % at Lv1); a short flight does not.
## v4.7 B3: returns the trip's time as the drive gives it before this warp wears it — the warp that
## wears the drive out is still the drive's warp (Travel.go keeps it for the warp scene: trip_time).
static func leaving(target: String) -> float:
	var short := is_short(target)
	var t := duration(short)
	if not short:
		GameState.wear("warp_mk2", 1.0)
	return t

## v4.7 B3: the time of the trip the warp scene flies: the one Travel.go kept when the explorer left
## (once), or the drive's time now (a warp scene with no departure: the tests).
static func trip_time(tree: SceneTree, short: bool) -> float:
	var t := -1.0
	if tree != null and tree.has_meta("warp_time"):
		t = float(tree.get_meta("warp_time"))
		tree.remove_meta("warp_time")
	return t if t > 0.0 else duration(short)

static func go(tree: SceneTree, target: String, region: String = "main") -> bool:
	if GameState.dead:
		return false
	if target == GameState.current_planet and region == GameState.current_region:
		Audio.play("ui_error", -10.0)
		Events.notify("이미 이 지역에 있습니다.")
		return false
	if not can_go(target, region):
		Audio.play("ui_error", -10.0)
		if Planets.ALL.has(target) and Regions.has_region(target, region):
			var sec := Sectors.of_planet(target)
			if not Sectors.is_open(sec):
				Events.notify("항로가 잠겨 있습니다 — 이전 성계의 관문을 먼저 여세요.")
			else:
				Events.notify("항로가 잠겨 있습니다 — %s의 봉인 코어 %d개가 모두 필요합니다." % [Sectors.name_of(sec), Sectors.core_total(sec)])
		else:
			Events.notify("알 수 없는 목적지입니다.")
		return false
	if SceneCover.is_up(tree):
		return false   # (a second press while the warp scene comes)
	if not PlanetPacks.reachable(target):   # v4.8 P: offline, and its data is not on this device
		Audio.play("ui_error", -10.0)
		Events.notify("인터넷 연결이 없어서 %s의 데이터를 받을 수 없어요. 받아 둔 행성으로는 갈 수 있어요." % Planets.ALL[target]["name"])
		return false
	PlanetPacks.request(target)   # (it comes while the ship flies)
	tree.set_meta("warp_worn", float(GameState.items.get("warp_mk2", {}).get("dur", -1.0)))
	tree.set_meta("warp_time", leaving(target))
	GameState.save_game()
	tree.set_meta("warp_target", target)
	tree.set_meta("warp_region", region)
	# v4.5 §1: the screen is covered first; the warp scene builds behind the cover and lifts it
	SceneCover.change_scene(tree, "res://scenes/warp.tscn", "워프 준비 중…")
	return true

## v4.8 P: a warp whose destination could not be fetched did not happen: the drive is as it was before it.
static func turn_back(tree: SceneTree) -> void:
	var worn := float(tree.get_meta("warp_worn", -1.0))
	arrived(tree)
	if worn >= 0.0 and GameState.items.has("warp_mk2"):
		GameState.items["warp_mk2"]["dur"] = worn
		GameState.save_game()

## The trip is over: nothing of it to undo.
static func arrived(tree: SceneTree) -> void:
	for m in ["warp_worn", "warp_time"]:
		if tree.has_meta(m):
			tree.remove_meta(m)
