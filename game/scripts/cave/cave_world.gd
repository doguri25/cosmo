extends Node3D
## Cave dungeon scene (spec §4.7): procedural layout from CaveGenerator, modular Blender
## kit for walls/ceilings/pillars, dark lighting, cave hazards, guardians, the sealed core.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Hazards = preload("res://data/hazards.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")
const PictureCard = preload("res://scripts/ui/picture_card.gd")   # v4.5 §3
const FieldCards = preload("res://scripts/ui/field_cards.gd")
const KIT := "res://assets/models/cave/"

const ROCK := {"aether": "#4f7380", "verdant": "#5f7552", "solaris": "#9a6a48", "pyro": "#7a4434", "glacies": "#8fb5d6", "architect": "#5a4a80",
	"mnemosyne": "#8a7456", "abyssia": "#2e2445", "terminus": "#5a4a46", "lumen": "#3b3f8a",
	"thalassia": "#3f5a5e", "meteora": "#5e544c", "nyx": "#2a1a34"}
const CEIL_ROOM := 11.0
const CEIL_CORRIDOR := 7.0

@export var auto_build := false
var headless_fast := false
var planet_id := ""
var planet: Dictionary
var layout: Dictionary
var hf: CaveHeight
var player: Player
var tools: ExplorerTools
var hud: CanvasLayer
var touch: CanvasLayer
var hazards: HazardDirector
var lighting: Lighting
var creatures: Array = []
var interactables: Array = []
## A menu (terminal, map, help; a story dialogue) is open: the explorer's controls stop and, since v4.4,
## nothing hurts or drains the explorer meanwhile (GameState.menu_open).
var ui_open := false:
	set(v):
		ui_open = v
		GameState.menu_open = v
var mouse_lock := MouseLock.new()   # spec v3.1 §4: C locks mouse look; the cursor is free by default
var mouse_locked: bool:
	get: return mouse_lock.locked
var picture_card: Control = null   # v4.5 §3: the open picture card (open_picture_card)
var hazard_status := ""
var sky = null
var waypoint = null
var _core_node: Node3D
var _core_sign: Label3D = null
var _core_pos := Vector3.ZERO
var _exit_pos := Vector3.ZERO
var _lights := 0
var _mats := {}                  # part (KIT_PART) -> the cave's shared material
const KIT_PART := {"cave_wall": "wall", "cave_ceiling": "ceiling", "cave_stalactites": "ceiling", "cave_crystals": "crystal"}

func _ready() -> void:
	if auto_build:
		if PackGate.hold(get_tree(), PackGate.CAVE):   # v4.8 P: (its creatures are in the planet's packs)
			return
		var id: String = get_tree().get_meta("cave_planet", GameState.current_planet)
		build(id)
		if SceneCover.is_up(get_tree()) and not headless_fast:   # v4.5 §1: entered from the planet
			await warm_up()
			SceneCover.lift(get_tree())

# ------------------------------------------------------------------ v4.5 §1: warmed behind the cover
const WARM_PER_FRAME := 16    # warm-up proxies drawn per frame behind the cover
var warming := false

## Behind the cover enter_cave raised: what the explorer has at hand (the tool effects, the suit's own
## draws: a first shot or scan in the cave meets the cave's environment, new variants) in every light
## state it is not warmed in this session (at high quality one, SteadyLights) — the flashlight (a spot) is on wherever the explorer looks,
## crystal lamps (omni) here and there — a few a frame on a stage far above the cave (its camera sees
## only the proxies), then the explorer's first view once, which compiles the cave's own draws in sight
## in the states they are shown in. The rest of the cave compiles as it is first seen, as before: all of
## it in every state doubled the wait under the cover. The cave holds still meanwhile (no air drain,
## guardian or hazard). The tools are the same in every cave, so a later cave this session has nothing
## left to draw. Its shaders are kept for the session.
func warm_up() -> void:
	warming = true
	process_mode = Node.PROCESS_MODE_DISABLED
	for l in Warmup.lights_under(self):   # (the cave's lights never reach a proxy)
		Warmup.exclude_proxy_layer(l)
	var draws := Warmup.draws(self, "cave:" + str(GameState.quality))
	var hand := draws.filter(func(e): return Warmup.under_any(e, [tools.fx, player]))
	var screen_fx := Warmup.canvas_rig(self, SceneCover.LAYER)   # (hidden screen effects, under the cover)
	var stage := Warmup.stage(self, player.global_position)
	(stage.get_node("WarmCam") as Camera3D).current = true
	for st in Warmup.states_for(str(GameState.quality)):
		var todo := hand.filter(func(e): return not Warmup.drawn_in(e["sig"], st))
		var i := 0
		while i < todo.size():
			Warmup.stage_draw(stage, todo.slice(i, i + WARM_PER_FRAME), st)
			i += WARM_PER_FRAME
			await get_tree().process_frame
			if not is_inside_tree():
				return
	player.camera.current = true
	stage.queue_free()
	if screen_fx != null:
		screen_fx.queue_free()
	Warmup.retain(self, draws)
	await get_tree().process_frame   # the explorer's first view, drawn once under the cover
	if not is_inside_tree():
		return
	process_mode = Node.PROCESS_MODE_INHERIT
	warming = false

func build(id: String) -> void:
	planet_id = id
	planet = Planets.get_planet(id)
	GameState.current_planet = id
	GameState.take_quality(self)
	var budget := RenderBudget.new()   # v4.3: the 3D scale and MSAA for the device
	add_child(budget)
	budget.setup(self)
	if GameState.dead:
		GameState.respawn()
	layout = CaveGenerator.generate(int(Layout.get_planet(id).get("seed", 1)) * 31 + 7, id)
	hf = CaveHeight.new()
	hf.build(layout, int(Layout.get_planet(id).get("seed", 1)))
	_build_env()
	SteadyLights.add(self, str(GameState.quality))
	_build_floor()
	_build_cells()
	_build_core()
	_build_exit()
	player = Player.new()
	player.configure(planet)
	player.in_cave = true
	player.speed_mult = float(GameState.role()["speed_mult"])   # (the jet boots: Player.speed_factor)
	add_child(player)
	respawn_player()
	player.flashlight.visible = true
	player.flashlight.light_energy = 5.0
	player.flashlight.spot_range = 55.0
	player.landed_hard.connect(func(s): Player.hard_landing(s))   # v4.6: through the shock legs
	_spawn_guardians()
	tools = ExplorerTools.new()
	tools.world = self
	add_child(tools)
	tools.attach_beam(self)
	hazards = HazardDirector.new()
	add_child(hazards)
	hazards.world = self
	var zones := []
	for k in layout["cells"]:
		var hz: String = layout["cells"][k]["hazard"]
		if hz != "":
			var c := CaveHeight.cell_center(k)
			zones.append({"type": hz, "c": [c.x, c.y], "r": 8.0 if layout["cells"][k]["room"] else 7.0})
	hazards.configure(Hazards.for_cave(id), zones)
	hazards._build_zone_visuals()
	lighting = Lighting.new()
	lighting.name = "Lighting"
	add_child(lighting)
	lighting.setup(self, GameState.quality, false)
	if not headless_fast:
		hud = HUDScript.new()
		add_child(hud)
		hud.bind(self)
		var term = load("res://scripts/ui/terminal.gd").new()
		term.world = self
		add_child(term)
		var help := HelpPanel.new()
		help.world = self
		add_child(help)
		if DisplayServer.is_touchscreen_available():
			touch = TouchScript.new()
			touch.world = self
			add_child(touch)
		Audio.ambience(planet_id, true)   # cave ambience; sounds switch to their reverb versions
		Events.say("%s 진입. 손전등을 켰습니다. 낮은 곳엔 이산화탄소가 고일 수 있으니 산소를 주시하세요." % planet["cave_name"])
		WebHooks.mark("cave", id)
	GameState.died.connect(_on_explorer_down)   # headless worlds too (the slot rule, v4.5 #9)

# ------------------------------------------------------------------ building
func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var glow := Color(PropsScatter.STYLE.get(planet_id, PropsScatter.STYLE["aether"])["glow"])
	env.ambient_light_color = glow.darkened(0.55)
	env.ambient_light_energy = 0.8
	# v4.8 §G8: the dark has the planet's hue, so far walls and passages read as depth, not as holes
	var dark := glow.lerp(_rock_color(), 0.4).darkened(0.8)
	env.background_color = dark
	env.fog_enabled = true
	env.fog_light_color = dark
	env.fog_density = 0.03
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = GameState.quality == "high"
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

func _rock_color() -> Color:
	return Color(ROCK.get(planet_id, "#444"))

func _glow_color() -> Color:
	return Color(PropsScatter.STYLE.get(planet_id, PropsScatter.STYLE["aether"])["glow"])

func _build_floor() -> void:
	var n := hf.n
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	for iz in n:
		for ix in n:
			var x := hf.origin.x + ix * CaveHeight.STEP
			var z := hf.origin.y + iz * CaveHeight.STEP
			verts.append(Vector3(x, hf.sample(ix, iz), z))
			norms.append(hf.normal_at(x, z))
			uvs.append(Vector2(x, z) * 0.08)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = TerrainChunks._grid_indices(n)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	am.surface_set_material(0, CaveLook.rock(planet, _rock_color(), _glow_color(), "floor"))   # v4.8 §G8
	var mi := MeshInstance3D.new()
	mi.name = "CaveFloor"
	mi.mesh = am
	add_child(mi)
	var shape := HeightMapShape3D.new()
	shape.map_width = n
	shape.map_depth = n
	shape.map_data = hf.heights
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.scale = Vector3(CaveHeight.STEP, 1, CaveHeight.STEP)
	body.add_child(cs)
	var size := (n - 1) * CaveHeight.STEP
	body.position = Vector3(hf.origin.x + size * 0.5, 0, hf.origin.y + size * 0.5)
	add_child(body)

## A kit piece in the planet's rock; walls, ceiling and crystals in the cave's own shared materials (v4.8 §G8).
func _kit(name: String) -> Node3D:
	var n := ModelLib.instance_tinted(KIT + name + ".glb", _rock_color(), _glow_color())
	var part: String = KIT_PART.get(name, "")
	if part != "":
		if not _mats.has(part):
			_mats[part] = CaveLook.crystal(_glow_color(), -0.35, 0.9, 1.5) if part == "crystal" else CaveLook.rock(planet, _rock_color(), _glow_color(), part)
		CaveLook.put(n, _mats[part])
	return n

func _build_cells() -> void:
	var cells: Dictionary = layout["cells"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var pillars := {}
	var rooms_sorted := cells.keys().filter(func(k): return cells[k]["room"])
	for k in cells:
		var cell: Dictionary = cells[k]
		var c := CaveHeight.cell_center(k)
		var base: float = hf.cell_base[k]
		var ch := CEIL_ROOM if cell["room"] else CEIL_CORRIDOR
		# ceiling
		var ceil := _kit("cave_ceiling")
		ceil.position = Vector3(c.x, base + ch, c.y)
		add_child(ceil)
		for s in rng.randi_range(1, 3):
			var st := _kit("cave_stalactites")
			st.position = Vector3(c.x + rng.randf_range(-5, 5), base + ch - 0.5, c.y + rng.randf_range(-5, 5))
			add_child(st)
		# walls / lintels on each side
		for i in 4:
			var d: Vector2i = CaveGenerator.DIRS[i]
			var edge := c + Vector2(d.x, d.y) * CaveHeight.CELL * 0.5
			var rot: float = [0.0, -PI / 2, PI, PI / 2][i]
			var edge_floor := hf.height_at(edge.x, edge.y)
			if not cell["conn"].has(d):
				_wall(edge, rot, edge_floor - 1.5, ch + 3.0)
			else:
				var other: Vector2i = k + d
				var och := CEIL_ROOM if cells[other]["room"] else CEIL_CORRIDOR
				if ch > och:
					# lintel above a lower corridor opening, facing into this room
					_wall(edge, rot, edge_floor + och - 0.5, ch - och + 1.5, false)
			# corner pillars
			for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				var cp: Vector2 = c + corner * CaveHeight.CELL * 0.5
				var key := Vector2i(roundi(cp.x), roundi(cp.y))
				if pillars.has(key):
					continue
				pillars[key] = true
				var p := _kit("cave_pillar")
				var py := hf.height_at(cp.x, cp.y)
				p.position = Vector3(cp.x, py - 1.0, cp.y)
				p.scale = Vector3(1, (CEIL_ROOM + 2.0) / 10.0, 1)
				add_child(p)
		# decoration + light in rooms
		if cell["room"]:
			for j in rng.randi_range(2, 4):
				var cr := _kit("cave_crystals")
				var a := rng.randf() * TAU
				var px := c.x + cos(a) * 6.0
				var pz := c.y + sin(a) * 6.0
				cr.position = Vector3(px, hf.height_at(px, pz) - 0.1, pz)
				cr.scale = Vector3.ONE * rng.randf_range(0.8, 1.8)
				add_child(cr)
			_stalagmites(k, c)
			if _lights < 7:
				var l := OmniLight3D.new()
				l.light_color = _glow_color()
				l.omni_range = 15.0
				l.light_energy = 1.1
				l.position = Vector3(c.x, base + 4.0, c.y)
				add_child(l)
				_lights += 1

## v4.8 §G8: stalagmites grow in two corners of a room, below the stalactites, clear of its middle and of the
## openings (placed by the cell, not by the kit's dice, so every room keeps the layout it had).
func _stalagmites(cell: Vector2i, c: Vector2) -> void:
	var r := RandomNumberGenerator.new()
	r.seed = hash([planet_id, cell])
	var first := r.randi() % 4
	for j in 2:
		var a := PI * 0.25 + (first + j * 2) * PI * 0.5
		var p := c + Vector2(cos(a), sin(a)) * CaveHeight.CELL * 0.5 * r.randf_range(1.02, 1.12)
		var st := _kit("cave_stalactites")
		st.position = Vector3(p.x, hf.height_at(p.x, p.y) - 0.35, p.y)
		st.rotation = Vector3(PI, r.randf() * TAU, 0.0)   # (the same model, upside down)
		st.scale = Vector3.ONE * r.randf_range(0.55, 0.9)
		st.name = "Stalagmites"
		add_child(st, true)

func _wall(edge: Vector2, rot: float, bottom: float, height: float, collide: bool = true) -> void:
	var w := _kit("cave_wall")
	w.position = Vector3(edge.x, bottom, edge.y)
	w.rotation.y = rot
	w.scale = Vector3(1.05, height / 10.0, 1)
	add_child(w)
	if collide:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(16.0, height, 1.5)
		cs.shape = sh
		body.add_child(cs)
		body.position = Vector3(edge.x, bottom + height * 0.5, edge.y) + Vector3(-sin(rot), 0, -cos(rot)) * 0.5
		body.rotation.y = rot
		add_child(body)

func _build_core() -> void:
	var c := CaveHeight.cell_center(layout["sanctum"])
	var y := hf.height_at(c.x, c.y)
	_core_node = ModelLib.instance_tinted("res://assets/models/props/core_altar.glb", _rock_color().lightened(0.2), Color("#fde68a"))
	_core_node.position = Vector3(c.x, y - 0.1, c.y)
	add_child(_core_node)
	_core_pos = Vector3(c.x, y + 3.0, c.y)
	var l := OmniLight3D.new()
	l.light_color = Color("#fde68a")
	l.omni_range = 20.0
	l.light_energy = 2.4
	l.position = _core_pos + Vector3(0, 1.5, 0)
	add_child(l)
	var shaft := Lighting.godray(Color("#fde68a"), 16.0, 3.4, 1.3, 0.7, GameState.quality, 120.0, 0.35, 0.05)
	shaft.position = Vector3(c.x, y + 8.0, c.y)
	add_child(shaft)
	var tag := ModelLib.label3d("봉인 코어", 40, Color("#fde68a"))
	tag.position = _core_pos + Vector3(0, 2.5, 0)
	Legible.read_from(tag, 25.0)
	add_child(tag)
	_core_sign = tag
	if GameState.cores.has(planet_id):
		_empty_altar()   # taken on an earlier visit

## The altar once its core is taken: no core on it and no sign over it.
func _empty_altar() -> void:
	if _core_sign:
		_core_sign.visible = false
	if _core_node:
		var core = _core_node.find_child("Core", true, false)
		if core:
			core.visible = false

func _build_exit() -> void:
	var c := CaveHeight.cell_center(layout["entrance"])
	var y := hf.height_at(c.x, c.y)
	_exit_pos = Vector3(c.x, y, c.y + 5.0)
	var shaft := Lighting.godray(Color("#dbeafe"), 14.0, 3.0, 2.2, 0.55, GameState.quality, 140.0, 0.3, 0.05)
	shaft.position = _exit_pos + Vector3(0, 7, 0)
	add_child(shaft)
	var tag := ModelLib.label3d("지표로 나가기", 36, Color("#bfe9ff"))
	tag.position = _exit_pos + Vector3(0, 4, 0)
	Legible.read_from(tag, 30.0)
	add_child(tag)
	interactables.append({"pos": _exit_pos, "r": 5.0, "prompt": "E · 지표로 나가기", "action": func(): exit_cave()})

func _spawn_guardians() -> void:
	# v4.7: the rooted hostile plants ("static": the snapping pitchers) stay on the surface
	var pool: Array = Species.for_planet(planet_id).filter(func(s): return (s["zone"] == "cave" or s["aggressive"]) and s["move"] != "swim" and s["move"] != "static")
	if pool.is_empty():
		pool = Species.for_planet(planet_id).filter(func(s): return s["move"] != "swim")   # v4.2: swimmers stay in the sea
	var rooms: Array = layout["cells"].keys().filter(func(k): return layout["cells"][k]["room"] and k != layout["entrance"])
	var i := 0
	for r in rooms:
		if i >= 5:
			break
		var c := CaveHeight.cell_center(r)
		var cr := CreatureSpawner.new_creature(pool[i % pool.size()])   # v4.4: horrors keep their behaviour
		cr.player = player
		cr.leash = 6.5
		add_child(cr)
		cr.setup(pool[i % pool.size()], Vector3(c.x + 3, hf.height_at(c.x + 3, c.y), c.y), hf, hf.water_level, i * 1.7)
		creatures.append(cr)
		i += 1

# ------------------------------------------------------------------ gameplay
## Free exploration lands on a gate world before the cores that open its sanctum are in (v4.6 §F).
func _sealed() -> bool:
	return Sectors.is_gate(planet_id) and not Progression.gate_unlocked(Sectors.of_planet(planet_id))

func collect_core() -> void:
	if GameState.cores.has(planet_id):
		Events.notify("이 행성의 코어는 이미 회수했습니다.")
		return
	var sec := Sectors.of_planet(planet_id)
	if _sealed():
		# v4.6 §F: free exploration flies to a gate world early; its sanctum stays sealed until the
		# sector's cores are in (the story never gets here before that), so chapters keep their order
		Audio.play("ui_error", -10.0)
		Events.notify("관문 성소의 봉인이 닫혀 있습니다 — %s의 봉인 코어 %d/%d개가 모두 필요합니다." % [Sectors.name_of(sec), Sectors.cores_collected(sec), Sectors.core_total(sec)])
		return
	GameState.cores[planet_id] = true
	Audio.play("core_get")
	var mult := float(GameState.role()["core_mult"])
	var g := GameState.add_rewards(int(500 * mult), int(400 * mult))
	var got := Sectors.cores_collected(sec)
	var total := Sectors.core_total(sec)
	GameState.add_journal("봉인 코어 회수: " + planet["name"], "%s 코어 %d/%d. 설계자의 기록 조각이 흘러나온다." % [Sectors.name_of(sec), got, total])
	Events.notify("봉인 코어 회수! (+%d CR, +%d SP) — 입구로 돌아가세요" % [g.x, g.y])
	var gate := Sectors.gate_of(sec)
	var rep := Progression.gate_report(Sectors.of_planet(planet_id))
	var msg := core_message(Sectors.is_gate(planet_id), got, total, Planets.ALL[gate]["name"] if Planets.ALL.has(gate) else "",
		rep["next_name"] if rep["next_open"] else "")
	Events.say("코어 공명 확인. " + msg)
	Events.quest_changed.emit()
	_empty_altar()
	GameState.save_game()

## Radio line after a core is collected; gate_name is "" for a sector without a gate.
static func core_message(is_gate: bool, got: int, total: int, gate_name: String, opened: String = "") -> String:
	if is_gate:
		return "관문 코어 회수! 다음 구간 · %s로 가는 항로가 열렸습니다." % opened if opened != "" else "관문 코어 회수. 설계자의 별길 지도가 열립니다!"
	if got >= total:
		return "성계의 코어가 모두 모였습니다." + (" %s 항로가 열립니다!" % gate_name if gate_name != "" else "")
	return "남은 코어: %d개" % (total - got)

func exit_cave() -> void:
	GameState.save_game()
	var t := get_tree()
	t.set_meta("next_planet", planet_id)
	t.set_meta("next_region", "main")   # caves are in the main region (v4 §7)
	t.set_meta("spawn_at", "cave")
	SceneCover.change_scene(t, "res://scenes/world.tscn", "지상으로 나가는 중…")   # v4.5 §1: covered first
	ui_open = true   # nothing hurts behind the cover (PlanetWorld.request_warp)

func scan_targets() -> Array:
	if GameState.cores.has(planet_id):
		return []   # the altar is empty
	return [{"pos": _core_pos, "radius": 3.0, "title": "봉인 코어", "sub": "성소가 봉인되어 있어요" if _sealed() else "스캐너로 해독해 회수", "on_scan": func(): collect_core()}]

## Footsteps in a cave: ice, sandstone or rock by planet (spec v3.2 §3.2).
func footstep_surface(_feet: Vector3) -> String:
	return AudioRules.surface(planet_id, HeightField.BIOME_CAVE, 0.0, false, false, true)

## The cave floor (spec v4 §1): no slope rules underground, grip by the cave's ground.
func surface_at(_feet: Vector3) -> String:
	return TerrainSurface.cave_ground(planet_id)

func in_cave() -> bool:
	return true

func player_shelter_at(_pos: Vector3) -> bool:
	return true   # surface events can't reach underground

## Where the explorer starts and wakes up again: 4 m into the entrance cell. Guardians leave it alone
## (Creature._check_safety, v4.3).
func spawn_point() -> Vector3:
	var c := CaveHeight.cell_center(layout["entrance"])
	return Vector3(c.x, hf.height_at(c.x, c.y - 4.0) + Player.CAPSULE_HALF_HEIGHT + 0.4, c.y - 4.0)

func respawn_player() -> void:
	player.global_position = spawn_point()
	player.velocity = Vector3.ZERO
	player.set_look(0.0, -0.05)
	player.controls_enabled = true

## v4.4: the explorer lets go of everything held — the tool, the touch stick and buttons, the rocket — when a
## story dialogue pauses the world (StoryDirector): the releases made during it never reach the world.
func release_inputs() -> void:
	if tools:
		tools.holding = false
	if player:
		player.input_move = Vector2.ZERO
		player.touch_jump_held = false
	if touch != null and touch.has_method("release"):
		touch.release()

func select_tool(t: String) -> void:
	tools.select(t)

func current_tool() -> String:
	return tools.active if tools else ""

func set_tool_active(on: bool) -> void:
	if tools:
		tools.holding = on

func interact() -> void:
	if hud != null and hud.close_note_by_interact():   # v4.2 §3: an open science note takes the press (as on the surface)
		return
	for it in interactables:
		if player.global_position.distance_to(it["pos"]) < it["r"]:
			it["action"].call()
			return

func refresh_creature_labels(species_id: String) -> void:
	for c in creatures:
		if c.species["id"] == species_id:
			c.refresh_label()

func _unhandled_input(event: InputEvent) -> void:
	if player == null or GameState.dead:
		return
	if ui_open:
		return
	if event.is_action_pressed("mouse_lock"):
		Input.mouse_mode = mouse_lock.toggle() as Input.MouseMode
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("tool_1"): select_tool("scanner")
	elif event.is_action_pressed("tool_2"): select_tool("capture")
	elif event.is_action_pressed("tool_3"): select_tool("laser")
	elif event.is_action_pressed("interact"): interact()
	elif event.is_action_pressed("flashlight"): player.toggle_flashlight()
	elif event.is_action_pressed("terminal"): Events.open_terminal.emit("")
	elif event.is_action_pressed("help"): Events.open_help.emit()
	if event.is_action("use_tool") and (not event is InputEventMouse or InputMode.is_real_mouse(event)):   # left click on the game view or Q (spec v3.1 §4)
		tools.holding = event.is_pressed()

## v4.5 §3: a concept's picture card over the world (the HUD banner's "자세히", the terminal academy). It
## holds the menu shield while it is up and lets go of it on closing, on death and on a scene change.
func open_picture_card(concept_id: String) -> Control:
	picture_card = PictureCard.open_in_world(self, concept_id)
	return picture_card

## Asks the helper whether to change the pointer (a menu opened or closed, the browser lock).
func _sync_mouse_lock(dt: float) -> void:
	var want := mouse_lock.sync(dt, ui_open or GameState.dead, Input.mouse_mode)
	if want >= 0:
		Input.mouse_mode = want as Input.MouseMode

func _process(dt: float) -> void:
	if player == null or headless_fast:
		return
	_sync_mouse_lock(dt)
	player.controls_enabled = not ui_open and not GameState.dead
	var near := ""
	for it in interactables:
		if player.global_position.distance_to(it["pos"]) < it["r"]:
			near = it["prompt"]
	Events.interact_prompt.emit(near if not ui_open else "")
	FieldCards.tick(self, hud, dt)   # v4.5 §3: a field card when its time comes
	GameState.tick_gear(dt)   # v4.6: resist gear wear, the nano mend
	GameState.autosave(dt)   # v4.4: as on the surface (the planet is the cave's: a load lands at its pod)

## A world freed with a menu open (a warp chosen in the terminal) leaves no shield behind.
func _exit_tree() -> void:
	if ui_open:
		GameState.drop_held_blows()
		GameState.menu_open = false

func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED]:
		release_inputs()   # v4.8: a button let go outside the game never reaches it (the laser kept firing)
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_CLOSE_REQUEST] \
			and player != null and not headless_fast and not GameState.dead and can_process():   # not mid-dialogue (planet_world)
		GameState.save_game()

# ------------------------------------------------------------------ HUD queries
func telemetry_text() -> String:
	var p := player.global_position
	return "동굴 깊이 %.1fm · 코어까지 %.0fm\n기온 %.1f°C · 습도 84%%\n%s" % [-p.y, p.distance_to(_core_pos), float(planet["weather"]["clear"]["temp"]) - 6.0, planet["cave_name"]]

func biome_label() -> String:
	return "동굴 내부"

func active_hazard_text() -> String:
	return hazard_status

func quest_text() -> String:
	var here := "봉인 코어를 찾아 스캐너로 해독하세요"
	if GameState.cores.has(planet_id):
		here = "코어 회수 완료 — 입구의 빛기둥으로 나가세요"
	elif _sealed():
		var sec := Sectors.of_planet(planet_id)
		here = "성소가 봉인되어 있어요. %s의 봉인 코어를 먼저 모으세요 (%d/%d)" % [Sectors.name_of(sec), Sectors.cores_collected(sec), Sectors.core_total(sec)]
	return here + "\n" + Progression.quest_line()

func near_pod() -> bool:
	return false

func compass_markers() -> Array:
	var p := player.global_position
	var out := []
	for target in [[_core_pos, Color("#fde68a")], [_exit_pos, Color("#bfe9ff")]]:
		out.append({"bearing": fposmod(rad_to_deg(atan2(target[0].x - p.x, -(target[0].z - p.z))), 360.0), "color": target[1]})
	return out

func radar_markers(_r: float) -> Array:
	return []

## The explorer went down: no more control, and the slot holds the cargo loss at once (v4.5 #9).
func _on_explorer_down(_cause: String) -> void:
	if player != null:
		player.controls_enabled = false
	GameState.save_after_death()
