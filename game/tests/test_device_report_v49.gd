extends "res://tests/test_case.gd"
## v4.9 P4: what a player's phone can tell about a slow or odd picture, on one screen to photograph.

const P = preload("res://tests/ui_probe.gd")

var _vp: SubViewport

func after_each(_t) -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	P.off()

const WEB := {
	"version": "4.9.0-abc",
	"gl": {"mode": "on", "fps": 57, "draws": 402, "calls": 3640, "dropped": 7250, "attributes": "",
		"programs": {"recipes": 253, "ready": 246, "used": 240, "late": 3, "made": 13, "ms": 412, "failed": 0},
		"long": [[350, "world", 4], [180, "intro", 0]]},
	"render": {"w": 880, "h": 1720, "scale": 0.75, "px": 851400},
	"screen": {"w": 440, "h": 894, "view": 956, "dpr": 3, "top": 62, "bottom": 34, "app": true},
}

func test_the_numbers_in_plain_words() -> void:
	var t := DeviceReport.text(WEB)
	for part in ["4.9.0-abc", "1초에 57장", "그리기 402", "명령 3640", "줄인 명령 7250", "미리 만든 셰이더 246/253", "나중에 13", "0.35초", "880×1720", "0.75", "440×894", "956"]:
		assert_true(t.contains(part), "%s in: %s" % [part, t])
	assert_true(t.split("\n").size() <= 7, "a few lines")

func test_missing_numbers_are_left_out() -> void:
	assert_true(DeviceReport.text({}).length() > 0, "says something anywhere")
	assert_true(not DeviceReport.text({"render": WEB["render"]}).contains("셰이더"), "no layer: no line about it")
	assert_true(not DeviceReport.text({"gl": null, "render": null, "screen": null}).contains("null"), "nothing odd to read")

func test_the_settings_show_it_when_asked() -> void:
	for d in P.DEVICES:
		_vp = P.screen(tree, d)
		var s := SettingsPanel.new()
		_vp.add_child(s)
		await tree.process_frame
		await tree.process_frame
		assert_true(s.report_button != null, "a button")
		s.report_button.pressed.emit()
		await tree.process_frame
		assert_true(s.report_label != null and s.report_label.visible and s.report_label.text.length() > 10, "the numbers")
		assert_true(s.report_label.get_global_rect().end.x <= _vp.get_visible_rect().size.x + 1.0, "within the screen")
		_vp.queue_free()
		await tree.process_frame
