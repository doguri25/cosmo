extends SceneTree
## Records what every planet's world draws, at both qualities, for the title screen's shader warm-up
## (spec v4.2 §8, T7b): data/warm_draws.json — per quality, each distinct draw (Warmup.recipe: its
## shader file, or its material's key flags and texture slots, its mesh's vertex layout) with the
## planets that draw it, how far from the landing spot, and the light states the first frame there
## draws it in, and (v4.7 P, "around") the light states the view all round the landing spot draws it in
## beyond the first frame (PlanetWorld.around_draws). Run it in a real renderer (multimesh bounds need one) after changing what a world draws
## (a model, a material, a shader); test_perf_v42 fails while a start planet's world draws something
## the record lacks.
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/warm_draws.gd

func _initialize() -> void:
	var gs = root.get_node("GameState")
	gs.save_path = "user://warm_draws_save.json"
	root.disable_3d = true   # nothing needs drawing: only the worlds' contents
	var wu = load("res://scripts/world/warmup.gd")
	var planets: Array = load("res://data/planets.gd").ORDER
	var out := {}
	for q in ["high", "low"]:
		var by := {}
		var order := []
		for id in planets:
			gs.reset()
			gs.quality = q
			gs.run_seed = 1234
			gs.visited[id] = true   # (as a returning player sees it: the title's warm-up is for them)
			var w = load("res://scripts/world/planet_world.gd").new()
			w.headless_fast = true
			root.add_child(w)
			await process_frame
			await w.load_planet(id)
			await process_frame   # (multimesh bounds)
			var eye: Vector3 = w.player.camera.global_position
			w.settle_view()
			await process_frame   # (their bounds)
			var draws: Array = wu.draws(w, wu.world_context(q))
			var first: Dictionary = w.first_frame_draws(draws)
			var around: Dictionary = w.around_draws(draws, [first])   # v4.7 P: the view all round the landing spot
			for e in draws:
				var r: Dictionary = wu.recipe(e)
				if r.is_empty():
					continue
				if not by.has(r["sig"]):
					r["planets"] = {}
					r["first"] = {}
					by[r["sig"]] = r
					order.append(r["sig"])
				var d: float = wu.distance_of(e, eye)
				var fills := false   # ground cover: no instances until the explorer is there (only it: a city
				for n in e["nodes"]:  # crowd with none placed yet is not in the first frame)
					fills = fills or (w.ground_cover != null and w.ground_cover.is_ancestor_of(n) and (n as MultiMeshInstance3D).get_aabb().size.length() < 0.01)
				by[r["sig"]]["planets"][id] = 0.0 if fills else snappedf(minf(d, 9999.0), 5.0)
				var states := []
				for st in first:
					if st != "shadow" and first[st].has(e):
						states.append(st)
				if fills and states.is_empty():
					states.append(wu.states_for(q)[0])
				if not states.is_empty():
					by[r["sig"]]["first"][id] = states
				var seen := []   # what the view all round draws beyond the first frame (a shadow pass alone: unlit)
				for st in around:
					var as_st: String = wu.states_for(q)[0] if st == "shadow" else st
					if around[st].has(e) and not seen.has(as_st):
						seen.append(as_st)
				if not seen.is_empty():
					if not by[r["sig"]].has("around"):
						by[r["sig"]]["around"] = {}
					by[r["sig"]]["around"][id] = seen
			# drawn only once something happens: a hostile's spit (made when it spits)
			var spits := false
			for c in w.creatures:
				spits = spits or (c.get("brain") != null and str(c.brain.kind) == "spit")
			if spits:
				var s: Node3D = load("res://scripts/creatures/creature_spit.gd").new()
				s.launch(Vector3.ZERO, Vector3(0, 0, 10), 22.0, Color.WHITE)
				for e in wu.draws(s, wu.world_context(q)):
					var r: Dictionary = wu.recipe(e)
					if r.is_empty():
						continue
					if not by.has(r["sig"]):
						r["planets"] = {}
						r["first"] = {}
						r["on_use"] = true
						by[r["sig"]] = r
						order.append(r["sig"])
					by[r["sig"]]["planets"][id] = 0.0
				s.free()
			w.queue_free()
			await process_frame
			await process_frame
			print("warm_draws: %s %s — %d draws so far" % [q, id, order.size()])
		out[q] = order.map(func(s): return by[s])
	var f := FileAccess.open("res://data/warm_draws.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "", false) + "\n")   # compact: the record ships in both packs (v4.6: the phone pack budget)
	f.close()
	print("warm_draws: wrote res://data/warm_draws.json (high %d, low %d)" % [out["high"].size(), out["low"].size()])
	wu.release()
	DirAccess.remove_absolute("user://warm_draws_save.json")
	DirAccess.remove_absolute("user://warm_draws_save_story.json")
	quit()
