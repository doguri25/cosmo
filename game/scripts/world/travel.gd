class_name Travel
extends RefCounted
## Planet-to-planet travel through the warp scene; between two regions of the same planet
## (v4 §7) the same scene flies a short hop from the pod.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const SHORT_FLIGHT := 1.8      # seconds of a region-to-region flight (1.2 with the Mk.II drive)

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
	if short:
		return SHORT_FLIGHT * (0.67 if GameState.has_item("warp_mk2") else 1.0)
	return 2.4 if GameState.has_item("warp_mk2") else 4.0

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
	GameState.save_game()
	tree.set_meta("warp_target", target)
	tree.set_meta("warp_region", region)
	# v4.5 §1: the screen is covered first; the warp scene builds behind the cover and lifts it
	SceneCover.change_scene(tree, "res://scenes/warp.tscn", "워프 준비 중…")
	return true
