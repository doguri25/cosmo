extends "res://tests/test_case.gd"
## Regression tests for the final review's Critical/Important findings.

const Hazards = preload("res://data/hazards.gd")

func before_each(_t) -> void:
	GameState.reset()

func _world(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	w.setup(id)
	await tree.physics_frame
	return w

# 1. vertical push must not accumulate (geyser catapult / lava launch)
func test_vertical_push_not_accumulated() -> void:
	var w = await _world("glacies")
	w.place_player(0, 12)
	for i in 10:
		await tree.physics_frame
	var y0: float = w.player.global_position.y
	var top := y0
	for i in 60:
		w.player.push(Vector3(0, 24, 0))
		await tree.physics_frame
		top = maxf(top, w.player.global_position.y)
	for i in 120:
		await tree.physics_frame
		top = maxf(top, w.player.global_position.y)
	assert_true(top - y0 < 30.0, "per-frame push can't launch the player (rose %.1f m)" % (top - y0))
	assert_true(w.player.global_position.y - y0 < 3.0, "player comes back down")
	w.queue_free()

func test_impulse_is_one_shot() -> void:
	var w = await _world("glacies")
	w.place_player(0, 12)
	for i in 10:
		await tree.physics_frame
	var y0: float = w.player.global_position.y
	w.player.add_impulse(Vector3(0, 14, 0))
	var top := y0
	for i in 180:
		await tree.physics_frame
		top = maxf(top, w.player.global_position.y)
	assert_true(top - y0 > 3.0 and top - y0 < 10.0, "impulse hop height %.1f m" % (top - y0))
	w.queue_free()

func test_geyser_launch_is_bounded() -> void:
	var w = await _world("glacies")
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	var gz: Dictionary = w.layout["hazard_zones"].filter(func(z): return z["type"] == "geyser")[0]
	w.place_player(gz["c"][0], gz["c"][1])
	for i in 10:
		await tree.physics_frame
	var ground: float = w.player.global_position.y
	var top := ground
	hd.event("geyser").force_active()
	for i in 360:
		await tree.physics_frame
		top = maxf(top, w.player.global_position.y)
	assert_true(top - ground < 12.0, "geyser throws the player %.1f m (must be < 12)" % (top - ground))
	assert_false(GameState.dead, "geyser alone doesn't kill from full health")
	w.queue_free()

# 4. crevasse is detectable with the scanner
func test_crevasse_markers_follow_scanner() -> void:
	var w = await _world("glacies")
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	w.tool = "laser"
	hd._process(0.016)
	assert_true(hd.crevasse_markers.size() >= 2, "markers built")
	assert_false(hd.crevasse_markers[0].visible, "hidden without scanner")
	w.tool = "scanner"
	hd._process(0.016)
	assert_true(hd.crevasse_markers[0].visible, "visible with scanner")
	w.queue_free()

# 5. thin ice breaking must not trap the player under the ice
func test_thin_ice_break_keeps_player_on_top() -> void:
	var w = await _world("glacies")
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	var iz: Dictionary = w.layout["hazard_zones"].filter(func(z): return z["type"] == "thin_ice")[0]
	var ice_y: float = w.hf.water_level + 0.35
	w.player.global_position = Vector3(iz["c"][0], ice_y + Player.CAPSULE_HALF_HEIGHT + 0.1, iz["c"][1])
	for i in 300:
		await tree.physics_frame
	assert_true(hd.ice_breaks >= 1, "ice broke under a still player")
	assert_true(w.player.global_position.y > ice_y - 0.3, "player stays on/over the ice")
	assert_true(GameState.suit > 50.0, "one break isn't lethal (suit %.0f)" % GameState.suit)
	w.queue_free()

# 6. seas and lakes apply their liquid
func test_sea_liquid_effects() -> void:
	var lava := PlanetLiquid.effects("lava", 1.0, false)
	assert_true(lava["suit"] > 10.0, "lava sea burns")
	var water_feet := PlanetLiquid.effects("water", 0.5, false)
	assert_near(water_feet["o2"], 0.0, 0.001, "wading is safe")
	var water_head := PlanetLiquid.effects("water", 2.5, true)
	assert_true(water_head["o2"] > 0.0, "submerged head drowns")
	var methane := PlanetLiquid.effects("methane", 0.5, false)
	assert_true(methane["suit"] > 5.0, "liquid methane freezes")
	GameState.owned["heat_coat"] = true
	assert_near(PlanetLiquid.effects("lava", 1.0, false)["suit"], lava["suit"] * 0.35, 0.01, "heat coat resists lava sea")

# 7. global surface events are survivable from full health
func test_global_events_survivable() -> void:
	for d in Hazards.DEFS:
		if d["kind"] == "event" and d.get("scope", "") == "global":
			assert_true(float(d["suit"]) * float(d["active_sec"]) <= 70.0, "%s total %.0f" % [d["id"], float(d["suit"]) * float(d["active_sec"])])

# 8. dead players can't warp; loading a planet revives
func test_dead_cannot_travel_and_load_revives() -> void:
	GameState.dead = true
	assert_false(Travel.go(tree, "pyro"), "no warping while dead")
	GameState.dead = true
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")
	assert_false(GameState.dead, "planet load revives")
	# 9. tools stop when a menu opens or the player is dead
	w.tools.holding = true
	w.ui_open = true
	w.tools._process(0.1)
	assert_false(w.tools.holding, "menu releases the tool")
	# 7b. ruins and arches are shelters
	var any_poi := false
	for poi in w.layout["pois"]:
		var p := Vector3(poi["c"][0], w.hf.height_at(poi["c"][0], poi["c"][1]), poi["c"][1])
		if w.player_shelter_at(p + Vector3(2, 0, 2)):
			any_poi = true
	assert_true(any_poi, "standing at a ruin gives cover")
	w.queue_free()

# 10. touch laptops: emulated mouse events don't count as a real mouse
func test_emulated_mouse_is_not_real_mouse() -> void:
	var real := InputEventMouseButton.new()
	real.device = 0
	var emu := InputEventMouseButton.new()
	emu.device = InputEvent.DEVICE_ID_EMULATION
	assert_true(InputMode.is_real_mouse(real), "real mouse")
	assert_false(InputMode.is_real_mouse(emu), "touch-emulated mouse")

# 11. cave guardians attack but stay leashed to their room
func test_leashed_guardian_chases_within_room() -> void:
	var L := CaveGenerator.generate(5, "pyro")
	var ch := CaveHeight.new()
	ch.build(L, 5)
	var p := Player.new()
	tree.root.add_child(p)
	p.in_cave = true
	p.global_position = Vector3(10, ch.height_at(10, 0) + 1.0, 0)
	var c := Creature.new()
	c.player = p
	c.leash = 7.0
	tree.root.add_child(c)
	c.setup(load("res://data/species.gd").by_id("basalt_carapace"), Vector3(0, ch.height_at(0, 0), 0), ch, ch.water_level, 0.0)
	for i in 300:
		c._process(1.0 / 60.0)
	assert_eq(c.state, "chase", "guardian aggroes in the cave")
	assert_true(Vector2(c.position.x, c.position.z).length() <= 7.6, "stays within leash (%.1f)" % Vector2(c.position.x, c.position.z).length())
	c.queue_free()
	p.queue_free()

# 2. portrait phones: UI scales from the short side, compass yields on narrow screens
func test_portrait_ui_layout() -> void:
	assert_eq(ProjectSettings.get_setting("display/window/size/viewport_width"), 720, "base canvas 720x720")
	assert_eq(ProjectSettings.get_setting("display/window/size/viewport_height"), 720, "base canvas 720x720")
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	hud.apply_layout(Vector2(720, 1558))
	assert_false(hud.compass.visible, "compass hidden on narrow screens")
	hud.apply_layout(Vector2(1280, 720))
	assert_true(hud.compass.visible, "compass back on wide screens")
	hud.queue_free()
