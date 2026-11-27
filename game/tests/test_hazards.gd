extends "res://tests/test_case.gd"

const Hazards = preload("res://data/hazards.gd")

func before_each(_t) -> void:
	GameState.reset()

func test_event_state_cycle() -> void:
	var d: Dictionary = Hazards.by_id("solar_flare")
	var ev := HazardEvent.new(d, 1)
	assert_eq(ev.state, HazardEvent.IDLE, "starts idle")
	ev.force_warning()
	assert_eq(ev.state, HazardEvent.WARNING, "warning")
	ev.tick(d["warn_sec"] - 0.1)
	assert_eq(ev.state, HazardEvent.WARNING, "still warning just before warn_sec")
	ev.tick(0.2)
	assert_eq(ev.state, HazardEvent.ACTIVE, "active after warn_sec")
	ev.tick(d["active_sec"])
	assert_eq(ev.state, HazardEvent.COOLDOWN, "cooldown after active_sec")
	for i in 400:
		ev.tick(1.0)
	assert_true(ev.cycles >= 2, "keeps cycling (%d)" % ev.cycles)

func test_warning_at_least_5s() -> void:
	for d in Hazards.DEFS:
		if d["kind"] == "event":
			assert_true(float(d["warn_sec"]) >= 5.0, d["id"])

func test_shelter_blocks_surface_events() -> void:
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_planet("solaris"), [])
	hd.event("solar_flare").force_active()
	var exposed: Dictionary = hd.exposure(Vector3(10, 0, 10), false)
	var sheltered: Dictionary = hd.exposure(Vector3(10, 0, 10), true)
	assert_true(exposed["suit"] > 0.0, "flare hurts in the open")
	assert_near(sheltered["suit"], 0.0, 0.0001, "no flare damage in shelter")
	hd.free()

func test_zone_effects_only_inside_zone() -> void:
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_planet("pyro"), [{"type": "fumarole", "c": [100, 100], "r": 20}])
	assert_true(hd.exposure(Vector3(105, 0, 100), false)["o2"] > 0.0, "inside fumarole")
	assert_near(hd.exposure(Vector3(200, 0, 100), false)["o2"], 0.0, 0.0001, "outside fumarole")
	assert_true(hd.exposure(Vector3(105, 0, 100), true)["o2"] > 0.0, "zones ignore shelter")
	hd.free()

func test_resist_item_applies() -> void:
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_planet("solaris"), [])
	hd.event("solar_flare").force_active()
	var base: float = hd.exposure(Vector3.ZERO, false)["suit"]
	GameState.owned["rad_shield"] = true
	assert_near(hd.exposure(Vector3.ZERO, false)["suit"], base * 0.35, 0.0001, "rad shield")
	hd.free()

func test_first_exposure_emits_note_once() -> void:
	var notes := []
	var cb := func(id): notes.append(id)
	Events.science_note.connect(cb)
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_planet("pyro"), [])
	hd.note_once("fumarole")
	hd.note_once("fumarole")
	assert_eq(notes, ["fumarole"], "note emitted once")
	assert_true(GameState.seen_notes.has("fumarole"), "remembered")
	Events.science_note.disconnect(cb)
	hd.free()

func test_strikes_hurt_only_within_radius() -> void:
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_planet("pyro"), [])
	var d: Dictionary = Hazards.by_id("volcanic_bombs")
	assert_true(hd.strike_damage(d, Vector3(0, 0, 0), Vector3(1, 0, 1)) > 0.0, "hit near impact")
	assert_near(hd.strike_damage(d, Vector3(0, 0, 0), Vector3(20, 0, 0)), 0.0, 0.0001, "safe far away")
	hd.free()
