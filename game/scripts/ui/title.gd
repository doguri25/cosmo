extends Control
## Title: one-line story, role choice, starting planet, start / continue / replay intro / quality.

const Roles = preload("res://data/roles.gd")
const Planets = preload("res://data/planets.gd")

var standalone := false
var selected_role := "researcher"
var selected_planet := "novaterra"
var role_buttons := {}
var planet_buttons := {}
var _bg: TextureRect
var _t := 0.0
var _quality_btn: Button
var _start_btn: Button
var confirm_pending := false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	Controls.ensure_actions()
	_bg = TextureRect.new()
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	if ResourceLoader.exists("res://assets/intro/shot6_bg.png"):
		_bg.texture = load("res://assets/intro/shot6_bg.png")
	add_child(_bg)
	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.02, 0.06, 0.55)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	scroll.add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	margin.add_child(v)
	v.add_child(UIStyle.label("EXO-LENS ARCADIA", 14, UIStyle.CYAN))
	var title := UIStyle.label("설계자의 별길", 44, Color.WHITE)
	title.add_theme_font_override("font", ModelLib.korean_font())
	v.add_child(title)
	var story := UIStyle.label("사라진 문명 '설계자'가 은하 곳곳에 생명과 봉인 코어를 숨겼다. 생물을 조사하고, 위험한 강과 재해를 돌파해, 동굴 속 코어를 모아 설계자의 별길을 한 구간씩 열어라.", 15, UIStyle.TEXT)
	story.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	story.custom_minimum_size = Vector2(0, 0)
	story.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(story)

	v.add_child(UIStyle.label("1. 역할 선택", 16, UIStyle.AMBER))
	var grid := GridContainer.new()
	grid.columns = 3 if get_viewport().get_visible_rect().size.x >= 1000.0 else 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	v.add_child(grid)
	for id in Roles.ORDER:
		var r: Dictionary = Roles.ALL[id]
		var b := UIStyle.style_button(Button.new())
		b.text = "%s\n%s" % [r["title"], r["bonus"]]
		b.custom_minimum_size = Vector2(250, 58)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.tooltip_text = r["motive"]
		var rid: String = id
		b.pressed.connect(func(): select_role(rid))
		grid.add_child(b)
		role_buttons[id] = b

	v.add_child(UIStyle.label("2. 출발 행성 (처음이라면 노바 테라 권장)", 16, UIStyle.AMBER))
	var pr := HFlowContainer.new()
	pr.add_theme_constant_override("h_separation", 6)
	pr.add_theme_constant_override("v_separation", 6)
	v.add_child(pr)
	for id in Planets.ORDER:
		if id == "architect":
			continue
		var p: Dictionary = Planets.ALL[id]
		var b := UIStyle.style_button(Button.new(), UIStyle.VIOLET)
		b.text = "%s %s" % [p["name"], "★".repeat(int(p["difficulty"])) if p["difficulty"] > 0 else "(거점)"]
		var pid: String = id
		b.pressed.connect(func(): select_planet(pid))
		pr.add_child(b)
		planet_buttons[id] = b

	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 8)
	v.add_child(actions)
	var start := UIStyle.style_button(Button.new(), UIStyle.GREEN)
	_start_btn = start
	start.text = "새 탐사 시작"
	start.custom_minimum_size = Vector2(200, 46)
	start.pressed.connect(new_game)
	actions.add_child(start)
	if GameState.has_save() and GameState.visited.size() > 0:
		var cont := UIStyle.style_button(Button.new())
		cont.text = "이어하기 (%s)" % Planets.get_planet(GameState.current_planet)["name"]
		cont.custom_minimum_size = Vector2(200, 46)
		cont.pressed.connect(continue_game)
		actions.add_child(cont)
	var replay := UIStyle.style_button(Button.new(), UIStyle.VIOLET)
	replay.text = "인트로 다시 보기"
	replay.pressed.connect(func(): if not standalone: get_tree().change_scene_to_file("res://scenes/intro.tscn"))
	actions.add_child(replay)
	_quality_btn = UIStyle.style_button(Button.new(), UIStyle.MUTED)
	_quality_btn.pressed.connect(func():
		GameState.quality = "low" if GameState.quality == "high" else "high"
		_refresh())
	actions.add_child(_quality_btn)
	v.add_child(UIStyle.label("조작: WASD 이동 · 마우스 시점 · 좌클릭 장비 사용 · E 상호작용 · 1/2/3 장비 · M 지도 · Tab 터미널 · F 손전등", 12, UIStyle.MUTED))
	selected_role = GameState.role_id
	_refresh()
	if not standalone:
		WebHooks.mark("title")

func select_role(id: String) -> void:
	selected_role = id
	_refresh()

func select_planet(id: String) -> void:
	selected_planet = id
	_refresh()

func _refresh() -> void:
	for id in role_buttons:
		role_buttons[id].modulate = Color.WHITE if id == selected_role else Color(1, 1, 1, 0.55)
	for id in planet_buttons:
		planet_buttons[id].modulate = Color.WHITE if id == selected_planet else Color(1, 1, 1, 0.55)
	if _quality_btn:
		_quality_btn.text = "그래픽: %s" % ("높음" if GameState.quality == "high" else "낮음 (모바일)")

func _process(dt: float) -> void:
	_t += dt
	_bg.pivot_offset = size * 0.5
	_bg.scale = Vector2.ONE * (1.05 + sin(_t * 0.05) * 0.04)

func new_game() -> void:
	if GameState.has_save() and GameState.visited.size() > 0 and not confirm_pending:
		confirm_pending = true
		_start_btn.text = "기존 기록을 덮어씁니다 — 한 번 더 누르면 시작"
		return
	confirm_pending = false
	var seen := GameState.intro_seen
	var q := GameState.quality
	GameState.reset()
	GameState.intro_seen = seen
	GameState.quality = q
	GameState.role_id = selected_role
	GameState.current_planet = selected_planet
	GameState.save_game()
	_go(selected_planet)

func continue_game() -> void:
	var q := GameState.quality
	GameState.load_game()
	GameState.quality = q
	_go(GameState.current_planet)

func _go(planet: String) -> void:
	if standalone:
		return
	var t := get_tree()
	t.set_meta("next_planet", planet)
	t.set_meta("spawn_at", "")
	t.change_scene_to_file("res://scenes/world.tscn")
