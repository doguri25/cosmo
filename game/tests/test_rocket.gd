extends "res://tests/test_case.gd"
## v3 W3: rocket suit (spec v3 §7).

const DT := 1.0 / 60.0

func _fake(id: String = "aether") -> Node:
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	return w

## Puts the player high in the air, holds jump for `steps` physics steps, returns vertical speed.
func _fly(w: Node, steps: int, hold: bool) -> float:
	var p: Player = w.player
	p.global_position = Vector3(0, w.hf.height_at(0, 0) + 60.0, 0)
	p.velocity = Vector3.ZERO
	p.touch_jump_held = hold
	for i in steps:
		p._physics_process(DT)
	p.touch_jump_held = false
	return p.velocity.y

func test_no_item_no_thrust() -> void:
	var w = await _fake()
	var with_hold := _fly(w, 40, true)
	var without := _fly(w, 40, false)
	assert_true(is_equal_approx(with_hold, without), "no rocket suit: holding jump in the air does nothing")
	w.queue_free()

func test_thrust_lifts_on_earthlike() -> void:
	var w = await _fake("aether")
	GameState.owned["rocket_suit"] = true
	assert_true(RocketSuit.twr(w.player.gravity) > 1.0, "TWR above 1 at 0.88 G")
	var v := _fly(w, 40, true)
	assert_true(v > 0.5, "the suit climbs (v = %.2f)" % v)
	assert_true(w.player.rocket.fuel < RocketSuit.FUEL_MAX, "fuel used")
	w.queue_free()

func test_terminus_cannot_climb() -> void:
	var w = await _fake("aether")
	w.player.configure({"gravity_g": 1.6})
	GameState.owned["rocket_suit"] = true
	assert_true(RocketSuit.twr(w.player.gravity) < 1.0, "TWR below 1 at 1.6 G")
	var thrust := _fly(w, 40, true)
	w.player.rocket.fuel = RocketSuit.FUEL_MAX
	var free_fall := _fly(w, 40, false)
	assert_true(thrust < 0.0, "cannot climb at 1.6 G (v = %.2f)" % thrust)
	assert_true(thrust > free_fall, "but falls slower than free fall (%.2f > %.2f)" % [thrust, free_fall])
	w.queue_free()

func test_fuel_drains_and_recharges() -> void:
	var r := RocketSuit.new()
	GameState.reset()
	GameState.owned["rocket_suit"] = true
	for i in 30:
		r.step(0.1, true, false)
	assert_true(r.fuel < RocketSuit.FUEL_MAX - RocketSuit.BURN * 2.0, "fuel drains while thrusting: %.1f" % r.fuel)
	var low := r.fuel
	r.step(0.2, false, true)
	assert_true(is_equal_approx(r.fuel, low), "no recharge right after landing")
	for i in 10:
		r.step(0.1, false, true)
	assert_true(r.fuel > low, "recharges on the ground")
	r.free()

func test_rocket_fuel_empty_stops() -> void:
	var w = await _fake("aether")
	GameState.owned["rocket_suit"] = true
	var thrust_full := _fly(w, 40, true)
	w.player.rocket.fuel = 0.0
	var empty := _fly(w, 40, true)
	var free_fall := _fly(w, 40, false)
	assert_true(thrust_full > empty, "full tank climbs")
	assert_true(is_equal_approx(empty, free_fall), "empty tank: plain free fall")
	assert_false(w.player.rocket.thrusting, "flame off")
	w.queue_free()

func test_hud_fuel_only_with_item() -> void:
	GameState.reset()
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	hud._process(0.016)
	assert_false(hud.rocket_box.visible, "no fuel gauge without the suit")
	GameState.owned["rocket_suit"] = true
	hud._process(0.016)
	assert_true(hud.rocket_box.visible, "fuel gauge with the suit")
	assert_true(hud.rocket_twr.text.contains("추력"), "explains thrust-to-weight: " + hud.rocket_twr.text)
	hud.queue_free()

## Falls onto a real floor from `height` at `v0` (m/s, downward). With `brake` the pilot
## feathers the suit like a player would: thrust while falling faster than 6 m/s.
## Returns the hard-landing speeds reported (empty = a safe landing).
func _land(w: Node, height: float, v0: float, brake: bool) -> Array:
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	floor_body.add_child(cs)
	w.add_child(floor_body)
	await tree.physics_frame
	var p: Player = w.player
	var hard := []
	var cb := func(s): hard.append(s)
	p.landed_hard.connect(cb)
	p.global_position = Vector3(0, height + Player.CAPSULE_HALF_HEIGHT, 0)
	p.touch_jump_held = false
	p.velocity = Vector3.ZERO
	p._physics_process(DT)   # leave the "on floor" state from before the teleport
	p.velocity = Vector3(0, -v0, 0)
	for i in 400:
		p.touch_jump_held = brake and p.velocity.y < -6.0
		p._physics_process(DT)
		if p.is_on_floor():
			break
	p.touch_jump_held = false
	p.landed_hard.disconnect(cb)
	assert_true(p.is_on_floor(), "touched down (y = %.2f, vy = %.2f)" % [p.global_position.y, p.velocity.y])
	floor_body.queue_free()
	return hard

func test_rocket_braking_softens_landing() -> void:
	var w = await _fake("aether")
	var unbraked: Array = await _land(w, 20.0, 18.0, false)
	assert_eq(unbraked.size(), 1, "an unbraked 20 m fall at 18 m/s lands hard")
	GameState.owned["rocket_suit"] = true
	w.player.rocket.fuel = RocketSuit.FUEL_MAX
	var braked: Array = await _land(w, 20.0, 18.0, true)
	assert_eq(braked, [], "braking with the rocket before touchdown lands safely (reported %s)" % [braked])
	assert_true(w.player.global_position.y > -0.5, "the suit never pushes the player through the floor")
	w.queue_free()

## Plan W3: a slight camera shake while the suit fires.
func test_rocket_shakes_camera_slightly() -> void:
	var w = await _fake("aether")
	w.player.shake = 0.0
	_fly(w, 40, true)
	assert_true(is_zero_approx(w.player.shake), "no suit, no shake")
	GameState.owned["rocket_suit"] = true
	_fly(w, 40, true)
	assert_true(w.player.rocket.thrusting, "firing")
	assert_true(w.player.shake > 0.0 and w.player.shake <= 0.12, "slight shake while firing (%.3f)" % w.player.shake)
	w.queue_free()
