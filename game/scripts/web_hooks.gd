class_name WebHooks
extends RefCounted
## Tiny bridge so browser tests can tell which scene is ready (window.__exolens).

static func mark(scene: String, detail: String = "") -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__exolens = {scene: '%s', detail: '%s', t: Date.now()}" % [scene, detail])
