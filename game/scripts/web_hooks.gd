class_name WebHooks
extends RefCounted
## Tiny bridge so browser tests can tell which scene is ready (window.__exolens), and (v4.4) the page's
## visibility for the game.

static func mark(scene: String, detail: String = "") -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__exolens = {scene: '%s', detail: '%s', t: Date.now()}" % [scene, detail])

## v4.4: the page going to the background — another app or tab, the iOS home screen, closing the tab —
## reaches the game as NOTIFICATION_APPLICATION_FOCUS_OUT, and coming back as _FOCUS_IN. The web engine
## only reports the canvas's own focus (WM_WINDOW_FOCUS_OUT), which a phone played by touch alone never
## gives the canvas, and no page visibility at all: the worlds' save on focus loss and the touch
## controls' let-go never ran there (measured: a hidden page wrote nothing). visibilitychange comes
## before pagehide, while the page can still write its save.
## v4.4 review (M3): that save lands in the engine's memory file system; IndexedDB gets it on the next
## main-loop frame, which a hidden page never runs (measured: hidden, then frozen and discarded, the
## save on disk was the last autosave). So the hide also copies each save slot into localStorage
## (synchronous, durable), and at boot a copy newer than its slot file (saved_at) is written back
## before the save is read (restore_saves).
static var _page_cb: JavaScriptObject = null
static var _tree: SceneTree = null

static func watch_page(tree: SceneTree) -> void:
	_tree = tree
	if not OS.has_feature("web") or _page_cb != null:
		return
	_page_cb = JavaScriptBridge.create_callback(func(args: Array) -> void: _on_page(args))
	JavaScriptBridge.get_interface("document").addEventListener("visibilitychange", _page_cb)
	JavaScriptBridge.get_interface("window").addEventListener("pagehide", _page_cb)

static func _on_page(args: Array) -> void:
	var ev = args[0] if args.size() > 0 else null
	var hidden: bool = (ev != null and str(ev.type) == "pagehide") \
		or str(JavaScriptBridge.get_interface("document").visibilityState) == "hidden"
	page_shown(_tree, not hidden)
	if hidden:
		_mirror_saves()
	JavaScriptBridge.eval("window.__exolens_page = {hidden: %s, t: Date.now()}" % ("true" if hidden else "false"))

const MIRROR := "exolens-save:"   # localStorage key prefix + the slot's user:// path
const SLOTS := ["free", "story"]

## The save slots as they are now (the focus-out save just wrote them) into localStorage.
static func _mirror_saves() -> void:
	for m in SLOTS:
		var path: String = GameState.slot_path(m)
		if FileAccess.file_exists(path):
			JavaScriptBridge.eval("try { localStorage.setItem(%s, %s); } catch (e) {}" % [JSON.stringify(MIRROR + path), JSON.stringify(FileAccess.get_file_as_string(path))])

## At boot, before the save is read: a slot whose localStorage copy is newer than its file gets it back.
static func restore_saves() -> void:
	if not OS.has_feature("web"):
		return
	for m in SLOTS:
		var path: String = GameState.slot_path(m)
		var got = JavaScriptBridge.eval("(function () { try { return localStorage.getItem(%s) || ''; } catch (e) { return ''; } })()" % JSON.stringify(MIRROR + path), true)
		var file := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
		if got is String and mirror_is_newer(got, file):
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f != null:
				f.store_string(got)
				f.close()
				print("save restored from the copy made as the page hid: ", path)

## A copy is newer than the file when its saved_at is later (or the file is missing or unreadable).
static func mirror_is_newer(copy: String, file: String) -> bool:
	var a = _parse(copy)
	if not a is Dictionary:
		return false
	var b = _parse(file)
	if not b is Dictionary:
		return true
	return float(a.get("saved_at", 0.0)) > float(b.get("saved_at", 0.0))

static func _parse(text: String) -> Variant:   # quietly: a broken copy is not an engine error
	var j := JSON.new()
	return j.data if text != "" and j.parse(text) == OK else null

## Tells every node the page was hidden (focus out) or shown again (focus in).
static func page_shown(tree: SceneTree, shown: bool) -> void:
	if tree != null and tree.root != null:
		tree.root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN if shown else Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
