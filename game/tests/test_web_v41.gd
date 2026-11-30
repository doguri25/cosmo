extends "res://tests/test_case.gd"
## v4.1 §2 M11: web-build screenshots (README / release) can hide the HUD with ?hud=0.

func test_hud_hidden_for_screenshots() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	tree.set_meta("hide_hud", true)
	var w = load("res://scripts/world/planet_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("nyx")
	assert_true(w.hud != null and not w.hud.visible, "?hud=0 hides the HUD (science notes and toasts with it)")
	tree.remove_meta("hide_hud")
	w.queue_free()
	await tree.process_frame
	GameState.reset()
