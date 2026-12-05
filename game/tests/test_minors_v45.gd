extends "res://tests/test_case.gd"
## v4.5 deferred v4.4 issues fixed inline (plan Task M).

const SAVE := "user://test_minors_v45_save.json"

func after_each(_t) -> void:
	GameState.reset()
	GameState.save_path = GameState.SAVE_PATH
	for p in [SAVE, SAVE.get_basename() + "_story.json"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))

func _planet(id: String) -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise
	expect_error("instance_set_shader_parameter")
	GameState.reset()
	GameState.save_path = SAVE
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, "main")
	return w

## #9: the death screen showed "(포획 화물 절반 손실)", but the slot still held the cargo of the last
## autosave; reloading the page there skipped the loss. The slot now holds it from the moment of death.
func test_a_reload_on_the_death_screen_keeps_the_cargo_loss() -> void:
	var w = await _planet("novaterra")
	GameState.captured = ["a_one", "b_two", "c_three", "d_four"]
	GameState.save_game()
	GameState.apply_damage(500.0, 0.0, "test")
	assert_true(GameState.dead, "the explorer is down")
	var d = JSON.parse_string(FileAccess.get_file_as_string(GameState.slot_path(GameState.mode)))
	assert_true(d is Dictionary, "the slot is readable")
	if d is Dictionary:
		assert_eq((d["captured"] as Array).size(), 2, "a reload now finds half the cargo, as the death screen says")
	GameState.respawn()
	assert_eq(GameState.captured.size(), 2, "respawning loses the same half, once")
	assert_eq(GameState.captured, ["a_one", "b_two"], "the same cargo is kept in both")
	w.queue_free()
	await tree.process_frame
