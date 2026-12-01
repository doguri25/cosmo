extends "res://tests/test_case.gd"
## v4.2 T10c: the city characters' third film pass (the shapes of the bodies and the clothes, the hair)
## and the two Important findings of the T10b review.
##   shoulders  rounded deltoids under the trapezius slope instead of the T5 tube tops (block pads),
##              in the film, middle and far models
##   clothes    layered pieces per kind (vest, apron, satchel), trousers gathering at knee and ankle
##   neck       no step and no bright band where the head meets the neck (the face tile's lower edge
##              blends into the kind's own bake), the throat's bake artefact gone
##   hair       a broken hairline (cards over the cap's edge, the cap flush with the scalp there), the
##              head wrap of crossing bands with a knot
##   fur        fine directional cards (not flakes), the fox's white only on the lips, chin and throat
##   light      a character fill in the city (backlit and night faces), high quality only
##   tile       the face tile's row and column in integer arithmetic (the review: float division)

const HUMANS := ["colonist", "trader", "porter"]
const ANIMALS := ["raccoon", "fox", "rabbit"]
const SHOULDERED := ["colonist", "trader", "porter", "raccoon", "fox", "rabbit"]
const CARD_PREFIX := ["HairCard", "FurCard", "LashCard", "BrowCard", "BeardCard", "Whisker"]

## Every surface of a model as {name, p (model space, the nodes' transforms applied), n, uv, uv2, idx}.
func _surfaces(path: String) -> Array:
	var root: Node = (load(path) as PackedScene).instantiate()
	return _surfaces_of(root)

func _surfaces_of(root: Node) -> Array:
	var out := []
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var nd: Node = mi
		while nd != root and nd is Node3D:
			xf = (nd as Node3D).transform * xf
			nd = nd.get_parent()
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			var a: Array = mesh.surface_get_arrays(s)
			var m: Material = mesh.surface_get_material(s)
			var p := PackedVector3Array()
			var n := PackedVector3Array()
			var src: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var srcn: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
			for i in src.size():
				p.append(xf * src[i])
				n.append((xf.basis * srcn[i]).normalized())
			var tan := PackedVector4Array()
			var srct = a[Mesh.ARRAY_TANGENT]
			if srct != null:
				for i in src.size():
					var tv: Vector3 = (xf.basis * Vector3(srct[i * 4], srct[i * 4 + 1], srct[i * 4 + 2])).normalized()
					tan.append(Vector4(tv.x, tv.y, tv.z, srct[i * 4 + 3]))
			out.append({"name": m.resource_name if m else "", "part": str(mi.name), "p": p, "n": n, "uv": a[Mesh.ARRAY_TEX_UV],
				"uv2": a[Mesh.ARRAY_TEX_UV2] if a[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array(), "idx": a[Mesh.ARRAY_INDEX], "t": tan})
	root.free()
	return out

func _is_card(nm: String) -> bool:
	for k in CARD_PREFIX:
		if nm.begins_with(k):
			return true
	return false

## Joint positions from the middle model (every part sits at its joint).
func _joints(t: String) -> Dictionary:
	var root: Node = (load(Crowd.MODEL % t) as PackedScene).instantiate()
	var out := {}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var nd: Node = mi
		while nd != root and nd is Node3D:
			xf = (nd as Node3D).transform * xf
			nd = nd.get_parent()
		out[str(mi.name).get_slice(".", 0)] = xf.origin
	root.free()
	return out

# ------------------------------------------------------------------ shoulders
## The left shoulder seen from the front: the outer edge and the upper outline near it. A T5 tube top
## (a flat cap at the shoulder) keeps the outline up to the edge; a deltoid rounds it off.
func _shoulder_drop(surfs: Array, sh: Vector3) -> Dictionary:
	var tris := []   # [a, b, c] seen from the front, in the shoulder's slab (front to back)
	var x_out := 0.0
	for s in surfs:
		if _is_card(s["name"]):
			continue
		var p: PackedVector3Array = s["p"]
		var idx: PackedInt32Array = s["idx"]
		for f in range(0, idx.size(), 3):
			var a: Vector3 = p[idx[f]]
			var b: Vector3 = p[idx[f + 1]]
			var c: Vector3 = p[idx[f + 2]]
			var m := (a + b + c) / 3.0
			if m.x < 0.02 or absf(m.z - sh.z) > 0.05 or m.y < sh.y - 0.1 or m.y > sh.y + 0.07:
				continue
			tris.append([Vector2(a.x, a.y), Vector2(b.x, b.y), Vector2(c.x, c.y)])
			if m.y > sh.y - 0.06:
				x_out = maxf(x_out, maxf(a.x, maxf(b.x, c.x)))
	# the upper outline at x: the highest crossing of the vertical line with a triangle's edges
	var env := func(x: float) -> float:
		var y := -1e9
		for t in tris:
			for e in 3:
				var u: Vector2 = t[e]
				var v: Vector2 = t[(e + 1) % 3]
				if (u.x - x) * (v.x - x) <= 0.0 and absf(v.x - u.x) > 1e-7:
					y = maxf(y, lerpf(u.y, v.y, (x - u.x) / (v.x - u.x)))
		return y
	# outward from beside the collar: the outline should only fall (the trapezius slope, then over
	# the deltoid); a T5 tube top climbs back up at the arm (the pad)
	var x0 := sh.x * 0.58
	var lo := 1e9
	var rise := 0.0
	var x := x0
	while x < x_out - 0.01:
		var y: float = env.call(x)
		if y > -1e8:
			lo = minf(lo, y)
			rise = maxf(rise, y - lo)
		x += 0.0025
	var y0: float = env.call(x0)
	var y1: float = env.call(sh.x)
	return {"x_out": x_out, "rise": rise, "slope": rad_to_deg(atan2(y0 - y1, sh.x - x0)), "y0": y0 - sh.y, "y1": y1 - sh.y}

func test_shoulders_are_rounded_not_blocks() -> void:
	for t in SHOULDERED:
		var j := _joints(t)
		var sh: Vector3 = j["UpperArm_L"]
		for which in [["film", Crowd.MODEL_FILM % t], ["mid", Crowd.MODEL % t], ["far", Crowd.MODEL_LOD % t]]:
			var r := _shoulder_drop(_surfaces(which[1]), sh)
			print("    %s %s: outline %+.0f mm beside the collar, %+.0f mm over the joint: slope %.0f deg, climbs %.1f mm toward the arm" % [
				t, which[0], r["y0"] * 1000.0, r["y1"] * 1000.0, r["slope"], r["rise"] * 1000.0])
			assert_true(r["rise"] <= 0.004, "%s %s: no pad, the outline does not climb toward the arm (%.1f mm)" % [t, which[0], r["rise"] * 1000.0])
			assert_true(r["slope"] >= 10.0, "%s %s: the shoulders slope down from the neck (%.0f deg)" % [t, which[0], r["slope"]])

# ------------------------------------------------------------------ clothes
const LAYERS := {"colonist": "Vest", "fox": "Vest", "porter": "Apron", "raccoon": "Apron", "trader": "SatchelStrap",
	"rabbit": "SatchelStrap"}

func test_layered_pieces_per_kind() -> void:
	for t in LAYERS:
		var names := {}
		for s in _surfaces(Crowd.MODEL_FILM % t):
			names[s["name"]] = true
		assert_true(names.has(LAYERS[t]), "%s wears its layer (%s); has %s" % [t, LAYERS[t], names.keys()])
	var kit := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../tools/blender/filmkit.py"))
	assert_true(kit.contains("\"layers\""), "the layers are per kind in KIND_LOOK")

## Radius bumps of the left trouser leg along its length (folds gathering): local maxima of the mean
## distance from the leg's axis, slice by slice (4 mm), at least `prom` above their neighbours.
func _folds(pts: PackedVector3Array, y0: float, y1: float, prom: float) -> int:
	# the mean distance from the leg's middle in 3 mm slices, bottom to top (empty slices skipped: the
	# rings are a few millimetres apart); a fold is a slice standing out from the ones beside it
	var rs := []
	var y := y0
	while y < y1:
		var c := Vector2.ZERO
		var g := []
		for q in pts:
			if q.y >= y and q.y < y + 0.003:
				g.append(q)
				c += Vector2(q.x, q.z)
		y += 0.003
		if g.size() < 6:
			continue
		c /= g.size()
		var r := 0.0
		for q in g:
			r += Vector2(q.x, q.z).distance_to(c)
		rs.append(r / g.size())
	var n := 0
	for i in range(1, rs.size() - 1):
		var lo := minf(rs[maxi(i - 2, 0)], rs[mini(i + 2, rs.size() - 1)])
		if rs[i] >= rs[i - 1] and rs[i] >= rs[i + 1] and rs[i] - lo >= prom:
			n += 1
	return n

func test_trousers_gather_at_knee_and_ankle() -> void:
	for t in ["colonist", "trader", "porter", "fox"]:
		var j := _joints(t)
		var knee: Vector3 = j["Shin_L"]
		var hip: Vector3 = j["Thigh_L"]
		var pts := PackedVector3Array()
		var back := PackedVector3Array()   # the back of the leg (behind the knee: no kneecap there)
		var lo := 1e9
		for s in _surfaces(Crowd.MODEL_FILM % t):
			var nm: String = s["name"]
			if not (nm.begins_with("Cloth") or nm.begins_with("Trousers") or nm.begins_with("Leggings")) or nm.begins_with("ClothBVest"):
				continue
			for q: Vector3 in s["p"]:
				if q.x > 0.015 and q.y < hip.y - 0.05 and absf(q.x - knee.x) < 0.09:
					pts.append(q)
					lo = minf(lo, q.y)
					if q.z < knee.z:
						back.append(q)
		var boot := -1e9
		for s in _surfaces(Crowd.MODEL_FILM % t):
			if str(s["name"]).begins_with("Boot"):
				for q: Vector3 in s["p"]:
					if q.x > 0.015 and q.y < knee.y:
						boot = maxf(boot, q.y)
		lo = maxf(lo, boot)
		var ankle := _folds(pts, lo + 0.004, lo + 0.12, 0.0012)
		var hem := lo
		var at_knee := _folds(back, knee.y - 0.07, knee.y + 0.07, 0.0012)
		print("    %s: %d folds above the hem (%.3f m, over the boot %.3f), %d behind the knee" % [t, ankle, hem, boot, at_knee])
		assert_true(ankle >= 2, "%s: the trouser leg stacks folds above the shoe (%d)" % [t, ankle])
		assert_true(at_knee >= 3, "%s: folds gather behind the knee (%d)" % [t, at_knee])

# ------------------------------------------------------------------ neck seam
static func _lin(c: Color) -> Vector3:
	var v := Vector3(c.r, c.g, c.b)
	return v * (v * (v * 0.305306011 + Vector3.ONE * 0.682171111) + Vector3.ONE * 0.012522878)

static func _lum(v: Vector3) -> float:
	return v.x * 0.3 + v.y * 0.59 + v.z * 0.11

func _png(path: String) -> Image:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	return img

func _at(img: Image, uv: Vector2) -> Color:
	return img.get_pixel(clampi(int(uv.x * img.get_width()), 0, img.get_width() - 1), clampi(int(uv.y * img.get_height()), 0, img.get_height() - 1))

## The feather of the face tile's lower edge, read from the shader (the emulation below uses the
## shader's own numbers): smoothstep(lo, hi, fr.y), none = [2, 3].
func _feather() -> Vector2:
	var src := FileAccess.get_file_as_string("res://shaders/crowd_film.gdshaderinc")
	var re := RegEx.new()
	re.compile("fe = smoothstep\\(([0-9.]+), ([0-9.]+), fr\\.y\\)")
	var m := re.search(src)
	return Vector2(float(m.get_string(1)), float(m.get_string(2))) if m else Vector2(2.0, 3.0)

## The film shader's skin brightness (albedo x ambient occlusion) of a vertex, emulated on the CPU:
## the face tile in the island (feathered into the kind's bake at the lower edge), the kind's bake x 0.9
## elsewhere.
func _skin_lum(uv: Vector2, kind_alb: Image, kind_orm: Image, face_alb: Image, tile: int, fe: Vector2) -> float:
	var rect: Vector4 = Crowd.FACE_RECT
	var fr := Vector2((uv.x - rect.x) / (rect.z - rect.x), (uv.y - rect.y) / (rect.w - rect.y))
	var kc := _lin(_at(kind_alb, uv)) * 0.9
	var kao := _at(kind_orm, uv).r
	var body := _lum(kc) * kao
	if fr.x < 0.0 or fr.x > 1.0 or fr.y < 0.0 or fr.y > 1.0:
		return body
	var g: Vector2 = Crowd.FACE_GRID
	var cell := Vector2(tile % int(g.x), tile / int(g.x))
	var fuv := (cell + fr.clamp(Vector2(0.004, 0.004), Vector2(0.996, 0.996))) / g
	var fa := _at(face_alb, fuv)
	var face := _lum(_lin(fa)) * fa.a
	var w := smoothstep(fe.x, fe.y, fr.y)
	return lerpf(face, body, w)

func _in_rect(uv: Vector2) -> bool:
	var r: Vector4 = Crowd.FACE_RECT
	return uv.x >= r.x and uv.x <= r.z and uv.y >= r.y and uv.y <= r.w

## Brightness at the seam from either side: a line fitted to (height, brightness) of the vertices on
## that side, read at the seam (a gradient toward the collar is not a step).
func _at_seam(pts: Array) -> float:
	var n := float(pts.size())
	var sx := 0.0
	var sy := 0.0
	var sxx := 0.0
	var sxy := 0.0
	for q in pts:
		sx += q.x
		sy += q.y
		sxx += q.x * q.x
		sxy += q.x * q.y
	var d := n * sxx - sx * sx
	if n < 3.0 or absf(d) < 1e-12:
		return sy / maxf(n, 1.0)
	var b := (n * sxy - sx * sy) / d
	return (sy - b * sx) / n

func test_neck_seam_has_no_step_or_band() -> void:
	var fe := _feather()
	var face_alb := _png(Crowd.FACE_ALBEDO)
	for t in HUMANS:
		var kind_alb := _png(Crowd.TEX % [t, "albedo"])
		var kind_orm := _png(Crowd.TEX % [t, "orm"])
		var surfs := _surfaces(Crowd.MODEL_FILM % t)
		# the head's lowest ring (the island's lowest vertices): the seam; the throat's axis
		var seam := 1e9
		for s in surfs:
			if str(s["name"]).begins_with("Skin"):
				for i in (s["p"] as PackedVector3Array).size():
					if _in_rect(s["uv"][i]):
						seam = minf(seam, s["p"][i].y)
		var hj: Vector3 = _joints(t)["Head"]   # the neck's axis: under the head's joint
		var cx := Vector2(hj.x, hj.z)
		var head := []   # [dy, uv] of the head (island) and the body's neck near the seam, the throat's front
		var body := []
		for s in surfs:
			if not str(s["name"]).begins_with("Skin"):
				continue
			for i in (s["p"] as PackedVector3Array).size():
				var q: Vector3 = s["p"][i]
				var dy := q.y - seam
				if absf(dy) > 0.018 or q.z - cx.y < 0.02 or absf(q.x - cx.x) > 0.035:
					continue
				if _in_rect(s["uv"][i]) and dy >= -0.0002:
					head.append([dy, s["uv"][i], q, s["n"][i]])
				elif not _in_rect(s["uv"][i]) and dy < 0.0:
					body.append([dy, s["uv"][i], q, s["n"][i]])
		# a seam inside the collar (or the garment's neck) is out of sight: its brightness does not matter
		var cover := -1e9
		for s in surfs:
			var nm: String = s["name"]
			if nm.begins_with("Skin") or _is_card(nm) or nm.begins_with("Hair"):
				continue
			for q: Vector3 in s["p"]:
				if q.z > cx.y and Vector2(q.x - cx.x, q.z - cx.y).length() < 0.08 and q.y < seam + 0.06:
					cover = maxf(cover, q.y)
		var covered := cover > seam + 0.003
		print("    %s: the seam %s (collar top %+.1f mm)" % [t, "inside the collar" if covered else "in sight", (cover - seam) * 1000.0])
		for tile in Crowd.FACE_SETS[t]:
			if covered:
				break
			var la := []
			var lb := []
			for e in head:
				la.append(Vector2(e[0], _skin_lum(e[1], kind_alb, kind_orm, face_alb, int(tile), fe)))
			for e in body:
				lb.append(Vector2(e[0], _skin_lum(e[1], kind_alb, kind_orm, face_alb, int(tile), fe)))
			var ya := _at_seam(la)
			var yb := _at_seam(lb)
			var step := absf(ya / maxf(yb, 1e-4) - 1.0)
			if int(tile) == int(Crowd.FACE_SETS[t][0]):
				print("    %s face %d: at the seam %.3f from above, %.3f from below (%d / %d vertices): step %.0f %%" % [t, tile, ya, yb, la.size(), lb.size(), step * 100.0])
			assert_true(step < 0.06, "%s face %d: no bright band or dark line at the neck (%.0f %%)" % [t, tile, step * 100.0])
		# the neck under the head: flush with the head's lowest ring, not standing out (a lit ledge)
		var ledge := 0.0
		for e in body:
			var q: Vector3 = e[2]
			if e[0] < -0.005:
				continue
			var a := atan2(q.x - cx.x, q.z - cx.y)
			var rh := -1.0
			var best := 1e9
			for h in head:
				var hq: Vector3 = h[2]
				if h[0] > 0.004:
					continue
				var d := absf(angle_difference(a, atan2(hq.x - cx.x, hq.z - cx.y)))
				if d < best:
					best = d
					rh = Vector2(hq.x - cx.x, hq.z - cx.y).length()
			if best < 0.15:
				ledge = maxf(ledge, Vector2(q.x - cx.x, q.z - cx.y).length() - rh)
		# and its shading normals carry on the head's (a top ring turned up catches the sky: a bright line)
		var nh := 0.0
		var nb := 0.0
		var ch := 0
		var cb := 0
		for e in head:
			if e[0] < 0.005:
				nh += (e[3] as Vector3).y
				ch += 1
		for e in body:
			if e[0] > -0.005:
				nb += (e[3] as Vector3).y
				cb += 1
		var tilt := absf(nh / maxi(ch, 1) - nb / maxi(cb, 1))
		print("    %s: the neck stands %.1f mm out of the head's lowest ring; normals differ by %.2f in rise" % [t, ledge * 1000.0, tilt])
		assert_true(tilt < 0.12, "%s: the neck's normals carry on the head's at the seam (%.2f)" % [t, tilt])
		assert_true(ledge < 0.0012, "%s: no ledge where the head meets the neck (%.1f mm)" % [t, ledge * 1000.0])

func _mean(a: Array) -> float:
	var s := 0.0
	for x in a:
		s += x
	return s / maxf(a.size(), 1)

# ------------------------------------------------------------------ hair
## Welded connected components of a surface (cards, bands): lists of vertex indices.
func _components(s: Dictionary) -> Array:
	var p: PackedVector3Array = s["p"]
	var parent := PackedInt32Array()
	parent.resize(p.size())
	for i in p.size():
		parent[i] = i
	var find := func(i: int) -> int:
		while parent[i] != i:
			parent[i] = parent[parent[i]]
			i = parent[i]
		return i
	var weld := {}
	for i in p.size():
		var key := Vector3i(roundi(p[i].x * 20000.0), roundi(p[i].y * 20000.0), roundi(p[i].z * 20000.0))
		if weld.has(key):
			parent[find.call(i)] = find.call(weld[key])
		else:
			weld[key] = i
	var idx: PackedInt32Array = s["idx"]
	for f in range(0, idx.size(), 3):
		var a: int = find.call(idx[f])
		parent[find.call(idx[f + 1])] = a
		parent[find.call(idx[f + 2])] = a
	var groups := {}
	for i in p.size():
		var r: int = find.call(i)
		if not groups.has(r):
			groups[r] = []
		groups[r].append(i)
	return groups.values()

func test_hairline_is_broken_not_a_cap() -> void:
	for t in ["colonist", "porter"]:
		var surfs := _surfaces(Crowd.MODEL_FILM % t)
		var head: Vector3 = _joints(t)["Head"]
		var cap: Dictionary = {}
		var skin := PackedVector3Array()
		var skin_n := PackedVector3Array()
		var cards := PackedVector3Array()
		for s in surfs:
			var nm: String = s["name"]
			if nm == "Hair" or nm.begins_with("Hair."):
				cap = s
			elif nm.begins_with("Skin") and not nm.begins_with("SkinLid"):
				for i in (s["p"] as PackedVector3Array).size():
					if s["p"][i].y > head.y:
						skin.append(s["p"][i])
						skin_n.append(s["n"][i])
			elif nm.begins_with("HairCard"):
				cards.append_array(s["p"])
		assert_false(cap.is_empty(), "%s: a hair cap" % t)
		# the cap's boundary edges on the forehead and the temples
		var idx: PackedInt32Array = cap["idx"]
		var p: PackedVector3Array = cap["p"]
		var keyf := func(q: Vector3) -> Vector3i: return Vector3i(roundi(q.x * 20000.0), roundi(q.y * 20000.0), roundi(q.z * 20000.0))
		var count := {}
		for f in range(0, idx.size(), 3):
			for e in 3:
				var a: Vector3i = keyf.call(p[idx[f + e]])
				var b: Vector3i = keyf.call(p[idx[f + (e + 1) % 3]])
				var key := [a, b] if str(a) < str(b) else [b, a]
				count[key] = count.get(key, 0) + 1
		var edge := {}
		for f in range(0, idx.size(), 3):
			for e in 3:
				var i0: int = idx[f + e]
				var i1: int = idx[f + (e + 1) % 3]
				var a: Vector3i = keyf.call(p[i0])
				var b: Vector3i = keyf.call(p[i1])
				var key := [a, b] if str(a) < str(b) else [b, a]
				if count[key] == 1:
					edge[a] = p[i0]
					edge[b] = p[i1]
		var front := []
		for q: Vector3 in edge.values():
			var az := atan2(q.x - head.x, q.z - head.z)
			if absf(az) < deg_to_rad(75.0) and q.y > head.y + 0.05:
				front.append([az, q])
		front.sort_custom(func(a, b): return a[0] < b[0])
		# irregularity: the hairline against a smooth (quadratic) fit over the azimuth
		var sx := [0.0, 0.0, 0.0, 0.0, 0.0]
		var sy := [0.0, 0.0, 0.0]
		for e in front:
			var x: float = e[0]
			var y: float = e[1].y
			for k in 5:
				sx[k] += pow(x, k)
			for k in 3:
				sy[k] += y * pow(x, k)
		var M := Basis(Vector3(sx[0], sx[1], sx[2]), Vector3(sx[1], sx[2], sx[3]), Vector3(sx[2], sx[3], sx[4]))
		var co: Vector3 = M.inverse() * Vector3(sy[0], sy[1], sy[2]) if absf(M.determinant()) > 1e-12 else Vector3.ZERO
		var sd := 0.0
		for e in front:
			var x: float = e[0]
			var r: float = e[1].y - (co.x + co.y * x + co.z * x * x)
			sd += r * r
		sd = sqrt(sd / maxf(front.size(), 1))
		# the cap's edge sits on the scalp (a thick edge reads as a helmet's rim)
		var rim := 0.0
		for e in front:
			var q: Vector3 = e[1]
			var best := 1e9
			var lift := 0.0
			for i in skin.size():
				var d := q.distance_squared_to(skin[i])
				if d < best:
					best = d
					lift = (q - skin[i]).dot(skin_n[i])
			rim = maxf(rim, lift)
		# cards over the edge: strands below the cap's line on the forehead
		var over := 0
		for q in cards:
			var az := atan2(q.x - head.x, q.z - head.z)
			if absf(az) > deg_to_rad(60.0) or q.y < head.y + 0.03:
				continue
			var line := 1e9
			var bd := 1e9
			for e in front:
				var d := absf(angle_difference(az, e[0]))
				if d < bd:
					bd = d
					line = e[1].y
			if q.y < line - 0.004:
				over += 1
		print("    %s: hairline %d edge points, irregular %.1f mm, cap edge %.1f mm off the scalp, %d card points over the edge" % [t, front.size(), sd * 1000.0, rim * 1000.0, over])
		assert_true(front.size() >= 24, "%s: a hairline drawn finely enough to break (%d points)" % [t, front.size()])
		assert_true(sd >= 0.0015, "%s: a broken hairline (%.1f mm)" % [t, sd * 1000.0])
		assert_true(rim <= 0.0025, "%s: the cap's edge lies on the scalp (%.1f mm)" % [t, rim * 1000.0])
		assert_true(over >= 60, "%s: hair cards cross the hairline (%d)" % [t, over])

## The trader's head wrap: bands of cloth that wind round the head at different tilts (they cross)
## and a knot, not rings stacked level.
func test_head_wrap_is_wound_cloth() -> void:
	var bands := []
	var knot := false
	for s in _surfaces(Crowd.MODEL_FILM % "trader"):
		var nm: String = s["name"]
		if nm.begins_with("ClothBWrapKnot"):
			knot = true
		if not nm.begins_with("ClothBWrap") or nm.begins_with("ClothBWrapKnot"):
			continue
		for comp in _components(s):
			if comp.size() < 30:
				continue
			var c := Vector3.ZERO
			for i in comp:
				c += s["p"][i]
			c /= comp.size()
			var cov := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
			for i in comp:
				var d: Vector3 = s["p"][i] - c
				cov.x += d * d.x
				cov.y += d * d.y
				cov.z += d * d.z
			# the plane's normal: the smallest eigenvector (power iteration on trace - C)
			var tr := cov.x.x + cov.y.y + cov.z.z
			var v := Vector3(0.1, 1.0, 0.2).normalized()
			for it in 60:
				v = (Vector3(tr * v.x, tr * v.y, tr * v.z) - cov * v).normalized()
			if v.y < 0.0:
				v = -v
			bands.append(v)
	var tilted := 0
	var left := false
	var right := false
	for v: Vector3 in bands:
		var tilt := rad_to_deg(acos(clampf(v.y, -1.0, 1.0)))
		if tilt >= 12.0:
			tilted += 1
			var lateral := v.x if absf(v.x) > absf(v.z) else v.z
			left = left or lateral > 0.0
			right = right or lateral < 0.0
	print("    trader wrap: %d bands, %d tilted, knot %s" % [bands.size(), tilted, knot])
	assert_true(bands.size() >= 3, "the wrap is wound in bands (%d)" % bands.size())
	assert_true(tilted >= 2 and left and right, "the bands cross at different tilts")
	assert_true(knot, "the wrap is tied in a knot")

# ------------------------------------------------------------------ fur
func test_fur_cards_are_fine_and_directional() -> void:
	for t in ANIMALS:
		var head: Vector3 = _joints(t)["Head"]
		var widths := []
		var aspects := []
		for s in _surfaces(Crowd.MODEL_FILM % t):
			if not str(s["name"]).begins_with("FurCard"):
				continue
			var p: PackedVector3Array = s["p"]
			var idx: PackedInt32Array = s["idx"]
			for comp in _components(s):
				if p[comp[0]].y < head.y:
					continue
				var area := 0.0
				var inside := {}
				for i in comp:
					inside[i] = true
				for f in range(0, idx.size(), 3):
					if inside.has(idx[f]):
						area += 0.5 * (p[idx[f + 1]] - p[idx[f]]).cross(p[idx[f + 2]] - p[idx[f]]).length()
				var L := 0.0
				for a in comp:
					for b in comp:
						L = maxf(L, p[a].distance_to(p[b]))
				if L > 0.0:
					widths.append(area / L)
					aspects.append(L * L / maxf(area, 1e-9))
		widths.sort()
		aspects.sort()
		var w: float = widths[widths.size() / 2]
		var asp: float = aspects[aspects.size() / 2]
		print("    %s: %d head fur cards, median width %.1f mm, length / width %.1f" % [t, widths.size(), w * 1000.0, asp])
		assert_true(widths.size() >= 500, "%s: dense fur (%d cards)" % [t, widths.size()])
		assert_true(w <= 0.0035, "%s: fine cards, not flakes (%.1f mm)" % [t, w * 1000.0])
		assert_true(asp >= 4.0, "%s: long thin strands (%.1f)" % [t, asp])

## The fox's white: on the lips, the chin and the throat, not up the muzzle's sides to the eyes.
func test_fox_white_stays_on_the_lips() -> void:
	var alb := _png(Crowd.TEX % ["fox", "albedo"])
	var orm := _png(Crowd.TEX % ["fox", "orm"])
	var surfs := _surfaces(Crowd.MODEL_FILM % "fox")
	var head: Vector3 = _joints("fox")["Head"]
	var eye := Vector3.ZERO
	var ne := 0
	var nose := Vector3(0, 0, -1e9)
	for s in surfs:
		var nm: String = s["name"]
		for q: Vector3 in s["p"]:
			if q.y < head.y:
				continue
			if nm.begins_with("EyeWhite"):
				eye += q
				ne += 1
			if not _is_card(nm) and q.z > nose.z:
				nose = q
	eye /= maxi(ne, 1)
	var white := 0
	var all := 0
	for s in surfs:
		var nm: String = s["name"]
		if not nm.begins_with("Skin"):
			continue
		for i in (s["p"] as PackedVector3Array).size():
			var q: Vector3 = s["p"][i]
			# the muzzle's top and sides between the eyes and the nose, above the upper lip (1.2 cm under the nose tip)
			if q.z < eye.z + 0.015 or q.z > nose.z - 0.02 or q.y < nose.y - 0.012 or q.y > eye.y or absf(q.x) > 0.04:
				continue
			var c := _at(alb, s["uv"][i])
			all += 1
			if _at(orm, s["uv"][i]).b > 0.5 and c.v > 0.62 and c.s < 0.3:   # a pale marking, untinted
				white += 1
	var f := float(white) / maxf(all, 1)
	print("    fox: %d of %d muzzle points white (%.0f %%)" % [white, all, f * 100.0])
	assert_true(all >= 30, "the fox's muzzle is measured (%d points)" % all)
	assert_true(f <= 0.2, "the fox's muzzle is red above the lips (%.0f %% white)" % (f * 100.0))

# ------------------------------------------------------------------ light
const NT := preload("res://scripts/world/novaterra.gd")

func _hub(q: String) -> Node:
	expect_error("material_get_instance_shader_parameters")
	expect_error("instance_set_shader_parameter")
	GameState.reset()
	GameState.run_seed = 1234
	GameState.quality = q
	GameState.forced_time = "night"
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	return w

func test_city_character_fill_light() -> void:
	var src := FileAccess.get_file_as_string("res://shaders/crowd_film.gdshaderinc")
	assert_true(src.contains("uniform float fill"), "the film shader has a character fill")
	assert_true(float(NT.FILM.get("fill_night", 0.0)) > float(NT.FILM.get("fill_day", 0.0)), "more fill at night")
	assert_true(float(NT.FILM.get("fill_day", 0.0)) > 0.0, "a fill by day (backlit faces)")
	var w = await _hub("high")
	var c: Crowd = w.find_child("Crowd", true, false)
	var mats := 0
	for t in c._film_src:
		var m: ShaderMaterial = c._film_src[t]["mats"][0]
		var fv = m.get_shader_parameter("fill")
		assert_near(float(fv) if fv != null else -1.0, float(NT.FILM.get("fill_night", -1.0)), 1e-4, "%s: the night fill" % t)
		mats += 1
	assert_true(mats >= 6, "the city's film materials carry the fill (%d)" % mats)
	w.queue_free()
	await tree.process_frame
	# low quality: the film shader is not used at all (no new variant, no cost)
	var lw = await _hub("low")
	var lc: Crowd = lw.find_child("Crowd", true, false)
	assert_true(lc._film_src.is_empty(), "no film materials at low quality")
	lw.queue_free()
	await tree.process_frame
	GameState.forced_time = ""

# ------------------------------------------------------------------ the face tile's cell
## The review: `mod(tile, face_grid.x)` and `floor(tile / face_grid.x)` divide floats; GLSL ES allows
## 2.5 ULP on a division and many GPUs take a reciprocal, so 5 / 5 can be 0.99999994 (row 0, column 5:
## off the atlas). The cell must come from integer arithmetic.
static func _cell_float(tile: float, gx: float, eps: float) -> Vector2:
	var q := tile / gx * (1.0 - eps)   # a division that comes out one ULP low
	return Vector2(tile - gx * floorf(q), floorf(q))

static func _cell_int(tile: float, gx: float) -> Vector2:
	var ti := int(tile + 0.5)
	var g := int(gx + 0.5)
	return Vector2(float(ti - (ti / g) * g), float(ti / g))

func test_face_tile_cell_in_integers() -> void:
	# the old form breaks for tile 5 on a reciprocal division; the integer form does not
	assert_true(_cell_float(5.0, 5.0, 1e-7) != Vector2(0, 1), "the float form lands off the atlas for tile 5")
	for tile in 10:
		assert_eq(_cell_int(float(tile), 5.0), Vector2(tile % 5, tile / 5), "tile %d's cell" % tile)
	var src := FileAccess.get_file_as_string("res://shaders/crowd_film.gdshaderinc")
	assert_false(src.contains("mod(tile, face_grid"), "no float mod of the tile")
	assert_false(src.contains("tile / face_grid"), "no float division of the tile")
	assert_true(src.contains("int ti = int(tile + 0.5)"), "the tile as an integer")
	assert_true(src.contains("ti - (ti / gx) * gx"), "the column in integer arithmetic")

# ------------------------------------------------------------------ the face tiles fit the head mesh
## T10c regression: the face tiles are tangent-space maps baked against one head grid; T10c made the grid
## coarser (face rows 0.011 -> 0.0125, columns 36 -> 32) and cut the neck lower without baking them again,
## and their corrections for the old grid's facets landed in the wrong places: white streaks on the cheeks,
## under the nose, at the lips and on the chin (gone with the tiles' normal map off: FILM_DEBUG=noface_n).
## The tiles record the grid they were baked against (city_faces.json, written with them), the characters
## the grid they are built on (city_heads.json, written with them); the two must be the same grid.
## (A CPU emulation of the shading did not separate the two cases: its error is a few degrees, which a
## grazing key light shows and a smoothness measure does not.)
func test_face_tiles_fit_the_head_mesh() -> void:
	var faces = JSON.parse_string(FileAccess.get_file_as_string("res://data/city_faces.json"))
	var heads = JSON.parse_string(FileAccess.get_file_as_string("res://data/city_heads.json"))
	assert_true(faces is Dictionary and faces.has("head_grid"), "the tiles record the head grid they were baked against")
	assert_true(heads is Dictionary and heads.has("head_grid"), "the characters record the head grid they are built on")
	if not (faces is Dictionary and heads is Dictionary and faces.has("head_grid") and heads.has("head_grid")):
		return
	var tg: Dictionary = faces["head_grid"]
	var hg: Dictionary = heads["head_grid"]
	print("    face tiles baked on %s; heads built on %s" % [tg, hg])
	for k in ["row_step", "front_cols", "cut_z", "v_neck", "island"]:
		assert_true(tg.has(k) and hg.has(k) and absf(float(tg[k]) - float(hg[k])) < 1e-6,
			"the tiles and the heads share the grid's %s (%s vs %s)" % [k, tg.get(k), hg.get(k)])

## v4.3 (#21): the face tiles are sampled inside the face island only (two anisotropic samples per
## fragment were paid by cloth, hair and the animal-folk too): their UV's derivatives are taken before any
## branch (defined in uniform control flow) and the samples are textureGrad calls inside the island's branch.
func test_face_tiles_sampled_only_in_the_face() -> void:
	var src := FileAccess.get_file_as_string("res://shaders/crowd_film.gdshaderinc")
	assert_false(src.contains("texture(face_albedo"), "no face albedo sample outside the island")
	assert_false(src.contains("texture(face_normal"), "no face normal sample outside the island")
	var dx := src.find("vec2 fdx = dFdx(fuv);")
	var dy := src.find("vec2 fdy = dFdy(fuv);")
	var first_branch := src.find("if (cls < 0.1)")
	var island := src.find("if (inface > 0.5) {")
	var ga := src.find("textureGrad(face_albedo, fuv, fdx, fdy)")
	var gn := src.find("textureGrad(face_normal, fuv, fdx, fdy)")
	assert_true(dx >= 0 and dy >= 0 and dx < first_branch and dy < first_branch, "the derivatives before any branch")
	assert_true(island >= 0 and ga > island and gn > island, "the samples inside the face island's branch")
	var close := src.find("\n\t\t}", island)
	assert_true(ga < close and gn < close, "and not after it")
	assert_true(src.contains("fe = smoothstep(0.82, 0.88, fr.y)") and src.contains("fc = smoothstep(0.9, 0.97, fr.y)"), "the neck feather kept")
