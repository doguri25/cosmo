extends Node
## Entry point: loads the save, reads debug/URL parameters, then shows the intro
## (first run), the title, or jumps straight to a planet.
## Web: index.html?planet=pyro&skip_intro=1&cave=1&quality=low&role=explorer&terminal=academy&seed=42&time=night&pose=0,40,180,-4&hud=0&perf=laser
## Desktop: godot --path game -- planet=pyro cave=1

const Planets = preload("res://data/planets.gd")

func _ready() -> void:
	Controls.ensure_actions()
	UIStyle.fit_fingers(get_viewport(), InputMode.is_mobile_device())   # v4.4: finger-sized buttons on phones
	WebHooks.watch_page(get_tree())   # v4.4: a hidden page is a focus loss (the save, the touch controls)
	WebHooks.restore_saves()          # v4.4 review: a save made as the page hid, kept in localStorage
	GameState.load_latest()   # spec v4 §9: the slot (story / free) played last
	take_quality()
	var args := read_args()
	apply_args(args)
	call_deferred("_route", args)

## The graphics of this visit: the setting's ("auto": the device's), whatever the save said or could not say.
static func take_quality() -> void:
	GameState.quality = GameState.quality_for(GameState.quality_mode)

## The first run's graphics quality: low on phones and tablets (InputMode: on the web, as the shell
## decides it), high elsewhere.
static func default_quality() -> String:
	return "low" if InputMode.is_mobile_device() else "high"

## Applies URL/command-line options, ignoring unknown values.
static func apply_args(args: Dictionary) -> void:
	const Roles = preload("res://data/roles.gd")
	if args.has("quality") and args["quality"] in ["high", "low"]:
		GameState.quality = args["quality"]
	if args.has("role") and Roles.ALL.has(args["role"]):
		GameState.role_id = args["role"]
	if args.has("seed") and String(args["seed"]).is_valid_int():
		GameState.run_seed = int(args["seed"])
	if args.has("time") and TimeOfDay.SLOTS.has(args["time"]):
		GameState.forced_time = args["time"]
	if args.get("skip_intro", "") == "1":
		GameState.intro_seen = true
	# v4.8 perf: the 3D scale held (tools that compare frames of two builds pixel for pixel)
	if String(args.get("scale", "")).is_valid_float():
		RenderBudget.pinned = clampf(float(args["scale"]), 0.0, 1.0)
	# v4.6 perf: the intro's held cuts (tools/perf_first_run.mjs QUERY=...); bad values are ignored
	if String(args.get("cut_hold", "")).is_valid_int() and int(args["cut_hold"]) >= 0:
		WarmupPre.hold_ms = int(args["cut_hold"])
		WarmupPre.hold_low_ms = int(args["cut_hold"])
	if String(args.get("cut_frame", "")).is_valid_float() and float(args["cut_frame"]) > 0.0:
		WarmupPre.frame_target_ms = float(args["cut_frame"])
	if String(args.get("cut_first", "")).is_valid_int() and int(args["cut_first"]) >= 1:
		WarmupPre.first_batch = mini(int(args["cut_first"]), WarmupPre.CUT_BATCH)

## terminal=<tab> opens that terminal tab once the planet has loaded (web smoke test).
## Unknown tabs are ignored.
static func terminal_tab(args: Dictionary) -> String:
	const Terminal = preload("res://scripts/ui/terminal.gd")
	var want: String = args.get("terminal", "")
	for row in Terminal.TABS:
		if row[0] == want:
			return want
	return ""

## "x,z,yaw,pitch" (debug ?pose=) -> Vector4, or Vector4.ZERO when it is not four numbers.
static func parse_pose(s: String) -> Vector4:
	var p := s.split(",")
	if p.size() != 4:
		return Vector4.ZERO
	for v in p:
		if not v.is_valid_float():
			return Vector4.ZERO
	return Vector4(float(p[0]), float(p[1]), float(p[2]), float(p[3]))

func _route(args: Dictionary) -> void:
	var t := get_tree()
	if parse_pose(args.get("pose", "")) != Vector4.ZERO:
		t.set_meta("spawn_pose", parse_pose(args["pose"]))
	if terminal_tab(args) != "":
		t.set_meta("open_terminal", terminal_tab(args))
	if args.get("hud", "") == "0":   # README / release screenshots of the web build
		t.set_meta("hide_hud", true)
	if args.get("perf", "") in PerfDrive.ACTIONS:   # v4.2 §8: first-use frame times (tools/perf_web.mjs)
		t.set_meta("perf_action", args["perf"])
	if args.get("prewarm", "") == "0":   # perf: the title / intro without their shader warm-up (T7b)
		t.set_meta("no_prewarm", true)
	if args.get("warm_trace", "") == "1":   # v4.6 P perf: each warm-up step to the console (tools/perf_first_run.mjs TRACE=1)
		Warmup.trace = true
	var planet: String = args.get("planet", "")
	# v4.8 P: the data of the planet this visit will most likely land on first comes before the rest
	PlanetPacks.begin(planet if Planets.ALL.has(planet) else GameState.current_planet)
	if Planets.ALL.has(planet) and String(args.get("title_dwell", "")).is_valid_int():
		# v4.2 §8 (T7b) perf: the title screen for that many ms (its shader warm-up runs), then the planet
		t.set_meta("title_autostart", {"planet": planet, "dwell_ms": int(args["title_dwell"])})
		t.change_scene_to_file("res://scenes/title.tscn")
	elif Planets.ALL.has(planet):
		GameState.current_planet = planet
		if args.get("cave", "") == "1" and planet != "novaterra":
			t.set_meta("cave_planet", planet)
			_start(PackGate.CAVE)
		else:
			t.set_meta("next_planet", planet)
			var region: String = args.get("region", "main")   # debug ?region=<id> (v4 §7)
			t.set_meta("next_region", region if load("res://data/regions.gd").has_region(planet, region) else "main")
			_start(PackGate.WORLD)
	elif args.get("title", "") == "1" or GameState.intro_seen:
		t.change_scene_to_file("res://scenes/title.tscn")
	else:
		t.change_scene_to_file("res://scenes/intro.tscn")

## Straight into a planet: behind the cover when its data is not here yet.
func _start(path: String) -> void:
	if not PackGate.hold(get_tree(), path):
		get_tree().change_scene_to_file(path)

static func read_args() -> Dictionary:
	var out := {}
	var parts: PackedStringArray = []
	if OS.has_feature("web"):
		var q = JavaScriptBridge.eval("window.location.search", true)
		if typeof(q) == TYPE_STRING and q.length() > 1:
			parts = q.substr(1).split("&")
	else:
		parts = OS.get_cmdline_user_args()
	for p in parts:
		var kv := p.split("=")
		if kv.size() == 2:
			out[kv[0].trim_prefix("--")] = kv[1]
	return out
