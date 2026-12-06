extends "res://tests/test_case.gd"

const Items = preload("res://data/items.gd")

func test_every_item_and_tool_has_icon() -> void:
	var ids := []
	for it in Items.SHOP:
		ids.append(it["id"])
	for c in Items.CONSUMABLES:   # v4.6 §I: the supplies in the bag
		ids.append(c["id"])
	for t in ["scanner", "capture", "laser"]:
		ids.append("tool_" + t)
	for id in ids:
		var path: String = Items.icon_path(id)
		var tex = load(path) if ResourceLoader.exists(path) else null
		assert_true(tex is Texture2D, "icon for " + id)
		if tex is Texture2D:
			assert_eq(Vector2i(tex.get_width(), tex.get_height()), Vector2i(256, 256), "256x256 " + id)
