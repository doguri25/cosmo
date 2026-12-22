extends "res://tests/test_case.gd"
## v3.2 §3: realistic sounds — variants, positional pan/attenuation, voice limits, footstep
## surfaces, breath/weather mixes, thunder delay, tool loops, buses and the saved settings.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")

func before_each(t) -> void:
	await t.process_frame   # the tree (and the Audio autoload) is ready before a test adds nodes

func after_each(t) -> void:
	Audio.silence()
	GameState.audio = GameState.AUDIO_DEFAULTS.duplicate()
	GameState.audio_changed.emit()
	await t.create_timer(0.2).timeout   # the mixer thread lets go of the stopped voices

# ------------------------------------------------------------------ variants
func test_variant_names_stop_at_the_first_gap() -> void:
	var have := {"step_rock": true, "step_rock_1": true, "step_rock_2": true, "step_rock_4": true}
	var list := AudioRules.variant_names("step_rock", func(n): return have.has(n))
	assert_eq(Array(list), ["step_rock", "step_rock_1", "step_rock_2"], "name, name_1, name_2 (gap ends the list)")
	assert_eq(AudioRules.variant_names("missing", func(n): return have.has(n)).size(), 0, "no base, no variants")

func test_pick_variant_never_repeats_and_covers_all() -> void:
	var list := PackedStringArray(["a", "a_1", "a_2", "a_3"])
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var last := ""
	var seen := {}
	for i in 200:
		var v := AudioRules.pick_variant(list, rng, last)
		assert_true(v != last, "no immediate repeat")
		seen[v] = true
		last = v
	assert_eq(seen.size(), 4, "every variant gets played")
	assert_eq(AudioRules.pick_variant(PackedStringArray(["solo"]), rng, "solo"), "solo", "a single file repeats")

func test_real_footstep_files_have_four_variants() -> void:
	for s in AudioRules.SURFACES:
		assert_eq(Audio.variants("step_" + s).size(), 4, s + " has 4 variants")
	assert_eq(Audio.variants("step_rock_cave").size(), 4, "rock steps have cave versions")

# ------------------------------------------------------------------ position
func test_attenuation_follows_inverse_distance_then_fades() -> void:
	assert_near(AudioRules.attenuation_db(1.0, 60.0), 0.0, 0.01, "full volume inside the reference radius")
	assert_near(AudioRules.attenuation_db(3.0, 60.0), 0.0, 0.01, "reference distance")
	assert_near(AudioRules.attenuation_db(6.0, 60.0), -6.02, 0.05, "-6 dB per doubling")
	assert_near(AudioRules.attenuation_db(12.0, 60.0), -12.04, 0.05, "-12 dB at 4x")
	assert_true(AudioRules.attenuation_db(50.0, 60.0) < AudioRules.attenuation_db(30.0, 60.0) - 3.0, "rolls off near the edge")
	assert_eq(AudioRules.attenuation_db(60.0, 60.0), -80.0, "silent at the max distance")
	assert_false(AudioRules.audible(61.0, 60.0), "beyond range is not played")

func test_pan_from_the_listener() -> void:
	var cam := Transform3D.IDENTITY   # looking down -Z, right is +X
	assert_near(AudioRules.pan_for(cam, Vector3(10, 0, 0)), 1.0, 0.001, "right")
	assert_near(AudioRules.pan_for(cam, Vector3(-10, 0, 0)), -1.0, 0.001, "left")
	assert_near(AudioRules.pan_for(cam, Vector3(0, 0, -10)), 0.0, 0.001, "ahead is centred")
	assert_near(AudioRules.pan_for(cam, Vector3(7, 0, -7)), 0.707, 0.01, "45 degrees right")
	assert_near(AudioRules.pan_for(cam, Vector3(0.5, 0, 0)), 0.25, 0.01, "sounds at your feet are nearly centred")
	var turned := Transform3D(Basis(Vector3.UP, PI / 2), Vector3.ZERO)   # turned left: right is now -Z
	assert_near(AudioRules.pan_for(turned, Vector3(0, 0, -10)), 1.0, 0.001, "pan turns with the camera")

func test_pan_law_is_constant_power_and_matches_the_2d_player() -> void:
	assert_true(AudioRules.pan_gains(0.0).is_equal_approx(Vector2(1, 1)), "centre is unity on both channels")
	for p in [-1.0, -0.5, 0.0, 0.3, 1.0]:
		var g := AudioRules.pan_gains(p)
		assert_near(g.x * g.x + g.y * g.y, 2.0, 0.001, "constant power at %f" % p)
		# AudioStreamPlayer2D (attenuation 0, our panning strength) gives l = v(1-q)/2, r = v(1+q)/2
		var e := AudioRules.engine_pan(p)
		assert_near(e.y * (1.0 - e.x) * 0.5, g.x, 0.001, "left through the engine at %f" % p)
		assert_near(e.y * (1.0 + e.x) * 0.5, g.y, 0.001, "right through the engine at %f" % p)
	assert_true(AudioRules.pan_gains(1.0).x < 0.001, "hard right has no left")

func test_voice_stealing_limits_one_sound_to_four() -> void:
	var v := []
	for i in 16:
		v.append({"busy": false, "name": "", "started": 0.0})
	for i in 4:
		v[i] = {"busy": true, "name": "step_sand", "started": float(i)}
	var idx := AudioRules.pick_voice(v, "step_sand", 4)
	assert_eq(idx, 0, "a fifth footstep replaces the oldest footstep, not a free voice")
	assert_eq(AudioRules.pick_voice(v, "laser_start", 4), 4, "another sound takes a free voice")
	for i in 16:
		v[i] = {"busy": true, "name": "x%d" % (i % 8), "started": 10.0 - i * 0.1}
	assert_eq(AudioRules.pick_voice(v, "hit", 4), 15, "pool full: the oldest voice is stolen")

func test_pool_plays_at_most_four_of_a_sound() -> void:
	for i in 7:
		Audio.play("step_sand")
	assert_eq(Audio.voices().size(), AudioRules.VOICES, "16 voices")
	var same := 0
	for d in Audio.voices():
		if d["busy"] and d["name"] == "step_sand":
			same += 1
	assert_true(same <= 4 and same >= 1, "at most 4 copies at once (got %d)" % same)

func test_play_at_skips_far_sounds() -> void:
	var before := Audio.started
	Audio.play_at("hit", Audio.listener_transform().origin + Vector3(500, 0, 0))
	assert_eq(Audio.started, before, "a hit 500 m away is not played")
	Audio.play_at("hit", Audio.listener_transform().origin + Vector3(5, 0, 0))
	assert_true(Audio.started == before + 1 and Audio.recent[-1].begins_with("hit"), "a near hit is")

# ------------------------------------------------------------------ surfaces
func test_footstep_surface_mapping() -> void:
	var HF := HeightField
	assert_eq(AudioRules.surface("novaterra", HF.BIOME_PLAIN, 0.1, false, true), "metal", "market deck")
	assert_eq(AudioRules.surface("novaterra", HF.BIOME_PLAIN, 0.1, true, true), "metal", "metal beats a wet floor")
	assert_eq(AudioRules.surface("novaterra", HF.BIOME_LANDING, 0.0, false, false), "metal", "hub landing pad")
	assert_eq(AudioRules.surface("verdant", HF.BIOME_PLAIN, 0.1, false, false), "grass", "jungle floor")
	# v4: the sound follows the material the terrain shader draws (TerrainSurface)
	assert_eq(AudioRules.surface("aether", HF.BIOME_BEACH, 0.1, false, false), "sand", "beach")
	assert_eq(AudioRules.surface("verdant", HF.BIOME_BEACH, 0.1, false, false), "grass", "Verdant's shore is drawn as soil")
	assert_eq(AudioRules.surface("verdant", HF.BIOME_PLAIN, 1.6, false, false), "rock", "a cliff (58°) is rock")
	assert_eq(AudioRules.surface("aether", HF.BIOME_ROCK, 1.6, false, false), "rock", "rock biome cliff")
	assert_eq(AudioRules.surface("aether", HF.BIOME_PLAIN, 0.1, true, false), "water", "shallow water")
	assert_eq(AudioRules.surface("solaris", HF.BIOME_PLAIN, 0.1, false, false), "sand", "desert")
	assert_eq(AudioRules.surface("glacies", HF.BIOME_ROCK, 0.5, false, false), "snow", "the ice world is snow and ice")
	assert_eq(AudioRules.surface("terminus", HF.BIOME_NIGHT, 0.1, false, false), "ice", "night side ice")
	assert_eq(AudioRules.surface("terminus", HF.BIOME_DAY, 0.1, false, false), "sand", "day side desert")
	assert_eq(AudioRules.surface("pyro", HF.BIOME_PLAIN, 0.1, false, false), "ash", "Pyro's lowland is volcanic ash")
	assert_eq(AudioRules.surface("pyro", HF.BIOME_PLAIN, 0.1, false, false, false, 60.0), "rock", "its high ground basalt")
	assert_eq(AudioRules.surface("glacies", 0, 0.0, false, false, true), "snow", "ice cave")
	assert_eq(AudioRules.surface("verdant", 0, 0.0, false, false, true), "rock", "limestone cave")
	for pid in Planets.ORDER:
		for b in range(13):
			assert_true(AudioRules.SURFACES.has(AudioRules.surface(pid, b, 0.2, false, false)), "%s/%d maps to a surface" % [pid, b])

func test_world_footstep_surface_on_the_hub() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await w.load_planet("novaterra")
	var deck := Vector3(0, w.hf.height_at(0, 60), 60)
	assert_eq(w.footstep_surface(deck), "metal", "the market street is a metal deck")
	var field := Vector3(-300, w.hf.height_at(-300, -300), -300)
	assert_true(w.footstep_surface(field) != "metal", "the countryside is not")
	w.queue_free()
	await tree.process_frame

func test_landing_strength_and_sound() -> void:
	assert_eq(AudioRules.land_strength(2.0), 0.0, "a step down is silent-soft")
	assert_eq(AudioRules.land_strength(Player.FALL_SAFE_SPEED), 1.0, "a damaging fall is the hardest landing")
	assert_near(AudioRules.land_strength(9.0), 0.5, 0.01, "a normal jump lands in between")
	Audio.land(0.2, "sand")
	assert_true(_recent_has("land_soft"), "soft landing")
	Audio.land(0.9, "rock")
	assert_true(_recent_has("land_hard"), "hard landing")

# ------------------------------------------------------------------ mixes
func test_breath_mix_follows_oxygen() -> void:
	assert_eq(AudioRules.breath_mix(100.0, true), Vector2(1, 0), "calm breathing in a sealed helmet")
	assert_eq(AudioRules.breath_mix(100.0, false), Vector2(0, 0), "open air: no helmet breathing")
	var low := AudioRules.breath_mix(18.0, true)
	assert_true(low.y > 0.8 and low.x < 0.2, "laboured breathing when oxygen runs low")
	assert_true(AudioRules.breath_mix(18.0, false).y > 0.8, "low oxygen pants anywhere")
	assert_eq(AudioRules.breath_mix(0.0, true), Vector2(0, 0), "no breath when out of oxygen")

func test_weather_mix() -> void:
	var nt: Dictionary = Planets.ALL["novaterra"]
	var rain := AudioRules.weather_mix(nt, "rain")
	assert_near(rain.x, 0.65, 0.001, "rain loudness = the weather's rain amount")
	assert_true(AudioRules.weather_mix(nt, "dust").y > AudioRules.weather_mix(nt, "clear").y, "windy weather blows harder")
	var hot := AudioRules.weather_mix(Planets.ALL["solaris"], "rain")   # "열풍": hot wind, no rain
	assert_eq(hot.x, 0.0, "no rain in a hot wind")
	assert_true(hot.y > 0.6, "but a strong wind")

func test_sky_weather_tells_audio() -> void:
	var sky := SkyWeather.new()
	tree.root.add_child(sky)
	sky.setup(Planets.ALL["aether"], "high")
	sky.set_weather("rain")
	assert_eq(Audio.weather_now(), AudioRules.weather_mix(Planets.ALL["aether"], "rain"), "rain reaches the mixer")
	sky.queue_free()

# ------------------------------------------------------------------ events
func test_thunder_arrives_after_the_flash() -> void:
	assert_near(AudioRules.thunder_delay(343.0), 1.0, 0.001, "343 m: one second")
	assert_eq(AudioRules.thunder_variant(200.0), "thunder_near", "near: crack and rumble")
	assert_eq(AudioRules.thunder_variant(3000.0), "thunder_far", "far: low rumble")
	assert_true(AudioRules.thunder_db(3000.0) < AudioRules.thunder_db(200.0), "farther is quieter")
	var o := Audio.listener_transform().origin
	Audio.thunder_at(o + Vector3(686, 0, 0))
	var p := Audio.pending()
	assert_eq(p.size(), 1, "the thunder waits")
	assert_near(float(p[0]["t"]), 2.0, 0.01, "686 m: two seconds of flight")
	assert_eq(p[0]["name"], "thunder_near", "still the near version")

func test_laser_loop_brackets() -> void:
	Audio.laser(true)
	assert_true(_recent_has("laser_start"), "start burst")
	assert_eq(Audio.loop_target("laser"), 1.0, "beam loop on")
	var n := Audio.started
	Audio.laser(true)
	assert_eq(Audio.started, n, "holding the trigger does not restart it")
	Audio.laser(true, true)
	assert_eq(Audio.loop_target("sizzle"), 1.0, "sizzle while the beam hits")
	Audio.laser(false)
	assert_true(_recent_has("laser_stop"), "stop burst")
	assert_eq(Audio.loop_target("laser"), 0.0, "beam loop off")
	assert_eq(Audio.loop_target("sizzle"), 0.0, "sizzle off")

func test_capture_beam_brackets() -> void:
	Audio.capture_beam(true)
	assert_true(_recent_has("capture_start"), "beam start")
	assert_eq(Audio.loop_target("capture"), 1.0, "beam loop on")
	Audio.capture_beam(false)
	assert_true(_recent_has("capture_stop"), "beam stop")
	assert_eq(Audio.loop_target("capture"), 0.0, "beam loop off")

func test_warp_sequence_and_skip() -> void:
	Audio.warp_sequence(4.0)
	assert_true(_recent_has("warp_charge"), "charge at once")
	var names := Audio.pending().map(func(e): return e["name"])
	assert_true(names.has("warp_jump") and names.has("warp_arrive"), "jump and arrival scheduled")
	Audio.warp_phase("arrive")
	assert_true(_recent_has("warp_arrive"), "skipping plays the arrival")
	assert_true(Audio.pending().filter(func(e): return String(e["name"]).begins_with("warp")).is_empty(), "and cancels the rest")

func test_creature_voices_and_rate_limit() -> void:
	var by_id := {}
	for s in Species.ALL:
		by_id[s["id"]] = s
		var v := AudioRules.voice_for(s)
		assert_true(Audio.variants(v).size() >= 3, "%s -> %s has 3 calls" % [s["id"], v])
	assert_eq(AudioRules.voice_for(by_id["leviathan"]), "creature_rumble", "giant")
	assert_eq(AudioRules.voice_for(by_id["ember_drake"]), "creature_screech", "drake")
	assert_eq(AudioRules.voice_for(by_id["volt_mantis"]), "creature_growl", "predator")
	assert_eq(AudioRules.voice_for(by_id["crysta_medusa"]), "creature_shimmer", "jelly")
	assert_eq(AudioRules.voice_for(by_id["aether_drifter"]), "creature_trill", "glider")
	assert_eq(AudioRules.voice_for(by_id["emerald_beetle"]), "creature_chirp", "beetle")
	assert_eq(AudioRules.voice_for(by_id["magma_ooze"]), "creature_gurgle", "ooze")
	var o := Audio.listener_transform().origin
	var before := Audio.started
	Audio.creature_call(by_id["emerald_beetle"], o + Vector3(4, 0, 0))
	Audio.creature_call(by_id["emerald_beetle"], o + Vector3(4, 0, 0))
	assert_eq(Audio.started, before + 1, "two calls in a row: only one is heard")

func test_cave_mode_uses_reverb_variants() -> void:
	Audio.ambience("verdant", true)
	assert_eq(Audio.loop_name("amb"), "amb_verdant_cave", "cave ambience")
	Audio.footstep("rock")
	assert_true(Audio.recent[-1].begins_with("step_rock_cave"), "steps echo in the cave")
	Audio.ambience("verdant")
	Audio.footstep("rock")
	assert_false(Audio.recent[-1].contains("_cave"), "dry outside")

func test_hover_sound_on_styled_buttons() -> void:
	var b := UIStyle.style_button(Button.new())
	tree.root.add_child(b)
	b.mouse_entered.emit()
	assert_true(_recent_has("ui_hover"), "hover tick")
	b.free()

# ------------------------------------------------------------------ settings
func test_buses_exist_and_follow_settings() -> void:
	for bus in ["SFX", "Ambience", "Music", "UI"]:
		var i := AudioServer.get_bus_index(bus)
		assert_true(i > 0, bus + " bus")
		assert_eq(AudioServer.get_bus_send(i), &"Master", bus + " feeds Master")
	GameState.set_audio("music", 0.5)
	assert_near(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Music")), AudioRules.slider_db(0.5), 0.01, "music slider")
	assert_near(AudioRules.slider_db(1.0), 0.0, 0.001, "full slider is 0 dB")
	assert_true(AudioRules.slider_db(0.0) <= -79.0, "empty slider is silent")
	GameState.set_audio("muted", true)
	assert_true(AudioServer.is_bus_mute(0) and Audio.muted, "mute silences Master")

func test_settings_save_round_trip() -> void:
	GameState.set_audio("master", 0.4)
	GameState.set_audio("sfx", 0.25)
	GameState.set_audio("muted", true)
	var d: Dictionary = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	GameState.audio = GameState.AUDIO_DEFAULTS.duplicate()
	GameState.from_dict(d)
	assert_near(float(GameState.audio["master"]), 0.4, 0.0001, "master restored")
	assert_near(float(GameState.audio["sfx"]), 0.25, 0.0001, "effects restored")
	assert_eq(GameState.audio["muted"], true, "mute restored")

func test_settings_parse_corrupt_values() -> void:
	var a := GameState.parse_audio({"master": "loud", "sfx": 5.0, "ambience": -3, "music": null, "muted": "yes"})
	assert_eq(a["master"], GameState.AUDIO_DEFAULTS["master"], "text falls back to the default")
	assert_eq(a["sfx"], 1.0, "clamped to 1")
	assert_eq(a["ambience"], 0.0, "clamped to 0")
	assert_eq(a["music"], GameState.AUDIO_DEFAULTS["music"], "null falls back")
	assert_eq(a["muted"], false, "only a real bool mutes")
	assert_eq(GameState.parse_audio([1, 2]), GameState.AUDIO_DEFAULTS, "not a dictionary: defaults")
	GameState.set_audio("master", 0.3)
	GameState.from_dict({"version": 3, "credits": 10})
	assert_near(float(GameState.audio["master"]), 0.3, 0.0001, "an old save without settings keeps the current ones")

func test_sound_panel_sliders_apply_and_save() -> void:
	var panel := SoundPanel.new()
	tree.root.add_child(panel)
	assert_true(panel.size.is_equal_approx(tree.root.get_visible_rect().size), "the panel covers the screen")
	for k in ["master", "sfx", "ambience", "music"]:
		assert_true(panel.sliders.has(k), k + " slider")
	(panel.sliders["ambience"] as HSlider).value = 0.3
	assert_near(float(GameState.audio["ambience"]), 0.3, 0.001, "slider writes the setting")
	assert_near(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Ambience")), AudioRules.slider_db(0.3), 0.01, "and applies it at once")
	panel.mute_button.button_pressed = true
	assert_true(GameState.audio["muted"], "mute toggle")
	panel.close()
	var saved = JSON.parse_string(FileAccess.get_file_as_string(GameState.save_path))
	assert_true(saved is Dictionary and saved["audio"]["muted"] == true, "closing saves the settings")
	await tree.process_frame

func test_title_and_terminal_open_the_sound_panel() -> void:
	var title = load("res://scripts/ui/title.gd").new()
	title.standalone = true
	tree.root.add_child(title)
	title.settings_button.pressed.emit()   # v4.8 U2: the sound stands with the other settings
	var snd: Button = title._settings.sound_button
	assert_true(snd != null and snd.text.contains("소리"), "the title's settings have a sound button")
	snd.pressed.emit()
	assert_eq(_panels(title), 1, "it opens the panel")
	title.queue_free()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	assert_true(term.settings_button != null, "terminal has the settings")
	term.settings_button.pressed.emit()
	term.settings_panel().sound_button.pressed.emit()
	assert_eq(_panels(term), 1, "it opens the panel")
	term.queue_free()
	await tree.process_frame

func _panels(n: Node) -> int:
	return n.find_children("*", "", true, false).filter(func(c): return c is SoundPanel).size()

func _recent_has(prefix: String) -> bool:
	for n in Audio.recent:
		if String(n).begins_with(prefix):
			return true
	return false
