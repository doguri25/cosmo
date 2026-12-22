class_name WarmupIdle
extends Node
## v4.2 §8 (T7b): after landing, the draws the loading screen left — everything the first frame at the
## landing spot does not draw, their other light states, the warp scene — compile in the background,
## closest first, one proxy per idle frame (Warmup). A proxy sits under the ground in front of the
## explorer, along a view ray: the terrain in front hides it (nothing shows), yet it is drawn into the
## real frame (the same buffers and states as the world: renderers that build code per draw state
## build it here). Light states get a tiny omni / spot light next to it, under the ground too (the
## surface is out of their reach).
##
## It waits while the game is busy: a tool is in use, a hostile is engaging, a menu or the terminal is
## open, the warp is starting, the explorer is down; for a second after any key, button or touch; and
## after a warm frame it waits in proportion to what that frame cost, and at least MIN_GAP_MS (so the
## warm-up takes a bounded share of the frames). Proxies and the warm lights are on a render layer of
## their own (Warmup.PROXY_LAYER): no world light reaches a proxy, no warm light a world draw.
## v4.4 (#5): on a phone a menu (terminal, map, help, pod menu, a story dialogue) is a still moment:
## after its slide-in it warms what is at hand and the warp scene (not the rest of the world, which
## waits for play), even while the director has stopped the world for a dialogue.
## v4.5 §1: what is at hand (the tool effects) is warmed behind the loading screen now; this starts
## START_DELAY_MS after it (the first seconds are the explorer's), and a menu moment picks the first
## at-hand or warp item wherever it is in the queue (#5: it waited behind a world item at the head).
## v4.6 P: on a computer too it warms only once the explorer has stood still STILL_MS (as phones since
## v4.3). On a first run every compile is a real one (no GPU program cache yet), and a warm frame while
## walking or looking around showed as a stall in play, like the in-place compile it was meant to save
## (docs/perf/v4.6-first-run.md).

const DEPTH := 1.6          # m: a proxy sits this far beyond the ground along its view ray
const UNDER := 0.9          # m: and at least this far under the ground
const REACH := 30.0         # m: the farthest ground point along a view ray
const RAYS := [-0.5, -0.8, -0.3, -1.2]   # view ray slopes (camera space, y per -z): lower screen first
const LIGHT_REACH := 0.45   # m: the warm lights' range
const CLEAR_OF_CAVE := 14.0 # m: no proxy near the cave mouth (its opening is not terrain)
const BUSY := 1.8           # a frame slower than this × the median: the game is busy, wait
const DUTY := 1.0           # after a warm frame that overshot the median by x, wait x / median × DUTY frames
const MAX_WAIT := 240       # frames: the longest wait after one warm frame
const GRACE := 20           # frames to wait after a pause (a tool released, a threat gone, a menu closed)
const INPUT_REST_MS := 1000 # ms of rest after a key, button or touch (no stall right after the explorer acts)
const MIN_GAP_MS := 300     # wall-clock ms at least between two warm frames (a fast screen too: review B, I6)

static var mobile_override := -1   # tests: 1 a phone, 0 not, -1 ask the device
const START_DELAY_MS := 3000       # v4.5: no warm frame this soon after the loading screen (the explorer looks around)
static var start_delay_ms := START_DELAY_MS   # tests: 0 starts at once
const STILL_MS := 1500      # warm only once the explorer has stood still this long (no walk, no look; v4.6: a computer too)
const MOBILE_GAP_MS := 1000 # a phone: wall-clock ms at least between two warm frames

static func is_mobile() -> bool:
	if mobile_override >= 0:
		return mobile_override == 1
	return InputMode.is_mobile_device()

var world: Node = null
var queue: Array = []        # [{"e": entry, "state": String}] then {"warp": true} steps
var started_ms := 0
var warp_reached_ms := -1    # ms after the start when the warp's turn came (-1: not yet)
var done_ms := -1            # ms after the start when the queue ran out
var steps := 0               # proxies drawn
var waits := 0               # frames it waited for the game (paused or busy)
var paused_reason := ""      # why it waits now ("" = running)
var _proxy: Node = null
var _lights: Node3D = null
var _cooldown := 0
var _grace := 0
var _frames := PackedFloat32Array()   # recent frame times (ms) without a warm-up proxy
var _last_us := 0
var _warm_frame := false
var _warp: Array = []        # [viewport, warp, draws, rig, steps left, ctx, still building]
var _added: Array = []       # draws the world made since the last frame (_on_node_added)
var _hand_roots: Array = []  # what the explorer has at hand (setup's at_hand)
var _rest_until := 0
var _last_warm_ms := -100000
var last_kind := ""          # the last step (perf probe: frame times per kind): proxy, aside, warp_host,
var last_step_frame := -1    # warp_build, warp_list, warp_proxy, warp_done; and its process frame

signal finished

## The queue: every world draw's light states not drawn yet, in the order they are likely needed —
## what is at hand (under `at_hand`: the tools' effects, the explorer's own), then the other light
## states of what the first frame drew (`first`: sigs; the tool lights and the flashlight reach those
## first), then what this planet draws only on use, then (once a session) the warp scene — a machine
## the explorer may start any time — then the rest of the world, closest to `from` first.
## v4.7.1 P2/P3: `soon` ({sig: [light states]}) right after the first frame's other states: the view all
## round the landing spot — at high in every state left (turning round and scanning or shooting there puts
## its draws in the tool lights' states), at low in the states it is recorded in (what the loading screen
## left of it).
func setup(w: Node, entries: Array, from: Vector3, at_hand: Array = [], first: Dictionary = {}, soon: Dictionary = {}) -> void:
	world = w
	name = "WarmupIdle"
	_hand_roots = at_hand
	var todo := entries.filter(func(e): return not Warmup.is_done(e["sig"]))
	var rank := {}
	for e in todo:
		var r := Warmup.distance_of(e, from) + 100000.0
		if first.has(e["sig"]):
			r = 10000.0 + r - 100000.0
		for n in e["nodes"]:
			for root in at_hand:
				if is_instance_valid(root) and (n == root or (root as Node).is_ancestor_of(n)):
					r = 0.0
		rank[e["sig"]] = r
	todo.sort_custom(func(a, b): return rank[a["sig"]] < rank[b["sig"]])
	var rest: Array = []
	for e in todo:
		for st in Warmup.steps_left(e["sig"], e["cast"]):
			# a draw drawn over everything (no depth test) would show through the ground: it is drawn
			# in a small hidden viewport of this world instead (far above, out of the explorer's view)
			var item := {"e": e, "state": st, "aside": Warmup.shows_through(e), "hand": rank[e["sig"]] == 0.0}
			(queue if rank[e["sig"]] < 100000.0 or soon.get(e["sig"], []).has(st) else rest).append(item)
	# what this planet draws only once something happens (a hostile's spit), from the record
	var have := {}
	for e in entries:
		have[e["sig"]] = true
	for r in Warmup.recorded(str(GameState.quality)):
		if r.get("on_use", false) and r.get("planets", {}).has(str(w.get("planet_id"))) and not have.has(r["sig"]):
			var e := Warmup.entry_of(r)
			if not e.is_empty():
				for st in Warmup.steps_left(e["sig"], e["cast"]):
					queue.append({"e": e, "state": st})
	var ctx := "warp:" + str(GameState.quality)
	if not Warmup.is_drawn(ctx):
		queue.append({"warp": ctx})
	queue.append_array(rest)
	started_ms = Time.get_ticks_msec()
	_grace = 10   # the first frames on the planet are the explorer's (and give a frame-time median)
	_mobile = is_mobile()
	if _mobile:
		process_mode = Node.PROCESS_MODE_ALWAYS   # a dialogue stops the world, not this (v4.4 #5)
	_moved_ms = Time.get_ticks_msec()
	for l in Warmup.lights_under(w):   # the world's lights do not reach the proxies (review B, I2)
		Warmup.exclude_proxy_layer(l)

func _ready() -> void:
	get_tree().node_added.connect(_on_node_added)

func _exit_tree() -> void:
	if get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)

## A draw (or light) the world makes after the landing: its light no proxy; its draws join the queue a
## frame later (its mesh and material may be set just after it enters the tree) — no look-over of the
## whole world on a timer (review B, I4: one costs 8-30 ms).
func _on_node_added(n: Node) -> void:
	if world == null or not is_instance_valid(world) or n.has_meta("warmup_proxy") or not world.is_ancestor_of(n):
		return
	if n is OmniLight3D or n is SpotLight3D:
		Warmup.exclude_proxy_layer(n)
	elif n is GeometryInstance3D:
		_added.append(n)

func _take_added() -> void:
	var nodes := _added
	_added = []
	var queued := {}
	for item in queue:
		if item.has("e"):
			queued[item["e"]["sig"]] = true
	for n in nodes:
		if not is_instance_valid(n) or not n.is_inside_tree() or n.get_viewport() != world.get_viewport():
			continue
		for e in Warmup.draws(n, world.warm_context()):
			if queued.has(e["sig"]) or Warmup.is_done(e["sig"]):
				continue
			queued[e["sig"]] = true
			var steps_e: Array = Warmup.steps_left(e["sig"], e["cast"])
			steps_e.reverse()
			var hand := Warmup.under_any(e, _hand_roots)   # (something new the explorer carries)
			for st in steps_e:   # (near the explorer, made just now: first)
				queue.push_front({"e": e, "state": st, "aside": Warmup.shows_through(e), "hand": hand})

## Input (a key, a button, a touch, v4.4 review M5: a drag — scrolling the terminal, looking around)
## rests the warm-up a moment: no stall right after the explorer acts.
func _input(event: InputEvent) -> void:
	if (event is InputEventKey and event.pressed and not event.echo) or (event is InputEventMouseButton and event.pressed) \
			or (event is InputEventScreenTouch and event.pressed) or event is InputEventScreenDrag:
		_rest_until = Time.get_ticks_msec() + INPUT_REST_MS

func is_done() -> bool:
	return queue.is_empty() and _proxy == null and _warp.is_empty()

## Why it should wait now ("" = it may warm).
func _reason() -> String:
	if world == null or not is_instance_valid(world):
		return "no world"
	var menu: bool = world.get("ui_open") == true
	if world.get_viewport().disable_3d or (world.process_mode == Node.PROCESS_MODE_DISABLED and not (_mobile and menu)):
		return "loading"   # (a phone's story dialogue stops the world too: a menu moment, below)
	if world.is_queued_for_deletion() or SceneCover.of(get_tree()) != null:
		return "leaving"   # (v4.5: a scene change's cover is coming up — the warp, a cave)
	if menu and not _mobile:
		return "menu"   # the terminal, the pod menu (where the warp is chosen), the map
	if menu:
		if GameState.dead:
			return "down"
		var talk = Story.director.panel if Story.director != null else null
		if talk != null and is_instance_valid(talk) and not talk._typed():
			return "typing"   # (review M5) a warm frame would make the typed line jump
		return ""   # a phone: a still moment (_step keeps to what is at hand)
	if Time.get_ticks_msec() - _moved_ms < STILL_MS:
		return "moving"   # a warm frame would show as a stall in play (v4.6 P: a computer too)
	if GameState.dead:
		return "down"
	var t = world.get("tools")
	if t != null and is_instance_valid(t) and t.get("holding"):
		return "tool"
	for c in world.get("creatures"):
		if is_instance_valid(c) and c.has_method("threat_level") and c.threat_level() > 0:
			return "threat"
	return ""

var _mobile := false
var _moved_ms := 0            # when the explorer last walked or looked around
var _pose := Vector4.INF

## Notes when the explorer walks (the move pad, the keys, or moving at all) or looks around (a drag, the
## mouse, the arrow keys).
func _watch_motion() -> void:
	var p = world.get("player") if world != null and is_instance_valid(world) else null
	if p == null or not is_instance_valid(p):
		return
	var pose := Vector4(p.global_position.x, p.global_position.z, p.yaw, p.pitch)
	var moved: bool = p.input_move != Vector2.ZERO
	if _pose != Vector4.INF:   # walked (on the ground plane: not the landing's settling) or turned
		moved = moved or Vector2(pose.x - _pose.x, pose.y - _pose.y).length() > 0.02 \
			or absf(pose.z - _pose.z) > 0.001 or absf(pose.w - _pose.w) > 0.001
	if moved:
		_moved_ms = Time.get_ticks_msec()
	_pose = pose

var _menu_was := false

## A phone in a menu (v4.4 #5): the moment for what is at hand and the warp scene.
func _menu_moment() -> bool:
	return _mobile and world != null and is_instance_valid(world) and world.get("ui_open") == true

func _process(_dt: float) -> void:
	_watch_motion()
	if _mobile:
		var menu := _menu_moment()
		if menu != _menu_was:
			_menu_was = menu
			_grace = GRACE   # the menu slides in (or the play resumes) undisturbed
	var now := Time.get_ticks_usec()
	var frame_ms := (now - _last_us) / 1000.0 if _last_us > 0 else 0.0
	_last_us = now
	if _proxy != null:   # drawn in the frame that just ended
		_proxy.queue_free()
		_proxy = null
	if _lights != null:
		_lights.visible = false
	if _warm_frame:
		_warm_frame = false
		_last_warm_ms = Time.get_ticks_msec()   # the warm frame is drawn (and compiled): the gap starts now
		var base := _median()
		if base > 0.0:
			_cooldown = clampi(int(ceil(maxf(frame_ms - base, 0.0) / base * DUTY)), 1, MAX_WAIT)
	elif frame_ms > 0.0:
		_frames.append(frame_ms)
		if _frames.size() > 30:
			_frames.remove_at(0)
	if not _added.is_empty():
		_take_added()
	if is_done():
		if done_ms < 0:
			done_ms = Time.get_ticks_msec() - started_ms
			Warmup.stamp("idle_done")
			finished.emit()
		return   # (a draw the world makes later joins the queue: _on_node_added)
	paused_reason = _reason()
	if paused_reason != "":
		_grace = GRACE
		waits += 1
		return
	if _grace > 0:
		_grace -= 1
		return
	if _cooldown > 0:
		_cooldown -= 1
		return
	if _frames.size() < 5 or frame_ms > _median() * BUSY:
		waits += 1
		return   # no frame-time median yet, or the game is busy this frame (something else loads or compiles)
	var now_ms := Time.get_ticks_msec()
	if now_ms - started_ms < start_delay_ms:
		return   # v4.5: the first seconds after the loading screen are the explorer's (no compile in them)
	if now_ms < _rest_until or now_ms - _last_warm_ms < (MOBILE_GAP_MS if _mobile else MIN_GAP_MS):
		return   # the explorer just acted, or a warm frame was a moment ago
	if _step():
		_warm_frame = true
		last_step_frame = Engine.get_process_frames()
		Warmup.stamp("idle_step:" + last_kind)   # (perf trace: what each warm frame did)

## One warm-up step: the next proxy (or warp proxy) is drawn this frame. False when nothing could be
## placed now (the explorer looks at the sky).
func _step() -> bool:
	if not _warp.is_empty():
		_warp_step()
		return true
	var i := _next_index()
	if i < 0:
		return false
	var item: Dictionary = queue[i]
	if item.has("warp"):
		queue.remove_at(i)
		if warp_reached_ms < 0:
			warp_reached_ms = Time.get_ticks_msec() - started_ms
			Warmup.stamp("idle_warp")
		_warp_begin(item["warp"])
		last_kind = "warp_host"
		return not _warp.is_empty()
	var e: Dictionary = item["e"]
	if item.get("aside", false):
		queue.remove_at(i)
		_aside_step(e, item["state"])
		last_kind = "aside"
		return true
	var at = hidden_spot()
	if at == null:
		return false
	queue.remove_at(i)
	var p := Warmup.proxy(e)
	if p == null:
		return false
	world.add_child(p)
	p.global_transform = at
	if item["state"] == "shadow" and p is GeometryInstance3D:
		(p as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_light(at, "" if item["state"] == "shadow" else item["state"])
	if steps == 0:
		Warmup.stamp("idle_begin")
	Warmup.mark_drawn(e["sig"], item["state"])
	Warmup.keep_drawn(e["mat"])
	Warmup._trace(e, item["state"], "idle")
	Warmup.idle_proxies += 1
	steps += 1
	_proxy = p
	last_kind = "proxy"
	return true

## The queue index of the next step: its head; on a phone in a menu moment the first item at hand or the
## warp (deferred v4.4 #5: a world item at the head — a draw the world made after the landing goes to the
## front — no longer holds them up; the rest of the world still waits for play). Items warmed meanwhile
## (the title screen, another landing) leave the queue on the way. -1: nothing to do now.
func _next_index() -> int:
	var menu := _menu_moment()
	var i := 0
	while i < queue.size():
		var item: Dictionary = queue[i]
		if item.has("e") and Warmup.drawn_in(item["e"]["sig"], item["state"]):
			queue.remove_at(i)
			continue
		if item.has("warp") and not PlanetPacks.try_mount(PlanetPacks.SHIP):
			i += 1   # v4.8 P: the ship is not here yet: what comes after it goes first
			continue
		if not menu or item.has("warp") or item.get("hand", false):
			return i
		i += 1
	return -1

## Where a proxy goes now: under the ground along a view ray toward the lower screen, slanted toward
## the eye (null when no ray meets the ground near enough, or it would be at the cave mouth).
func hidden_spot():
	var cam: Camera3D = world.player.camera
	var hf = world.hf
	var eye := cam.global_position
	var b := cam.global_transform.basis
	for slope in RAYS:
		var dir: Vector3 = (b * Vector3(0, slope, -1)).normalized()
		var t := 1.0
		while t < REACH:
			var p := eye + dir * t
			if p.y < hf.height_at(p.x, p.z):
				var q := p + dir * DEPTH
				var cave: Vector3 = world.cave_position() if world.has_method("cave_position") else Vector3(INF, 0, INF)
				if q.y < hf.height_at(q.x, q.z) - UNDER and Vector2(q.x - cave.x, q.z - cave.z).length() > CLEAR_OF_CAVE:
					return Transform3D(b * Basis.from_euler(Warmup.PROXY_TILT), q)
				break
			t += 0.5
	return null

## The tiny warm lights next to the proxy, for its light state.
func _light(at: Transform3D, state: String) -> void:
	if state == "":
		return
	if _lights == null:
		_lights = Node3D.new()
		_lights.name = "WarmupIdleLights"
		_lights.set_meta("warmup_proxy", true)
		Warmup._light_rig(_lights, LIGHT_REACH)
		world.add_child(_lights)
	# the rig's spot looks down its -Z at the proxy from a little way back toward the eye
	var b: Basis = world.player.camera.global_transform.basis.orthonormalized()
	_lights.global_transform = Transform3D(b, at.origin + b.z * 0.3)
	Warmup.set_lights(_lights, state)
	_lights.visible = true

## A draw that shows through everything: drawn once in a small viewport that shares this world (its
## environment and sun) with the main view's 3D settings, its camera far above (out of the explorer's
## view and the sun's shadow range there).
var _aside: SubViewport = null

func _aside_step(e: Dictionary, state: String) -> void:
	if _aside == null:
		var main := world.get_viewport()
		_aside = SubViewport.new()
		_aside.name = "WarmupAside"
		_aside.size = Vector2i(64, 64)
		_aside.msaa_3d = main.msaa_3d
		_aside.scaling_3d_scale = main.scaling_3d_scale
		_aside.use_hdr_2d = main.use_hdr_2d
		_aside.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(_aside)
		var cam := Camera3D.new()
		cam.name = "Cam"
		cam.near = 0.05
		cam.far = 6.0
		_aside.add_child(cam)
		cam.global_position = world.player.global_position + Vector3(0, Warmup.STAGE_UP, 0)
		cam.current = true
		Warmup.lights_for(cam)
	var cam: Camera3D = _aside.get_node("Cam")
	var p := Warmup.proxy(e)
	if p != null:
		p.position = Vector3(0, 0, -1.2)
		p.rotation = Warmup.PROXY_TILT
		if state == "shadow" and p is GeometryInstance3D:
			(p as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		cam.add_child(p)
		_proxy = p
	Warmup.set_lights(cam.get_node("WarmupLights"), state)
	_aside.render_target_update_mode = SubViewport.UPDATE_ONCE
	Warmup.mark_drawn(e["sig"], state)
	Warmup.keep_drawn(e["mat"])
	Warmup._trace(e, state, "idle-aside")
	Warmup.idle_proxies += 1
	steps += 1

func _median() -> float:
	if _frames.is_empty():
		return 0.0
	var s := _frames.duplicate()
	s.sort()
	return s[s.size() / 2]

# ------------------------------------------------------------------ the warp scene
## The warp scene is built in its hidden viewport a part a step (the ship alone is a heavy frame), then
## its draws are drawn a proxy a step; each drawn material is kept as it is drawn (a warm-up cut short
## keeps what it marked drawn — review B, M2).
func _warp_begin(ctx: String) -> void:
	var host: Array = load("res://scripts/warp.gd").warm_host(self, ctx)
	if host.is_empty():
		return
	_warp = [host[0], host[1], [], host[3], [], ctx, true]

func _warp_step() -> void:
	var w = _warp[1]
	var rig: Node3D = _warp[3]
	for c in rig.get_children():
		if c.has_meta("warmup_proxy") and not (c is Light3D) and c.name != "WarmupLights":
			c.queue_free()
	if _warp[6]:   # still building (a part a step; then its draws are listed: a step of its own)
		last_kind = "warp_build"
		if w.warm_build_step():
			return
		last_kind = "warp_list"
		_warp[6] = false
		_warp[2] = Warmup.warp_draws(w, Warmup.draws(w, _warp[5]), GameState.quality == "low")
		var states := Warmup.states_of(Warmup.lights_under(w))   # (v4.5: its lights' kinds — omni lights only)
		for e in _warp[2]:
			for st in states:   # the warp's effects take base-pass light variants at both qualities (T7)
				if not Warmup.drawn_in(e["sig"], st):
					_warp[4].append([e, st])
		Warmup.retain(w, [])   # its sky and screen effects (drawn from the first step)
		return
	var vp: SubViewport = _warp[0]
	var todo: Array = _warp[4]
	if todo.is_empty():
		# phones let the ship's textures go after each warp (v4.1): its materials are not kept
		Warmup.retain(w, _warp[2])
		Warmup.mark_drawn(_warp[5])
		vp.queue_free()
		_warp = []
		Warmup.stamp("idle_warp_done")
		last_kind = "warp_done"
		return
	var next: Array = todo.pop_front()
	var e: Dictionary = next[0]
	Warmup.set_lights(rig.get_node("WarmupLights"), next[1])
	var p := Warmup.proxy(e)
	if p != null:
		p.position = Vector3(0, 0, -1.2)
		p.rotation = Warmup.PROXY_TILT
		rig.add_child(p)
	Warmup.mark_drawn(e["sig"], next[1])
	Warmup.keep_drawn(e["mat"])   # (the ship model's textured draws are not in the list on a phone)
	Warmup._trace(e, next[1], "idle-warp")
	last_kind = "warp_proxy"
	Warmup.idle_proxies += 1
	steps += 1
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE

## Tests: run every step now (no frames, no waiting).
func drain() -> void:
	var guard := 0
	while not is_done() and guard < 100000:
		guard += 1
		if _proxy != null:
			_proxy.free()
			_proxy = null
		if not _warp.is_empty():
			_warp_step()
			continue
		if queue.is_empty():
			break
		var item: Dictionary = queue[0]
		if item.has("warp"):
			queue.pop_front()
			_warp_begin(item["warp"])
			continue
		queue.pop_front()
		Warmup.mark_drawn(item["e"]["sig"], item["state"])
	if _proxy != null:
		_proxy.free()
		_proxy = null
