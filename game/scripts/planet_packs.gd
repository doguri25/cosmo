class_name PlanetPacks
extends RefCounted
## v4.8 P: the game's data in parts. On the web a build is a small core pack, which the title, the intro
## and every menu run on, and add-on packs: a planet's maps and ambience, its creatures, its sector's
## sky, the city, the warp scene's ship. Before a scene that needs some of them starts, they are fetched
## by the page (web/src/addons.ts, window.__exolens_packs) and mounted here. Which file is in which pack
## is worked out from the game's data at build time (tools/pack_rules.gd).
##
## Everything here answers at once where there are no parts — the editor, a desktop run, the headless
## tests, a web build of one pack: split() is false, every planet is ready.
##
##   ready_for(id)   all the packs of a planet (or SHIP) are mounted
##   ensure(id)      fetch and mount what is missing; false when that failed (call it again to retry)
##   progress(id)    bytes received / to receive, for the ones not mounted yet
##   want(ids)       planets to fetch ahead, in this order, when nothing else is being fetched
##
## A mounted pack stays for the session (the engine cannot let one go), so only planets the explorer
## lands on are mounted; what is fetched ahead waits on the device, not in memory.
## Why a gate and not a fallback: much of the game asks ResourceLoader.exists() and shows less when a
## file is missing, so a planet started without a part would run without its animals and say nothing.

const SHIP := "ship"         # the warp scene's packs, asked for like a planet's
const GLANCE_MS := 1000      # glance()

static var bridge: Object = null      # tests: stands in for the page (Page's methods)
static var _page_cache: Object = null
static var _looked := false
static var _mounted := {}             # pack -> true
static var _broken := {}              # pack -> why it could not be mounted
static var _glanced := {}             # planet or SHIP -> when the page was last asked by glance()

## The page's side, one call each (JavaScript objects and strings stay in here).
class Page extends RefCounted:
	var _js: JavaScriptObject
	var _need := {}

	func _init(js: JavaScriptObject) -> void:
		_js = js
		var m = JSON.parse_string(str(JavaScriptBridge.eval("JSON.stringify(window.__exolens_packs.manifest)", true)))
		if m is Dictionary:
			_need = m.get("planets", {})
			_need[SHIP] = m.get("ship", [])

	func packs_of(id: String) -> Array:
		return _need.get(id, [])

	func request(packs: Array) -> void:
		_js.request(",".join(packs))

	func want(packs: Array) -> void:
		_js.want(",".join(packs))

	func start(planet: String) -> void:
		_js.start(planet)

	## {ready, stored, loaded, total, error, online} of these packs together (addons.ts status).
	func status(packs: Array) -> Dictionary:
		var d = JSON.parse_string(str(_js.status(",".join(packs))))
		return d if d is Dictionary else {}

	func mount(pack: String) -> bool:
		# (files that are there already stay: an add-on replaces nothing)
		if not ProjectSettings.load_resource_pack(str(_js.path(pack)), false):
			return false
		_js.mounted(pack)
		return true

	func unmountable(pack: String) -> void:
		DirAccess.remove_absolute(str(_js.path(pack)))
		_js.unmountable(pack)

	func note(planet: String) -> void:
		_js.note(planet)

	## Deletes packs that arrived and are not among these, mounted or not needed now.
	func let_go(keep: Array) -> void:
		for n in str(_js.spare(",".join(keep))).split(",", false):
			DirAccess.remove_absolute(str(_js.path(n)))

	func gate(state: String) -> void:
		_js.gate = state

static func _page() -> Object:
	if bridge != null:
		return bridge
	if not _looked:
		_looked = true
		if OS.has_feature("web"):
			var js := JavaScriptBridge.get_interface("__exolens_packs")
			if js != null:
				_page_cache = Page.new(js)
	return _page_cache

## The build ships in parts and this is a page that serves them.
static func split() -> bool:
	return _page() != null

## The packs a planet (or SHIP) still needs mounted.
static func missing(id: String) -> Array:
	var p := _page()
	return [] if p == null else Array(p.packs_of(id)).filter(func(n): return not _mounted.has(n))

static func ready_for(id: String) -> bool:
	return missing(id).is_empty()

## Starts fetching what is missing (again after a failure); the caller looks at try_mount().
static func request(id: String) -> void:
	var need := missing(id)
	if not need.is_empty():
		for n in need:
			_broken.erase(n)
		_page().request(need)

## Mounts what is missing if all of it has arrived; true when the planet is ready.
static func try_mount(id: String) -> bool:
	var need := missing(id)
	if need.is_empty():
		return true
	if not bool(_page().status(need).get("ready", false)):
		return false
	for n in need:
		if _broken.has(n):
			return false
		if not _page().mount(n):
			_broken[n] = "mount"
			_page().unmountable(n)   # (a retry fetches it anew)
			push_warning("pack %s could not be mounted" % n)
			return false
		_mounted[n] = true
	return true

## try_mount() for those who wait in every frame, for minutes perhaps (the warm-ups for the ship, which the
## data saver leaves to the first warp): the page is asked once a second.
static func glance(id: String) -> bool:
	if missing(id).is_empty():
		return true
	var now := Time.get_ticks_msec()
	if now - int(_glanced.get(id, -GLANCE_MS)) < GLANCE_MS:
		return false
	_glanced[id] = now
	return try_mount(id)

## The next glance() asks the page (tests).
static func look_again() -> void:
	_glanced.clear()

## Why the last request for this planet failed ("" when it did not): "offline", "gone" (the server has a
## newer game than this page) or "network".
static func failure(id: String) -> String:
	var need := missing(id)
	if need.is_empty():
		return ""
	for n in need:
		if _broken.has(n):
			return "network"
	var st: Dictionary = _page().status(need)
	var err := String(st.get("error", ""))
	if err == "":
		return ""
	if not bool(st.get("online", true)):
		return "offline"
	return "gone" if err.contains("HTTP 404") else "network"

## Fetches and mounts a planet's packs. True at once when they are there (always, without parts).
static func ensure(id: String) -> bool:
	if try_mount(id):
		return true
	request(id)
	while not try_mount(id):
		if failure(id) != "":
			return false
		await (Engine.get_main_loop() as SceneTree).process_frame
	return true

## (received, total) bytes of what is still to be mounted; (0, 0) when nothing is.
static func progress(id: String) -> Vector2:
	var need := missing(id)
	if need.is_empty():
		return Vector2.ZERO
	var st: Dictionary = _page().status(need)
	return Vector2(float(st.get("loaded", 0.0)), float(st.get("total", 0.0)))

## On this device already: a landing there needs no connection.
static func on_device(id: String) -> bool:
	var need := missing(id)
	return need.is_empty() or bool(_page().status(need).get("stored", false))

## A warp there can work now: everything is on the device, or there is a connection to fetch it with.
static func reachable(id: String) -> bool:
	if on_device(id) and on_device(SHIP):
		return true
	return bool(_page().status([]).get("online", true))

## Planets to fetch ahead, first first; the ship right after the first one.
static func want(planet_ids: Array) -> void:
	if _page() == null:
		return
	var order := []
	for i in planet_ids.size():
		for id in ([planet_ids[i], SHIP] if i == 0 else [planet_ids[i]]):
			for n in missing(String(id)):
				if not order.has(n):
					order.append(n)
	_page().want(order)

## The game starts: the planet it will land on first comes before anything fetched ahead.
static func begin(planet: String) -> void:
	if _page() == null:
		return
	_page().start(planet)
	look_ahead(planet)

## A landing: the page notes the planet (its next visit starts with it), what came for a planet that was
## not chosen after all leaves the memory, and the planets the explorer can warp to from here come next.
static func arrive(planet: String) -> void:
	if _page() == null:
		return
	_page().note(planet)
	_page().let_go(_page().packs_of(planet) + _page().packs_of(SHIP))
	look_ahead(planet)

static func look_ahead(planet: String) -> void:
	want([planet] + Sectors.open_planets().filter(func(p): return p != planet))

## What the gate shows ("" when none is up), for the browser tests.
static func tell_gate(state: String) -> void:
	if _page() != null:
		_page().gate(state)

## Tests: forgets what is mounted and the stand-in page.
static func reset() -> void:
	bridge = null
	_mounted.clear()
	_broken.clear()
	_glanced.clear()
