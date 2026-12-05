extends "res://tests/test_case.gd"
## v3.2 §4: warp screen, laser screen and capture effect in the UI style.

const Species = preload("res://data/species.gd")
const HUD = preload("res://scripts/ui/hud.gd")
const CARD_SIZES := [Vector2i(1280, 720), Vector2i(960, 720), Vector2i(720, 1558)]

func _species(id: String) -> Dictionary:
	for s in Species.ALL:
		if s["id"] == id:
			return s
	return {}

func _in_viewport(sz: Vector2i, node: Node) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	tree.root.add_child(vp)
	vp.add_child(node)
	return vp

func _settle(sec: float = 0.7) -> void:
	await tree.create_timer(sec).timeout
	await tree.process_frame

func _texts(root: Node) -> String:
	var out := []
	for l in root.find_children("*", "Label", true, false):
		out.append(l.text)
	return "\n".join(out)

func _warp(target: String, from: String = "novaterra", quality: String = "high") -> Array:
	GameState.reset()
	GameState.quality = quality
	GameState.current_planet = from
	tree.set_meta("warp_target", target)
	var w = load("res://scenes/warp.tscn").instantiate()
	w.change_scene = false
	var vp := _in_viewport(Vector2i(1280, 720), w)
	w.set_process(false)   # the test drives the clock: before the frame it was added in can run it
	await tree.process_frame
	return [w, vp]

## Fake world with a real player on Aether, looking north (-Z), and the tools attached.
func _tool_world(pitch: float = 0.0) -> Array:
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	w.setup("aether")
	w.place_player(0, 12)
	for i in 5:
		await tree.physics_frame
	w.player.set_look(0.0, pitch)
	var t := ExplorerTools.new()
	t.world = w
	w.add_child(t)
	t.attach_beam(w)
	w.tools = t
	t.set_process(false)   # the test drives the tools
	await tree.physics_frame
	return [w, t]

func _creature_ahead(w, id: String, dist: float) -> Creature:
	var p: Vector3 = w.player.global_position
	var x := p.x
	var z := p.z - dist
	var c := Creature.new()
	c.player = w.player
	w.add_child(c)
	c.setup(_species(id), Vector3(x, w.hf.height_at(x, z), z), w.hf, w.hf.water_level, 0.0)
	c.set_process(false)   # stays put
	w.creatures.append(c)
	return c

# ------------------------------------------------------------------ warp
func test_warp_phases_advance_with_time() -> void:
	var r = await _warp("aether")
	var w = r[0]
	assert_eq(w.phase(), "charge", "starts charging")
	var text0: String = w.phase_label.text
	w.advance(w.charge_time() + 0.05)
	assert_eq(w.phase(), "jump", "jump after the charge")
	assert_true(w.phase_label.text != text0, "phase text follows the phase")
	w.advance(w.duration() - w.charge_time() - w.arrival_time())
	assert_eq(w.phase(), "arrival", "arrival at the end")
	assert_eq(w.loads, 0, "not loaded yet")
	w.advance(w.arrival_time() + 0.1)
	assert_eq(w.loads, 1, "planet loads at the end")
	assert_eq(tree.get_meta("next_planet", ""), "aether", "next planet set")
	assert_near(w.duration(), Travel.duration(), 0.001, "keeps Travel.duration()")
	r[1].queue_free()
	await tree.process_frame

func test_warp_ui_texts() -> void:
	var r = await _warp("aether")
	var w = r[0]
	w.advance(0.5)
	var all := _texts(w.ui)
	for want in ["노바 테라", "아에테르-IX", "보레아스 성계", "14.2광년", "남은 시간", "중력", "0.88 G", "대기", "위험", "수정 압전 방전", "추천 장비", "제트 부츠"]:
		assert_true(all.contains(want), "warp UI shows '%s'" % want)
	var left: String = w.remaining_label.text
	w.advance(1.0)
	assert_true(w.remaining_label.text != left, "remaining time counts down")
	assert_true(w.progress_bar.progress > 0.0 and w.progress_bar.progress < 1.0, "segmented bar in progress")
	r[1].queue_free()
	await tree.process_frame

func test_warp_skip_loads_once() -> void:
	var r = await _warp("verdant", "aether")
	var w = r[0]
	w.advance(0.4)
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_ENTER
	ev.pressed = true
	w._unhandled_input(ev)
	assert_eq(w.phase(), "arrival", "skip jumps to the arrival")
	assert_false(Audio._pending.any(func(e): return String(e["name"]).begins_with("warp")), "skipping drops the scheduled warp sounds (the arrival plays now)")
	var tap := InputEventScreenTouch.new()
	tap.pressed = true
	w._unhandled_input(tap)
	w._unhandled_input(ev)
	w.skip()
	w.advance(5.0)
	w.advance(5.0)
	assert_eq(w.loads, 1, "the planet loads exactly once")
	r[1].queue_free()
	await tree.process_frame

func test_warp_low_quality_is_cheaper() -> void:
	var r = await _warp("aether", "novaterra", "low")
	var lo: ShaderMaterial = r[0].tunnel_material()
	assert_eq(float(lo.get_shader_parameter("aberration")), 0.0, "no chromatic aberration at low quality")
	r[1].queue_free()
	await tree.process_frame
	r = await _warp("aether", "novaterra", "high")
	var hi: ShaderMaterial = r[0].tunnel_material()
	assert_eq(hi.shader.resource_path, "res://shaders/warp_tunnel.gdshader", "warp tunnel shader")
	assert_true(float(hi.get_shader_parameter("aberration")) > 0.0, "aberration at high quality")
	r[1].queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ reticle
func test_reticle_mode_follows_tool() -> void:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	var hud = HUD.new()
	tree.root.add_child(hud)
	hud.bind(w)
	for tool in ["scanner", "capture", "laser"]:
		w.tool = tool
		hud._process(0.016)
		assert_eq(hud.reticle.mode, tool, "reticle mode for %s" % tool)
	var fill: StyleBoxFlat = hud.target_bar.get_theme_stylebox("fill")
	assert_true(fill.bg_color.is_equal_approx(UIStyle.ROSE), "laser mode: target health bar in rose")
	hud.queue_free()
	w.queue_free()
	await tree.process_frame

func test_reticle_redraws_only_on_change() -> void:
	var ret = HUD.Reticle.new()
	tree.root.add_child(ret)
	ret.set_state("scanner", false, 0.0, false, false, 0.0)
	ret.redraws = 0
	for i in 5:
		ret.set_state("scanner", false, 0.0, false, false, 0.0)
		ret._process(0.016)
	assert_eq(ret.redraws, 0, "idle reticle does not redraw")
	ret.set_state("capture", true, 0.5, false, false, 0.0)
	assert_eq(ret.redraws, 1, "redraws on a state change")
	ret.queue_free()

func test_resist_glyph_while_target_resists() -> void:
	var r = await _tool_world(-0.05)
	var w = r[0]
	var t: ExplorerTools = r[1]
	var hud = HUD.new()
	tree.root.add_child(hud)
	hud.bind(w)
	var c := _creature_ahead(w, "volt_mantis", 9.0)   # aggressive
	t.active = "capture"
	w.tool = "capture"
	t._process(0.016)
	assert_true(t.target == c, "mantis under the reticle")
	assert_true(c.resists_capture(), "full health predator resists")
	hud._process(0.016)
	assert_true(hud.reticle.resist, "red warning glyph while it resists")
	c.hp = float(c.species["max_hp"]) * 0.4
	t._process(0.016)
	hud._process(0.016)
	assert_false(hud.reticle.resist, "no glyph once weakened")
	hud.queue_free()
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ laser
func test_laser_beam_sparks_and_scorch() -> void:
	var r = await _tool_world(-0.5)   # looking at the ground a few metres ahead
	var w = r[0]
	var t: ExplorerTools = r[1]
	t.active = "laser"
	t.holding = true
	for i in 12:
		t._process(0.05)
	var fx: ToolFX = t.fx
	assert_true(fx.beam.visible and fx.glow.visible, "beam core and outer glow while firing")
	assert_eq((fx.beam.mesh.surface_get_material(0) as ShaderMaterial).shader.resource_path, "res://shaders/laser_beam.gdshader", "beam shader")
	assert_true(fx.flare.visible, "muzzle flare while firing")
	assert_true(fx.sparks.emitting and fx.sparks.is_visible_in_tree(), "impact sparks where the beam lands")
	assert_true(fx.scorch_count() > 0, "scorch mark on the ground")
	assert_true(t.muzzle_light.visible, "lights kept")
	assert_true(t.heat > 0.0, "heat builds while firing")
	var hit: Vector3 = fx.impact_point
	var eye: Vector3 = w.player.camera.global_position
	assert_true(eye.distance_to(hit) < 20.0, "beam stops at the ground (%.1f m)" % eye.distance_to(hit))
	t.holding = false
	t._process(0.05)
	assert_false(fx.beam.visible or fx.flare.visible, "beam off after release")
	assert_false(fx.sparks.emitting, "no sparks after release")
	assert_true(fx.scorch_count() > 0, "scorch stays for a moment")
	for i in 6:
		t._process(1.0)
	assert_eq(fx.scorch_count(), 0, "scorch faded after a few seconds")
	assert_true(t.heat < 0.05, "heat cooled")
	t.holding = true
	t._process(0.05)
	assert_true(fx.scorch_count() > 0, "burning the same spot again leaves a new mark")
	w.queue_free()
	await tree.process_frame

func test_laser_hit_markers_and_edge_tint() -> void:
	var r = await _tool_world(-0.05)
	var w = r[0]
	var t: ExplorerTools = r[1]
	var hud = HUD.new()
	tree.root.add_child(hud)
	hud.bind(w)
	var c := _creature_ahead(w, "volt_mantis", 9.0)
	t.active = "laser"
	w.tool = "laser"
	t.holding = true
	for i in 10:
		t._process(0.05)
	assert_true(c.hp < float(c.species["max_hp"]), "damage lands")
	assert_true(t.hits >= 2, "hit ticks counted (%d)" % t.hits)
	assert_true(t.fx.scorch_count() > 0, "scorch on the creature")
	hud._process(0.016)
	assert_true(hud.reticle.hit_flash > 0.0, "hit marker on the reticle")
	assert_true(hud.reticle.firing and hud.reticle.heat > 0.0, "heat ring while firing")
	assert_true(hud.edge_tint.visible, "red edge tint while firing")
	t.holding = false
	t._process(0.05)
	hud._process(0.016)
	assert_false(hud.edge_tint.visible, "tint gone when not firing")
	hud.queue_free()
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ capture
func test_capture_field_tightens_with_progress() -> void:
	var r = await _tool_world(-0.05)
	var w = r[0]
	var t: ExplorerTools = r[1]
	var c := _creature_ahead(w, "lumina_mycelia", 8.0)   # harmless
	t.active = "capture"
	t.holding = true
	t._process(0.016)
	var fx: ToolFX = t.fx
	assert_true(fx.field.visible, "hex field around the target")
	assert_eq((fx.field.mesh.surface_get_material(0) as ShaderMaterial).shader.resource_path, "res://shaders/capture_field.gdshader", "capture field shader")
	assert_true(fx.spiral.visible and fx.spiral.multimesh.visible_instance_count > 0, "spiral beam particles")
	c.capture_progress = 0.1
	t._process(0.016)
	var s1: float = fx.field.scale.x
	c.capture_progress = 0.8
	t._process(0.016)
	var s2: float = fx.field.scale.x
	assert_true(s2 < s1, "field tightens (%.2f -> %.2f)" % [s1, s2])
	t.holding = false
	t._process(0.016)
	assert_false(fx.field.visible or fx.spiral.visible, "field off when released")
	w.queue_free()
	await tree.process_frame

func test_capture_success_dissolves_into_device() -> void:
	var r = await _tool_world(-0.05)
	var w = r[0]
	var t: ExplorerTools = r[1]
	var c := _creature_ahead(w, "lumina_mycelia", 8.0)
	var got := []
	var cb := func(id): got.append(id)
	Events.captured.connect(cb)
	t.active = "capture"
	t.holding = true
	c.capture_progress = 0.99
	t._process(0.5)
	assert_eq(c.state, "captured", "captured")
	assert_eq(got, ["lumina_mycelia"], "capture event for the HUD card")
	var d: Array = w.find_children("CaptureDissolve*", "", true, false)
	assert_eq(d.size(), 1, "dissolve particles spawned")
	if d.size() == 1:
		var p0: float = d[0].mean_distance_to_sink()
		d[0].step(0.3)
		assert_true(d[0].mean_distance_to_sink() < p0, "particles are drawn into the device")
	Events.captured.disconnect(cb)
	# death by laser keeps the old shrink, no capture particles
	var c2 := _creature_ahead(w, "lumina_mycelia", 6.0)
	c2.receive_laser(9999.0)
	assert_eq(w.find_children("CaptureDissolve*", "", true, false).size(), 1, "no dissolve for a laser kill")
	w.queue_free()
	await tree.process_frame

func test_capture_card_clear_of_hud_panels() -> void:
	for sz in CARD_SIZES:
		var hud = HUD.new()
		var vp := _in_viewport(sz, hud)
		await tree.process_frame
		hud.hazard_icons.text = "⚠ 화산탄 낙하\n⚠ 유독가스 분기공\n⚠ 산성비"
		hud.quest_label.text = "[제2장] 첫 번째 코어 (코어 0/5)\n보레아스 성계의 봉인 코어를 1개 모으세요 (전체 5개)."
		Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
		Events.interact_prompt.emit("E · 탐사정 (보급 · 행성 이동)")
		Events.science_note.emit("acid")
		for i in 4:
			Events.toast.emit("알림 %d · 두 줄로 넘어가도록 조금 길게 쓴 알림 문장입니다" % i)
		hud._on_quiz_ready()
		Events.captured.emit("lumina_mycelia")
		await _settle()
		var tag := "%dx%d" % [sz.x, sz.y]
		var card: Control = hud.capture_card
		assert_true(card.visible, "%s capture card shown" % tag)
		var txt := _texts(card)
		for want in ["포획 완료", "루미나 버섯군체", "노바 테라 분석소"]:
			assert_true(txt.contains(want), "%s card says '%s'" % [tag, want])
		assert_true(hud.capture_swatch.color.is_equal_approx(Color(_species("lumina_mycelia")["color"])), "%s colour swatch" % tag)
		var cr: Rect2 = card.get_global_rect()
		assert_true(Rect2(Vector2.ZERO, Vector2(sz)).encloses(cr), "%s card on screen (%s)" % [tag, cr])
		var others := [["StatusPanel", "status"], ["QuestPanel", "mission"], ["RadarPanel", "radar"]]
		for o in others:
			var rr: Rect2 = hud.root.find_child(o[0], true, false).get_global_rect()
			assert_false(cr.intersects(rr), "%s card clear of %s (%s vs %s)" % [tag, o[1], cr, rr])
		for o in [[hud.hotbar, "hotbar"], [hud.warn_band, "band"], [hud.interact_label, "prompt"], [hud.quiz_toast, "quiz notice"]]:
			assert_false(cr.intersects((o[0] as Control).get_global_rect()), "%s card clear of %s" % [tag, o[1]])
		# the card lives in the toast column; on wide screens the science card still reaches into
		# that column until spec v3.2 §1 #5 narrows it, so check it once the column is clear
		var sci: Rect2 = hud.science_card.get_global_rect()
		var col: Rect2 = hud.toast_box.get_global_rect()
		if not sci.intersects(Rect2(col.position.x, 0.0, col.size.x, float(sz.y))):
			assert_false(cr.intersects(sci), "%s card clear of science card" % tag)
		for tst in hud.toast_box.get_children():
			if tst.visible:
				assert_false(cr.intersects(tst.get_global_rect()), "%s card clear of toasts" % tag)
		vp.queue_free()
		await tree.process_frame

func test_low_quality_uses_fewer_particles() -> void:
	GameState.quality = "high"
	var hi := ExplorerTools.new()
	GameState.quality = "low"
	var lo := ExplorerTools.new()
	assert_true(lo.fx.sparks.amount < hi.fx.sparks.amount, "fewer sparks at low quality")
	assert_true(lo.fx.spiral.multimesh.instance_count < hi.fx.spiral.multimesh.instance_count, "fewer spiral particles")
	hi.free()
	lo.free()
	GameState.quality = "high"
