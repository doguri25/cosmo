extends Node3D
## World hook for the hub planet Nova Terra: the colony (3dassets.dev CC0 models) and
## three NPC stations — Elena's mission board, Victor's workshop and the specimen lab —
## and the market street with its crowd (v3, market.gd).

const T := "res://assets/thirdparty/"
const SHOP_DIR := "res://assets/models/market/"
## model, position (y from the ground), yaw: Elena's mission board behind her, Victor's workshop
## behind his assistant robot, the specimen lab's tank counter under the hovering drone.
const SHOPS := [["mission_board", Vector3(-14, 0, 42.6), PI], ["workshop", Vector3(14.5, 0, 43.0), PI],
	["specimen_lab", Vector3(0, 0, 32.0), 0.0]]

var world: Node = null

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
	var plaza := OmniLight3D.new()
	plaza.light_color = Color("#bae6fd")
	plaza.omni_range = 40.0
	plaza.light_energy = 1.0
	plaza.position = Vector3(0, y + 12, 35)
	add_child(plaza)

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
	add_child(tag)
	world.interactables.append({"pos": Vector3(p.x, y, p.z), "r": 5.0, "prompt": "E · " + title, "action": func(): Events.open_terminal.emit(tab)})
	world.extra_shelters.append({"pos": Vector3(p.x, y, p.z), "r": 20.0})
