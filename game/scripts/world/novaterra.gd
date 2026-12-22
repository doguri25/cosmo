extends Node3D
## World hook for the hub planet Nova Terra: the colony (3dassets.dev CC0 models) and
## three NPC stations — Elena's mission board, Victor's workshop and the specimen lab —
## and the market street with its crowd (v3, market.gd).

const T := "res://assets/thirdparty/"
const SHOP_DIR := "res://assets/models/market/"
## model, position (y from the ground), yaw: Elena's mission board behind her, Victor's workshop
## behind him, the specimen lab's tank counter under the hovering drone.
const SHOPS := [["mission_board", Vector3(-14, 0, 42.6), PI], ["workshop", Vector3(14.5, 0, 43.0), PI],
	["specimen_lab", Vector3(0, 0, 32.0), 0.0]]

## T10b: the city's film light (the main region only; the values are the environment's and the plaza
## lamp's, nothing else). The plaza was lit cyan from every side: the sky gave almost all of the ambient
## light, so the lawn went cyan-green and faces flat. Now the sky gives a part of it and a neutral grey
## the rest (the sun keys, the sky fills: about 3 : 1 on a face), the exposure comes down so the white
## domes keep their detail, and at high quality (the glow pass is already there, so no shader changes)
## a little more contrast, a little less saturation and a grade that takes the most out of the
## green-cyans (the lawn reads as grass, skin and clothes keep their colour). The plaza lamp is warm.
const FILM := {"sky_mix": 0.45, "ambient_day": Color("#ece6da"), "ambient_night": Color("#66739a"), "exposure": 0.95, "white": 6.0,
	"contrast": 1.06, "saturation": 0.92, "green_sat": 0.62, "toe": 0.035, "lamp_day": 1.0, "lamp_night": 1.6, "lamp": Color("#ffe6c8"),
	"fill_day": 0.1, "fill_night": 0.2}

var world: Node = null
var plaza: OmniLight3D = null

func setup(w: Node) -> void:
	world = w
	if not w.planet.get("is_hub", false):
		queue_free()
		return
	name = "NovaTerra"
	if load("res://data/regions.gd").region_of(w) != "main":   # v4 outskirts: a settlers' outpost, no city
		_outpost()
		return
	var hf: HeightField = w.hf
	var y := hf.height_at(0, 0)
	_place("colony_overview", Vector3(0, y, -20), 0.0, 1.0)
	for spec in [["dome_hab", Vector3(-62, 0, 18), 0.6], ["dome_hab", Vector3(60, 0, -55), 2.2], ["cyl_hab", Vector3(-70, 0, -40), 1.2],
			["cyl_hab", Vector3(72, 0, 20), -0.4], ["radar_dome", Vector3(40, 0, 50), 0.0], ["rover_long", Vector3(-30, 0, 55), 0.9],
			["rover_long", Vector3(31, 0, 70), -0.6], ["beacon", Vector3(-25, 0, 96), 0.0], ["beacon", Vector3(25, 0, 104), 0.0]]:
		var p: Vector3 = spec[1]
		_place(spec[0], Vector3(p.x, hf.height_at(p.x, p.z), p.z), spec[2], 1.0)
	# T10c: the characters' fill (the film materials read it when they are made, just below)
	Crowd.film_fill = FILM["fill_night"] if TimeOfDay.is_night(w.sky.time_slot) else FILM["fill_day"]
	_npc("city:elena", Vector3(-14, 0, 40), "엘레나 국장 · 임무", "mission", 1.0)   # v4.2 §7c: film-look city NPCs
	_npc("city:victor", Vector3(14, 0, 40), "빅터 정비장 · 정비소", "shop", 1.0)
	_npc("quadcopter", Vector3(0, 0, 32), "표본 분석소", "shop", 1.6, 2.5)
	# v4.2 §7b: the shop facilities behind the NPCs (gen_v42_market.py), clear of the crowd's paths
	for spec in SHOPS:
		var p: Vector3 = spec[1]
		_place_shop(spec[0], Vector3(p.x, hf.height_at(p.x, p.z), p.z), spec[2])
	var market := Market.new()
	add_child(market)
	market.build(w)
	plaza = OmniLight3D.new()
	plaza.name = "PlazaLamp"
	plaza.light_color = FILM["lamp"]
	plaza.omni_range = 40.0
	plaza.light_energy = FILM["lamp_night"] if TimeOfDay.is_night(w.sky.time_slot) else FILM["lamp_day"]
	plaza.position = Vector3(0, y + 12, 35)
	add_child(plaza)
	film_tone(w.sky.env, w.sky.time_slot, GameState.quality)

## The city's film tone on an environment (see FILM). Low quality: only values the scene shaders take
## as they are (ambient, exposure): adjustments would move the tonemap into a post pass there.
static func film_tone(env: Environment, slot: String, quality: String) -> void:
	env.ambient_light_sky_contribution = FILM["sky_mix"]
	env.ambient_light_color = FILM["ambient_night"] if TimeOfDay.is_night(slot) else FILM["ambient_day"]
	env.tonemap_exposure = FILM["exposure"]
	env.tonemap_white = FILM["white"]
	if quality == "low":
		return
	env.adjustment_enabled = true
	env.adjustment_contrast = FILM["contrast"]
	env.adjustment_saturation = FILM["saturation"]
	env.adjustment_color_correction = grade_lut()

## The grade: a 16^3 lookup that keeps every colour but the green-cyans, whose saturation it lowers to
## green_sat (smoothly over the hue), and lifts the deepest shadows a little (toe: a film stock's).
static func grade_lut() -> ImageTexture3D:
	var imgs := grade_images()
	var t := ImageTexture3D.new()
	t.create(Image.FORMAT_RGB8, imgs[0].get_width(), imgs[0].get_height(), imgs.size(), false, imgs)
	return t

## The grade's lookup as its 16 slices (blue), each 16 x 16 (red across, green down).
static func grade_images() -> Array[Image]:
	var n := 16
	var imgs: Array[Image] = []
	for b in n:
		var img := Image.create(n, n, false, Image.FORMAT_RGB8)
		for g in n:
			for r in n:
				var c := Color(float(r) / (n - 1), float(g) / (n - 1), float(b) / (n - 1))
				var h := c.h * 360.0
				var w := clampf(1.0 - absf(h - 140.0) / 70.0, 0.0, 1.0)   # 70 .. 210 degrees, most at 140
				w = w * w * (3.0 - 2.0 * w)
				var s := c.s * lerpf(1.0, FILM["green_sat"], w)
				var v := c.v + float(FILM["toe"]) * pow(1.0 - c.v, 3.0)   # a film toe: the shadows keep some detail
				img.set_pixel(r, g, Color.from_hsv(c.h, s, v))
		imgs.append(img)
	return imgs

## The outskirts (외곽 개척지): two settlers' habitats, a rover and a beacon by the pod.
func _outpost() -> void:
	var hf: HeightField = world.hf
	var l := Layout.v2(world.layout["landing"])
	for spec in [["dome_hab", Vector2(-38, -30), 0.4], ["cyl_hab", Vector2(42, -26), -0.8], ["rover_long", Vector2(30, 34), 2.1],
			["beacon", Vector2(-24, 30), 0.0]]:
		var p: Vector2 = l + spec[1]
		_place(spec[0], Vector3(p.x, hf.height_at(p.x, p.y), p.y), spec[2], 1.0)
		world.extra_shelters.append({"pos": Vector3(p.x, hf.height_at(p.x, p.y), p.y), "r": 9.0})

func _place(model: String, pos: Vector3, rot: float, s: float) -> Node3D:
	var n: Node3D = load(T + model + ".glb").instantiate()
	n.position = pos
	n.rotation.y = rot
	n.scale = Vector3.ONE * s
	add_child(n)
	return n

func _place_shop(model: String, pos: Vector3, rot: float) -> Node3D:
	var path := SHOP_DIR + model + ".glb"
	if not ResourceLoader.exists(path):
		return null
	var n: Node3D = load(path).instantiate()
	n.name = "Shop_" + model
	n.position = pos
	n.rotation.y = rot
	add_child(n)
	return n

func _npc(model: String, p: Vector3, title: String, tab: String, s: float, hover: float = 0.0) -> void:
	var y: float = world.hf.height_at(p.x, p.z)
	if model.begins_with("city:"):   # a skinned city character with its idle (city_npc.gd)
		var npc := CityNpc.new()
		npc.name = model.substr(5).capitalize()
		npc.position = Vector3(p.x, y + hover, p.z)
		npc.rotation.y = PI   # like the old NPCs: facing -Z, toward the plaza and the colony
		add_child(npc)
		npc.setup(model.substr(5), world.player)
	else:
		_place(model, Vector3(p.x, y + hover, p.z), PI, s)
	var tag := ModelLib.label3d(title, 40, Color("#fef3c7"))
	tag.position = Vector3(p.x, y + 2.8 + hover, p.z)
	tag.visibility_range_end = 60.0
	Legible.read_from(tag, 25.0)
	add_child(tag)
	world.interactables.append({"pos": Vector3(p.x, y, p.z), "r": 5.0, "prompt": "E · " + title, "action": func(): Events.open_terminal.emit(tab)})
	world.extra_shelters.append({"pos": Vector3(p.x, y, p.z), "r": 20.0})
