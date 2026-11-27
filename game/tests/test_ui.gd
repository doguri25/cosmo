extends "res://tests/test_case.gd"
## UI/UX overhaul (spec v2 §5): token contrast, touch targets, big type, icon cards, fonts.

const Items = preload("res://data/items.gd")

func _hud() -> CanvasLayer:
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	return hud

func _terminal(tab: String) -> CanvasLayer:
	GameState.reset()
	GameState.current_planet = "novaterra"
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open(tab)
	return term

func _title() -> Control:
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	return t

func _controls(root: Node, cls: String) -> Array:
	return root.find_children("*", cls, true, false)

func test_ui_tokens_contrast() -> void:
	var pairs := [
		[UIStyle.TEXT, UIStyle.PANEL, "text on panel"],
		[UIStyle.MUTED, UIStyle.PANEL, "muted on panel"],
		[UIStyle.PRIMARY, UIStyle.PANEL, "primary on panel"],
		[UIStyle.HIGHLIGHT, UIStyle.PANEL, "highlight on panel"],
		[UIStyle.TEXT, UIStyle.BG, "text on background"],
		[UIStyle.BG, UIStyle.PRIMARY, "dark text on primary button"],
		[UIStyle.BG, UIStyle.ACCENT, "dark text on accent call-to-action"],
		[UIStyle.BG, UIStyle.HIGHLIGHT, "dark text on highlight"],
	]
	for p in pairs:
		var r := UIStyle.contrast(p[0], p[1])
		assert_true(r >= 4.5, "%s contrast %.2f >= 4.5" % [p[2], r])
	assert_eq(UIStyle.BG, Color("#0B0F1A"), "bg token")
	assert_eq(UIStyle.ACCENT, Color("#F43F5E"), "accent token")
	assert_true(is_equal_approx(UIStyle.SKEW.x, -0.18), "panel skew")

func test_touch_targets_min_48() -> void:
	var roots := [_hud(), _title()]
	for tab in ["shop", "codex", "mission", "academy", "planet", "warp"]:
		roots.append(_terminal(tab))
	await tree.process_frame
	for r in roots:
		for b in _controls(r, "BaseButton"):
			var m: Vector2 = b.get_combined_minimum_size()
			assert_true(m.x >= 48.0 and m.y >= 48.0, "%s '%s' is %s" % [r.name, b.get("text") if b.get("text") else b.name, m])
	for r in roots:
		r.queue_free()

func test_text_at_least_16() -> void:
	var roots := [_hud(), _title(), _terminal("shop"), _terminal("mission"), _terminal("academy")]
	await tree.process_frame
	for r in roots:
		for c in _controls(r, "Label") + _controls(r, "Button"):
			var fs: int = c.get_theme_font_size("font_size")
			assert_true(fs >= 16, "'%s' font %d >= 16" % [str(c.get("text")).left(24), fs])
	for r in roots:
		r.queue_free()

## Nothing in a tab may force the terminal wider than the screen (v3: academy cards overflowed).
func test_terminal_tabs_fit_width() -> void:
	var views := []
	for t in ["shop", "codex", "mission", "planet", "warp", "puzzle:obelisk_fit_0"]:
		views.append([t, ""])
	for v in ["concepts", "quiz", "glossary", "lab"]:
		views.append(["academy", v])
	for v in views:
		var term := _terminal(v[0])
		if v[1] != "":
			term.academy_view = v[1]
			term.show_tab("academy")
		await tree.process_frame
		var screen: float = term.get_viewport().get_visible_rect().size.x
		var need: float = term._frame.get_combined_minimum_size().x + 48.0
		assert_true(need <= screen, "%s/%s needs %.0f px of %.0f" % [v[0], v[1], need, screen])
		term.queue_free()
	await tree.process_frame

func test_shop_cards_show_icons() -> void:
	var term := _terminal("shop")
	var shown := {}
	for tr in _controls(term, "TextureRect"):
		if tr.texture:
			shown[tr.texture.resource_path] = true
	for it in Items.SHOP:
		assert_true(shown.has(Items.icon_path(it["id"])), "shop card icon for " + it["id"])
	term.queue_free()

func test_hotbar_shows_tool_icons() -> void:
	var hud := _hud()
	var shown := {}
	for tr in _controls(hud.hotbar, "TextureRect"):
		if tr.texture:
			shown[tr.texture.resource_path] = true
	for t in ["scanner", "capture", "laser"]:
		assert_true(shown.has(Items.icon_path("tool_" + t)), "hotbar icon for " + t)
	hud.queue_free()

func test_ui_fonts() -> void:
	var display := UIStyle.font("display")
	var label := UIStyle.font("label")
	var heavy := UIStyle.font("heavy")
	assert_true(display != null and label != null and heavy != null, "fonts load")
	assert_true(display.has_char("A".unicode_at(0)) and display.has_char("7".unicode_at(0)), "display font has latin and digits")
	assert_true(heavy.has_char("별".unicode_at(0)), "heavy font has hangul")
	var fb: Array = display.fallbacks
	assert_true(fb.size() > 0 and fb[0].has_char("별".unicode_at(0)), "display font falls back to hangul")
