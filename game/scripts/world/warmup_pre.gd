class_name WarmupPre
extends Node3D
## v4.2 §8 (T7b): the title and intro screens warm the world's shaders while the explorer reads and
## chooses — the draws recorded from the real worlds (data/warm_draws.json: the tools' effects, the
## pod, the sky, terrain, water, plants, rocks, creatures, the city ...), each in its light states, and
## the warp scene. A planet's world has the same environment whatever the planet (sky with its radiance,
## fog, filmic tonemap, glow and the sun's shadows at high), so a planet's sky (SkyWeather) and the main
## viewport's own 3D, drawn behind the opaque screen, give the variants the world will ask for; they are
## kept for the session (Warmup.retain) and the landing draws none of them again.
##
## One proxy per frame, and after a frame that cost more than usual it waits in proportion (DUTY) and
## at least MIN_GAP_MS, and a second after any input (INPUT_REST_MS), so the screen keeps answering and
## moving (review B, I6). The chosen start planet's draws come first (the ones its first
## frame draws first of all), then the warp, then the other planets' draws, most shared first.

const DUTY := 1.5           # after a warm frame that overshot the median by x, wait x / median × DUTY frames
const MAX_WAIT := 120       # frames: the longest wait after one warm frame
const MIN_GAP_MS := 400     # wall-clock ms at least between two warm frames
const INPUT_REST_MS := 1000 # ms of rest after a key, a button, a touch or the pointer moving
## v4.6 P: when the screen lets the warm-up draw (`gate`). PACED: the title's rules above (a warm frame,
## then a wait in proportion, a rest after input). NONE: not now (the intro's stills move: a compile
## would show as a stall in the zoom and the captions). BURST: every frame, a batch of up to CUT_BATCH
## proxies of one light state (the intro held black between two stills: nothing on screen moves).
## QUICK (v4.8.1): the first screen of a player who comes back: PACED without the wait in proportion and with
## a short gap (QUICK_GAP_MS). Nothing on it moves that a warm frame could stall, and whatever is not drawn
## when `이어하기` is pressed, seconds later, the loading screen draws while the player waits.
enum { PACED, NONE, BURST, QUICK }
const QUICK_GAP_MS := 60
## 16 a batch, as the loading screen draws them (planet_world.WARM_PER_FRAME): a software renderer (no
## GPU, as measured) draws one batch per held cut, and the title rests after the intro's cuts, so the
## landing is left no more to warm than before v4.6.
const CUT_BATCH := 16
## v4.6 review: a held cut's batch is sized from the last batch's frame, to about CUT_FRAME_MS a frame
## (a frame of 16 compiles took seconds on a slow renderer: the screen black, a skip unanswered
## meanwhile), the first one of a session CUT_FIRST. CUT_HOLD_MS is checked between frames, so a held
## cut lasts about CUT_HOLD_MS + CUT_FRAME_MS at most (after the first). Measured (docs/perf/v4.6-first-run.md):
## a small first batch or 0.3 s frames left the landing more to warm than before v4.6 (a longer loading
## screen, more compiles in play); a full first batch and frames of about 2 s kept both under.
const CUT_FIRST := CUT_BATCH
const CUT_FRAME_MS := 2000.0
const CUT_HOLD_MS := 1500      # the longest a cut is held (the intro checks it between frames)
## v4.7 P: at low quality (a phone's default) a cut is held 2 s. On a phone's software GL a cut's first
## batch frame takes about as long as a 1.5 s hold, so a cut draws two batch frames or one; with the hold on
## the dimmed still those frames came out a little longer (1.5–1.7 s against 1.3–1.45 s) and most runs drew
## one: the intro warmed fewer programs and the first landing's loading screen grew. Held 2 s it warmed as
## many as v4.6 at its best (docs/perf/v4.7-first-run.md).
const CUT_HOLD_LOW_MS := 2000
## The held cuts' settings in this session: the constants, or a web build's ?cut_hold / cut_frame /
## cut_first (perf: tools/perf_first_run.mjs QUERY=..., several settings from one build; cut_hold sets both holds)
static var hold_ms := CUT_HOLD_MS
static var hold_low_ms := CUT_HOLD_LOW_MS
static var frame_target_ms := CUT_FRAME_MS
static var first_batch := CUT_FIRST
var gate: Callable          # -> PACED / NONE / BURST / QUICK (unset: PACED)

var planet := ""            # the start planet the queue was built for
var quality := ""
var queue: Array = []       # [{"r": recipe, "state": String}] then {"warp": ctx}
var steps := 0
var started_ms := 0
var done_ms := -1
var warp_reached_ms := -1
var planet_of: Callable     # the screen's chosen start planet now (title: selected_planet)
## v4.7.1 P6: whether the stage is set up — the planet's sky and sun, the camera, the queue — in the frame
## the warm-up starts in, drawing the sky there (a frame of its own before the first proxy). False: not
## until the gate first lets it warm, nothing drawn before. The title after the intro rests (title.gd
## rests_on_intro): its first frame — the intro→title transition, outside the covers — drew the stage's
## sky for nothing and built a queue it never drew (measured on a first run: 1.1 → 0.57 s on a computer).
var stage_now := true
var _sky: Node3D = null
var _cam: Camera3D = null
var _rig: Node3D = null
var _proxy: Node = null
var _warp: Array = []       # [viewport, warp, draws, rig, steps left, ctx, still building]
var _frames := PackedFloat32Array()
var _last_us := 0
var _warm_frame := false
var _batch_next := first_batch   # the size of the next held cut's batch
var _batch_last := 0           # proxies the last held cut's frame drew (0: none waiting to be timed)
var _cooldown := 0
var _quick := false
var _rest_until := 0
var _last_warm_ms := -100000
var _warp_waits := ""       # v4.8 P: the warp's ctx, its turn passed before the ship's pack was here
var _entries := {}          # sig -> rebuilt entry (its material is kept: Warmup.retain)

signal finished

func _ready() -> void:
	name = "WarmupPre"
	set_meta("warmup_proxy", true)
	started_ms = Time.get_ticks_msec()
	if stage_now:
		_begin()
	else:
		get_viewport().disable_3d = true

func _exit_tree() -> void:
	# the screen is left (or the warm-up is done): the next scene sets its own 3D
	get_viewport().disable_3d = false
	get_viewport().scaling_3d_scale = 1.0
	# the kept materials (they hold their shaders for the session) let the big textures go: a small one
	# in each slot keeps the shader key (a slot set or not) the same
	for sig in _entries:
		var m = _entries[sig].get("mat")
		if m is BaseMaterial3D:
			for p in Warmup._key_props.get((m as Material).get_class(), []):
				if m.get(p) is Texture2D:
					m.set(p, Warmup.placeholder_texture())

## Any input (the explorer chooses, reads, points) rests the warm-up a moment.
func _input(event: InputEvent) -> void:
	if (event is InputEventKey and event.pressed) or (event is InputEventMouseButton and event.pressed) \
			or event is InputEventMouseMotion or event is InputEventScreenTouch or event is InputEventScreenDrag:
		_rest_until = Time.get_ticks_msec() + INPUT_REST_MS

func _chosen() -> String:
	var p: String = planet_of.call() if planet_of.is_valid() else String(GameState.current_planet)
	return p if load("res://data/planets.gd").ALL.has(p) else "novaterra"

## The stage: the chosen planet's sky and sun at this quality, a camera far from anything, the lights.
func _begin() -> void:
	planet = _chosen()
	quality = GameState.quality
	for c in get_children():
		c.queue_free()
	_proxy = null
	_warp = []   # (a warp warm-up under way goes with its viewport; its steps left come back in the queue)
	RenderBudget.apply_base(get_viewport(), quality)   # as the world sets it (the variants follow MSAA)
	get_viewport().disable_3d = not stage_now   # (set up later: the next proxy draws the sky with it)
	_sky = SkyWeather.new()
	_sky.name = "Sky"
	add_child(_sky)
	_sky.setup(load("res://data/regions.gd").planet_view(planet, "main"), quality)
	_sky.set_process(false)
	_sky.particles.visible = false
	_cam = Camera3D.new()
	_cam.near = 0.05
	_cam.far = 6.0
	add_child(_cam)
	_cam.current = true
	_rig = Node3D.new()
	_rig.name = "Rig"
	_cam.add_child(_rig)
	Warmup.lights_for(_rig)
	queue = build_queue(planet, quality)
	_warp_waits = ""
	done_ms = -1
	set_process(true)
	if planet_of.is_valid():
		PlanetPacks.look_ahead(planet)   # v4.8 P: the planet chosen on the title is fetched before the others

## What to warm for this start planet and quality, in order (each recipe once per light state not
## drawn yet): what the first frame at the planet's landing spot draws (in the light states it draws
## them in), the rest of the planet's draws unlit (closest to the landing spot first), what is at hand
## in every state, the rest of the planet's light states, the warp scene, then the other planets' draws
## (the most shared first). v4.6 P: the planet unlit before what is at hand — the landing's loading
## screen warms what is at hand in any case (v4.5), while a draw that comes into view as the explorer
## walks compiled in place in the first minute of play (measured on a first run). v4.7 P: at high
## quality, what the view all round the landing spot draws (recorded "around") right after the first
## frame's draws — turning round in the first minute compiled it in place (a 5 s frame on a first visit,
## 8.7 s on a second); the intro's held cuts warm it, and the landing's loading screen draws what is left
## of it only when they did not run (PlanetWorld.warms_around). At low quality the order stays: measured
## on a phone, the view all round put first pushed what is at hand out of the intro's cuts and into a
## longer loading screen, and a first visit compiled nothing turning round.
const AROUND_EARLY := ["high"]
## v4.8: the unshaded shaders of a first frame (a third of a lit one's time to compile, less in a batch):
## last of its draws. A title warms about five on a phone's second visit before Start is pressed.
const PLAIN := ["res://shaders/contact_shadow.gdshader", "res://shaders/crowd_jobs.gdshader", "res://shaders/horizon.gdshader",
	"res://shaders/rim.gdshader", "res://shaders/godray.gdshader"]
static func build_queue(start: String, q: String) -> Array:
	var rec: Array = Warmup.recorded(q)
	var mine := []
	var other := []
	for r in rec:
		(mine if r.get("planets", {}).has(start) else other).append(r)
	mine.sort_custom(func(a, b): return float(a["planets"][start]) < float(b["planets"][start]))
	other.sort_custom(func(a, b): return a.get("planets", {}).size() > b.get("planets", {}).size())
	var out := []
	var queued := {}
	var add := func(r: Dictionary, st: String) -> void:
		# a draw's sun-shadow pass on a frame of its own before its first state (Warmup.steps_left)
		if not queued.has(r["sig"] + "#shadow") and Warmup.steps_left(r["sig"], int(r.get("cast", 1))).has("shadow"):
			out.append({"r": r, "state": "shadow"})
			queued[r["sig"] + "#shadow"] = true
		out.append({"r": r, "state": st})
		queued[r["sig"] + "#" + st] = true
	var again := []   # the first frame's draws first: each lit shader once, their other draws and light states,
	var plain := []   # then the unshaded ones
	var shaders := {}
	for r in mine:
		for st in r.get("first", {}).get(start, []):
			if Warmup.drawn_in(r["sig"], st):
				continue
			var key: String = r.get("shader", r["sig"])
			if PLAIN.has(key):
				plain.append([r, st])
			elif shaders.has(key):
				again.append([r, st])
			else:
				shaders[key] = true
				add.call(r, st)
	for it in again + plain:
		add.call(it[0], it[1])
	# v4.8.1: the very first landing at Nova Terra looks at the town (planet_world), which the record, made by
	# somebody who has been there, has all round them
	var town: bool = start == "novaterra" and not GameState.visited.has(start)
	for r in mine:   # v4.7 P: then the view all round the landing spot (high: AROUND_EARLY)
		if town or AROUND_EARLY.has(q) and float(r["planets"][start]) > 0.0:
			for st in r.get("around", {}).get(start, []):
				if not queued.has(r["sig"] + "#" + st) and not Warmup.drawn_in(r["sig"], st):
					add.call(r, st)
	var states := Warmup.states_for(q)
	for r in mine:   # the rest of the planet in its plainest light, closest first (v4.6 P: what comes into view first)
		if float(r["planets"][start]) > 0.0 and not queued.has(r["sig"] + "#" + states[0]) and not Warmup.drawn_in(r["sig"], states[0]):
			add.call(r, states[0])
	for r in mine:   # what is at hand (the tools' effects, the explorer's own: recorded at 0 m) in every state
		if float(r["planets"][start]) <= 0.0:
			for st in states:
				if not queued.has(r["sig"] + "#" + st) and not Warmup.drawn_in(r["sig"], st):
					add.call(r, st)
	for r in mine:   # the first frame's draws in the other light states (the tool lights reach them first)
		if r.get("first", {}).has(start):
			for st in states:
				if not queued.has(r["sig"] + "#" + st) and not Warmup.drawn_in(r["sig"], st):
					add.call(r, st)
	for st in states:   # then every draw of the planet, unlit first
		for r in mine:
			if not queued.has(r["sig"] + "#" + st) and not Warmup.drawn_in(r["sig"], st):
				add.call(r, st)
	var ctx := "warp:" + q
	if not Warmup.is_drawn(ctx):
		out.append({"warp": ctx})
	for r in other:
		for st in Warmup.states_left(r["sig"]):
			add.call(r, st)
	return out

## The queue for a new start planet, keeping the stage and what is drawn (v4.3, #12: it only followed a
## change within the first four steps). A warp warm-up under way goes on.
func _retarget() -> void:
	planet = _chosen()
	PlanetPacks.look_ahead(planet)
	queue = build_queue(planet, quality)
	_warp_waits = ""
	if not _warp.is_empty():
		queue = queue.filter(func(it): return not it.has("warp"))
	if done_ms >= 0 and not is_done():
		done_ms = -1
		set_process(true)

func is_done() -> bool:
	return queue.is_empty() and _proxy == null and _warp.is_empty()

func _process(_dt: float) -> void:
	var now := Time.get_ticks_usec()
	var frame_ms := (now - _last_us) / 1000.0 if _last_us > 0 else 0.0
	_last_us = now
	if _proxy != null:   # drawn in the frame that just ended
		_proxy.queue_free()
		_proxy = null
	if _cam == null:   # not set up yet (stage_now false): once the gate first lets it warm
		if (gate.call() if gate.is_valid() else PACED) != NONE and SceneCover.of(get_tree()) == null:
			_begin()
		return
	if GameState.quality != quality or (planet_of.is_valid() and _chosen() != planet and steps < 4):
		_begin()   # another quality (or, before much is done, another start planet): its own variants
		return
	if planet_of.is_valid() and _chosen() != planet:
		_retarget()   # another start planet later on: its draws next (the stage stays: the same variants)
	if _warm_frame:
		_warm_frame = false
		if _batch_last > 0:   # the batch frame just drawn (and compiled): the next batch from its time
			_batch_next = next_batch(_batch_last, frame_ms)
			_batch_last = 0
		_last_warm_ms = Time.get_ticks_msec()   # the warm frame is drawn (and compiled): the gap starts now
		var base := _median()
		_cooldown = wait_after(frame_ms, base, _quick)
	elif frame_ms > 0.0:
		_frames.append(frame_ms)
		if _frames.size() > 30:
			_frames.remove_at(0)
	if _warp_waits != "" and PlanetPacks.glance(PlanetPacks.SHIP):
		queue.push_front({"warp": _warp_waits})
		_warp_waits = ""
	if is_done():
		if done_ms < 0:
			done_ms = Time.get_ticks_msec() - started_ms
			Warmup.stamp("pre_done")
			finished.emit()
		_cam.current = _warp_waits != ""
		get_viewport().disable_3d = true   # nothing left to draw behind the screen
		set_process(_warp_waits != "")
		return
	# 3D is drawn behind the screen only in the frames that warm something (the sky is not drawn for
	# nothing in the frames between: the screen stays light)
	get_viewport().disable_3d = true
	if SceneCover.of(get_tree()) != null:
		return   # v4.5: the game is starting (its cover is coming up): no warm frame now
	var mode: int = gate.call() if gate.is_valid() else PACED
	_quick = hurries(mode)
	if mode == NONE:
		return
	if mode == BURST:   # v4.6 P: nothing on screen moves: a batch now, and again next frame
		var at := Warmup.pre_proxies
		if _burst(_batch_next):
			_batch_last = Warmup.pre_proxies - at
			_warm_frame = true
			get_viewport().disable_3d = _proxy == null
			Warmup.stamp("pre_step:batch")
		return
	if _cooldown > 0:
		_cooldown -= 1
		return
	if _frames.size() < 5:
		return   # the screen's own frame time first: the wait after a warm frame is measured against it
	var now_ms := Time.get_ticks_msec()
	if now_ms < _rest_until or now_ms - _last_warm_ms < (QUICK_GAP_MS if _quick else MIN_GAP_MS):
		return   # the explorer just acted, or a warm frame was a moment ago
	if _step():
		_warm_frame = true
		get_viewport().disable_3d = _proxy == null   # (a warp step draws in its own viewport)
		Warmup.stamp("pre_step:" + ("proxy" if _proxy != null else "warp"))   # (perf trace)

## QUICK is for what `이어하기` waits for, the draws of the planet it lands on; the others take the usual rests.
func hurries(mode: int) -> bool:
	return mode == QUICK and not queue.is_empty() and queue[0].has("r") and (queue[0]["r"]["planets"] as Dictionary).has(planet)

## The frames to wait after a warm frame of `frame_ms`, where a frame of this screen takes `base`.
static func wait_after(frame_ms: float, base: float, quick: bool) -> int:
	return 2 if quick else clampi(int(ceil(maxf(frame_ms - base, 0.0) / maxf(base, 1.0) * DUTY)), 2, MAX_WAIT)

## How long a cut is held at this quality (ms).
static func hold_for(quality: String) -> int:
	return hold_low_ms if quality == "low" else hold_ms

## The size of the next held cut's batch, after a batch of `last` proxies drew in a frame of `frame_ms`
## (none yet: CUT_FIRST): as many as fit in CUT_FRAME_MS at that pace, 1..CUT_BATCH.
static func next_batch(last: int, frame_ms: float) -> int:
	if last <= 0:
		return first_batch
	var per := maxf(frame_ms / float(last), 0.001)
	return clampi(int(floor(frame_target_ms / per)), 1, CUT_BATCH)

## A held cut's frame: the warp scene's next step when one is under way, else a batch of up to `most`.
func _burst(most: int) -> bool:
	if not _warp.is_empty():
		_warp_step()
		return true
	return _batch_step(most)

func _step(batch: int = 1) -> bool:
	if not _warp.is_empty():
		_warp_step()
		return true
	if batch > 1:
		return _batch_step(batch)
	while not queue.is_empty():
		var item: Dictionary = queue.pop_front()
		if item.has("warp"):
			if warp_reached_ms < 0:
				warp_reached_ms = Time.get_ticks_msec() - started_ms
			_warp_begin(item["warp"])   # (its host: a step of its own)
			if not _warp.is_empty():
				return true
			continue
		var r: Dictionary = item["r"]
		if Warmup.drawn_in(r["sig"], item["state"]):
			continue
		if not _entries.has(r["sig"]):
			_entries[r["sig"]] = Warmup.entry_of(r)
		var e: Dictionary = _entries[r["sig"]]
		if e.is_empty():
			continue
		var p := Warmup.proxy(e)
		if p == null:
			continue
		p.position = Vector3(0, 0, -1.2)
		p.rotation = Warmup.PROXY_TILT
		if item["state"] == "shadow" and p is GeometryInstance3D:
			(p as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		_rig.add_child(p)
		Warmup.set_lights(_rig.get_node("WarmupLights"), item["state"])
		Warmup.mark_drawn(e["sig"], item["state"])
		Warmup.keep_drawn(e["mat"])
		Warmup._trace(e, item["state"], "pre")
		Warmup.pre_proxies += 1
		steps += 1
		_proxy = p
		return true
	return false

## v4.6 P: up to `most` proxies in one frame, all in the light state of the first item waiting, side by
## side in front of the camera (Warmup._grid, as the loading screen draws them). The queue's head
## alternates states (a draw's first-frame states one after another), so the batch takes the items in
## that state from further down too, up to the warp scene; the others keep their places. A caster's
## shadow pass is drawn with its unlit draw (the shadow pass had a frame of its own only so that no one
## paced frame compiled both). The warp scene, when its turn comes, is a step of its own.
func _batch_step(most: int) -> bool:
	var todo := []
	var have := {}
	var state = null
	var i := 0
	while i < queue.size() and todo.size() < most:
		var item: Dictionary = queue[i]
		if item.has("warp"):
			if not todo.is_empty() or i > 0:
				break
			queue.remove_at(0)
			if warp_reached_ms < 0:
				warp_reached_ms = Time.get_ticks_msec() - started_ms
			_warp_begin(item["warp"])
			if not _warp.is_empty():
				return true
			continue
		var r: Dictionary = item["r"]
		var st: String = "" if item["state"] == "shadow" else item["state"]
		if Warmup.drawn_in(r["sig"], item["state"]) or (st == state and have.has(r["sig"])):
			queue.remove_at(i)
			continue
		if state != null and st != state:
			i += 1
			continue
		queue.remove_at(i)
		if not _entries.has(r["sig"]):
			_entries[r["sig"]] = Warmup.entry_of(r)
		var e: Dictionary = _entries[r["sig"]]
		if e.is_empty():
			continue
		state = st
		have[r["sig"]] = true
		todo.append(e)
	if todo.is_empty():
		return false
	var group := Node3D.new()
	group.name = "Batch"
	_rig.add_child(group)
	Warmup.set_lights(_rig.get_node("WarmupLights"), state)
	Warmup._grid(group, todo, state, "pre-cut")
	Warmup.pre_proxies += Warmup.last_proxies
	Warmup.cut_proxies += Warmup.last_proxies
	steps += Warmup.last_proxies
	_proxy = group
	return true

func _median() -> float:
	if _frames.is_empty():
		return 0.0
	var s := _frames.duplicate()
	s.sort()
	return s[s.size() / 2]

# ------------------------------------------------------------------ the warp scene
## Built in its hidden viewport a part a step, then a proxy a step; each drawn material kept as it is
## drawn (a warm-up cut short keeps what it marked drawn).
func _warp_begin(ctx: String) -> void:
	var host: Array = load("res://scripts/warp.gd").warm_host(self, ctx)
	if host.is_empty():
		if not Warmup.is_drawn(ctx):
			_warp_waits = ctx   # (nothing holds a cut or the title for it: is_done() leaves it out)
		return
	_warp = [host[0], host[1], [], host[3], [], ctx, true]

func _warp_step() -> void:
	var w = _warp[1]
	var rig: Node3D = _warp[3]
	for c in rig.get_children():
		if c.name != "WarmupLights":
			c.queue_free()
	if _warp[6]:   # still building (a part a step; then its draws are listed: a step of its own)
		if w.warm_build_step():
			return
		_warp[6] = false
		_warp[2] = Warmup.warp_draws(w, Warmup.draws(w, _warp[5]), _warp[5] == "warp:low")
		var states := Warmup.states_of(Warmup.lights_under(w))   # (v4.5: its lights' kinds — omni lights only)
		for e in _warp[2]:
			for st in states:   # the warp's effects take base-pass light variants at both qualities (T7)
				if not Warmup.drawn_in(e["sig"], st):
					_warp[4].append([e, st])
		Warmup.retain(w, [])   # its sky and screen effects
		return
	var vp: SubViewport = _warp[0]
	var todo: Array = _warp[4]
	if todo.is_empty():
		Warmup.retain(w, _warp[2])
		Warmup.mark_drawn(_warp[5])
		vp.queue_free()
		_warp = []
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
	Warmup._trace(e, next[1], "pre-warp")
	Warmup.pre_proxies += 1
	steps += 1
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE

## Tests: every step now, no frames.
func drain() -> void:
	var guard := 0
	while not is_done() and guard < 100000:
		guard += 1
		if _proxy != null:
			_proxy.free()
			_proxy = null
		if not _step():
			break
	if _proxy != null:
		_proxy.free()
		_proxy = null
