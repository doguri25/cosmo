extends SceneTree
## Headless test runner: godot --headless --path game -s res://tests/run_tests.gd [-- filter]
## Runs every test_*.gd in res://tests, every method starting with "test_". The filter: a part of a file
## name, several parted by commas, or file::method. TEST_TIMES=1 prints each file's seconds
## (tools/test_all.sh shares the files out by them over several processes).

func _initialize() -> void:
	var filter := ""
	var method_filter := ""
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		filter = args[0]
		if filter.contains("::"):
			method_filter = filter.get_slice("::", 1)
			filter = filter.get_slice("::", 0)
	var passed := 0
	var failed := 0
	var logger = load("res://tests/test_logger.gd").new()
	OS.add_logger(logger)
	var gs = root.get_node("GameState")
	gs.save_path = "user://test_runner_save.json"
	gs.run_seed = 1234   # fixed layout and time of day; test_random_layout varies it on purpose
	await process_frame   # the root is in the tree before the first test adds nodes (a test run on its own)
	var files := DirAccess.get_files_at("res://tests")
	files.sort()
	for f in files:
		if not (f.begins_with("test_") and f.ends_with(".gd")) or f == "test_case.gd":
			continue
		if filter != "" and not Array(filter.split(",")).any(func(part): return f.contains(part)):
			continue
		var t0 := Time.get_ticks_msec()
		# each file starts from the same settings, whichever ran before it (the files run in any order in
		# tools/test_all.sh's shares): GameState.reset() keeps them
		gs.quality = "high"
		gs.run_seed = 1234
		gs.forced_time = ""
		gs.hud_mode = "full"
		gs.perf_step = 0
		gs.pending_quiz = []   # (a waiting quiz shows its notice on the next file's HUD)
		load("res://scripts/ui/terminal.gd").last_tab = ""   # (the page drawn at the landing is the last tab's)
		var script: GDScript = load("res://tests/" + f)
		if script == null or not script.can_instantiate():
			print("LOAD FAIL ", f)
			failed += 1
			continue
		# v4.8: no settings (graphics choice, HUD mode, look, word size, level) from another file's tests
		DirAccess.remove_absolute(gs.settings_path())
		gs.quality_mode = "auto"
		gs._take_settings({})
		load("res://scripts/player/input_mode.gd").reset()   # nor a finger that played
		for m in script.get_script_method_list():
			var name: String = m["name"]
			if not name.begins_with("test_"):
				continue
			if method_filter != "" and name != method_filter:
				continue
			logger.take()
			var inst = script.new()
			inst.tree = self
			if inst.has_method("before_each"):
				await inst.before_each(self)
			await inst.call(name)
			if inst.has_method("after_each"):
				await inst.after_each(self)
			for _i in 3:
				await process_frame
			for err in logger.take():
				var ok := false
				for exp in inst.expected_errors:
					if err.contains(exp):
						ok = true
				if not ok:
					inst.failures.append("engine error: " + err)
			if inst.failures.is_empty():
				passed += 1
			else:
				failed += 1
				print("FAIL %s::%s" % [f, name])
				for msg in inst.failures:
					print("    ", msg)
		if OS.get_environment("TEST_TIMES") == "1":
			print("TIME %s %.1f" % [f, (Time.get_ticks_msec() - t0) / 1000.0])
	# stop every sound and let the mixer thread release it: a stream still playing at quit is
	# reported as a leak
	var audio = root.get_node_or_null("Audio")
	if audio and audio.has_method("silence"):
		audio.silence()
		await create_timer(0.25).timeout
	DirAccess.remove_absolute("user://test_runner_save.json")
	DirAccess.remove_absolute("user://test_runner_save_story.json")   # story-mode slot (v4)
	DirAccess.remove_absolute("user://test_runner_save_settings.json")
	# drop static caches so the engine doesn't report them as leaks at exit
	ModelLib._parts_cache.clear()
	Warmup.release()   # v4.2 §8: the session's kept shaders and shared assets
	TerrainChunks.release_kept()   # v4.2 §8: the last map's chunk meshes
	ModelLib._font = null
	Water._noise = null
	OS.remove_logger(logger)
	if failed == 0:
		print("TESTS PASSED %d" % passed)
		quit(0)
	else:
		print("TESTS FAILED %d (passed %d)" % [failed, passed])
		quit(1)
