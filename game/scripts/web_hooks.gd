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
	JavaScriptBridge.eval("window.__exolens_page = {hidden: %s, t: Date.now()}" % ("true" if hidden else "false"))

## Tells every node the page was hidden (focus out) or shown again (focus in).
static func page_shown(tree: SceneTree, shown: bool) -> void:
	if tree != null and tree.root != null:
		tree.root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN if shown else Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
