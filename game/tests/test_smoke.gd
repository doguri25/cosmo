extends "res://tests/test_case.gd"

func test_runner_works() -> void:
	assert_eq(1 + 1, 2, "arithmetic")

func test_font_has_hangul() -> void:
	var theme: Theme = load("res://ui/theme.tres")
	assert_true(theme != null, "theme loads")
	var font: Font = theme.default_font
	assert_true(font != null, "theme has default font")
	for ch in ["탐", "렌", "즈", "설", "계", "자"]:
		assert_true(font.has_char(ch.unicode_at(0)), "font has glyph %s" % ch)
