class_name Travel
extends RefCounted
## Planet-to-planet travel through the warp scene.

const Planets = preload("res://data/planets.gd")

static func can_go(target: String) -> bool:
	if not Planets.ALL.has(target):
		return false
	if target == "architect" and not Progression.architect_unlocked():
		return false
	return true

static func duration() -> float:
	return 2.4 if GameState.has_item("warp_mk2") else 4.0

static func go(tree: SceneTree, target: String) -> bool:
	if GameState.dead:
		return false
	if not can_go(target):
		Events.notify("항로가 잠겨 있습니다 — 봉인 코어 5개가 필요합니다." if target == "architect" else "알 수 없는 목적지입니다.")
		return false
	GameState.save_game()
	tree.set_meta("warp_target", target)
	tree.change_scene_to_file("res://scenes/warp.tscn")
	return true
