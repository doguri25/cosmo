extends SceneTree
## Planet icons and region thumbnails (v4 §8), rendered offline:
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/planet_icons.gd [-- id ...]
## Writes assets/icons/planets/<planet>.png (256², a lit sphere from the planet's ground colours
## with an atmosphere rim, clouds, rings and its own feature — planet_icon.gdshader) and
## <planet>__<region>.png (128², the middle of the region's baked map, colour graded) for every
## region whose map exists. Then run tools/godot.sh --headless --path game --import.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const OUT := "res://assets/icons/planets/"
const ICON := 256
const THUMB := 128
const CROP := 300          # map pixels (3 m each) around the landing site in a thumbnail

## Per world: share of sea, glowing sea, clouds, polar ice, craters, rings and its feature
## (1 black hole, 2 pulsar beams, 3 day/night split, 4 twin moons, 5 ring debris, 6 dark nebula, 7 lattice).
const LOOK := {
	"novaterra": {"sea": 0.56, "clouds": 0.55, "ice": 0.3},
	"aether": {"sea": 0.5, "clouds": 0.35, "sea_glow": 0.35},
	"verdant": {"sea": 0.3, "clouds": 0.6},
	"solaris": {"sea": 0.05, "clouds": 0.04, "craters": 0.2},
	"pyro": {"sea": 0.34, "sea_glow": 1.0, "clouds": 0.12},
	"glacies": {"sea": 0.25, "clouds": 0.3, "ice": 0.95},
	"architect": {"sea": 0.25, "clouds": 0.15, "ring": 1.0, "feature": 7},
	"mnemosyne": {"sea": 0.3, "clouds": 0.15, "craters": 0.35},
	"abyssia": {"sea": 0.32, "clouds": 0.2, "feature": 1},
	"terminus": {"sea": 0.14, "clouds": 0.08, "feature": 3},
	"lumen": {"sea": 0.2, "clouds": 0.12, "ring": 1.0, "feature": 2, "sea_glow": 0.4},
	"thalassia": {"sea": 0.84, "clouds": 0.42, "feature": 4},
	"meteora": {"sea": 0.04, "clouds": 0.04, "craters": 1.0, "feature": 5},
	"nyx": {"sea": 0.22, "clouds": 0.08, "feature": 6},
}
## Colours of worlds whose data is not in this build yet (the Lyra worlds, v4 plan table).
const LYRA := {
	"thalassia": {"ground": {"low": "#2f6b5a", "mid": "#4f8f6a", "high": "#9fbf8a", "rock": "#4a5560", "sand": "#d8cfa8"},
		"sea": "#1f7a9a", "atmo": "#9fd8f0", "glow": "#5eead4"},
	"meteora": {"ground": {"low": "#5a4f4a", "mid": "#776a60", "high": "#a89a8a", "rock": "#3e3836", "sand": "#8a7a68"},
		"sea": "#4a6a7a", "atmo": "#d8c8b0", "glow": "#fbbf24", "ring": "#c8b8a8"},
	"nyx": {"ground": {"low": "#2a1830", "mid": "#3d2346", "high": "#6b4a73", "rock": "#1c1222", "sand": "#4a3352"},
		"sea": "#0c0612", "atmo": "#7c4a9a", "glow": "#c084fc"},
}

var _vp: SubViewport
var _mat: ShaderMaterial

func _initialize() -> void:
	var only := OS.get_cmdline_user_args()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_vp = SubViewport.new()
	_vp.size = Vector2i(ICON, ICON)
	_vp.transparent_bg = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	var rect := ColorRect.new()
	rect.size = Vector2(ICON, ICON)
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://tools/planet_icon.gdshader")
	rect.material = _mat
	_vp.add_child(rect)
	var ids: Array = Regions.REGIONS.keys()
	for pid in ids:
		if not only.is_empty() and not only.has(pid):
			continue
		await _icon(pid)
		for r in Regions.REGIONS[pid]:
			_thumb(pid, r["id"])
	quit()

func _look(pid: String) -> Dictionary:
	var l: Dictionary = LOOK.get(pid, {}).duplicate()
	if Planets.ALL.has(pid):
		var p: Dictionary = Planets.ALL[pid]
		l["ground"] = p["ground"]
		l["sea_col"] = p["liquid"]["color"]
		l["atmo"] = Color(p["weather"]["clear"]["sky_bot"]).lerp(Color(p["weather"]["clear"]["sky_mid"]), 0.3).to_html(false)
		l["glow"] = load("res://scripts/world/props_scatter.gd").STYLE.get(pid, {}).get("glow", p["liquid"]["emissive"])
		l["ring_col"] = p.get("sky", {}).get("ring", LYRA.get(pid, {}).get("ring", "#e9d5ff"))
	else:
		var f: Dictionary = LYRA.get(pid, LYRA["nyx"])
		l["ground"] = f["ground"]
		l["sea_col"] = f["sea"]
		l["atmo"] = f["atmo"]
		l["glow"] = f["glow"]
		l["ring_col"] = f.get("ring", "#e9d5ff")
	return l

func _icon(pid: String) -> void:
	var l := _look(pid)
	var g: Dictionary = l["ground"]
	_mat.set_shader_parameter("col_low", Color(g["low"]))
	_mat.set_shader_parameter("col_mid", Color(g["mid"]))
	_mat.set_shader_parameter("col_high", Color(g["high"]))
	_mat.set_shader_parameter("col_sand", Color(g["sand"]))
	_mat.set_shader_parameter("col_sea", Color(l["sea_col"]))
	_mat.set_shader_parameter("col_atmo", Color(l["atmo"]))
	_mat.set_shader_parameter("col_glow", Color(l["glow"]))
	_mat.set_shader_parameter("col_ring", Color(l["ring_col"]))
	for k in ["sea", "sea_glow", "clouds", "ice", "craters", "ring"]:
		_mat.set_shader_parameter(k, float(l.get(k, 0.0)))
	_mat.set_shader_parameter("atmo", 0.55 if pid in ["meteora", "lumen"] else 1.0)
	_mat.set_shader_parameter("R", 0.5 if float(l.get("ring", 0.0)) > 0.5 or int(l.get("feature", 0)) == 5 else 0.6)
	_mat.set_shader_parameter("feature", int(l.get("feature", 0)))
	_mat.set_shader_parameter("seed", float(hash(pid) % 97))
	for i in 4:
		await process_frame
	var img := _vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	img.save_png(ProjectSettings.globalize_path(OUT + pid + ".png"))
	print("icon ", pid)

## The middle of the region's map (landing at the centre), tinted toward the sky, vignetted,
## with rounded corners and a thin rim in the planet's glow colour.
func _thumb(pid: String, rid: String) -> void:
	var src := "res://assets/terrain/%s_map.png" % Regions.stem(pid, rid)
	if not FileAccess.file_exists(src):
		return
	var map := Image.load_from_file(ProjectSettings.globalize_path(src))
	map.convert(Image.FORMAT_RGBA8)
	var c := map.get_width() / 2
	var img := map.get_region(Rect2i(c - CROP / 2, c - CROP / 2, CROP, CROP))
	img.resize(THUMB, THUMB, Image.INTERPOLATE_LANCZOS)
	var l := _look(pid)
	var tint := Color(l["atmo"])
	var glow := Color(l["glow"])
	var half := THUMB * 0.5
	var corner := 14.0
	for y in THUMB:
		for x in THUMB:
			var col := img.get_pixel(x, y)
			col = Color((col.r - 0.5) * 1.18 + 0.52, (col.g - 0.5) * 1.18 + 0.52, (col.b - 0.5) * 1.18 + 0.52)
			col = col.lerp(col * tint * 1.25, 0.22)
			var d := Vector2(x + 0.5 - half, y + 0.5 - half).length() / half
			col = col.darkened(clampf((d - 0.55) * 0.6, 0.0, 0.45))
			# rounded square mask and rim
			var qx := maxf(absf(x + 0.5 - half) - (half - corner), 0.0)
			var qy := maxf(absf(y + 0.5 - half) - (half - corner), 0.0)
			var edge := corner - Vector2(qx, qy).length()   # > 0 inside
			var a := clampf(edge + 0.5, 0.0, 1.0)
			if edge < 2.5:
				col = col.lerp(glow, 0.75)
			col.a = a
			img.set_pixel(x, y, col)
	img.save_png(ProjectSettings.globalize_path(OUT + "%s__%s.png" % [pid, rid]))
