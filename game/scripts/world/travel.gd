class_name Travel
extends RefCounted
## Planet-to-planet travel through the warp scene.

const Planets = preload("res://data/planets.gd")

static func can_go(target: String) -> bool:
	if not Planets.ALL.has(target):
		return false
	var sec := Sectors.of_planet(target)
	if not Sectors.is_open(sec):
		return false
	if Sectors.is_gate(target) and not Progression.gate_unlocked(sec):
		return false
	return true

static func duration() -> float:
	return 2.4 if GameState.has_item("warp_mk2") else 4.0

static func go(tree: SceneTree, target: String) -> bool:
	if GameState.dead:
		return false
	if not can_go(target):
		Audio.play("ui_error", -10.0)
		if Planets.ALL.has(target):
			var sec := Sectors.of_planet(target)
			if not Sectors.is_open(sec):
				Events.notify("항로가 잠겨 있습니다 — 이전 성계의 관문을 먼저 여세요.")
			else:
				Events.notify("항로가 잠겨 있습니다 — %s의 봉인 코어 %d개가 모두 필요합니다." % [Sectors.name_of(sec), Sectors.core_total(sec)])
		else:
			Events.notify("알 수 없는 목적지입니다.")
		return false
	GameState.save_game()
	tree.set_meta("warp_target", target)
	tree.change_scene_to_file("res://scenes/warp.tscn")
	return true
