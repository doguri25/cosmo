extends "res://tests/test_case.gd"
## v4.5 §3 (Task E): elementary science with pictures — 16 new concept cards, the picture card, field
## cards, picture questions, the "그림 도감" progress and the academy on a phone in landscape.
## Pictures: placeholders from picture_fixtures.gd (user://), never res://assets/illustrations/.

const Education = preload("res://data/education.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Illustrations = preload("res://data/illustrations.gd")
const Fixtures = preload("res://tests/picture_fixtures.gd")
const PictureCard = preload("res://scripts/ui/picture_card.gd")
const FieldCards = preload("res://scripts/ui/field_cards.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")

const NEW := {
	"water_cycle": "물의 여행", "strata_fossils": "지층과 화석", "rocks_minerals": "돌과 광물",
	"food_chain": "먹고 먹히는 관계", "animal_life_cycle": "동물의 한살이", "plant_growth": "식물이 자라려면",
	"solar_system": "별과 행성의 가족", "day_night": "낮과 밤", "seasons": "계절은 왜 생길까",
	"shadow_sun": "해의 높이와 그림자", "light_reflection": "빛의 반사", "acid_base": "산성과 염기성",
	"camouflage": "숨는 동물, 눈에 띄는 동물", "fire_needs": "불이 붙으려면", "breathing": "우리는 왜 숨을 쉴까",
	"habitats": "사는 곳에 맞춘 몸",
}
const OLD_CONCEPTS := ["gravity", "atmosphere", "radiation", "states_of_matter", "tides", "photosynthesis",
	"classification", "volcanoes", "star_life", "black_hole", "planet_sky", "rocket", "archaeology_base6",
	"bioluminescence", "magnetism", "sound", "weather", "electricity", "ocean_tides", "impact_cratering",
	"dark_life", "square_cube", "forces_motion", "earth_hazards", "animal_behavior", "ocean_life", "strange_animals"]
## v4.4's elementary questions per old card: each card gets at least one more (saves keep the old ids).
const OLD_ELEMENTARY := {
	"gravity": ["q_gravity_e1", "q_gravity_e2"], "atmosphere": ["q_atmosphere_e1", "q_atmosphere_e2", "q_atmosphere_e3"],
	"radiation": ["q_radiation_e1"], "states_of_matter": ["q_states_of_matter_e1", "q_states_of_matter_e2", "q_states_of_matter_e3", "q_hydrate_e1"],
	"tides": ["q_tides_e1", "q_tides_e2", "q_tides_e3"], "planet_sky": ["q_daynight_e1", "q_planet_sky_e1", "q_planet_sky_e2"],
	"photosynthesis": ["q_photosynthesis_e1"], "classification": ["q_classification_e1", "q_classification_e2", "q_classification_e3"],
	"volcanoes": ["q_volcanoes_e1", "q_volcanoes_e2", "q_volcanoes_e3", "q_lyra_pswave_e1"], "star_life": ["q_star_life_e1", "q_star_life_e2", "q_star_life_e3"],
	"black_hole": ["q_black_hole_e1"], "rocket": ["q_rocket_e1", "q_rocket_e2"], "archaeology_base6": ["q_archaeology_base6_e1", "q_archaeology_base6_e2"],
	"bioluminescence": ["q_bioluminescence_e1"], "magnetism": ["q_magnetism_e1"], "sound": ["q_sound_e1"], "weather": ["q_weather_e1", "q_weather_e2"],
	"electricity": ["q_electricity_e1", "q_electricity_e2", "q_electricity_e3"], "ocean_tides": ["q_ocean_tides_e1", "q_ocean_tides_e2", "q_ocean_tides_e3"],
	"impact_cratering": ["q_impact_cratering_e1", "q_impact_cratering_e2"], "dark_life": ["q_dark_life_e1", "q_dark_life_e2"], "square_cube": ["q_square_cube_e1"],
	"forces_motion": ["q_friction_e1", "q_incline_e1", "q_drag_e1", "q_buoyancy_e1", "q_momentum_e1", "q_projectile_e1"],
	"earth_hazards": ["q_plates_e1", "q_pswave_e1", "q_tsunami_e1", "q_meteor_e1"], "animal_behavior": ["q_territory_e1", "q_group_e1"],
	"ocean_life": ["q_gills_e1", "q_pressure_e1", "q_deepglow_e1", "q_filter_e1", "q_methane_life_e1", "q_waterlight_e1"],
	"strange_animals": ["q_eyes_e1", "q_sync_e1", "q_freeze_e1", "q_deimatic_e1", "q_black_e1", "q_mimic_e1"],
}
const PHONE_LANDSCAPES := [["iPhone 14 landscape", 750, 369], ["Android landscape", 915, 412], ["iPhone SE landscape", 667, 375]]
const MIN_CSS := 44.0

func after_each(_t) -> void:
	UIStyle.css_override = 0.0
	UIStyle.fit_fingers(null, false)
	Fixtures.uninstall()
	FieldCards.reset()

static func logical(css_w: float, css_h: float) -> Vector2:
	var k := 720.0 / minf(css_w, css_h)
	return Vector2(roundf(css_w * k), roundf(css_h * k))

func _quizzes(cid: String, lv: String) -> Array:
	return Education.quiz(lv).filter(func(q): return q["concept"] == cid)

func _picture_questions() -> Array:
	return Education.QUIZ.filter(func(q): return q.has("picture"))

func _vp(sz: Vector2) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = Vector2i(sz)
	tree.root.add_child(vp)
	return vp

## Every visible button under `n`: at least 44 CSS px each way and on the screen.
func _check_buttons(n: Node, sz: Vector2, css: float, what: String) -> void:
	for b in n.find_children("*", "BaseButton", true, false):
		if not b.is_visible_in_tree():
			continue
		var r: Rect2 = b.get_global_rect()
		var cs := r.size * css
		assert_true(cs.x >= MIN_CSS - 0.5 and cs.y >= MIN_CSS - 0.5, "%s: '%s' is %.0fx%.0f CSS px" % [what, b.get("text"), cs.x, cs.y])
		assert_true(r.position.x >= -1.0 and r.end.x <= sz.x + 1.0 and r.position.y >= -1.0 and r.end.y <= sz.y + 1.0, "%s: '%s' off the screen (%s)" % [what, b.get("text"), r])

## The labels of a picture view: on the picture, apart from each other.
func _check_chips(view: Control, what: String) -> void:
	var rects: Dictionary = view.chip_rects()
	var area: Rect2 = Rect2(Vector2.ZERO, view.size)
	var keys := rects.keys()
	for i in keys.size():
		var r: Rect2 = rects[keys[i]]
		assert_true(area.grow(1.0).encloses(r), "%s: label %s inside the picture (%s in %s)" % [what, keys[i], r, area])
		for j in range(i + 1, keys.size()):
			var o: Rect2 = rects[keys[j]]
			assert_false(r.grow(-1.0).intersects(o.grow(-1.0)), "%s: labels %s and %s overlap (%s, %s)" % [what, keys[i], keys[j], r, o])

# ------------------------------------------------------------------ content
func test_sixteen_new_concepts_with_three_levels() -> void:
	assert_eq(Education.CONCEPTS.size(), 43, "27 old + 16 new concept cards")
	var ids := {}
	for c in Education.CONCEPTS:
		assert_false(ids.has(c["id"]), "unique concept id " + c["id"])
		ids[c["id"]] = true
		assert_true(String(c.get("think", "")).length() > 8, c["id"] + ": a '생각해 보기' question")
		assert_true(String(c.get("think", "")).ends_with("?"), c["id"] + ": '생각해 보기' asks a question")
	for id in OLD_CONCEPTS:
		assert_false(Education.concept(id).is_empty(), "old concept kept: " + id)
	for id in NEW:
		var c := Education.concept(id)
		assert_false(c.is_empty(), "new concept " + id)
		if c.is_empty():
			continue
		assert_eq(c["title"], NEW[id], id + " title")
		assert_true(c["planets"] is Array, id + " planets")
		for p in c["planets"]:
			assert_true(load("res://data/planets.gd").ALL.has(p), "%s: planet %s exists" % [id, p])
		for lv in Education.LEVELS:
			assert_true(String(c["text"].get(lv, "")).length() > 20, "%s text at %s" % [id, lv])
		var terms: Array = c.get("terms", [])
		assert_true(terms.size() >= 1 and terms.size() <= 2, id + ": one or two glossary terms")
		for t in terms:
			assert_true(Education.GLOSSARY.any(func(e): return e["term"] == t), "%s: glossary has %s" % [id, t])

func test_every_new_concept_has_two_elementary_quizzes_and_one_each_higher() -> void:
	var ids := {}
	for q in Education.QUIZ:
		assert_false(ids.has(q["id"]), "unique quiz id " + q["id"])
		ids[q["id"]] = true
		assert_eq(q["choices"].size(), 4, q["id"] + " four choices")
		assert_true(int(q["answer"]) >= 0 and int(q["answer"]) < 4, q["id"] + " answer in range")
		assert_true(String(q.get("why", "")).length() > 10, q["id"] + " explains the answer")
		assert_false(Education.concept(q["concept"]).is_empty(), q["id"] + " concept exists")
		var seen := {}
		for ch in q["choices"]:
			assert_false(seen.has(ch), "%s: choices differ (%s)" % [q["id"], ch])
			seen[ch] = true
	for id in NEW:
		assert_true(_quizzes(id, "elementary").size() >= 2, id + ": two elementary questions")
		assert_true(_quizzes(id, "middle").size() >= 1, id + ": a middle school question")
		assert_true(_quizzes(id, "high").size() >= 1, id + ": a high school question")
	for cid in OLD_ELEMENTARY:
		var old: Array = OLD_ELEMENTARY[cid]
		for qid in old:
			assert_false(Education.question(qid).is_empty(), "old quiz id kept: " + qid)
		var now := _quizzes(cid, "elementary").map(func(q): return q["id"])
		assert_true(now.any(func(qid): return not old.has(qid)), cid + ": a new elementary question")

func test_at_least_eight_picture_questions() -> void:
	var pq := _picture_questions()
	assert_true(pq.filter(func(q): return q["level"] == "elementary").size() >= 8, "8+ elementary picture questions (%d)" % pq.size())
	for q in pq:
		var pic: String = q["picture"]
		var hide: String = q["hide"]
		assert_true(Illustrations.ALL.has(pic), q["id"] + ": its picture exists")
		assert_eq(Illustrations.for_concept(q["concept"]), pic, q["id"] + ": the picture of its own card")
		assert_true(Fixtures.ANCHORS.get(pic, []).has(hide), "%s: hides a label point of %s (%s)" % [q["id"], pic, hide])
		var lv: String = q["level"]
		assert_eq(q["choices"][int(q["answer"])], Illustrations.label(pic, hide, lv), q["id"] + ": the answer is the hidden label")
		for k in Fixtures.ANCHORS.get(pic, []):
			if k == hide:
				continue
			var other := Illustrations.label(pic, k, lv)
			for i in 4:
				if i != int(q["answer"]):
					assert_true(q["choices"][i] != other, "%s: a wrong choice is not a label still on the picture (%s)" % [q["id"], other])

func test_every_label_key_matches_an_anchor_key_of_its_picture() -> void:
	assert_eq(Illustrations.ALL.keys().size(), Fixtures.ANCHORS.size(), "a label set for every picture of the plan")
	for id in Fixtures.ANCHORS:
		assert_true(Illustrations.ALL.has(id), "labels for " + id)
		if not Illustrations.ALL.has(id):
			continue
		var p: Dictionary = Illustrations.ALL[id]
		assert_true(String(p.get("title", "")).length() >= 2, id + " title")
		var want: Array = Fixtures.ANCHORS[id].duplicate()
		var got: Array = p["labels"].keys()
		want.sort()
		got.sort()
		assert_eq(got, want, id + ": label keys are the picture's anchor keys")
		for k in got:
			for lv in Education.LEVELS:
				var t: String = p["labels"][k].get(lv, "")
				assert_true(t.length() >= 1 and t.length() <= 16, "%s/%s at %s: a short label (%s)" % [id, k, lv, t])
		# the real render, once it is in: its anchors are the same keys
		var json: String = Illustrations.DIR + id + ".json"
		if FileAccess.file_exists(json):
			var a: Array = Illustrations.anchors(id).keys()
			a.sort()
			assert_eq(a, want, id + ": the render's anchors match the labels")

func test_at_least_34_pictures_and_18_old_concepts_mapped() -> void:
	assert_true(Illustrations.ALL.size() >= 34, "34 pictures")
	for id in NEW:
		assert_eq(Illustrations.for_concept(id), id, id + " has its own picture")
	var old := OLD_CONCEPTS.filter(func(c): return Illustrations.for_concept(c) != "")
	assert_true(old.size() >= 18, "18+ old cards get a picture (%d)" % old.size())
	for c in Illustrations.FOR_CONCEPT:
		assert_false(Education.concept(c).is_empty(), "mapped concept exists: " + c)
		assert_true(Illustrations.ALL.has(Illustrations.FOR_CONCEPT[c]), "mapped picture exists: " + c)
	for n in Illustrations.FOR_NOTE:
		assert_true(ScienceNotes.ALL.has(n), "a science note: " + n)
		assert_true(Illustrations.for_concept(Illustrations.FOR_NOTE[n]) != "", "%s opens a card with a picture" % n)
	var want := {"acid": "acid_base", "volcanic_bombs": "volcanoes", "fumarole": "volcanoes", "thin_ice": "states_of_matter",
		"magnetic_storm": "magnetism", "tidal_surge": "tides"}
	for n in want:
		assert_eq(Illustrations.concept_for_note(n), want[n], n + " -> " + want[n])
	assert_true(Illustrations.FOR_NOTE.size() >= 30, "most science notes open a picture (%d)" % Illustrations.FOR_NOTE.size())
	assert_eq(Illustrations.concept_for_note("card:water_cycle"), "water_cycle", "a field card's banner opens its card")
	assert_eq(Illustrations.concept_for_note("no_such_note"), "", "a note without a picture")
	assert_eq(ScienceNotes.get_note("card:seasons")["title"], "계절은 왜 생길까", "a field card shows as a note")
	assert_eq(ScienceNotes.text("card:seasons", "elementary"), Education.concept("seasons")["text"]["elementary"], "with the card's words")

func test_elementary_text_is_short_and_polite() -> void:
	var checked := 0
	for c in Education.CONCEPTS:
		if Illustrations.for_concept(c["id"]) == "":
			continue
		checked += 1
		var t: String = c["text"]["elementary"]
		var sentences := _sentences(t)
		assert_true(sentences.size() >= 1 and sentences.size() <= 3, "%s: at most three sentences (%d)" % [c["id"], sentences.size()])
		for s in sentences:
			assert_true(_polite(s), "%s: 해요체 (%s)" % [c["id"], s])
			assert_true(s.length() <= 70, "%s: a short sentence (%s)" % [c["id"], s])
		assert_true(_polite(c["think"]), c["id"] + ": the question is 해요체 too")
		if NEW.has(c["id"]):   # the new cards' questions (older ones keep their v4.4 wording)
			for q in _quizzes(c["id"], "elementary"):
				assert_true(String(q["q"]).length() <= 60, q["id"] + ": a short question")
	assert_true(checked >= 34, "every card with a picture checked (%d)" % checked)

static func _sentences(t: String) -> Array:
	var out := []
	var cur := ""
	for ch in t:
		cur += ch
		if ch in [".", "!", "?"]:
			out.append(cur.strip_edges())
			cur = ""
	if cur.strip_edges() != "":
		out.append(cur.strip_edges())
	return out

## A sentence in 해요체: it ends in 요 (or 죠) before its mark, past a closing bracket.
static func _polite(s: String) -> bool:
	var t := s.strip_edges()
	while t.length() > 0 and t[-1] in [".", "!", "?", " "]:
		t = t.substr(0, t.length() - 1)
	if t.ends_with(")"):
		var i := t.rfind("(")
		t = t.substr(0, i).strip_edges() if i > 0 else t
	return t.ends_with("요") or t.ends_with("죠")

# ------------------------------------------------------------------ the picture card
func test_picture_card_shows_labels_in_the_chosen_level() -> void:
	GameState.reset()
	Fixtures.install()
	var vp := _vp(Vector2(1280, 720))
	for lv in Education.LEVELS:
		var card = PictureCard.open(vp, "water_cycle", lv)
		for i in 3:
			await tree.process_frame
		assert_true(card.view != null and card.view.is_visible_in_tree(), lv + ": the picture is shown")
		var want := {}
		for k in Fixtures.ANCHORS["water_cycle"]:
			want[k] = Illustrations.label("water_cycle", k, lv)
		assert_eq(card.view.shown_labels(), want, lv + ": every label in the words of the level")
		_check_chips(card.view, "desktop " + lv)
		assert_true(card.text_label.text == Education.concept("water_cycle")["text"][lv], lv + ": the card's text")
		assert_true(card.think_label.text.contains(Education.concept("water_cycle")["think"]), lv + ": 생각해 보기")
		assert_eq(card.quiz_buttons.size(), _quizzes("water_cycle", lv).size(), lv + ": a button per quiz of the card")
		card.close()
		await tree.process_frame
	# a card without a picture: a clean text-only card
	var plain = PictureCard.open(vp, "black_hole", "elementary")
	await tree.process_frame
	assert_true(plain.view == null, "no picture view without a picture")
	assert_true(plain.text_label.text.length() > 10, "the text is there")
	plain.close()
	# a picture question inside the card hides its label
	var q: Dictionary = _picture_questions().filter(func(x): return x["concept"] == "water_cycle" and x["level"] == "elementary")[0]
	var card2 = PictureCard.open(vp, "water_cycle", "elementary")
	await tree.process_frame
	card2.show_quiz(q["id"])
	await tree.process_frame
	assert_eq(card2.view.shown_labels()[q["hide"]], "?", "the hidden label shows '?'")
	var sp := GameState.science
	card2.answer(int(q["answer"]))
	assert_true(GameState.quiz_done.has(q["id"]), "answered in the card: graded and saved")
	assert_true(GameState.science > sp, "a right answer pays")
	assert_eq(card2.view.shown_labels()[q["hide"]], Illustrations.label("water_cycle", q["hide"], "elementary"), "the answer shows the label again")
	card2.close()
	vp.queue_free()
	await tree.process_frame
	# phones: landscape and portrait — labels apart and on the picture, finger-sized buttons
	for s in [["iPhone 14 landscape", 750, 369], ["iPhone 14 portrait", 390, 763], ["iPhone SE 1st portrait", 320, 568]]:
		var sz := logical(s[1], s[2])
		var css := minf(s[1], s[2]) / 720.0
		UIStyle.css_override = css
		UIStyle.fit_fingers(null, true)
		var pv := _vp(sz)
		var c3 = PictureCard.open(pv, "photosynthesis", "elementary")
		for i in 3:
			await tree.process_frame
		assert_true(c3.view != null, s[0] + ": the picture")
		_check_chips(c3.view, s[0])
		_check_buttons(c3, sz, css, s[0] + " picture card")
		var fs: int = c3.view.label_font_size()
		assert_true(fs * css >= 12.0, "%s: labels readable (%.1f CSS px)" % [s[0], fs * css])
		var pr: Rect2 = c3.view.get_global_rect()
		assert_true(Rect2(Vector2.ZERO, sz).grow(1.0).encloses(pr), "%s: the picture on the screen (%s)" % [s[0], pr])
		assert_true(pr.size.x >= sz.x * (0.55 if sz.x > sz.y else 0.85), "%s: a big picture (%s)" % [s[0], pr.size])
		pv.queue_free()
		await tree.process_frame

func test_picture_card_holds_the_menu_shield_and_releases_it() -> void:
	expect_error("material_get_instance_shader_parameters")
	expect_error("instance_set_shader_parameter")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("pyro", "main")
	w.set_process(false)
	GameState.suit = 100.0
	GameState.oxygen = 100.0
	var card = w.open_picture_card("acid_base")
	await tree.process_frame
	assert_true(card != null and card.is_inside_tree(), "the picture card opens over the world")
	assert_true(w.ui_open and GameState.menu_open, "it holds the menu shield")
	assert_true(card.get_parent() is CanvasLayer and card.get_parent().layer > 20, "above the HUD and the terminal")
	assert_true(GameState.cards_seen.has("acid_base"), "the gallery counts it")
	GameState.apply_damage(0.5, 0.2, "산성비")   # an acid rain going on: nothing drains behind the card
	GameState.apply_damage(30.0, 0.0, "화산탄", true)   # a blow is held
	assert_near(GameState.suit, 100.0, 0.01, "no damage behind the card")
	card.close()
	await tree.process_frame
	assert_false(w.ui_open or GameState.menu_open, "closing it releases the shield")
	var want := 100.0 - 30.0 * float(GameState.role()["suit_mult"])
	assert_near(GameState.suit, want, 0.01, "the held blow lands on close")
	assert_near(GameState.oxygen, 100.0, 0.01, "the shielded drain does not land later")
	# opened from the terminal, closing it leaves the terminal's shield on
	w.ui_open = true
	var c2 = w.open_picture_card("volcanoes")
	await tree.process_frame
	c2.close()
	await tree.process_frame
	assert_true(w.ui_open and GameState.menu_open, "the terminal underneath keeps its shield")
	w.ui_open = false
	# death closes it and lets go of the shield
	var c3 = w.open_picture_card("volcanoes")
	await tree.process_frame
	GameState.died.emit("시험")
	await tree.process_frame
	assert_false(is_instance_valid(c3) and c3.is_inside_tree(), "the card closes on death")
	assert_false(w.ui_open or GameState.menu_open, "and the shield is let go")
	# a world freed with the card open (a scene change) leaves no shield
	GameState.dead = false
	var c4 = w.open_picture_card("acid_base")
	await tree.process_frame
	assert_true(GameState.menu_open, "shield on")
	w.queue_free()
	await tree.process_frame
	assert_false(GameState.menu_open, "a scene change leaves no shield behind")
	assert_false(is_instance_valid(c4), "the card goes with the world")
	GameState.reset()

# ------------------------------------------------------------------ field cards
func test_field_card_appears_once_and_waits_90_seconds_after_the_last() -> void:
	GameState.reset()
	FieldCards.reset()
	GameState.edu_level = "elementary"
	var w := Node.new()
	w.set_script(load("res://tests/field_world.gd"))
	tree.root.add_child(w)
	var hud = HUDScript.new()
	tree.root.add_child(hud)
	hud.bind(w)
	await tree.process_frame
	GameState.current_planet = "aether"
	FieldCards.trigger("planet:aether")
	assert_eq(FieldCards.queue, ["water_cycle"], "a first landing on Aether queues the water cycle")
	FieldCards.tick(w, hud, 5.0)
	assert_true(hud.edu_card() == null, "not at once: the landing settles first")
	FieldCards.tick(w, hud, FieldCards.SETTLE)
	assert_true(hud.edu_card() != null, "the field card shows on the HUD")
	assert_eq(hud._note_id, "card:water_cycle", "through the science-note card")
	assert_true(hud.note_title.text == "물의 여행", "titled by the card")
	assert_true(GameState.seen_notes.has("field:water_cycle"), "remembered: once")
	# one at a time
	FieldCards.trigger("hazard:acid_rain")
	FieldCards.tick(w, hud, 3.0)
	assert_eq(hud._note_id, "card:water_cycle", "the next waits while one is shown")
	hud._close_note()
	FieldCards.tick(w, hud, 1.0)   # the close is noticed
	FieldCards.tick(w, hud, FieldCards.GAP - 5.0)
	assert_true(hud.edu_card() == null, "not before 90 s after the last one closed")
	w.ui_open = true   # the time stands still behind a menu
	FieldCards.tick(w, hud, 200.0)
	assert_true(hud.edu_card() == null, "nothing over a menu")
	w.ui_open = false
	FieldCards.tick(w, hud, 6.0)
	assert_eq(hud._note_id, "card:acid_base", "then the acid rain's card")
	hud._close_note()
	FieldCards.tick(w, hud, 1.0)
	# a picture card closed counts as the last card too
	FieldCards.tick(w, hud, 80.0)
	FieldCards.card_closed()
	GameState.discovered["emerald_beetle"] = true   # a first scan
	FieldCards.tick(w, hud, 1.0)
	assert_true(FieldCards.queue.has("food_chain"), "a first scan queues its cards (%s)" % [FieldCards.queue])
	FieldCards.tick(w, hud, FieldCards.GAP - 2.0)
	assert_true(hud.edu_card() == null, "90 s after the picture card closed, not after the banner")
	FieldCards.tick(w, hud, 3.0)
	assert_true(hud.edu_card() != null, "then the scan's card")
	hud._close_note()
	# once: a landing again, a card read in the gallery
	FieldCards.trigger("planet:aether")
	assert_false(FieldCards.queue.has("water_cycle"), "a field card shows once")
	GameState.cards_seen["seasons"] = true
	FieldCards.trigger("planet:mnemosyne")
	assert_false(FieldCards.queue.has("seasons"), "a card already read in the gallery is not pushed")
	# the hazard trigger: its first meeting
	GameState.seen_notes["met:co2_pool"] = true
	FieldCards.tick(w, hud, 1.0)
	assert_true(FieldCards.queue.has("breathing"), "meeting CO2 pools queues breathing")
	# "자세히" on the banner opens the picture card
	for i in 100:
		FieldCards.tick(w, hud, 5.0)
		if hud.edu_card() != null:
			break
	var more: Array = hud.science_card.find_children("*", "Button", true, false).filter(func(b): return b.text.begins_with("자세히") and b.is_visible_in_tree())
	assert_eq(more.size(), 1, "a '자세히' button on the field card")
	if more.size() == 1:
		more[0].pressed.emit()
		assert_true(w.opened.size() == 1 and not Education.concept(w.opened[0]).is_empty(), "it opens the card (%s)" % [w.opened])
		assert_true(hud.edu_card() == null, "and the banner steps aside")
	hud.queue_free()
	w.queue_free()
	GameState.reset()

## Review focus #4: an elementary pupil — field banner, "자세히", the picture card, its quiz graded, a
## picture question hiding the right label, the gallery progress saved.
func test_elementary_field_banner_to_picture_quiz_end_to_end() -> void:
	expect_error("material_get_instance_shader_parameters")
	expect_error("instance_set_shader_parameter")
	GameState.reset()
	Fixtures.install()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether", "main")
	w.set_process(false)
	GameState.edu_level = "elementary"
	var hud = load("res://scripts/ui/hud.gd").new()
	w.add_child(hud)
	hud.bind(w)
	await tree.process_frame
	FieldCards.reset()
	FieldCards.trigger("planet:aether")
	FieldCards.tick(w, hud, FieldCards.SETTLE + 1.0)
	assert_eq(hud._note_id, "card:water_cycle", "the banner")
	var more: Array = hud.science_card.find_children("*", "Button", true, false).filter(func(b): return b.text.begins_with("자세히"))
	assert_eq(more.size(), 1, "자세히")
	more[0].pressed.emit()
	await tree.process_frame
	var card = w.picture_card
	assert_true(card != null and is_instance_valid(card), "the picture card is open")
	assert_true(GameState.menu_open, "with the shield")
	var q: Dictionary = _picture_questions().filter(func(x): return x["concept"] == "water_cycle" and x["level"] == "elementary")[0]
	card.show_quiz(q["id"])
	await tree.process_frame
	assert_eq(card.view.shown_labels()[q["hide"]], "?", "the right label is hidden")
	card.answer(int(q["answer"]))
	assert_true(GameState.quiz_done.has(q["id"]), "graded")
	card.close()
	await tree.process_frame
	assert_false(GameState.menu_open, "shield let go")
	var d := GameState.to_dict()
	GameState.reset()
	GameState.from_dict(d)
	assert_true(GameState.cards_seen.has("water_cycle") and GameState.quiz_done.has(q["id"]), "progress saved")
	w.queue_free()
	await tree.process_frame
	GameState.reset()

# ------------------------------------------------------------------ the academy
func test_landscape_phone_quiz_shows_four_answers_without_scrolling() -> void:
	GameState.reset()
	Fixtures.install()
	GameState.edu_level = "elementary"
	var pq: Dictionary = _picture_questions().filter(func(x): return x["level"] == "elementary")[0]
	var plain: Dictionary = _quizzes("water_cycle", "elementary").filter(func(x): return not x.has("picture"))[0]
	var screens := PHONE_LANDSCAPES.duplicate()
	screens.append(["desktop", 1280, 720])
	for s in screens:
		var phone: bool = s[0] != "desktop"
		var sz := logical(s[1], s[2]) if phone else Vector2(s[1], s[2])
		var css := minf(s[1], s[2]) / 720.0
		UIStyle.css_override = css
		UIStyle.fit_fingers(null, phone)
		var vp := _vp(sz)
		var term = load("res://scripts/ui/terminal.gd").new()
		vp.add_child(term)
		term.visible = true
		for q in [pq, plain]:
			GameState.pending_quiz = [q["id"]]
			term.academy_view = "quiz"
			term.show_tab("academy")
			for i in 3:
				await tree.process_frame
			var scroll: ScrollContainer = term._content.get_parent()
			var box: Rect2 = scroll.get_global_rect()
			var choices: Array = term._content.find_children("*", "Button", true, false).filter(func(b): return b.has_meta("choice"))
			assert_eq(choices.size(), 4, "%s: four answers" % s[0])
			for b in choices:
				var r: Rect2 = b.get_global_rect()
				assert_true(r.end.y <= box.end.y + 1.0 and r.position.y >= box.position.y - 1.0, "%s %s: answer '%s' seen without scrolling (%s in %s)" % [s[0], q["id"], b.text, r, box])
			_check_buttons(term._frame, sz, css, "%s %s" % [s[0], q["id"]])
			if q.has("picture"):
				var views: Array = term._content.find_children("*", "Control", true, false).filter(func(c): return c.has_method("shown_labels"))
				assert_eq(views.size(), 1, s[0] + ": the picture of a picture question")
				if views.size() == 1:
					assert_eq(views[0].shown_labels()[q["hide"]], "?", s[0] + ": its hidden label")
					var vr: Rect2 = views[0].get_global_rect()
					assert_true(vr.end.y <= box.end.y + 1.0, "%s: the picture seen too (%s in %s)" % [s[0], vr, box])
		vp.queue_free()
		await tree.process_frame
	GameState.pending_quiz = []
	GameState.reset()

func test_picture_gallery_progress_is_saved_and_v44_saves_load() -> void:
	GameState.reset()
	assert_eq(GameState.cards_seen.size(), 0, "a new game has read no card")
	var vp := _vp(Vector2(1280, 720))
	var card = PictureCard.open(vp, "seasons", "elementary")
	await tree.process_frame
	assert_true(GameState.cards_seen.has("seasons"), "opening a card counts")
	card.close()
	var d := GameState.to_dict()
	assert_true(d.has("cards_seen"), "saved")
	GameState.reset()
	GameState.from_dict(d)
	assert_true(GameState.cards_seen.has("seasons"), "loaded")
	d["cards_seen"] = ["seasons", "no_such_card", 7]
	GameState.from_dict(d)
	assert_eq(GameState.cards_seen.keys(), ["seasons"], "unknown cards are dropped")
	var v44 := d.duplicate()
	v44.erase("cards_seen")
	GameState.reset()
	GameState.cards_seen["gravity"] = true
	GameState.from_dict(v44)
	assert_eq(GameState.cards_seen.size(), 0, "a v4.4 save loads with an empty gallery")
	# the academy shows the gallery and opens cards from it
	GameState.cards_seen["seasons"] = true
	var term = load("res://scripts/ui/terminal.gd").new()
	vp.add_child(term)
	term.open("academy")
	await tree.process_frame
	var texts: Array = term._content.find_children("*", "Label", true, false).map(func(l): return l.text)
	assert_true(texts.any(func(t): return t.contains("그림 도감 1 / %d" % Education.CONCEPTS.size())), "그림 도감 progress (%s)" % [texts.slice(0, 3)])
	var open_btns: Array = term._content.find_children("*", "Button", true, false).filter(func(b): return b.has_meta("concept"))
	assert_eq(open_btns.size(), Education.CONCEPTS.size(), "every card opens from the gallery")
	open_btns[0].pressed.emit()
	await tree.process_frame
	var cards: Array = term.find_children("*", "Control", true, false).filter(func(c): return c.get_script() == PictureCard)
	assert_eq(cards.size(), 1, "the picture card opens over the terminal")
	assert_true(GameState.cards_seen.has(open_btns[0].get_meta("concept")), "and counts")
	vp.queue_free()
	await tree.process_frame
	GameState.reset()
