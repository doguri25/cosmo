extends "res://tests/test_case.gd"
## v4.8 B: two behaviours v4.7.1 settled without a test of their own.
##  * After the landing the idle warm-up takes what the explorer may need first: what is at hand, then the
##    other light states of what the first frame drew, then the view all round, all before the warp. Where
##    the loading screen does not draw the whole view all round (low quality; after the intro's held cuts)
##    it draws none of it: filling its frames with a few of those draws made the first landing longer.
##  * The codex builds its cards over several frames: the terminal closed and opened again meanwhile still
##    ends with every card once, in order, and the notes under them.

const Species = preload("res://data/species.gd")
const NOTES_HEAD := "위험 도감 · 과학 노트"

func after_each(_t) -> void:
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS
	GameState.quality = "high"
	Warmup.cut_planet = ""
	Warmup.release()

## A landing on the start planet with nothing warmed yet, and no idle step taken, by somebody who has been
## there (v4.8.1: the very first landing looks at the whole town, and leaves nothing all round to draw).
func _land(quality: String, after_intro: bool) -> Node:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000
	GameState.reset()
	GameState.quality = quality
	GameState.visited["novaterra"] = true
	Warmup.release()
	Warmup.cut_planet = "novaterra" if after_intro else ""
	var w = load("res://scripts/world/planet_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame

# ------------------------------------------------------------------ the idle warm-up's order
func test_the_idle_warmup_takes_what_is_at_hand_then_the_first_view_then_all_round() -> void:
	for q in ["low", "high"]:
		var w = await _land(q, true)
		var seen: Dictionary = Warmup.seen(w.player.camera, Warmup.draws(w, w.warm_context()), w.sky.sun)
		var kinds := ["at hand", "the first view", "all round", "the warp"]
		var count := {0: 0, 1: 0, 2: 0, 3: 0}
		var last := 0
		var wrong := []
		for it in w.warm_idle.queue:
			var kind := 2
			if it.has("warp"):
				kind = 3
			elif Warmup.under_any(it["e"], [w.tools.fx, w.player]):
				kind = 0
			elif seen.has(it["e"]["sig"]):
				kind = 1
			count[kind] += 1
			if kind < last:
				wrong.append("%s after %s: [%s] %s" % [kinds[kind], kinds[last], it["state"], String(it["e"]["sig"]).left(60)])
			last = maxi(last, kind)
			if kind == 3:
				break
		for k in count:
			if k == 0 and q == "high":
				continue   # (the loading screen draws all of what is at hand there, in every light state)
			assert_true(count[k] > 0, "%s: %s is in the queue (%s)" % [q, kinds[k], count])
		assert_eq(wrong, [], "%s: at hand, the first view, all round, the warp" % q)
		await _free(w)

# ------------------------------------------------------------------ what the loading screen draws
## World draws (not the creatures', which move) this landing drew that its first view does not show and the
## explorer does not carry (v4.8.1: nor the town's people at high, drawn there wherever they stand).
func _drawn_out_of_view(w: Node) -> Array:
	var draws: Array = Warmup.draws(w, w.warm_context())
	var seen: Dictionary = Warmup.seen(w.player.camera, draws, w.sky.sun)
	var out := []
	for e in draws:
		if seen.has(e["sig"]) or Warmup.under_any(e, w.warm_roots()) or Warmup.under_any(e, w.creatures):
			continue
		for st in Warmup.STATES + ["shadow"]:
			if Warmup.drawn_in(e["sig"], st):
				out.append("[%s] %s" % [st, String(e["sig"]).left(60)])
	return out

func test_the_loading_screen_is_not_filled_with_the_view_all_round() -> void:
	var w = await _land("high", false)
	assert_true(_drawn_out_of_view(w).size() > 0, "(high on a second visit: it draws the view all round)")
	await _free(w)
	for c in [["high", true], ["low", true], ["low", false]]:
		w = await _land(c[0], c[1])
		assert_eq(_drawn_out_of_view(w), [], "%s%s: only the first view and what is at hand" % [c[0], " after the intro" if c[1] else ""])
		await _free(w)

# ------------------------------------------------------------------ the codex closed while it is built
## The codex' planets on the page (v4.8: one list a planet, all opened here).
func _lists(term) -> Array:
	return term._content.get_children().filter(func(c): return String(c.name).begins_with("codex_") and not c.is_queued_for_deletion())

## Each card's first line, in order (the species' name once it is in the codex).
func _titles(term) -> Array:
	var out := []
	for f in _lists(term):
		for g in f.body.get_children():
			out.append_array(g.get_children().map(func(c): return (c.find_children("*", "Label", true, false)[0] as Label).text))
	return out

func _notes(term) -> Array:
	return term._content.find_children("*", "Label", true, false).filter(func(l): return l.text.begins_with(NOTES_HEAD))

func test_the_codex_closed_and_opened_while_its_cards_are_built() -> void:
	GameState.reset()
	var codex: Array = Species.codex()
	for sp in codex:   # (each card shows its species' name)
		GameState.discovered[sp["id"]] = 1
	GameState.current_planet = "pyro"   # (at Nova Terra T opens the shop: v4.8)
	var planets: Array = load("res://data/planets.gd").ORDER.duplicate()
	planets.erase("pyro")
	planets.push_front("pyro")   # this planet's list first
	var want := []
	for pid in planets:
		want.append_array(codex.filter(func(sp): return sp["planet"] == pid).map(func(sp): return sp["name"]))
	for how in ["at once", "a few frames later", "by another tab"]:
		var term = load("res://scripts/ui/terminal.gd").new()
		tree.root.add_child(term)
		for pid in planets:
			term._codex_unfolded[pid] = true
		term.open("")
		term.choose_tab("codex")
		for i in 3:
			await tree.process_frame
		assert_true(_titles(term).size() < want.size(), how + ": closed while the cards come in")
		term.close_terminal()
		if how != "at once":
			for i in 4:
				await tree.process_frame
		if how == "by another tab":
			term.open("shop")
			await tree.process_frame
			term.show_tab("codex")
		else:
			term.open("")   # (T: the tab that was up)
		assert_eq(term.tab, "codex", how + ": the codex is up again")
		var frames := 0
		while _titles(term).size() < want.size() and frames < 400:
			assert_false(_notes(term).any(func(l): return l.is_visible_in_tree()), "%s: the notes wait for the cards" % how)
			await tree.process_frame
			frames += 1
		for i in 3:
			await tree.process_frame
		assert_eq(_lists(term).size(), planets.size(), how + ": one list a planet")
		assert_eq(_titles(term), want, how + ": every card once, in order")
		var notes := _notes(term)
		assert_true(notes.size() == 1 and notes[0].is_visible_in_tree(), how + ": the notes under them, once")
		term.queue_free()
		await tree.process_frame
	GameState.reset()
