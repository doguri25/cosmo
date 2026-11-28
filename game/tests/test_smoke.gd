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

func test_font_covers_all_game_text() -> void:
	var font: Font = load("res://ui/theme.tres").default_font
	var missing := {}
	for dir in ["res://data", "res://data/story", "res://scripts/story", "res://scripts/ui", "res://scripts/world", "res://scripts/cave", "res://scripts/hazards", "res://scripts/hazards/disasters", "res://scripts/river", "res://scripts/player", "res://autoload"]:
		for f in DirAccess.get_files_at(dir):
			if not f.ends_with(".gd"):
				continue
			var txt := FileAccess.get_file_as_string(dir + "/" + f)
			for i in txt.length():
				var c := txt.unicode_at(i)
				if c >= 0x20 and not font.has_char(c):
					missing[String.chr(c)] = f
	assert_eq(missing, {}, "every character in game text has a glyph (re-run tools/font/subset_font.py)")
