class_name CrowdJobs
extends MultiMeshInstance3D
## v4.8 M2: the job of the market's people above their heads. The words are one baked picture
## (jobs.png, tools/make_job_tags.py: a tile per job in the order of ALL) and all the marks are one
## MultiMesh, so the whole crowd costs one draw. Only the people near the camera are marked, the nearer
## ones over the farther; the shader turns the marks to the camera and keeps their size on the screen
## in the middle distance.
## v4.9: no mark lies over another, over a vendor's name or over what a vendor says: of two that would, the
## nearer stays (keep_apart), and the one that is shown keeps its place while they pass each other.

const SHADER := preload("res://shaders/crowd_jobs.gdshader")
const PICTURE := "res://assets/textures/city/jobs.png"
const COLS := 4
const TILE := Vector2i(256, 48)
const FONT_PX := 34
const PAD_PX := 30.0           # the plate is this much wider than its word
const METRE := 1.0 / 160.0     # of a tile's pixel, 5 m away
const CLEAR := 10.0            # m from the camera: quite clear up to here ...
const GONE := 13.0             # ... and gone from here on
const MOST := 20               # marks at once
const LIFT := 0.1              # m between the head and the plate
const VENDOR_GROW := 1.4       # a vendor's mark grows less with the distance: the name stands above it
const GROW := 1.8
const LEAST := 0.2             # nearer than 5 m a mark shrinks with the distance, down to this share (v4.9: it
                               # keeps its size on the screen; at 0.7 who stood beside the camera filled it)
const VENDOR_PULL := 3.5       # m: a vendor's mark is not hidden by what is this near before it: the stall's own
const HOLD := 1.0              # m: how much nearer a mark that is shown counts than one that is not
const GAP := 0.1               # of a mark's height: free space around it
const PULL := 0.3              # awning and sign (3.3 m from the vendor to its front edge)

## Rebuild the picture after a change here: python3 tools/make_job_tags.py
const ALL: Array[String] = [
	"온실 농부", "지질 탐사원", "건축 기사", "물 관리사", "선생님", "의사",
	"무역 상인", "요리사", "재단사", "사서",
	"외계 여행자", "통역사", "외교관", "음악가",
	"화물 운반원", "착륙장 신호원", "창고 관리원",
	"로봇 정비사", "전기 기사", "재활용 기사",
	"사진 기자", "천문 관측원", "화가",
	"우편 배달원", "소포 배달원", "날씨 예보관",
	"과일 상인", "수정 세공사", "과자 장수", "유리 공예가", "지도 제작자", "향신료 상인",
	"로봇 수리공", "사진사", "기념품 상인", "장비 상인", "시계공", "엽서 화가",
]
## The jobs of each kind of citizen: what they wear and do in the market fits them (Crowd.PREFS).
const OF := {
	"colonist": ["온실 농부", "지질 탐사원", "건축 기사", "물 관리사", "선생님", "의사"],
	"trader": ["무역 상인", "요리사", "재단사", "사서"],
	"alien": ["외계 여행자", "통역사", "외교관", "음악가"],
	"porter": ["화물 운반원", "착륙장 신호원", "창고 관리원"],
	"raccoon": ["로봇 정비사", "전기 기사", "재활용 기사"],
	"fox": ["사진 기자", "천문 관측원", "화가"],
	"rabbit": ["우편 배달원", "소포 배달원", "날씨 예보관"],
}

var fixed: Array = []          # {job, pos}: who never walks (the vendors)
var shown: Array = []          # {who (index in the crowd, -1 - k: fixed[k]), d (m), at}, farthest first
var signs: Array[Label3D] = [] # the vendors' names and words: hidden while a nearer mark is before them
var _words := {}               # job -> [tile, plate width in px]
var _signs_size := {}          # label -> [text, size (m)]

## The job of citizen i of kind t: from its own seeded generator, so the crowd's other random picks stay
## as they were.
static func job_for(t: String, i: int, seed_value: int) -> String:
	var of: Array = OF.get(t, [])
	if of.is_empty():
		return ""
	var r := RandomNumberGenerator.new()
	r.seed = seed_value * 7919 + i * 53 + 11
	return of[r.randi() % of.size()]

static func word_px(job: String) -> int:
	return roundi(ModelLib.korean_font().get_string_size(job, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_PX).x)

func _init() -> void:
	name = "Jobs"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## `area`: where the people walk (the bounds of the marks: nothing to work out again as they move).
func setup(area: Rect2, ground: float) -> void:
	for j in ALL.size():
		_words[ALL[j]] = [float(j), word_px(ALL[j]) + PAD_PX]
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("words", load(PICTURE))
	m.set_shader_parameter("tile", Vector2(TILE))
	m.set_shader_parameter("sheet", Vector2(COLS * TILE.x, ceili(float(ALL.size()) / COLS) * TILE.y))
	m.set_shader_parameter("cols", COLS)
	m.set_shader_parameter("metre", METRE)
	m.set_shader_parameter("clear_to", CLEAR)
	m.set_shader_parameter("gone_from", GONE)
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	q.center_offset = Vector3(0, 0.5, 0)   # it stands on its place
	q.material = m
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = q
	multimesh.instance_count = MOST
	multimesh.visible_instance_count = 0
	multimesh.custom_aabb = AABB(Vector3(area.position.x, ground - 5.0, area.position.y), Vector3(area.size.x, 15.0, area.size.y)).grow(4.0)

func fix(at: Vector3, job: String) -> void:
	fixed.append({"job": job, "pos": at})

## Of rectangles in the order of their rank: which stay so that none lies over another. What is dropped
## hides nobody.
static func keep_apart(rects: Array) -> Array:
	var out := []
	var kept: Array[Rect2] = []
	for r: Rect2 in rects:
		var free := not kept.any(func(k: Rect2): return k.intersects(r))
		out.append(free)
		if free:
			kept.append(r)
	return out

## Who is marked now: the nearest MOST within GONE of the camera (the crowd asks every few frames, with
## each person's distance and view worked out: Crowd._lod_pass). `view`: the camera's transform; without
## one (null) nobody gives way.
func choose(people: Array, eye: Vector3, rigs: Dictionary = {}, view = null) -> void:
	var had := {}
	for s in shown:
		had[s["who"]] = true
	shown.clear()
	for i in people.size():
		if people[i]["view"] and people[i]["cam"] < GONE and people[i].has("xf"):
			shown.append({"who": i, "d": people[i]["cam"], "at": _over(people[i], rigs)})
	for k in fixed.size():
		var d := eye.distance_to(fixed[k]["pos"])
		if d < GONE:
			shown.append({"who": -1 - k, "d": d, "at": fixed[k]["pos"]})
	if view != null:
		_make_room(people, eye, view, had)
	shown.sort_custom(func(a, b): return a["d"] > b["d"])
	if shown.size() > MOST:
		shown = shown.slice(shown.size() - MOST)
	multimesh.visible_instance_count = shown.size()
	for k in shown.size():
		var i: int = shown[k]["who"]
		var w: Array = _word(people, i)
		multimesh.set_instance_custom_data(k, Color(w[0], w[1], GROW, PULL) if i >= 0 else Color(w[0], w[1], VENDOR_GROW, VENDOR_PULL))
		multimesh.set_instance_transform(k, Transform3D(Basis(), shown[k]["at"]))

## m a pixel of the picture is `d` m away, as the shader draws it (it holds LEAST as a number).
static func metre_at(d: float, grow: float) -> float:
	return METRE * clampf(d / 5.0, LEAST, grow)

func _word(people: Array, i: int) -> Array:
	return _words[people[i]["job"] if i >= 0 else fixed[-1 - i]["job"]]

func _over(p: Dictionary, rigs: Dictionary) -> Vector3:
	return (p["xf"] as Transform3D) * Vector3(0, float(rigs.get(p["type"], {}).get("top", 1.8)) + LIFT, 0)

## Takes out of `shown` what would lie over something nearer, and hides the vendors' words that would.
func _make_room(people: Array, eye: Vector3, view: Transform3D, had: Dictionary) -> void:
	var all := []   # [rank, what (an entry of `shown` or a label), its place on the screen]
	for s in shown:
		var i: int = s["who"]
		# (the size as the shader draws it)
		var px := metre_at(float(s["d"]), GROW if i >= 0 else VENDOR_GROW)
		var size := Vector2(float(_word(people, i)[1]), TILE.y) * px
		all.append([float(s["d"]) - (HOLD if had.has(i) else 0.0), s, _place(view, s["at"] + view.basis.y * size.y * 0.5, size)])
	for l in signs:
		if not is_instance_valid(l):
			continue
		var at := l.global_position
		var d := eye.distance_to(at)
		if l.visibility_range_end > 0.0 and d > l.visibility_range_end:
			l.visible = true
			continue
		var size := _sign_size(l)
		var up := 0.5 if l.vertical_alignment == VERTICAL_ALIGNMENT_BOTTOM else 0.0
		all.append([d - (HOLD if l.visible else 0.0), l, _place(view, at + view.basis.y * size.y * up, size)])
	all.sort_custom(func(a, b): return a[0] < b[0])
	var stays := keep_apart(all.map(func(a): return a[2]))
	shown.clear()
	for k in all.size():
		if all[k][1] is Label3D:
			all[k][1].visible = stays[k]
		elif stays[k]:
			shown.append(all[k][1])

## Where something of this size that faces the camera is on the screen (tangents of the angles). What is
## behind the camera is nowhere.
static func _place(view: Transform3D, at: Vector3, size: Vector2) -> Rect2:
	var v := view.affine_inverse() * at
	if v.z > -0.1:
		return Rect2()
	var s := size / -v.z
	return Rect2(Vector2(v.x, v.y) / -v.z - s * 0.5, s).grow(s.y * GAP)

func _sign_size(l: Label3D) -> Vector2:
	var had: Array = _signs_size.get(l, ["", Vector2.ZERO])
	if had[0] != l.text:
		var wide := l.width if l.autowrap_mode != TextServer.AUTOWRAP_OFF else -1.0
		had = [l.text, l.font.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_CENTER, wide, l.font_size) * l.pixel_size]
		_signs_size[l] = had
	return had[1]

## Every frame: the marks go with their people. `rigs`: Crowd._rig ("top": the head over the feet).
func follow(people: Array, rigs: Dictionary) -> void:
	for k in shown.size():
		var i: int = shown[k]["who"]
		if i >= 0:
			shown[k]["at"] = _over(people[i], rigs)
			multimesh.set_instance_transform(k, Transform3D(Basis(), shown[k]["at"]))
