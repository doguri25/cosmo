extends "res://tests/test_case.gd"
## v4.2 §2, T11: the role and NPC portraits polished toward photographs (tools/blender/gen_v42_portraits.py
## with portraitkit / portraitlook / portraithair / sdfkit). Every person has a head of their own
## (skull, jaw, chin, nose, brow, orbits, cheeks, lips, ears, age), the renders replace T2's, the
## exposure is a photographer's (no clipped skin), and the import settings stay as they were.
## T11b: the three women (and Hana's ears and eyes) are redone with per-character woman cues that are
## off by default, so the other six portraits stay T11's renders byte for byte.

const Characters = preload("res://data/characters.gd")
const HEROES := ["explorer", "researcher", "engineer", "commercial", "archaeologist", "mercenary"]
## T2's renders (8dbf489). T11 regenerates every portrait, so none may still match.
const T2_MD5 := {
	"archaeologist": "411a3b27041b214134d15115dc7b0351",
	"commercial": "395355ecf0ccc240a497c9c9967f507d",
	"engineer": "06b02405c4a0ac5107770bea3b9b890f",
	"explorer": "f7d51abed320a25d19f4e786e84ceac2",
	"mercenary": "26cc5815639767253a77555403b6ea6d",
	"npc_archivist": "b78ea4a598dd09084db05fd7310265c1",
	"npc_hana": "1f44617ae98c5aeab54079d5a6f960c7",
	"npc_lyra_analyst": "0ea54f472c26dc05d0c5b929a370a1a3",
	"npc_victor": "a24eec1e4f405bf9df53b589e37fca0d",
	"researcher": "a7fa8ddcef835c5307e03a6d3f725545",
}
## The portraits' import uids: scenes and scripts load them by path, but the uids must not churn.
const UIDS := {
	"archaeologist": "uid://dmasri34idh0n",
	"commercial": "uid://d3fqxnnwn8jii",
	"engineer": "uid://t1qbb7ttw1d7",
	"explorer": "uid://dxvn22snun0qi",
	"mercenary": "uid://ds37rh7gp215c",
	"npc_archivist": "uid://dbyybobaydqoq",
	"npc_hana": "uid://dpoqbqqo5c6ps",
	"npc_lyra_analyst": "uid://jajf4hvrajmb",
	"npc_victor": "uid://ci7vw6nv7j6rw",
	"researcher": "uid://dtg48bse8mk6w",
}
## The [params] of every portrait's .import (lossless, no mipmaps, straight alpha with the border fixed):
## the role card, the dialogue frame and the ending screen draw them as they are.
const IMPORT_PARAMS := """compress/mode=0
compress/high_quality=false
compress/lossy_quality=0.7
compress/uastc_level=0
compress/rdo_quality_loss=0.0
compress/hdr_compression=1
compress/normal_map=0
compress/channel_pack=0
mipmaps/generate=false
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/channel_remap/red=0
process/channel_remap/green=1
process/channel_remap/blue=2
process/channel_remap/alpha=3
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=1"""
## The silhouettes of the heads (hair, skull, ears, jaw, neck: rows 40..330) of any two protagonists
## overlap less than this (intersection over union). T2's shared base head reached 0.92.
const MAX_HEAD_IOU := 0.88
## T11b re-renders only the three women and Hana: the other six keep T11's renders byte for byte.
const T11_KEPT_MD5 := {
	"archaeologist": "b90b10813d523faa27cb0f9b7670dd48",
	"commercial": "0255880b826b1c9c63f85d372ba1b6ab",
	"engineer": "dca0e00c4004b2b666904e7a9f36674d",
	"explorer": "8fc482f4ab26c0c61174ef7e815fd1c3",
	"npc_archivist": "6b7f6128fa51d8233c71c31d66a54d18",
	"npc_victor": "3c87bafa5630ad97514a3b503b60e903",
}
## T11's renders of the four that T11b redoes (the three women's faces, Hana's ears and eyes).
const T11_REDONE_MD5 := {
	"mercenary": "a858042e82c008137e9feddf00bb0ddf",
	"npc_hana": "cdcbc06d78f78f9ed48bf7c7e48e24eb",
	"npc_lyra_analyst": "f8d0944195f61bb50b3ce27215ca241f",
	"researcher": "07b98d92301a986d49bd8c1075dbdde6",
}
const WOMEN := ["researcher", "mercenary", "npc_lyra_analyst"]

static func _image(id: String) -> Image:
	var img: Image = (load(Characters.portrait(id)) as Texture2D).get_image()
	if img.is_compressed():
		img.decompress()
	return img

static func _head_mask(img: Image) -> PackedByteArray:
	var m := PackedByteArray()
	for y in range(40, 330, 2):
		for x in range(0, 512, 2):
			m.append(1 if img.get_pixel(x, y).a > 0.5 else 0)
	return m

func test_ten_portraits_are_512_rgba_with_transparent_corners() -> void:
	var ids := Characters.all_ids()
	assert_eq(ids.size(), 10, "six protagonists and four supporting characters")
	for id in ids:
		var path := Characters.portrait(id)
		assert_true(ResourceLoader.exists(path), id + " portrait exists")
		if not ResourceLoader.exists(path):
			continue
		var img := _image(id)
		assert_eq(img.get_size(), Vector2i(512, 512), id + " is exactly 512 x 512")
		assert_true(img.get_format() == Image.FORMAT_RGBA8, "%s is RGBA (format %d)" % [id, img.get_format()])
		for c in [Vector2i(1, 1), Vector2i(510, 1), Vector2i(1, 60), Vector2i(510, 60)]:
			assert_true(img.get_pixelv(c).a < 0.02, "%s: the background at %s is transparent" % [id, c])
		# a clean background in the file itself (the importer bleeds colour into the border later):
		# no stray colour in the fully transparent pixels of the top rows
		var src := Image.load_from_file(ProjectSettings.globalize_path(Characters.portrait(id)))
		assert_true(src != null and src.get_size() == Vector2i(512, 512), id + ": the PNG reads as 512 x 512")
		if src == null:
			continue
		var stray := 0
		for x in range(0, 512, 4):
			var p := src.get_pixel(x, 0)
			if p.a == 0.0 and (p.r > 0.0 or p.g > 0.0 or p.b > 0.0):
				stray += 1
		assert_eq(stray, 0, id + ": transparent pixels carry no colour")

func test_every_protagonist_has_a_face_of_their_own() -> void:
	var masks := {}
	for id in HEROES:
		masks[id] = _head_mask(_image(id))
	for i in HEROES.size():
		for j in range(i + 1, HEROES.size()):
			var a: PackedByteArray = masks[HEROES[i]]
			var b: PackedByteArray = masks[HEROES[j]]
			var inter := 0
			var uni := 0
			for k in a.size():
				if a[k] == 1 and b[k] == 1:
					inter += 1
				if a[k] == 1 or b[k] == 1:
					uni += 1
			var iou := inter / float(maxi(uni, 1))
			assert_true(iou < MAX_HEAD_IOU, "%s and %s: head silhouettes differ (IoU %.3f < %.2f)" % [HEROES[i], HEROES[j], iou, MAX_HEAD_IOU])

func test_portraits_are_regenerated() -> void:
	for id in Characters.all_ids():
		var md5 := FileAccess.get_md5(Characters.portrait(id))
		assert_true(md5 != "" and md5 != String(T2_MD5.get(id, "")), "%s was re-rendered (md5 %s)" % [id, md5])

func test_import_settings_unchanged() -> void:
	for id in Characters.all_ids():
		var text := FileAccess.get_file_as_string(Characters.portrait(id) + ".import").replace("\r\n", "\n")
		assert_true(text.contains('uid="%s"' % UIDS[id]), id + ": the import uid is unchanged")
		assert_true(text.contains('importer="texture"') and text.contains('type="CompressedTexture2D"'), id + ": still a 2D texture")
		var params := text.get_slice("[params]\n", 1).strip_edges()
		assert_eq(params, IMPORT_PARAMS, id + ": the import parameters are unchanged")

func test_exposure_is_photographic() -> void:
	# a photographer's exposure: the bust is neither dark nor washed out, and almost nothing clips
	for id in Characters.all_ids():
		var img := _image(id)
		var n := 0
		var clipped := 0
		var lum := 0.0
		for y in range(0, 512, 2):
			for x in range(0, 512, 2):
				var p := img.get_pixel(x, y)
				if p.a < 0.99:
					continue
				n += 1
				lum += p.get_luminance()
				if maxf(p.r, maxf(p.g, p.b)) >= 0.996:
					clipped += 1
		var mean := lum / float(maxi(n, 1))
		assert_true(mean > 0.12 and mean < 0.6, "%s: mean brightness of the bust %.2f" % [id, mean])
		if id != "npc_archivist":   # the archive construct's glyphs and core glow: they are lights
			assert_true(clipped < n * 0.004, "%s: clipped highlights %d of %d" % [id, clipped, n])

func test_t11b_keeps_the_other_six_renders() -> void:
	# T11b changes shared kit code, gated per character: the six men, the boy and the construct keep
	# T11's portraits exactly
	for id in T11_KEPT_MD5:
		assert_eq(FileAccess.get_md5(Characters.portrait(id)), T11_KEPT_MD5[id], id + ": T11's render, byte for byte")

func test_t11b_redoes_the_women_and_hana() -> void:
	for id in T11_REDONE_MD5:
		var md5 := FileAccess.get_md5(Characters.portrait(id))
		assert_true(md5 != "" and md5 != String(T11_REDONE_MD5[id]), "%s was re-rendered for T11b (md5 %s)" % [id, md5])

static func _cast_entry(src: String, id: String) -> String:
	## The text of one character's entry in the generator's CAST table.
	var cast := src.get_slice("\nCAST = {", 1).get_slice("\n}\n", 0)
	var at := cast.find('\n    "%s": dict(' % id)
	if at < 0:
		return ""
	var next := cast.find('\n    "', at + 6)
	return cast.substr(at, (next if next > 0 else cast.length()) - at)

static func _builder(src: String, fn: String) -> String:
	## The source of one character's build function.
	var at := src.find("\ndef %s(C):" % fn)
	if at < 0:
		return ""
	var end := src.length()
	for stop in ["\ndef ", "\nclass ", "\nCAST = {", "\n# "]:   # the next top-level statement
		var next := src.find(stop, at + 5)
		if next > 0:
			end = mini(end, next)
	return src.substr(at, end - at)

func test_t11b_woman_cues_are_gated_per_character() -> void:
	# the woman cues are off by default in the kit and switched on only for the three women
	var dir := ProjectSettings.globalize_path("res://").path_join("../tools/blender")
	var kit := FileAccess.get_file_as_string(dir.path_join("portraitkit.py"))
	assert_true(kit.contains("fem=0.0, age=0.3, woman=0.0)"), "Head's woman cues default to off")
	assert_true(kit.contains("if self.wo > 0:"), "Head applies them only when asked")
	var look := FileAccess.get_file_as_string(dir.path_join("portraitlook.py"))
	assert_true(look.contains("flush=0.0,") and look.contains("lashline=0.0):"), "the skin's flush and lash line default to off")
	var gen := FileAccess.get_file_as_string(dir.path_join("gen_v42_portraits.py"))
	assert_true(gen.contains("arms_out=0.0, woman=0.0):"), "Body's woman shoulders default to off")
	for id in Characters.all_ids():
		var entry := _cast_entry(gen, id)
		assert_true(entry != "", id + ": has a CAST entry")
		var body := _builder(gen, id)
		var cued := entry.contains("woman=1.0") and body.contains("woman=1.0")
		var any := entry.contains("woman=") or body.contains("woman=") or entry.contains("flush=") or entry.contains("lashline=") \
			or entry.contains("locks=") or entry.contains("fall=")
		if id in WOMEN:
			assert_true(cued, id + ": the woman cues are on (head and shoulders)")
			assert_true(entry.contains("flush="), id + ": a natural flush")
		else:
			assert_false(any, id + ": no woman cue reaches this portrait")

func test_generator_is_seeded() -> void:
	# the same images on every run: every random choice in the pipeline comes from a fixed seed
	var dir := ProjectSettings.globalize_path("res://").path_join("../tools/blender")
	for f in ["gen_v42_portraits.py", "portraitkit.py", "portraitlook.py", "portraithair.py", "sdfkit.py"]:
		var src := FileAccess.get_file_as_string(dir.path_join(f))
		assert_true(src.length() > 1000, f + " is there")
		assert_false(src.contains("default_rng()"), f + ": no unseeded generator")
		assert_false(src.contains("np.random.rand(") or src.contains("np.random.seed(") or src.contains("import random"),
			f + ": no global random state")
	var look := FileAccess.get_file_as_string(dir.path_join("portraitlook.py"))
	assert_true(look.contains("c.seed = "), "Cycles' sampling seed is fixed")
