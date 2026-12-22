extends "res://tests/test_case.gd"
## v4.8.1 P: a returning player's title warms the landing's shaders faster (docs/perf/v4.8.1.md).

const TitleScript := preload("res://scripts/ui/title.gd")

func before_each(_t) -> void:
	_clear()

func after_each(_t) -> void:
	Warmup.release()
	_clear()

func _clear() -> void:
	for m in GameState.MODES:
		DirAccess.remove_absolute(GameState.slot_path(m))
	GameState.reset()

## On the first screen, with a game to continue, nothing moves and nothing is chosen from: `이어하기` is all
## that is waited for. The steps of a new game keep the slower pace (their cards slide and scroll).
func test_the_first_screen_with_a_saved_game_warms_quickly() -> void:
	var t = TitleScript.new()
	t.standalone = true
	GameState.visited["novaterra"] = true
	GameState.save_game()
	tree.root.add_child(t)
	await tree.process_frame
	assert_eq(t.page, "home", "the first screen")
	for c in t._sections:
		if is_instance_valid(c) and c.has_meta("slide_tween"):
			c.get_meta("slide_tween").kill()
	assert_eq(t.warm_gate(), WarmupPre.QUICK, "a saved game: quickly")
	t.settings_button.pressed.emit()
	assert_eq(t.warm_gate(), WarmupPre.PACED, "the settings are open: as before (sliders move)")
	t._settings.close()
	assert_eq(t.warm_gate(), WarmupPre.QUICK, "closed: quickly again")
	t.page = "role"
	assert_eq(t.warm_gate(), WarmupPre.PACED, "choosing a new game: as before")
	t.queue_free()
	await tree.process_frame

## Measured on a phone's second visit (no GPU): a rest in proportion after each compile left the title thirteen
## draws in ten seconds, and what it does not do the loading screen does.
## Measured on a phone's first visit: the first landing looks at the town, but the intro warmed the view away
## from it first; the loading screen drew the town's programs (3.1 -> 4.0 s).
func test_the_intro_prepares_the_town_for_a_first_landing() -> void:
	for been in [false, true]:
		GameState.reset()
		if been:
			GameState.visited["novaterra"] = true
		var rest := false
		var late := 0
		var town := 0
		for it in WarmupPre.build_queue("novaterra", "low"):
			if not it.has("r") or it["state"] == "shadow":
				continue
			var r: Dictionary = it["r"]
			var seen: bool = it["state"] in r.get("around", {}).get("novaterra", [])
			if seen:
				town += 1
				late += int(rest)
			elif not it["state"] in r.get("first", {}).get("novaterra", []):
				rest = true
		assert_true(town >= 15, "the record knows the town (%d)" % town)
		if been:
			assert_true(late > 0, "back again: in its turn")
		else:
			assert_eq(late, 0, "the first landing: before the rest of the planet")
	GameState.reset()

## (review) `이어하기` waits only for the planet it lands on: the other planets' draws take the usual rests.
func test_quick_is_for_the_planet_of_the_saved_game() -> void:
	var pre := WarmupPre.new()
	pre.planet = "aether"
	pre.queue = [{"r": {"planets": {"aether": 3.0}}, "state": ""}]
	assert_true(pre.hurries(WarmupPre.QUICK), "its own draws")
	assert_false(pre.hurries(WarmupPre.PACED), "on the other pages never")
	pre.queue = [{"r": {"planets": {"pyro": 3.0}}, "state": ""}]
	assert_false(pre.hurries(WarmupPre.QUICK), "another planet's")
	pre.queue = [{"warp": "warp:low"}]
	assert_false(pre.hurries(WarmupPre.QUICK), "the warp")
	pre.free()

func test_quick_does_not_wait_in_proportion() -> void:
	assert_eq(WarmupPre.wait_after(850.0, 66.0, false), 18, "the other pages: in proportion to what the frame cost")
	assert_eq(WarmupPre.wait_after(850.0, 66.0, true), 2, "quickly: two frames, for a press to be seen")
	assert_eq(WarmupPre.wait_after(16.0, 16.0, false), 2, "never less")

func test_quick_keeps_a_gap_and_rests_after_input() -> void:
	Warmup.release()
	GameState.quality = "low"
	var host := Node.new()
	tree.root.add_child(host)
	var pre := WarmupPre.new()
	pre.planet_of = func(): return "novaterra"
	pre.gate = func(): return WarmupPre.QUICK
	host.add_child(pre)
	var times := []
	var last := 0
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2000:
		await tree.process_frame
		if pre.steps > last:
			times.append(Time.get_ticks_msec())
			last = pre.steps
	var most := 2000 / WarmupPre.MIN_GAP_MS + 1   # what the slower pace could draw at best
	assert_true(times.size() > most, "more than the slower pace could draw (%d > %d)" % [times.size(), most])
	for i in times.size() - 1:
		assert_true(times[i + 1] - times[i] >= WarmupPre.QUICK_GAP_MS - 20, "warm frames %d ms apart" % (times[i + 1] - times[i]))
	var touch := InputEventScreenTouch.new()
	touch.pressed = true
	pre._input(touch)
	var steps := pre.steps
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 800:
		await tree.process_frame
	assert_eq(pre.steps, steps, "no warm-up for a while after a touch")
	host.queue_free()
	await tree.process_frame
