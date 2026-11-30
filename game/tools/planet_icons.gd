extends SceneTree
## Planet icons and region thumbnails (v4 §8), rendered offline:
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/planet_icons.gd [-- id ...]
## Writes assets/icons/planets/<planet>.png (256², a lit sphere wearing the planet's Blender globe
## map and cloud layer (v4.2 §5b, data/globes.gd) with an atmosphere rim, rings and its own feature
## — planet_icon.gdshader, rendered at 4× and filtered down) and <planet>__<region>.png (128², the
## middle of the region's baked map, colour graded) for every region whose map exists, and
## icon_sources.json (the md5 of the globe map each icon was rendered from). Then run
## tools/godot.sh --headless --path game --import.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const Globes = preload("res://data/globes.gd")
const OUT := "res://assets/icons/planets/"
const ICON := 256
const SUPER := 4           # supersampling of the icon render
const SOURCES := OUT + "icon_sources.json"   # globe map md5 per icon (tests check the icons are current)
const THUMB := 128
const CROP := 300          # map pixels (3 m each) around the landing site in a thumbnail

## Per world: rings and its feature (1 black hole, 2 pulsar beams, 3 day/night split, 4 twin moons,
## 5 ring debris, 6 dark nebula) and optionally lon0, the turn of its globe map (default from the id).
## The surface, clouds and glow come from the globe maps (data/globes.gd).
const LOOK := {
	"novaterra": {"lon0": 0.62},
	"aether": {},
	"verdant": {},
	"solaris": {},
	"pyro": {},
	"glacies": {},
	"architect": {"ring": 1.0},
	"mnemosyne": {},
	"abyssia": {"feature": 1},
	"terminus": {"feature": 3},
	"lumen": {"ring": 1.0, "feature": 2},
	"thalassia": {"feature": 4},
	"meteora": {"feature": 5},
	"nyx": {"feature": 6},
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
	_vp.size = Vector2i(ICON * SUPER, ICON * SUPER)
	_vp.transparent_bg = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	var rect := ColorRect.new()
	rect.size = Vector2(ICON * SUPER, ICON * SUPER)
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://tools/planet_icon.gdshader")
	rect.material = _mat
	_vp.add_child(rect)
	var ids: Array = Regions.REGIONS.keys()
	var sources := {}   # v4.2: which globe map (md5) each icon was rendered from
	if FileAccess.file_exists(SOURCES):
		sources = JSON.parse_string(FileAccess.get_file_as_string(SOURCES))
	for pid in ids:
		if not only.is_empty() and not only.has(pid):
			continue
		await _icon(pid)
		sources[pid] = FileAccess.get_md5(Globes.path(pid))
		for r in Regions.REGIONS[pid]:
			_thumb(pid, r["id"])
	var f := FileAccess.open(SOURCES, FileAccess.WRITE)
	f.store_string(JSON.stringify(sources, "\t", true) + "\n")
	f.close()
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

## The source PNG as a lossless texture (the imported copy is VRAM-compressed).
func _png(path: String) -> Texture2D:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _icon(pid: String) -> void:
	var l := _look(pid)
	var gl := Globes.look(pid)
	_mat.set_shader_parameter("globe", _png(Globes.path(pid)))
	_mat.set_shader_parameter("clouds_tex", _png(Globes.CLOUDS))
	_mat.set_shader_parameter("cloud_ch", Globes.cloud_mask(int(gl["cloud"])))
	_mat.set_shader_parameter("clouds", float(gl["clouds"]))
	_mat.set_shader_parameter("col_cloud", Color(gl.get("cloud_col", "#f4f6fa")))
	_mat.set_shader_parameter("glow", float(gl["glow"]))
	_mat.set_shader_parameter("day_glow", float(gl["day_glow"]))
	_mat.set_shader_parameter("col_atmo", Color(l["atmo"]))
	_mat.set_shader_parameter("col_ring", Color(l["ring_col"]))
	_mat.set_shader_parameter("ring", float(l.get("ring", 0.0)))
	_mat.set_shader_parameter("atmo", 0.55 if pid in ["meteora", "lumen"] else 1.0)
	_mat.set_shader_parameter("R", 0.5 if float(l.get("ring", 0.0)) > 0.5 or int(l.get("feature", 0)) == 5 else 0.6)
	_mat.set_shader_parameter("feature", int(l.get("feature", 0)))
	_mat.set_shader_parameter("seed", float(hash(pid) % 97))
	var lon0: float = float(l.get("lon0", float(absi(hash(pid)) % 1000) / 1000.0))
	if gl["locked"]:
		# the map's day side (u = 0.5) toward the icon's light from the right (feature 3)
		var L := Vector3(1.0, 0.15, 0.25).normalized()
		var s := Vector3(L.x, L.y * cos(0.35) - L.z * sin(0.35), L.y * sin(0.35) + L.z * cos(0.35))
		lon0 = 0.5 - atan2(s.x, s.z) / TAU
	_mat.set_shader_parameter("lon0", lon0)
	for i in 4:
		await process_frame
	var img := _vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	img.premultiply_alpha()   # filter down without dark fringes, then back to straight alpha
	img.resize(ICON, ICON, Image.INTERPOLATE_LANCZOS)
	for y in ICON:
		for x in ICON:
			var c := img.get_pixel(x, y)
			if c.a > 0.0:
				img.set_pixel(x, y, Color(minf(c.r / c.a, 1.0), minf(c.g / c.a, 1.0), minf(c.b / c.a, 1.0), c.a))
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
