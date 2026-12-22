extends SceneTree
## v4.8 P1: writes which pack each shipped file goes into (tools/pack_rules.gd works it out from the
## game's data) for tools/web/split_pack.py. tools/build_web.sh runs it before the split:
##
##   godot --headless --path game -s res://tools/pack_groups.gd -- <out.json>
##
## A species whose model file is missing, a creature file no species uses, or a planet without its
## maps stops the build here.

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("usage: godot --headless --path game -s res://tools/pack_groups.gd -- <out.json>")
		quit(2)
		return
	await process_frame   # (the autoloads the rules' scripts name exist from here on)
	var g: Dictionary = load("res://tools/pack_rules.gd").build()
	for e in g["errors"]:
		printerr("PACK GROUPS: " + e)
	if not g["errors"].is_empty():
		quit(1)
		return
	g.erase("errors")
	var f := FileAccess.open(args[0], FileAccess.WRITE)
	if f == null:
		printerr("PACK GROUPS: cannot write " + args[0])
		quit(1)
		return
	f.store_string(JSON.stringify(g, " ", true))
	f.close()
	print("PACK GROUPS OK: %d add-on packs, %d files" % [g["packs"].size(), g["files"].size()])
	quit(0)

