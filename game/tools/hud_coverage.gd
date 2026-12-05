extends SceneTree
## v4.5 §2: how much of the screen the HUD covers, per screen and moment (docs/technical.md §7.v45).
## tools/godot.sh --headless --path game -s res://tools/hud_coverage.gd
## Prints one line per screen: calm (landed, nothing else), note (with the science note), busy (an
## alert, a note, the quiz notice, toasts, a target and a prompt). The touch buttons (사용 · 상호 · 점프)
## are not counted. HUDs without coverage() (v4.4) are measured with the same rule from outside:
## the outermost visible panels, buttons, bars and labels (the reticle, threat mark and screen-edge
## glows are not panels).

const SCREENS := [
	["desktop 1280x720", Vector2(1280, 720), 1.0, false],
	["iPhone 14 landscape (touch)", Vector2(1463, 720), 0.5125, true],
	["iPhone 14 portrait (touch)", Vector2(720, 1409), 0.5417, true],
	["Galaxy Z Fold inner (touch)", Vector2(720, 782), 0.9347, true],
]

class StubSky extends RefCounted:
	func temperature() -> float:
		return 61.4

class StubWorld extends Node:
	var player = null
	var ui_open := false
	var creatures: Array = []
	var hud = null
	var sky = StubSky.new()
	var planet := {"base_radiation": 2.85}
	func telemetry_text() -> String:
		return "좌표 0, 12 · 고도 5m\n중력 1.22G · 몸무게 85 kg 상당 (지구 70 kg)\n61.4°C · 2.85μSv · 74.2μT\n대기 CO₂ 54% · N₂ 29% · SO₂ 12% · O₂ 0%"
	func biome_label() -> String:
		return "용암 계곡 · 착륙지 · 오후 · 열기 · 예보 · 산성비 (1분 21초 후)"
	func surface_text() -> String:
		return "암석 · 이동 100%"
	func active_hazard_text() -> String:
		return ""
	func quest_text() -> String:
		return "[제2장] 첫 번째 코어 (코어 0/5)\n보레아스 성계의 봉인 코어를 1개 모으세요 (전체 5개)."
	func current_tool() -> String:
		return "scanner"
	func compass_markers() -> Array:
		return []
	func radar_markers(_r: float) -> Array:
		return []

func _initialize() -> void:
	var us = load("res://scripts/ui/ui_style.gd")
	var ev = root.get_node("Events")
	await process_frame
	for s in SCREENS:
		var line := "%-30s" % s[0]
		for moment in ["calm", "note", "busy"]:
			us.css_override = s[2]
			var vp := SubViewport.new()
			vp.size = Vector2i(s[1])
			root.add_child(vp)
			var w := StubWorld.new()
			vp.add_child(w)
			var hud = load("res://scripts/ui/hud.gd").new()
			w.add_child(hud)
			w.hud = hud
			hud.bind(w)
			if s[3]:
				var tc = load("res://scripts/player/touch_controls.gd").new()
				tc.world = w
				w.add_child(tc)
				tc.visible = true
				hud.attach_touch(tc)
			await process_frame
			ev.lens_say.emit("파이로-IV 착륙. 용암 강은 절대 건너지 마세요 — 굳은 용암 다리만 안전합니다. 노란 황 결정 근처는 유독가스 분기공입니다.")
			for i in 80:   # 8 s: the landing line has had its time
				hud._process(0.1)
				await process_frame
			if moment != "calm":
				ev.science_note.emit("acid")
			if moment == "busy":
				ev.toast.emit("표본 등록 · 용암 도롱뇽")
				ev.toast.emit("기상 변화: 산성비 — 바위 그늘에서 기다리세요")
				ev.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
				ev.quiz_ready.emit()
				ev.interact_prompt.emit("E · 탐사정 (보급 · 행성·지역 이동)")
				ev.target_info.emit("용암 도롱뇽", "거리 12.4m · 스캔 64%", 0.64)
			for i in 4:
				await process_frame
			await create_timer(0.5).timeout
			var c: float = hud.coverage() if hud.has_method("coverage") else outer_coverage(hud)
			line += "  %s %4.1f%%" % [moment, c * 100.0]
			vp.queue_free()
			await process_frame
		print(line)
	us.css_override = 0.0
	quit()

## The rule from outside (for a HUD without coverage()): the union of the outermost visible pieces.
static func outer_coverage(hud: CanvasLayer) -> float:
	var vr: Rect2 = hud.get_viewport().get_visible_rect()
	var rects: Array = []
	_collect(hud.get_child(0), rects, hud)
	var clipped: Array = []
	for r in rects:
		var c: Rect2 = (r as Rect2).intersection(vr)
		if c.has_area():
			clipped.append(c)
	return union_area(clipped) / vr.get_area()

static func _collect(n: Node, out: Array, hud) -> void:
	for c in n.get_children():
		if not c is Control or not (c as Control).is_visible_in_tree():
			continue
		if c == hud.get("reticle") or c == hud.get("threat_mark") or c == hud.get("edge_tint") or c == hud.get("attack_edge") \
				or c == hud.get("flash") or c == hud.get("death_dim"):
			continue
		if c is PanelContainer or c is BaseButton or c is Label or c is ProgressBar or c is TextureRect or c == hud.get("compass"):
			if (c as Control).modulate.a > 0.02:
				out.append((c as Control).get_global_rect())
		else:
			_collect(c, out, hud)

## Area of the union of rectangles (coordinate compression).
static func union_area(rects: Array) -> float:
	if rects.is_empty():
		return 0.0
	var xs := []
	var ys := []
	for r in rects:
		xs.append_array([r.position.x, r.end.x])
		ys.append_array([r.position.y, r.end.y])
	xs.sort()
	ys.sort()
	var area := 0.0
	for i in xs.size() - 1:
		var x0: float = xs[i]
		var x1: float = xs[i + 1]
		if x1 <= x0:
			continue
		for j in ys.size() - 1:
			var y0: float = ys[j]
			var y1: float = ys[j + 1]
			if y1 <= y0:
				continue
			var mid := Vector2((x0 + x1) * 0.5, (y0 + y1) * 0.5)
			for r in rects:
				if (r as Rect2).has_point(mid):
					area += (x1 - x0) * (y1 - y0)
					break
	return area
