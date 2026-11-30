class_name PerfDrive
extends Node
## First-use frame times (spec v4.2 §8). After a planet has loaded it waits for the world to settle,
## records a baseline, then uses one thing for the first time — the laser, the capture tool, the
## scanner (on a creature put in front of the explorer), the terminal, or a warp — and records the
## frames that follow. Driven by tools/perf_probe.gd on the desktop and by ?perf=<action> on the
## web; the result is printed as one "PERF_USE {json}" line (and window.__exolens_perf_use).
## A debug tool: nothing in the game creates it unless asked.

const ACTIONS := ["laser", "capture", "scanner", "terminal", "warp"]
const SETTLE := 60          # frames after the load before the baseline (ground cover fills in, ...)
const BASE := 20            # baseline frames
const AFTER := 30           # frames recorded after the action
const HOLD := 20            # frames a tool is held

var action := "laser"
var world: Node = null
var result := {}
var settle_frames := SETTLE

signal finished(result: Dictionary)

func start(w: Node, act: String) -> void:
	world = w
	action = act
	name = "PerfDrive"
	_run.call_deferred()

static func median(a: PackedFloat32Array) -> float:
	if a.is_empty():
		return 0.0
	var s := a.duplicate()
	s.sort()
	return s[s.size() / 2]

static func peak(a: PackedFloat32Array) -> float:
	var m := 0.0
	for v in a:
		m = maxf(m, v)
	return m

## Frame times (ms) of the next n frames.
func _frames(n: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var t := Time.get_ticks_usec()
	for i in n:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		out.append((now - t) / 1000.0)
		t = now
	return out

func _run() -> void:
	var tree := get_tree()
	for i in settle_frames:
		await tree.process_frame
	if action in ["laser", "capture", "scanner"]:
		world.tools.select(action)
		if action != "laser":
			_present_creature()
		else:
			world.player.set_look(world.player.yaw, -0.35)   # at the ground a few metres ahead
		for i in 15:   # the selection toast, the hotbar
			await tree.process_frame
	var base := await _frames(BASE)
	print("PROBE_T action %.1f" % (Time.get_unix_time_from_system() * 1000.0))
	var t0 := Time.get_ticks_usec()
	match action:
		"laser", "capture", "scanner":
			world.tools.holding = true
		"terminal":
			_autoload("Events").open_terminal.emit("")
		"warp":
			world.request_warp(_warp_target())
	var call_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var after := PackedFloat32Array()
	if action in ["laser", "capture", "scanner"]:
		after = await _frames(HOLD)
		world.tools.holding = false
		after.append_array(await _frames(AFTER - HOLD))
	else:
		after = await _frames(AFTER)
	var gs = _autoload("GameState")
	result = {"action": action, "planet": gs.current_planet, "quality": gs.quality,
		"base_median_ms": median(base), "base_peak_ms": peak(base), "call_ms": call_ms,
		"after_peak_ms": peak(after), "after_median_ms": median(after), "after": Array(after).slice(0, 12),
		"spike_ms": peak(after) - median(base)}
	print("PERF_USE ", JSON.stringify(result))
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__exolens_perf_use = %s" % JSON.stringify(result))
	finished.emit(result)

## The nearest walking creature, moved 7 m in front of the explorer and held still, the view on it.
func _present_creature() -> void:
	var pl: Node3D = world.player
	var best: Node3D = null
	var best_d := 1e12
	for c in world.creatures:
		if c is Colossus or not c.is_alive() or not c.visible or c.species["move"] in ["fly", "water"]:
			continue
		var d: float = c.global_position.distance_squared_to(pl.global_position)
		if d < best_d:
			best_d = d
			best = c
	if best == null:
		return
	var fwd := Vector3(-sin(world.player.yaw), 0, -cos(world.player.yaw))
	var p: Vector3 = pl.global_position + fwd * 7.0
	p.y = world.hf.height_at(p.x, p.z)
	best.set_process(false)
	best.global_position = p
	best.set("home", p)
	var aim: Vector3 = best.aim_point() - world.player.camera.global_position
	world.player.set_look(world.player.yaw, atan2(aim.y, Vector2(aim.x, aim.z).length()))

## Another open planet (a full warp), or this one when there is none.
func _warp_target() -> String:
	var here: String = _autoload("GameState").current_planet
	for id in Sectors.open_planets(false):
		if id != here:
			return id
	return here

## An autoload, read through the tree (tools/perf_probe.gd compiles this before the autoloads exist).
func _autoload(n: String) -> Node:
	return get_tree().root.get_node(n)
