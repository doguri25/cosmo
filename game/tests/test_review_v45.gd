extends "res://tests/test_case.gd"
## v4.5 final review fixes: education cards in the HUD's minimal and hidden modes, on the death screen,
## and the field-card queue across saves.

const HUDScript = preload("res://scripts/ui/hud.gd")
const FieldCards = preload("res://scripts/ui/field_cards.gd")

func after_each(_t) -> void:
	GameState.set_hud_mode("full")
	GameState.reset()
	FieldCards.reset()

## A HUD bound to the fake field world, in the tree: [world, hud].
func _hud() -> Array:
	GameState.reset()
	FieldCards.reset()
	GameState.set_hud_mode("full")
	var w := Node.new()
	w.set_script(load("res://tests/field_world.gd"))
	tree.root.add_child(w)
	var hud = HUDScript.new()
	tree.root.add_child(hud)
	hud.bind(w)
	await tree.process_frame
	return [w, hud]

func _free(got: Array) -> void:
	got[1].queue_free()
	got[0].queue_free()
	await tree.process_frame

# A note that comes while the HUD is minimal or hidden waits for the full HUD: it is not used up unseen,
# and the interact key does not close a banner nobody can see.
func test_notes_wait_while_the_hud_is_minimal() -> void:
	var got: Array = await _hud()
	var hud = got[1]
	hud.set_hud_mode("minimal")
	Events.science_note.emit("quicksand")
	await tree.process_frame
	assert_false(hud.science_card.is_visible_in_tree(), "no banner in the minimal HUD")
	for i in 30:
		hud.tick_cards(1.0)
	assert_false(hud.close_note_by_interact(), "the interact key is the world's: no hidden banner takes it")
	hud.set_hud_mode("full")
	assert_true(hud.science_card.is_visible_in_tree(), "back to the full HUD: the note shows")
	assert_eq(hud._note_id, "quicksand", "the one that waited")
	await _free(got)

# A banner up when the HUD goes minimal is put back: it shows again, whole, in the full HUD.
func test_a_shown_banner_waits_out_the_minimal_hud() -> void:
	var got: Array = await _hud()
	var hud = got[1]
	Events.science_note.emit("quicksand")
	await tree.process_frame
	hud.tick_cards(8.0)
	hud.set_hud_mode("hidden")
	for i in 30:
		hud.tick_cards(1.0)
	hud.set_hud_mode("full")
	assert_true(hud.science_card.is_visible_in_tree() and hud._note_id == "quicksand", "the banner is back")
	assert_true(hud._note_left > 9.0, "with its full time")
	await _free(got)

# Field cards are not spent while the HUD cannot show them.
func test_field_cards_wait_for_the_full_hud() -> void:
	var got: Array = await _hud()
	var w = got[0]
	var hud = got[1]
	GameState.current_planet = "aether"
	FieldCards.trigger("planet:aether")
	hud.set_hud_mode("minimal")
	FieldCards.tick(w, hud, FieldCards.SETTLE + 1.0)
	assert_false(GameState.seen_notes.has("field:water_cycle"), "not marked seen while it cannot show")
	assert_eq(FieldCards.queue, ["water_cycle"], "still waiting")
	hud.set_hud_mode("full")
	FieldCards.tick(w, hud, FieldCards.SETTLE + 1.0)   # the field clock stood still meanwhile
	assert_eq(hud._note_id, "card:water_cycle", "shows in the full HUD")
	await _free(got)

# The death screen puts the education cards away (their 자세히 cannot open a card over it); they come
# back after the respawn.
func test_the_death_screen_puts_the_banner_away() -> void:
	var got: Array = await _hud()
	var hud = got[1]
	Events.science_note.emit("acid")
	await tree.process_frame
	assert_true(hud.science_card.is_visible_in_tree(), "a banner")
	GameState.dead = true   # as GameState.damage does, before it tells
	GameState.died.emit("test")
	assert_false(hud.science_card.is_visible_in_tree(), "gone under the death screen")
	Events.science_note.emit("quicksand")
	await tree.process_frame
	assert_false(hud.science_card.is_visible_in_tree(), "no new banner on the death screen")
	hud._respawn()
	assert_true(hud.science_card.is_visible_in_tree() and hud._note_id == "acid", "after the respawn, the one that was up")
	hud._close_note()
	assert_eq(hud._note_id, "quicksand", "then the one that came meanwhile")
	await _free(got)

# The field-card queue belongs to one game: a new game or another save starts it afresh.
func test_field_queue_starts_afresh_with_a_new_game() -> void:
	var got: Array = await _hud()
	var w = got[0]
	var hud = got[1]
	GameState.current_planet = "aether"
	FieldCards.trigger("planet:aether")
	assert_eq(FieldCards.queue, ["water_cycle"], "queued in this game")
	GameState.reset()   # a new game
	FieldCards.tick(w, hud, FieldCards.SETTLE + 1.0)
	assert_eq(FieldCards.queue, [], "the old game's cards are gone")
	assert_true(hud.edu_card() == null, "and nothing shows")
	FieldCards.trigger("planet:mnemosyne")
	assert_false(FieldCards.queue.is_empty(), "the new game queues its own")
	await _free(got)

# ------------------------------------------------------------------ pictures on the web (final review #2)
const Illustrations = preload("res://data/illustrations.gd")

## No load another test asked for is left over, and nothing is cached.
func _clean_pictures(id: String) -> void:
	var p := Illustrations.path(id)
	if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		ResourceLoader.load_threaded_get(p)
	Illustrations.clear_cache()

# The small copy (banners, the gallery) is its own small file: it never loads the full picture, and
# never reads a texture back from the GPU — on the web, without threads, either would stall a frame.
func test_a_thumbnail_never_touches_the_full_picture() -> void:
	_clean_pictures("water_cycle")
	var t := Illustrations.thumb("water_cycle")
	assert_true(t != null, "there at once")
	assert_eq(Vector2i(t.get_size()) if t else Vector2i.ZERO, Illustrations.THUMB, "256 x 160")
	assert_false(Illustrations._textures.has("water_cycle"), "the full picture is not loaded")
	assert_eq(ResourceLoader.load_threaded_get_status(Illustrations.path("water_cycle")), ResourceLoader.THREAD_LOAD_INVALID_RESOURCE,
		"nor asked for")
	Illustrations.clear_cache()

# Without threads (the web build) a load cannot run beside the game: nothing is warmed ahead (a banner's
# frame stays light), and a picture card gets its picture when it opens.
func test_without_threads_the_picture_loads_when_the_card_asks() -> void:
	_clean_pictures("seasons")
	var was: bool = Illustrations.threads
	Illustrations.threads = false
	Illustrations.warm("seasons")
	assert_eq(ResourceLoader.load_threaded_get_status(Illustrations.path("seasons")), ResourceLoader.THREAD_LOAD_INVALID_RESOURCE,
		"warm() starts nothing")
	assert_false(Illustrations._textures.has("seasons"), "and loads nothing")
	var t := Illustrations.ready_texture("seasons")
	assert_true(t != null and Vector2i(t.get_size()) == Vector2i(1024, 640), "the card's ask loads it at once")
	Illustrations.threads = was
	Illustrations.clear_cache()

# ------------------------------------------------------------------ square and fold screens (final review #4)
const TouchScript = preload("res://scripts/player/touch_controls.gd")
const HUDTest = preload("res://tests/test_hud_v45.gd")

## [name, CSS w, CSS h]: the screens closest to square, where the HUD has the least room above and
## below the middle of the view, and phones in portrait (a long alert column).
const SQUARE_SCREENS := [["square window", 800, 800], ["Fold inner, Chrome bar", 673, 731], ["Fold inner landscape", 884, 770],
	["iPhone 14 portrait", 390, 763], ["iPhone SE 1st portrait", 320, 568]]
## What comes and goes over the view; the columns at the edges (status, alerts, radar and its info line,
## the menu button) stay where they are.
const MOVING := ["mission", "band", "banner", "picture", "quiz", "capture"]

func _hud_square(s: Array) -> Array:
	var sz := HUDTest.logical(s[1], s[2])
	UIStyle.css_override = float(s[1]) / sz.x
	var vp := SubViewport.new()
	vp.size = Vector2i(sz)
	tree.root.add_child(vp)
	var w = HUDTest.StubWorld.new()
	vp.add_child(w)
	var hud = HUDScript.new()
	w.add_child(hud)
	w.hud = hud
	hud.bind(w)
	var tc = TouchScript.new()
	tc.world = w
	w.add_child(tc)
	tc.visible = true
	hud.attach_touch(tc)
	await tree.process_frame
	hud.apply_layout(sz)
	Events.lens_say.emit("파이로-IV 착륙. 용암 강은 절대 건너지 마세요 — 굳은 용암 다리만 안전합니다.")
	for i in 80:
		hud._process(0.1)
	return [vp, w, hud, sz]

## (`column`: the mission line counts; with the details unfolded — the player's own ask, for 8 s — the
## left column grows down, mission line and all.)
func _moving_clear(hud, sz: Vector2, what: String, column := true) -> void:
	var mid := HUDTest.centre(sz)
	for p in hud.pieces():
		if p[0] == "mission" and not column:
			continue
		if p[0] in MOVING or String(p[0]).begins_with("toast"):
			assert_false((p[1] as Rect2).intersects(mid), "%s: the %s covers the middle of the view (%s vs %s)" % [what, p[0], p[1], mid])

# A hazard warning as the hazard director sends it (the band, the same words through the lens, the
# alert line, the science note), with notices: what comes and goes stays out of the middle 50% × 50%
# of the view — and still when the details are unfolded.
func test_square_and_fold_screens_keep_the_middle_clear_with_a_hazard_and_details_open() -> void:
	for s in SQUARE_SCREENS:
		var got: Array = await _hud_square(s)
		var w = got[1]
		var hud = got[2]
		var sz: Vector2 = got[3]
		w.hazards = "▲ 경보 화산탄 6초"
		Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
		Events.lens_say.emit("화산탄 낙하 — 바위 뒤로 대피")
		Events.science_note.emit("acid")
		Events.toast.emit("표본 등록 · 용암 도롱뇽")
		Events.quiz_ready.emit()
		for i in 3:
			hud._process(0.1)
			await tree.process_frame
		assert_true(hud.warn_band.is_visible_in_tree(), "%s: the hazard band shows" % s[0])
		_moving_clear(hud, sz, s[0])
		hud.unfold_details()
		for i in 3:
			hud._process(0.1)
			await tree.process_frame
		_moving_clear(hud, sz, s[0] + ", details open", false)
		UIStyle.css_override = 0.0
		UIStyle.fit_fingers(null, false)
		got[0].queue_free()
		await tree.process_frame

# The lens line of a hazard is the band's own words: it does not unfold the mission while the band shows.
func test_a_lens_line_under_the_band_keeps_the_mission_folded() -> void:
	var got: Array = await _hud_square(["iPhone 14 portrait", 390, 763])
	var hud = got[2]
	assert_false(hud.mission_open(), "folded after the landing")
	Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
	Events.lens_say.emit("화산탄 낙하 — 바위 뒤로 대피")
	assert_false(hud.mission_open(), "the band says it")
	UIStyle.css_override = 0.0
	got[0].queue_free()
	await tree.process_frame
