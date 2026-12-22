extends "res://tests/test_case.gd"
## Regression tests for the v2 whole-branch review findings.

const Planets = preload("res://data/planets.gd")
const Quests = preload("res://data/quests.gd")
## desktop 16:9, laptop 16:10, tablet landscape (4:3), tablet portrait, phone portrait (logical px)
const SIZES := [Vector2i(1280, 720), Vector2i(1152, 720), Vector2i(960, 720), Vector2i(720, 960), Vector2i(720, 1558)]
const HUD = preload("res://scripts/ui/hud.gd")

func _in_viewport(sz: Vector2i, node: Node) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	tree.root.add_child(vp)
	vp.add_child(node)
	return vp

func _settle(sec: float = 0.7) -> void:
	await tree.create_timer(sec).timeout
	await tree.process_frame

func _r(c: Control) -> Rect2:
	return c.get_global_rect()

# 1 + 2. HUD pieces never cover each other, on desktop, 16:10, 4:3, square and portrait canvases
func test_hud_layout_has_no_overlaps() -> void:
	for sz in SIZES:
		var hud = load("res://scripts/ui/hud.gd").new()
		var vp := _in_viewport(sz, hud)
		await tree.process_frame
		hud.hazard_icons.text = "⚠ 화산탄 낙하\n⚠ 유독가스 분기공\n⚠ 산성비"
		hud.quest_label.text = "[제2장] 첫 번째 코어 (코어 0/5)\n보레아스 성계의 봉인 코어를 1개 모으세요 (전체 5개)."
		Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
		Events.interact_prompt.emit("E · 탐사정 (보급 · 행성 이동)")
		Events.science_note.emit("acid")
		for i in 5:
			Events.toast.emit("알림 %d · 두 줄로 넘어가도록 조금 길게 쓴 알림 문장입니다" % i)
		await _settle()
		var tag := "%dx%d" % [sz.x, sz.y]
		var screen := Rect2(Vector2.ZERO, Vector2(sz))
		var status: Rect2 = _r(hud.root.find_child("StatusPanel", true, false))
		var quest: Rect2 = _r(hud.root.find_child("QuestPanel", true, false))
		var radar: Rect2 = _r(hud.root.find_child("RadarPanel", true, false))
		var hot: Rect2 = _r(hud.hotbar)
		var band: Rect2 = _r(hud.warn_band)
		var prompt: Rect2 = _r(hud.interact_label)
		var card: Rect2 = _r(hud.science_card)
		assert_true(prompt.size.y <= 64.0, "%s interact plate is compact (%s)" % [tag, prompt.size])
		assert_false(prompt.intersects(hot), "%s interact plate clear of the hotbar" % tag)
		assert_false(status.intersects(quest), "%s status and mission panels apart" % tag)
		assert_false(status.intersects(radar), "%s status and radar panels apart (v3.1 review)" % tag)
		assert_false(quest.intersects(radar), "%s mission and radar panels apart" % tag)
		hud._on_quiz_ready()
		await _settle(0.5)   # the toasts glide down to make room for it
		var qt: Rect2 = _r(hud.quiz_toast)
		assert_true(screen.encloses(qt), "%s quiz notice on screen" % tag)
		for other in [[status, "status"], [quest, "mission"], [radar, "radar"], [hot, "hotbar"], [card, "science card"], [_r(hud.warn_band), "band"], [prompt, "prompt"]]:
			assert_false(qt.intersects(other[0]), "%s quiz notice clear of %s (%s vs %s)" % [tag, other[1], qt, other[0]])
		for pair in [[band, "band"], [prompt, "prompt"], [card, "science card"]]:
			assert_true(screen.encloses(pair[0]), "%s %s on screen" % [tag, pair[1]])
		for other in [[status, "status"], [quest, "mission"], [radar, "radar"], [hot, "hotbar"], [prompt, "prompt"]]:
			assert_false(band.intersects(other[0]), "%s warning band clear of %s" % [tag, other[1]])
		for other in [[hot, "hotbar"], [prompt, "prompt"], [band, "band"]]:
			assert_false(card.intersects(other[0]), "%s science card clear of %s" % [tag, other[1]])
		# outside the wide layout the (temporary) science card may sit over the side panels
		if HUD.mode_for(Vector2(sz)) == "wide":
			for other in [[status, "status"], [quest, "mission"], [radar, "radar"]]:
				assert_false(card.intersects(other[0]), "%s science card clear of %s" % [tag, other[1]])
		for t in hud.toast_box.get_children():
			if not t.visible:
				continue
			var tr: Rect2 = _r(t)
			assert_true(screen.encloses(tr), "%s toast on screen" % tag)
			for other in [[status, "status"], [quest, "mission"], [radar, "radar"], [hot, "hotbar"], [band, "band"], [prompt, "prompt"]]:
				assert_false(tr.intersects(other[0]), "%s toast clear of %s" % [tag, other[1]])
			if HUD.mode_for(Vector2(sz)) == "wide":   # v3.2 §1.5: no toast hides under the science card
				assert_false(tr.intersects(card), "%s toast clear of the science card (%s vs %s)" % [tag, tr, card])
		vp.queue_free()
		await tree.process_frame

# 3. a ruin's scan point sits inside its own collider; the ruin still counts as visible
func test_ruin_scannable_from_its_narrow_side() -> void:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	w.setup("aether")
	w.place_player(0, 12)
	for i in 5:
		await tree.physics_frame
	w.player.set_look(0.0, 0.0)
	var p: Vector3 = w.player.global_position + Vector3(0, Player.EYE_HEIGHT - Player.CAPSULE_HALF_HEIGHT, 0)
	var target := p + Vector3(0, 0, -14)
	var box := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(3.6, 12, 1.4)
	cs.shape = sh
	box.add_child(cs)
	w.add_child(box)
	box.global_position = target + Vector3(0, 1, 0)
	box.rotation_degrees.y = 90.0   # the 1.8 m half-width faces the player
	w.scan_list = [{"pos": target, "radius": 6.0, "title": "설계자 유적", "sub": "", "on_scan": func(): pass}]
	var t := ExplorerTools.new()
	t.world = w
	w.add_child(t)
	t.attach_beam(w)
	await tree.physics_frame
	await tree.physics_frame
	var got = t._find_target()
	assert_true(got is Dictionary and got.get("title", "") == "설계자 유적", "ruin targeted through its own collider")
	w.queue_free()
	await tree.process_frame

# 4. spec §1: sky effects are off at 'low' quality
func test_low_quality_turns_sky_effects_off() -> void:
	expect_error("material_get_instance_shader_parameters")
	for q in ["low", "high"]:
		GameState.reset()
		GameState.quality = q
		var w = load("res://scripts/world/planet_world.gd").new()
		w.headless_fast = true
		tree.root.add_child(w)
		await tree.process_frame
		await w.load_planet("architect")
		var m: ShaderMaterial = w.sky.sky_mat
		for k in ["aurora", "nebula", "ring", "stars"]:
			var v := float(m.get_shader_parameter(k))
			if q == "low":
				assert_eq(v, 0.0, "%s off at low quality" % k)
			elif k != "stars":
				assert_true(v > 0.0, "%s on at high quality" % k)
		w.queue_free()
		await tree.process_frame

# 5. role cards grow to fit their text, and the title re-lays out when the screen rotates
func test_title_cards_fit_and_relayout() -> void:
	for sz in [Vector2i(1152, 720), Vector2i(1280, 720), Vector2i(720, 1558)]:
		var t = load("res://scenes/title.tscn").instantiate()
		t.standalone = true
		var vp := _in_viewport(sz, t)
		t.start_new()   # v4.8 U1: the roles are the second step of a new game
		t.next_step()
		await _settle()
		for id in t.role_buttons:
			var b: Button = t.role_buttons[id]
			var inner: Control = b.get_child(0)
			assert_true(inner.get_combined_minimum_size().y <= b.size.y - 8.0 + 0.5, "%dx%d role card %s fits its text" % [sz.x, sz.y, id])
		vp.queue_free()
		await tree.process_frame
	var t2 = load("res://scenes/title.tscn").instantiate()
	t2.standalone = true
	var vp2 := _in_viewport(Vector2i(1280, 720), t2)
	await _settle()
	assert_false(t2.is_portrait(), "landscape layout")
	t2.select_role("explorer")
	vp2.size = Vector2i(720, 1558)
	await _settle()
	assert_true(t2.is_portrait(), "portrait layout after rotation")
	assert_eq(t2.selected_role, "explorer", "selection kept")
	assert_true(t2.role_buttons["explorer"].button_pressed, "selected card still highlighted")
	vp2.queue_free()
	await tree.process_frame

# 6. adding a planet to Planets.ALL must also list it in ORDER (warp list, title, terminal)
func test_planet_order_covers_all_planets() -> void:
	var keys: Array = Planets.ALL.keys()
	keys.sort()
	var order: Array = Planets.ORDER.duplicate()
	order.sort()
	assert_eq(order, keys, "Planets.ORDER lists every planet exactly once")
	for sector in Sectors.ORDER:
		var gate := Sectors.gate_of(sector)
		if gate != "":
			assert_true(Planets.ALL.has(gate), "gate %s exists" % gate)
			assert_eq(Planets.ALL[gate]["sector"], sector, "gate %s belongs to %s" % [gate, sector])

# 7. spec §2: radio lines come from the pool in order, then a generic line; only the first sector
# uses the pool (its first line recommends a Boreas planet)
func test_core_lines_fall_back_to_generic() -> void:
	var n: int = Quests.CORE_LINES.size()
	assert_eq(Progression.core_line(0, 1), Quests.CORE_LINES[0], "first sector, first core: pool")
	assert_eq(Progression.core_line(0, n), Quests.CORE_LINES[n - 1], "first sector, last pool line")
	assert_eq(Progression.core_line(0, n + 1), Quests.CORE_GENERIC, "pool exhausted: generic")
	assert_eq(Progression.core_line(1, 1), Quests.CORE_GENERIC, "later sectors: generic")
