class_name DeviceReport
extends RefCounted
## v4.9 P4: the numbers of this device's picture in a few plain lines, for the settings screen: a player
## whose phone is slow photographs them. On the web they come from the shell (web/src/gl/front.ts) and
## RenderBudget. Nothing is sent anywhere.

## The page's numbers as one text: what the shell counts, the 3D's size, the window and its insets.
const ASK := """JSON.stringify({version: window.__shell ? window.__shell.version : "", gl: window.__exolens_gl ? window.__exolens_gl() : null, render: window.__exolens_render || null, screen: (() => {
	const p = document.getElementById("safe-probe"), s = p ? getComputedStyle(p) : {}, px = (v) => Math.round(parseFloat(v) || 0);
	return {w: innerWidth, h: innerHeight, view: p && p.firstElementChild ? p.firstElementChild.offsetHeight : 0, dpr: devicePixelRatio, top: px(s.paddingTop), bottom: px(s.paddingBottom), app: navigator.standalone === true};
})()})"""

static func now() -> String:
	if OS.has_feature("web"):
		var d = JSON.parse_string(str(JavaScriptBridge.eval(ASK, true)))
		return text(d if d is Dictionary else {})
	return text({"gl": {"fps": Engine.get_frames_per_second(), "draws": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)}})

static func text(d: Dictionary) -> String:
	var out := PackedStringArray()
	if str(d.get("version", "")) != "":
		out.append("버전 %s" % d["version"])
	var gl = d.get("gl")
	if gl is Dictionary:
		var line := "1초에 %d장 · 그리기 %d" % [int(gl.get("fps", 0)), int(gl.get("draws", 0))]
		if gl.has("calls"):
			line += " · 명령 %d (줄인 명령 %d)" % [int(gl["calls"]), int(gl.get("dropped", 0))]
		out.append(line)
		var p = gl.get("programs")
		if p is Dictionary:
			out.append("미리 만든 셰이더 %d/%d · 쓴 것 %d · 나중에 %d (%.1f초)" % [int(p.get("ready", 0)), int(p.get("recipes", 0)), int(p.get("used", 0)),
				int(p.get("made", 0)), float(p.get("ms", 0.0)) / 1000.0])
		var long = gl.get("long")
		if long is Array and not long.is_empty():
			out.append("긴 멈춤 " + " · ".join(long.map(func(l): return "%.2f초(%s, 셰이더 %d)" % [float(l[0]) / 1000.0, l[1], int(l[2])]).slice(0, 3)))
		if str(gl.get("attributes", "")) != "":
			out.append("화면 속성 다름: %s" % gl["attributes"])
	var r = d.get("render")
	if r is Dictionary:
		out.append("화면 %d×%d · 3D 배율 %s" % [int(r.get("w", 0)), int(r.get("h", 0)), str(snappedf(float(r.get("scale", 1.0)), 0.01))])
	var s = d.get("screen")
	if s is Dictionary:
		out.append("창 %d×%d (전체 %d) · 위 %d 아래 %d · %s" % [int(s.get("w", 0)), int(s.get("h", 0)), int(s.get("view", 0)), int(s.get("top", 0)),
			int(s.get("bottom", 0)), "앱" if s.get("app", false) else "브라우저"])
	return "\n".join(out) if not out.is_empty() else "이 기기에서는 숫자를 읽을 수 없어요."
