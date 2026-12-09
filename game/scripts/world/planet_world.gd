extends Node3D
## One planet's surface: terrain, sky/weather, sea, props, landing pod, cave mouth,
## creatures, tools, HUD. Other systems (rivers, hazards, hub, caves) plug in via hooks.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Regions = preload("res://data/regions.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")
const PictureCard = preload("res://scripts/ui/picture_card.gd")   # v4.5 §3
const FieldCards = preload("res://scripts/ui/field_cards.gd")
const Surfaces = preload("res://data/surfaces.gd")

const POD_SHELTER_R := 8.0
const HOOKS := ["res://scripts/river/river_system.gd", "res://scripts/hazards/hazard_director.gd", "res://scripts/world/novaterra.gd",
	"res://scripts/world/ruins.gd", "res://scripts/world/region_log.gd",
	"res://scripts/fx/underwater.gd"]   # v4.2 §6.4: the screen while the head is under water
const INTERACT_R := 6.0

@export var auto_load := false
var headless_fast := false
var planet_id := ""
const QUAKE_SHAKE := 0.35       # m of view shake of a colossus footfall at full strength
const SONG_HASTEN := 45.0       # s: after the chorister's song the next tsunami starts its warning
const RESCUE_SP := 30           # science points the rescue beacon costs (calls the pod to you)
var region_id := "main"           # v4 §7: which map of the planet (data/regions.gd)
var planet: Dictionary            # the planet's data as seen in this region (Regions.planet_view)
var layout: Dictionary
var hf: HeightField
var terrain: TerrainChunks
var sky: SkyWeather
var lighting: Lighting
var props: PropsScatter
var player: Player
var tools: ExplorerTools
var hud: CanvasLayer
var touch: CanvasLayer
var creatures: Array = []
var interactables: Array = []     # [{pos: Vector3, r: float, prompt: String, action: Callable}]
var poi_targets: Array = []       # scan targets: [{pos, radius, title, sub, on_scan}]
var waypoint = null               # Vector3 or null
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
var hazard_status := ""           # set by HazardDirector
var terrain_mat: ShaderMaterial
const LOAD_BUDGET_MS := 14.0      # terrain + AO build time per frame behind the loading screen (v3.2 review)
const WARM_PER_FRAME := 16        # v4.2 §8: shader warm-up proxies drawn per loading frame (T7b: each frame also
                                  # draws the sky behind them — software WebGL: a few hundred ms — so few frames)
var ground_cover: GroundCover = null   # v3.2 §2.4, high quality only
var extra_shelters: Array = []    # [{pos: Vector3, r: float}] added by hazard/hub systems
var _pod_pos := Vector3.ZERO
var _cave_pos := Vector3.ZERO
var _respawn_queue: Array = []
var _loading: CanvasLayer
var first_landing := false
var _loading_bar: ProgressBar
var _loading_status: Label

signal ready_to_play

# ------------------------------------------------------------------ loading
func _ready() -> void:
	if auto_load:
		var t := get_tree()
		var id: String = t.get_meta("next_planet", GameState.current_planet)
		var region: String = t.get_meta("next_region", GameState.current_region if id == GameState.current_planet else "main")
		if t.get_meta("spawn_at", "") == "cave" or not Regions.has_region(id, region):
			region = "main"   # caves are in the main region
		await load_planet(id, region)
		if t.get_meta("spawn_at", "") == "cave" and layout["cave"].has("entrance"):
			var fdir := Vector3(sin(deg_to_rad(float(layout["cave"]["facing_deg"]))), 0, cos(deg_to_rad(float(layout["cave"]["facing_deg"]))))
			var p := _cave_pos + fdir * 14.0
			player.global_position = Vector3(p.x, hf.height_at(p.x, p.z) + Player.CAPSULE_HALF_HEIGHT + 0.4, p.z)
			player.set_look(atan2(-fdir.x, -fdir.z) + PI, -0.05)
		t.set_meta("spawn_at", "")

func load_planet(id: String, region: String = "main") -> void:
	planet_id = id
	region_id = region if Regions.has_region(id, region) else "main"
	planet = Regions.planet_view(id, region_id)
	layout = Layout.get_region(id, region_id)
	# v4.7 B1: a landing is an arrival from another planet (a warp). The same planet's map loading again
	# (out of a cave, a flight to another region, a continued game) is no landing: every other way in
	# sets current_planet before it loads.
	var landing: bool = id != GameState.current_planet
	GameState.current_planet = id
	GameState.current_region = region_id
	first_landing = not GameState.visited.has(id)
	var first_region := not GameState.visited_regions.has(Regions.key(id, region_id))
	GameState.visited[id] = true
	GameState.visited_regions[Regions.key(id, region_id)] = true
	if landing and not planet.get("is_hub", false):
		GameState.wear("exp_radar", 1.0)   # v4.6: each landing on a planet wears the AI radar (2 % at Lv1)
	if GameState.dead:
		GameState.respawn()
	var quality: String = GameState.quality
	render_budget = RenderBudget.new()   # v4.3: the 3D scale and MSAA for the device (a phone: a pixel budget)
	add_child(render_budget)
	render_budget.setup(self)
	PerfMarks.begin()
	if not headless_fast:
		_show_loading()
		_hold_world(true)   # v4.2 §8: nothing runs or draws in 3D until the loading screen goes
	hf = HeightField.load_planet(id, region_id)
	base_water_level = hf.water_level
	PerfMarks.mark("heightfield")

	sky = SkyWeather.new()
	sky.name = "Sky"
	add_child(sky)
	sky.setup(planet, quality)
	sky.begin(first_landing)
	sky.set_time(time_slot_for(id))
	PerfMarks.mark("sky")

	terrain = TerrainChunks.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain_mat = _terrain_material()
	terrain.keep_meshes = true   # v4.2 §8: landing here again builds no chunk mesh
	terrain.setup(hf, terrain_mat, quality)
	var spawn := spawn_point()
	terrain.update_focus(spawn)
	PerfMarks.mark("terrain_setup")
	if headless_fast:
		terrain.chunk_budget_ms = 1e9
		terrain.build_step()
	else:
		var normal_budget := terrain.chunk_budget_ms
		terrain.chunk_budget_ms = LOAD_BUDGET_MS   # the loading screen is up: build in bigger slices
		while not terrain.is_complete():
			terrain.build_step()
			_set_loading(terrain.progress() * 0.7, "지형 생성 중…")
			await get_tree().process_frame
			_frame_start = Time.get_ticks_usec()
		terrain.chunk_budget_ms = normal_budget
	PerfMarks.mark("terrain_build")

	add_child(Water.sea_plane(planet, hf.water_level))
	PerfMarks.mark("sea")

	props = PropsScatter.new()
	props.name = "Props"
	add_child(props)
	props.build(id, hf, layout, 0.5 if quality == "low" else 1.0, Regions.seed_key(id, region_id), Regions.get_region(id, region_id).get("props", {}))
	_add_colliders(props.colliders)
	await _stage("props", 0.74, "생태계 배치 중…")
	if quality == "high":   # grass, pebbles, shards around the player (none on phones, none in caves)
		ground_cover = GroundCover.new()
		add_child(ground_cover)
		ground_cover.setup(self)
	await _stage("ground_cover", 0.76, "생태계 배치 중…")

	player = Player.new()
	player.configure(planet)
	player.speed_mult = float(GameState.role()["speed_mult"])   # (the jet boots: Player.speed_factor)
	add_child(player)
	player.global_position = spawn
	player.set_look(PI, -0.05)
	player.camera.far = sky.draw_distance   # shorter at 'low' (v1 §4.11), hidden in the denser fog
	player.landed_hard.connect(_on_landed_hard)
	sky.follow = player
	PerfMarks.mark("player")

	_build_pod()
	if layout["cave"].has("entrance"):
		_build_cave_mouth()
	_build_pois()
	await _stage("pod_pois", 0.78, "생물 배치 중…")

	creatures = CreatureSpawner.spawn(self, id, hf, layout, player, region_id)
	for c in creatures:
		c.removed.connect(_on_creature_removed)
	await _stage("creatures", 0.82, "탐사 장비 준비 중…")

	tools = ExplorerTools.new()
	tools.world = self
	add_child(tools)
	tools.attach_beam(self)
	PerfMarks.mark("tools")

	await _run_hooks("build")
	for c in creatures:
		if c is Colossus:
			c.sang.connect(_on_colossus_sang)

	lighting = Lighting.new()
	lighting.name = "Lighting"
	add_child(lighting)
	lighting.setup(self, quality, true)
	await _stage("lighting", 0.92, "탐사 장비 준비 중…")

	if not headless_fast:
		hud = HUDScript.new()
		add_child(hud)
		hud.bind(self)
		var term = load("res://scripts/ui/terminal.gd").new()
		term.world = self
		add_child(term)
		var wmap = load("res://scripts/ui/world_map.gd").new()
		wmap.world = self
		add_child(wmap)
		var help := HelpPanel.new()
		help.world = self
		add_child(help)
		if DisplayServer.is_touchscreen_available():
			touch = TouchScript.new()
			touch.world = self
			add_child(touch)
		await _stage("ui", 0.95, "탐사 장비 준비 중…")
		await _warm_up(term)
		_hide_loading()
		Events.say(arrival_text(first_landing, first_region))
		if first_landing:
			GameState.queue_quiz("planet:" + id)
			FieldCards.trigger("planet:" + id)   # v4.5 §3: its picture cards wait
		if not GameState.seen_notes.has("help_hint") and not DisplayServer.is_touchscreen_available():   # touch screens have no H key
			GameState.seen_notes["help_hint"] = true
			Events.notify("H 키 또는 '조작' 버튼: 조작법 보기 · 화살표 키로 둘러보기")
		show_landing_notes()
		if TimeOfDay.is_night(sky.time_slot) and not GameState.seen_notes.has("day_night"):
			GameState.seen_notes["day_night"] = true   # spec v3.1 §3.5: the first night landing
			Events.science_note.emit("day_night")
			GameState.queue_quiz("time:night")
		Events.planet_loaded.emit(id)
	GameState.died.connect(_on_explorer_down)   # tests' headless worlds too: the slot rule is the world's, not the HUD's
	GameState.save_game()
	PerfMarks.mark("save")
	var pose: Vector4 = get_tree().get_meta("spawn_pose", Vector4.ZERO)
	if pose != Vector4.ZERO:   # debug ?pose=x,z,yaw,pitch
		get_tree().remove_meta("spawn_pose")
		player.global_position = Vector3(pose.x, hf.height_at(pose.x, pose.y) + Player.CAPSULE_HALF_HEIGHT + 0.2, pose.y)
		player.set_look(deg_to_rad(pose.z), deg_to_rad(pose.w))
	if get_tree().has_meta("hide_hud") and hud != null:   # debug ?hud=0: screenshots without the HUD
		hud.visible = false
	PerfMarks.report({"planet": id, "region": region_id, "quality": quality})   # web: window.__exolens_perf
	WebHooks.mark("world", id)
	if get_tree().has_meta("perf_action"):   # debug ?perf=<action>: first-use frame times (PerfDrive)
		var drive: Node = load("res://scripts/perf_drive.gd").new()
		get_tree().root.add_child(drive)
		drive.start(self, get_tree().get_meta("perf_action"))
		get_tree().remove_meta("perf_action")
	var tab: String = get_tree().get_meta("open_terminal", "")
	if tab != "":
		get_tree().remove_meta("open_terminal")
		Events.open_terminal.emit(tab)
	ready_to_play.emit()

## Systems implemented in other files register by name; each gets setup(world).
func _run_hooks(stage: String) -> void:
	for path in HOOKS:
		if ResourceLoader.exists(path):
			var n: Node = load(path).new()
			add_child(n)
			n.setup(self)   # a hook that doesn't apply to this planet frees itself
			await _stage("hook:" + path.get_file().get_basename(), 0.84 + 0.016 * HOOKS.find(path), "생태계 배치 중…")

func spawn_point() -> Vector3:
	var l := Layout.v2(layout["landing"])
	var p := Vector2(l.x, l.y + 12.0)
	return Vector3(p.x, hf.height_at(p.x, p.y) + Player.CAPSULE_HALF_HEIGHT + 0.3, p.y)

func pod_position() -> Vector3:
	return _pod_pos

func cave_position() -> Vector3:
	return _cave_pos

## Sheltered from the air and the hazards that cover the planet: the pod's shield, and (v4.4) the landing
## where the explorer wakes up again (spawn_point, 12 m from the pod) — a death in acid rain or a flare
## woke up in it and died again before reaching the pod. Plus the hooks' shelters (ruins, the hub, caves).
func player_shelter_at(pos: Vector3) -> bool:
	if in_pod_shelter(pos):
		return true
	if hf != null and layout.has("landing"):
		var sp := spawn_point()
		if Vector2(pos.x - sp.x, pos.z - sp.z).length() < POD_SHELTER_R:
			return true
	for s in extra_shelters:
		if pos.distance_to(s["pos"]) < s["r"]:
			return true
	return false

## v4.7: the shield's radius when the hazard under way wore it (HazardDirector sets it before the wear,
## clears it when the hazard is over): the shelter that wears the extension out still covers the
## explorer for that hazard. 0 otherwise.
var pod_cover_r := 0.0

## Inside the pod's shield: POD_SHELTER_R, wider with the shield extension (v4.6: by its level).
func in_pod_shelter(pos: Vector3) -> bool:
	var r := maxf(GameState.gear("pod_shield"), pod_cover_r)
	return Vector2(pos.x - _pod_pos.x, pos.z - _pod_pos.z).length() < r

## In the ring only the shield extension covers: inside it, beyond the pod's own POD_SHELTER_R.
func in_pod_ring(pos: Vector3) -> bool:
	return in_pod_shelter(pos) and Vector2(pos.x - _pod_pos.x, pos.z - _pod_pos.z).length() >= POD_SHELTER_R

func in_cave() -> bool:
	return false

## Unit vector toward the sun (the sky's DirectionalLight3D shines along its -Z).
func to_sun() -> Vector3:
	if sky == null or sky.sun == null:
		return Vector3.UP
	return (sky.sun.global_basis.z if sky.sun.is_inside_tree() else sky.sun.basis.z).normalized()

## Standing in a big rock's shade, away from the sun: cover from flares (spec §4.6 "바위 그늘").
func rock_shade_at(pos: Vector3) -> bool:
	return props != null and HazardDirector.in_rock_shade(pos, props.colliders, to_sun())

func near_pod() -> bool:
	return player != null and player.global_position.distance_to(_pod_pos) < POD_SHELTER_R * 2.5

## Leave this planet (or this region) through the warp scene (scenes/warp.tscn); another region
## of the same planet is a short flight from the pod.
func request_warp(target: String, region: String = "main") -> void:
	Travel.go(get_tree(), target, region)

func request_region(region: String) -> void:
	request_warp(planet_id, region)

func region_name() -> String:
	return Regions.name_of(planet_id, region_id)

## The lens line on landing: the planet's arrival text the first time, then the region's.
func arrival_text(first_planet: bool, first_region: bool) -> String:
	var desc: String = Regions.get_region(planet_id, region_id).get("desc", "")
	if first_planet:
		return planet["arrival"] if region_id == "main" else "%s %s: %s" % [planet["arrival"], region_name(), desc]
	if first_region:
		return "%s · %s 첫 착륙. %s" % [planet["name"], region_name(), desc]
	return "%s · %s 재착륙. 탐사정 보급 가능." % [planet["name"], region_name()]

# ------------------------------------------------------------------ building
## The fixed sun of a tidally locked world as the terrain was baked with it (world_layout.json),
## so the shader's day/night colours line up with the baked bands (v3.2 §1.3).
static func tidal_sun_az(p: Dictionary, lay: Dictionary) -> float:
	return float(lay.get("sun_az", p.get("sky", {}).get("sun_az", 215.0)))

func _terrain_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/terrain.gdshader")
	var g: Dictionary = planet["ground"]
	m.set_shader_parameter("col_low", Color(g["low"]))
	m.set_shader_parameter("col_mid", Color(g["mid"]))
	m.set_shader_parameter("col_high", Color(g["high"]))
	m.set_shader_parameter("col_rock", Color(g["rock"]))
	m.set_shader_parameter("col_sand", Color(g["sand"]))
	m.set_shader_parameter("col_zone", Color(PropsScatter.STYLE.get(planet_id, PropsScatter.STYLE["aether"])["glow"]))
	m.set_shader_parameter("water_level", hf.water_level)
	m.set_shader_parameter("biome_tex", ImageTexture.create_from_image(hf.biome_image()))
	m.set_shader_parameter("detail_noise", Water.noise_tex())
	GroundLook.apply(m, planet, GameState.quality)   # v3.2 materials, snow, wet shore
	m.set_shader_parameter("rock_detail", 1.0 if GameState.quality == "high" else 0.0)   # phones skip the triplanar grain
	if g.has("side"):
		var to_sun := SkyWeather.dir_from(tidal_sun_az(planet, layout), 0.0)
		m.set_shader_parameter("side_strength", float(g["side"]))
		m.set_shader_parameter("side_dir", Vector2(to_sun.x, to_sun.z))
		m.set_shader_parameter("side_offset", float(layout.get("tidal_offset", 0.0)))   # day-side / night-side regions
		m.set_shader_parameter("day_col", Color(g.get("day", "#c0703f")))
		m.set_shader_parameter("night_col", Color(g.get("night", "#dfe8ef")))
	return m

func _add_colliders(list: Array) -> void:
	var body := StaticBody3D.new()
	body.name = "PropColliders"
	add_child(body)
	for c in list:
		var cs := CollisionShape3D.new()
		var sh := CylinderShape3D.new()
		sh.radius = c["r"]
		sh.height = 8.0
		cs.shape = sh
		cs.position = Vector3(c["x"], hf.height_at(c["x"], c["z"]) + 3.5, c["z"])
		body.add_child(cs)

func _static_box(pos: Vector3, size: Vector3, rot_y: float = 0.0) -> void:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	body.position = pos
	body.rotation.y = rot_y
	add_child(body)

func _build_pod() -> void:
	var l := Layout.v2(layout["landing"])
	_pod_pos = Vector3(l.x, hf.height_at(l.x, l.y), l.y)
	var pod: Node3D = load("res://assets/models/ship/lander.glb").instantiate()   # v4.2 §7b: the Arcadia's own lander (gen_v42_lander.py)
	pod.name = "LandingPod"
	pod.position = _pod_pos
	add_child(pod)
	var light := OmniLight3D.new()
	light.light_color = Color("#38e0f8")
	light.omni_range = 22.0
	light.light_energy = 1.6
	light.position = _pod_pos + Vector3(0, 7.5, 0)
	add_child(light)
	var beam := Lighting.godray(Color("#38e0f8"), 160.0, 0.8, 2.2, 0.9, GameState.quality, 900.0, 0.85, 0.04)
	beam.position = _pod_pos + Vector3(0, 84.0, 0)
	add_child(beam)
	var lab_xz := Vector2(l.x - 7.0, l.y + 5.0)
	var lab := GravityLab.new()
	lab.name = "GravityLab"
	add_child(lab)
	lab.setup(planet, Vector3(lab_xz.x, hf.height_at(lab_xz.x, lab_xz.y), lab_xz.y))
	interactables.append({"pos": lab.position, "r": 4.0, "prompt": "E · 중력 실험기 (10 m 공 낙하)", "action": func(): lab.start()})
	var beacon: Node3D = load("res://assets/thirdparty/beacon.glb").instantiate()
	beacon.position = _pod_pos + Vector3(7, hf.height_at(l.x + 7, l.y + 3) - _pod_pos.y, 3)
	add_child(beacon)
	var tag := ModelLib.label3d("탐사정 · 보급 / 워프 / 지역 이동", 40, Color("#7dd3fc"))
	tag.position = _pod_pos + Vector3(0, 9.0, 0)
	tag.visibility_range_end = 120.0
	add_child(tag)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := CylinderShape3D.new()
	sh.radius = 3.6
	sh.height = 7.0
	cs.shape = sh
	body.add_child(cs)
	body.position = _pod_pos + Vector3(0, 3.5, 0)
	add_child(body)
	interactables.append({"pos": _pod_pos, "r": INTERACT_R + 3.0, "prompt": "E · 탐사정 (보급 · 행성·지역 이동)", "action": func(): open_pod_menu()})

func _build_cave_mouth() -> void:
	var e := Layout.v2(layout["cave"]["entrance"])
	var face := deg_to_rad(float(layout["cave"]["facing_deg"]))
	_cave_pos = Vector3(e.x, hf.height_at(e.x, e.y), e.y)
	var fdir := Vector3(sin(face), 0, cos(face))
	var root := Node3D.new()
	root.name = "CaveMouth"
	root.position = _cave_pos - fdir * 6.0
	root.rotation.y = face
	add_child(root)
	var style: Dictionary = PropsScatter.STYLE.get(planet_id, PropsScatter.STYLE["aether"])
	var arch := ModelLib.instance_tinted("res://assets/models/props/ruin_arch.glb", Color(style["rock"]).darkened(0.35), Color(style["glow"]))
	arch.scale = Vector3.ONE * 1.5
	# the arch spans local X, so its opening faces local +Z (toward the landing site)
	root.add_child(arch)
	# dark void behind the arch
	var void_mesh := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(17, 21)
	var vm := StandardMaterial3D.new()
	vm.albedo_color = Color(0.01, 0.01, 0.015)
	vm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	q.material = vm
	void_mesh.mesh = q
	void_mesh.position = Vector3(0, 8.0, -1.5)
	root.add_child(void_mesh)
	for side in [-1, 1]:
		var cr := ModelLib.instance_tinted("res://assets/models/props/crystal_cluster.glb", Color(style["rock"]), Color(style["glow"]))
		cr.position = Vector3(side * 11.0, 0, 3.0)
		cr.scale = Vector3.ONE * 1.6
		root.add_child(cr)
	var light := OmniLight3D.new()
	light.light_color = Color(style["glow"])
	light.omni_range = 26.0
	light.light_energy = 2.2
	light.position = Vector3(0, 6, 5)
	root.add_child(light)
	var column := Lighting.godray(Color(style["glow"]), 46.0, 6.5, 9.5, 0.55, GameState.quality, 600.0, 0.7, 0.05)
	column.position = Vector3(0, 23.0, 2.5)
	root.add_child(column)
	var tag := ModelLib.label3d("%s · 입구" % planet["cave_name"], 44, Color(style["glow"]).lightened(0.3))
	tag.position = Vector3(0, 21, 2)
	tag.visibility_range_end = 220.0
	root.add_child(tag)
	_static_box(_cave_pos - fdir * 8.0 + Vector3(0, 10, 0), Vector3(24, 20, 3), face)
	extra_shelters.append({"pos": _cave_pos, "r": 10.0})
	interactables.append({"pos": _cave_pos, "r": 9.0, "prompt": "E · %s 진입" % planet["cave_name"], "action": func(): enter_cave()})
	poi_targets.append({"pos": _cave_pos + Vector3(0, 6, 0), "radius": 8.0, "title": planet["cave_name"], "sub": "설계자 신호원 · 봉인 코어 반응", "on_scan": func(): _scan_poi(planet_id + "_cave", "동굴 깊은 곳에서 코어 반응이 감지됩니다. 낮은 통로엔 이산화탄소가 고일 수 있습니다.")})

func _build_pois() -> void:
	var style: Dictionary = PropsScatter.STYLE.get(planet_id, PropsScatter.STYLE["aether"])
	var i := 0
	for poi in layout.get("pois", []):
		var p := Layout.v2(poi["c"])
		var h := hf.height_at(p.x, p.y)
		if h < hf.water_level + 0.5 or hf.biome_at(p.x, p.y) == HeightField.BIOME_RIVER:
			continue
		var n: Node3D
		var stone := Color(style["rock"])   # v4.2: grounded on the lowest foot, footings on slopes
		match poi["type"]:
			"arch":
				n = ModelLib.instance_tinted("res://assets/models/props/ruin_arch.glb", Color(style["rock"]), Color(style["glow"]))
				n.scale = Vector3.ONE * 1.8
				n.position = Vector3(p.x, h, p.y)
				var base := Placement.ground_structure(hf, self, n, [{"c": p + Vector2(-10.8, 0), "r": 1.45}, {"c": p + Vector2(10.8, 0), "r": 1.45}], stone, 0.3, true)
				for side in [-1, 1]:
					_static_box(Vector3(p.x + side * 10.8, base + 8, p.y), Vector3(3, 16, 3))
			"ruin":
				n = ModelLib.instance_tinted("res://assets/models/props/monolith.glb", Color(style["rock"]).darkened(0.2), Color(style["glow"]))
				n.scale = Vector3.ONE * 1.6
				n.position = Vector3(p.x, h, p.y)
				var base := Placement.ground_structure(hf, self, n, [{"c": p, "r": 1.75}], stone.darkened(0.2), 0.3, true)
				_static_box(Vector3(p.x, base + 6, p.y), Vector3(3.6, 12, 1.4))
			_:
				n = Node3D.new()
				n.position = Vector3(p.x, 0, p.y)
				for k in 3:
					var m := ModelLib.instance_tinted("res://assets/models/props/monolith.glb", Color(style["rock"]).darkened(0.2), Color(style["glow"]))
					var a := k * TAU / 3.0
					m.position = Vector3(cos(a) * 6, 0, sin(a) * 6)
					m.rotation.y = -a
					var at := p + Vector2(cos(a), sin(a)) * 6.0
					Placement.ground_structure(hf, self, m, [{"c": at, "r": 1.2}], stone.darkened(0.2), 0.3, true, -a, false, at)
					n.add_child(m)
		add_child(n)
		extra_shelters.append({"pos": Vector3(p.x, h, p.y), "r": 9.0})
		var key := "%s_poi_%d" % [Regions.seed_key(planet_id, region_id).replace(":", "_"), i]
		poi_targets.append({"pos": Vector3(p.x, h + 5, p.y), "radius": 6.0, "title": "설계자 유적", "sub": "스캔하여 기록 해독",
			"on_scan": func(): _scan_poi(key, "유적의 문양은 생명의 나무처럼 갈라진다. 설계자는 '기록'과 '보존'을 같은 단어로 썼다.")})
		i += 1

func _scan_poi(key: String, text: String) -> void:
	if GameState.seen_notes.has("poi_" + key):
		Events.notify("이미 해독한 기록입니다.")
		return
	GameState.seen_notes["poi_" + key] = true
	var g := GameState.add_rewards(40, int(round(60 * float(GameState.role()["core_mult"]))))
	GameState.add_journal("유적 기록 해독", text)
	Events.say(text)
	Events.notify("기록 해독 (+%d SP)" % g.y)

func scan_targets() -> Array:
	return poi_targets

# ------------------------------------------------------------------ actions
func open_pod_menu() -> void:
	GameState.refill(100.0, 100.0)
	Events.notify("탐사정 보급 완료 — 산소·슈트 100%")
	Events.open_terminal.emit("warp")

func enter_cave() -> void:
	if get_meta("cave_blocked", false):   # v4 quake: the mouth may collapse while the S wave shakes
		Events.notify("흔들림 때문에 동굴 입구가 무너지고 있습니다 — 멎은 뒤에 들어가세요")
		return
	if has_method("_enter_cave_impl"):
		call("_enter_cave_impl")
		return
	var t := get_tree()
	GameState.save_game()
	var cave_scene := "res://scenes/cave.tscn"
	if ResourceLoader.exists(cave_scene):
		t.set_meta("cave_planet", planet_id)
		# v4.5 §1: covered first; the cave builds and warms behind the cover and lifts it
		var cave_name: String = planet.get("cave_name", "")
		SceneCover.change_scene(t, cave_scene, "%s 진입 중…" % (cave_name if cave_name != "" else "동굴"))
	else:
		Events.notify("동굴 입구가 무너져 있습니다.")

## Called by ExplorerTools every frame the laser fires, with the beam's end point.
## The beam runs from the explorer's eye; river hooks react (methane bubbles ignite).
func on_laser(point: Vector3) -> void:
	var rs := get_node_or_null("RiverSystem")
	if player != null and rs != null and rs.has_method("on_laser"):
		rs.on_laser(player.camera.global_position, point)

## The rescue beacon (safety net for any pit or ledge the explorer cannot leave): the pod's autopilot
## comes and lifts them back to the landing for RESCUE_SP science points. Not from caves (the cave
## has its own exit), not when already at the pod, and not for the dead (v4.4: the HUD's terminal button
## stays usable behind the death panel; it took the points and moved the body).
func can_rescue() -> bool:
	return player != null and not GameState.dead and not near_pod() and not in_cave() and not player.in_cave

func rescue_to_pod() -> bool:
	if not can_rescue():
		return false
	if GameState.science < RESCUE_SP:
		Events.notify("구조 비콘에는 과학 점수 %d SP가 필요합니다." % RESCUE_SP)
		return false
	GameState.science -= RESCUE_SP
	respawn_player()
	Events.screen_flash.emit(Color(0.7, 0.9, 1.0), 0.4)
	Events.notify("구조 비콘 — 탐사정이 당신을 착륙지로 데려왔습니다 (−%d SP)" % RESCUE_SP)
	GameState.save_game()
	return true

func respawn_player() -> void:
	player.global_position = spawn_point()
	player.velocity = Vector3.ZERO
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
	if hud != null and hud.close_note_by_interact():   # v4.2 §3: an open science note takes the press
		return
	var best = _nearest_interactable()
	if best != null:
		best["action"].call()

func refresh_creature_labels(species_id: String) -> void:
	for c in creatures:
		if c.species["id"] == species_id:
			c.refresh_label()

func _on_creature_removed(c: Creature) -> void:
	_respawn_queue.append({"c": c, "t": 90.0})

func _nearest_interactable():
	if player == null:
		return null
	var best = null
	var best_d := 1e9
	for it in interactables:
		var d := player.global_position.distance_to(it["pos"])
		if d < it["r"] and d < best_d:
			best = it
			best_d = d
	return best

# ------------------------------------------------------------------ frame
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
	elif event.is_action_pressed("map"): Events.open_map.emit()
	elif event.is_action_pressed("terminal"): Events.open_terminal.emit("")
	elif event.is_action_pressed("help"): Events.open_help.emit()
	elif event.is_action_pressed("refill"):
		if player.global_position.distance_to(_pod_pos) < POD_SHELTER_R * 2.0:
			open_pod_menu()
		else:
			Events.notify("탐사정 근처에서만 보급할 수 있습니다.")
	if event.is_action("use_tool") and (not event is InputEventMouse or InputMode.is_real_mouse(event)):   # left click on the game view (UI clicks never get here) or Q
		tools.holding = event.is_pressed()

## v4.5 §3: a concept's picture card over the world (the HUD banner's "자세히", the terminal academy). It
## holds the menu shield while it is up and lets go of it on closing, on death and on a scene change.
func open_picture_card(concept_id: String) -> Control:
	picture_card = PictureCard.open_in_world(self, concept_id)
	return picture_card

## Asks the helper whether to change the pointer (a menu opened or closed, the browser lock).
func _sync_mouse_lock(dt: float) -> void:
	var want := mouse_lock.sync(dt, ui_open, Input.mouse_mode)
	if want >= 0:
		Input.mouse_mode = want as Input.MouseMode

func _process(dt: float) -> void:
	if player == null:
		return
	if headless_fast:
		return
	_sync_mouse_lock(dt)
	player.controls_enabled = not ui_open and not GameState.dead
	_drain_air(dt)
	# sea / lake liquid (lava sea on Pyro, liquid methane on Glacies, drowning in water)
	_apply_sea(dt)
	# pod refill
	if player.global_position.distance_to(_pod_pos) < POD_SHELTER_R + 2.0:
		GameState.refill(30.0 * dt, 6.0 * dt)
	var it = _nearest_interactable()
	Events.interact_prompt.emit(it["prompt"] if it != null and not ui_open else "")
	for item in _respawn_queue.duplicate():
		item["t"] -= dt
		if item["t"] <= 0.0:
			item["c"].revive()
			_respawn_queue.erase(item)
	FieldCards.tick(self, hud, dt)   # v4.5 §3: a field card when its time comes
	GameState.tick_gear(dt)   # v4.6: resist gear wear, the nano mend
	GameState.autosave(dt)   # v4.4: progress kept without a landing (closing the tab lost it)

## Passive oxygen drain on unbreathable worlds, outside shelter; the O₂ tank wears while it works
## there (v4.6: 1 % per 30 s at Lv1).
func _drain_air(dt: float) -> void:
	var drain := float(planet["o2_drain"])
	if drain > 0.0 and not player_shelter_at(player.global_position):
		GameState.apply_damage(0.0, drain * dt, "산소 고갈")
		if not GameState.menu_open:
			GameState.wear("o2_tank_2", dt)

## A world freed with a menu open (a warp chosen in the terminal) leaves no shield behind.
func _exit_tree() -> void:
	if ui_open:
		GameState.drop_held_blows()
		GameState.menu_open = false

## v4.4: the slot is written at once when the game loses focus (the tab hidden, the phone's app switcher)
## or the window closes: the browser may drop the page without another frame. Not while a story dialogue
## pauses the world: a choice is applied before its scene is done, and a load would apply it twice.
func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_CLOSE_REQUEST] \
			and player != null and not headless_fast and not GameState.dead and can_process():
		GameState.save_game()

var _in_sea := false

func _apply_sea(dt: float) -> void:
	var feet := player.global_position.y - Player.CAPSULE_HALF_HEIGHT
	var depth := hf.water_level - feet
	if world_has_river_here():
		depth = 0.0
	var kind: String = planet["liquid"]["kind"]
	var fx := PlanetLiquid.effects(kind, depth, player.camera.global_position.y < hf.water_level)
	var inside := depth > 0.2
	if inside:
		# v4: wading speed, swimming and floating (even on lava) come from the player's physics
		if fx["suit"] > 0.0 or fx["o2"] > 0.0:
			GameState.apply_damage(fx["suit"] * dt, fx["o2"] * dt, planet["liquid"]["name"])
		if not _in_sea and kind != "water":
			Events.notify("%s — 즉시 벗어나세요!" % planet["liquid"]["name"])
			if fx["note"] != "" and not GameState.seen_notes.has(fx["note"]):
				GameState.seen_notes[fx["note"]] = true
				Events.science_note.emit(fx["note"])
	_in_sea = inside

## Footstep sound under the explorer (spec v3.2 §3.2): the sound of the v4 surface below.
func footstep_surface(feet: Vector3) -> String:
	return Surfaces.sound(surface_at(feet))

## The surface under the feet (spec v4 §1, TerrainSurface): the hub's metal deck, the pod, hazard
## overrides, props underfoot (rock), shallow liquid, then the ground the terrain shader paints.
func surface_at(feet: Vector3) -> String:
	return TerrainSurface.at(self, feet)

## A colossus's footfall (spec v4 §5): a small local quake — the view shakes with its strength
## (mag 0..1, already weakened by distance), and a strong one rattles a loose boulder off a slope.
func quake_at(pos: Vector3, mag: float) -> void:
	if player == null:
		return
	player.shake = maxf(player.shake, QUAKE_SHAKE * clampf(mag, 0.0, 1.0))
	if mag > 0.45 and not player.in_cave and randf() < 0.25 and Boulder.live_count(get_tree()) < 4:
		var a := randf() * TAU
		var p := Vector2(pos.x, pos.z) + Vector2(cos(a), sin(a)) * 30.0
		Boulder.spawn(self, self, Vector3(p.x, hf.height_at(p.x, p.y) + 2.0, p.y), Vector3.ZERO, 0.8)

## The tide chorister's song stirs the sea: Thalassia's next tsunami comes within SONG_HASTEN s.
func _on_colossus_sang(_pos: Vector3) -> void:
	var hd := get_node_or_null("HazardDirector")
	if hd != null and hd.has_method("hasten") and hd.hasten("tsunami", SONG_HASTEN) > 0:
		Events.notify("거인의 노래에 바다가 술렁입니다 — 해일이 다가옵니다")

## Hazards can change the ground for a while (thin ice, volcanic ash fall).
func surface_override(feet: Vector3) -> String:
	var hd := get_node_or_null("HazardDirector")
	return hd.surface_override(feet) if hd != null and hd.has_method("surface_override") else ""

## Sea / lake liquid at the feet, for buoyancy (rivers keep their own currents and depth rules).
## v4.1: in a river's drawn edge (River.in_edge) the river's own liquid holds the explorer up —
## the edge of a water-like river is swum, not walked on the bottom (hot rivers only burn).
func liquid_at(feet: Vector3) -> Dictionary:
	var er := _edge_river(feet)
	if er != null:
		if EDGE_LIQUID.has(er.kind):
			var d := er.surface_at(feet) - feet.y
			if d > 0.0:
				return {"kind": EDGE_LIQUID[er.kind], "depth": d}
		return {"kind": "", "depth": 0.0}
	var depth := hf.water_level - feet.y
	if depth <= 0.0 or _in_any_river(feet):
		return {"kind": "", "depth": 0.0}
	return {"kind": planet["liquid"]["kind"], "depth": depth}

## Liquid (PlayerPhysics density) of a river's drawn edge, by river kind; lava and plasma burn
## instead (RiverSystem._apply_edge).
const EDGE_LIQUID := {"tidal": "water", "flashflood": "water", "blackwater": "blackwater", "acid": "acid", "methane": "methane"}

## The river whose drawn edge the feet stand in (none over the sea, where the sea's rules hold).
func _edge_river(feet: Vector3) -> River:
	for key in ["river", "creek"]:
		if has_meta(key):
			var r: River = get_meta(key)
			if not r.is_inside(feet) and r.in_edge(feet, hf.height_at(feet.x, feet.z), hf.water_level):
				return r
	return null

## The sea surface as baked; set_sea_level() moves it (tsunami recession and flood) and every
## system that reads hf.water_level (wading, swimming, drowning, surfaces) follows.
var base_water_level := 0.0

func set_sea_level(y: float) -> void:
	hf.water_level = y
	var sea := get_node_or_null("Sea")
	if sea:
		sea.position.y = y

## Status-panel line (spec v4 §1): the surface and the move factor, or swimming / sinking.
func surface_text() -> String:
	if player == null:
		return ""
	if player.liquid_kind in ["lava", "plasma"] and player.liquid_depth > 0.2:
		return "%s — 즉시 벗어나세요" % planet["liquid"]["name"]   # you float on lava, but it burns
	if player.swimming:
		return player.swim_status()
	if player.sinking:
		return "%s 바닥 · 이동 %d%% · 산소 소모" % [planet["liquid"]["name"], int(round(PlayerPhysics.SEABED_SPEED * 100.0))]
	if player.sliding:
		return "%s · 비탈 미끄러짐" % Surfaces.get_surface(player.surface_id)["name"]
	return Surfaces.hud_text(player.surface_id, player.move_factor)

## The hub's market street, plaza and landing pad are a metal deck.
func on_market_deck(feet: Vector3) -> bool:
	return planet_id == "novaterra" and region_id == "main" and absf(feet.x) < 22.0 and feet.z > 24.0 and feet.z < 102.0

## Wading in a river ford or a shallow creek (water-like rivers only: lava and plasma burn).
func in_shallow_river(feet: Vector3) -> bool:
	for key in ["river", "creek"]:
		if has_meta(key):
			var r: River = get_meta(key)
			if r.kind in ["lava", "plasma"]:
				continue
			if r.is_inside(feet):
				return true
			var g := hf.height_at(feet.x, feet.z)
			if r.in_edge(feet, g, hf.water_level) and r.surface_at(feet) - g < PlayerPhysics.SWIM_DEPTH:
				return true   # a shallow edge: wading (deeper, the explorer swims: liquid_at)
	return false

func _in_any_river(feet: Vector3) -> bool:
	for key in ["river", "creek"]:
		if has_meta(key):
			var r: River = get_meta(key)
			if r.is_inside(feet) or r.in_edge(feet, hf.height_at(feet.x, feet.z), hf.water_level):
				return true
	return false

func world_has_river_here() -> bool:
	return _in_any_river(player.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0))

func _on_landed_hard(speed: float) -> void:
	if Player.hard_landing(speed) > 0.0:   # v4.6: through the shock legs
		Events.screen_flash.emit(Color(1, 0.3, 0.2), 0.4)

# ------------------------------------------------------------------ HUD queries
func telemetry_text() -> String:
	var p := player.global_position
	var temp := sky.temperature()
	var rad := float(planet["base_radiation"])
	var g := float(planet["gravity_g"])
	return "좌표 %d, %d · 고도 %.0fm\n중력 %.2fG · 몸무게 %d kg 상당 (지구 70 kg)\n%.1f°C · %.2fμSv · %sμT\n대기 %s" % [p.x, p.z, p.y - hf.water_level, g, GravityLab.weight_kg(g), temp, rad, str(planet["base_magnetic"]), planet["atmosphere"]]

const BIOME_NAMES := {0: "평원", 1: "해안", 2: "바다", 3: "호수", 4: "강", 5: "암석 절벽", 6: "고지대", 7: "분화구", 8: "동굴 입구", 9: "착륙지", 10: "위험 지대",
	11: "그을린 사막 (낮 쪽)", 12: "얼음 벌판 (밤 쪽)"}

## HUD name of a biome; on a tidally locked world the plain is the habitable terminator belt.
static func biome_name(b: int, tidal_lock: bool) -> String:
	if tidal_lock and b == HeightField.BIOME_PLAIN:
		return "경계 생명대 (노을 지대)"
	return BIOME_NAMES.get(b, "외계 지형")

func biome_label() -> String:
	var p := player.global_position
	var f := sky.forecast()
	var sec := int(f["seconds"])
	var left := ("%d분 %d초 후" % [sec / 60, sec % 60]) if sec >= 60 else ("%d초 후" % sec)
	var fc := "예보 불가 (재해 중)" if sky.locked else "예보 · %s (%s)" % [f["label"], left]   # spec v3 §8
	var parts := [region_name(), biome_name(hf.biome_at(p.x, p.z), layout.get("tidal_lock", false))]   # v4: the region first
	if sky.time_name() != "":
		parts.append(sky.time_name())
	parts.append_array([sky.label(), fc])
	return " · ".join(parts)

## Planets with obelisks hide their buried temple on the map until one is deciphered.
func temple_revealed() -> bool:
	var has_obelisk: bool = layout.get("ruins", []).any(func(r): return r["type"] == "obelisk")
	return not has_obelisk or GameState.seen_notes.has("temple_map:" + planet_id)

## Science notes that belong to a planet open on landing there (black hole sky, tidal lock...).
func show_landing_notes() -> void:
	var note: String = planet.get("landing_note", "")
	if note != "" and not GameState.seen_notes.has(note):
		GameState.seen_notes[note] = true
		Events.science_note.emit(note)

## The time of day for this planet in this run (spec v3.1 §3): picked once, kept until the
## game is closed; the first landing is in daylight. ?time=<slot> forces it (debug). Each region
## keeps its own time (they lie far apart on the planet).
func time_slot_for(id: String) -> String:
	if TimeOfDay.allowed(planet).has("fixed"):
		return "fixed"
	if GameState.forced_time != "":
		return GameState.forced_time
	var k := Regions.seed_key(id, region_id)
	if not GameState.run_times.has(k):
		var rng := RandomNumberGenerator.new()
		rng.seed = GameState.seed_for("%s:time" % k)
		GameState.run_times[k] = TimeOfDay.pick(planet, rng, first_landing)
	return GameState.run_times[k]

func active_hazard_text() -> String:
	return hazard_status

func quest_text() -> String:
	return Progression.quest_line()

func compass_markers() -> Array:
	var out := []
	var p := player.global_position
	out.append({"bearing": _bearing(p, _pod_pos), "color": Color("#7dd3fc")})
	if layout["cave"].has("entrance") and temple_revealed():
		out.append({"bearing": _bearing(p, _cave_pos), "color": Color("#a78bfa")})
	if waypoint != null:
		out.append({"bearing": _bearing(p, waypoint), "color": Color("#fb7185")})
	return out

func _bearing(from: Vector3, to: Vector3) -> float:
	# 0° = north (-Z), clockwise
	return fposmod(rad_to_deg(atan2(to.x - from.x, -(to.z - from.z))), 360.0)

func radar_markers(r: float) -> Array:
	var out := []
	var p := player.global_position
	for c in creatures:
		if not c.visible:
			continue
		var cp: Vector3 = c.global_position
		if absf(cp.x - p.x) > r or absf(cp.z - p.z) > r:
			continue
		var col := Color("#34d399") if not GameState.discovered.has(c.species["id"]) else Color("#38e0f8")
		if c.species["aggressive"]:
			col = Color("#fb7185")
		out.append({"x": cp.x, "z": cp.z, "color": col, "size": 2.5})
	out.append({"x": _pod_pos.x, "z": _pod_pos.z, "color": Color.WHITE, "size": 4.0})
	if layout["cave"].has("entrance") and temple_revealed():
		out.append({"x": _cave_pos.x, "z": _cave_pos.z, "color": Color("#a78bfa"), "size": 4.5})
	if waypoint != null:
		out.append({"x": waypoint.x, "z": waypoint.z, "color": Color("#fb7185"), "size": 4.0})
	return out

# ------------------------------------------------------------------ loading overlay
## v4.2 §8: one loading stage is done — its time is marked and, behind the loading screen, once this
## frame's work passed stage_budget_ms the next stage starts on a fresh frame (the bar moves, no frame
## carries the whole load; small stages share a frame). headless_fast (tests) builds everything in
## one go, as before.
var stage_budget_ms := LOAD_BUDGET_MS
var _frame_start := 0

func _stage(stage: String, progress: float, status: String) -> void:
	PerfMarks.mark(stage)
	if headless_fast or _loading == null:
		return
	_set_loading(progress, status)
	if (Time.get_ticks_usec() - _frame_start) / 1000.0 < stage_budget_ms:
		return
	await get_tree().process_frame
	_frame_start = Time.get_ticks_usec()

## While loading, the world neither runs (no oxygen drain, creatures, hazards or player physics before
## the explorer can see) nor draws in 3D (each loading frame would draw the half-built world behind the
## loading screen); the loading screen itself keeps drawing.
func _hold_world(on: bool) -> void:
	process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
	get_viewport().disable_3d = on

## v4.2 §8 shader warm-up (T7b: the session's first landing no slower than before T7). Behind the
## loading screen only what the first frame at the landing spot draws compiles: a proxy of each draw in
## view (or casting a shadow into it) not drawn yet this session, lit as the lights there light it,
## closest first, a few a frame on a stage far above the world (its camera sees only the proxies: the
## world is not drawn in these frames). The terminal draws its first page. Everything else — the rest of
## the world, the hidden tool effects, other light states, the warp — compiles after landing in idle
## frames (WarmupIdle), or was warmed on the title screen (WarmupPre). The shaders are kept for the session.
var warm_idle: WarmupIdle = null
var render_budget: RenderBudget = null
## v4.7.1 P: what the last landing's loading screen drew (tests, the perf probe): frames, proxies per
## light state, how many of them came from the recorded view all round (filling a frame's room), and the
## frames it would have drawn without those.
var warm_frames := 0
var warm_counts := {}
var around_filled := 0
var warm_frames_without_around := 0
## v4.7.1 P1/P3: where the loading screen does not draw the whole view all round (after the intro's held
## cuts at high; at low with no intro this session), the most draws of the recorded view all round it
## puts in the room a light state's last frame leaves (no frame more), by quality. Measured on a first
## run (docs/perf/v4.7.1-first-run.md): each costs its compile in that frame, 0.2–0.4 s on a computer.
const AROUND_FILL := {"high": 6, "low": 16}

func warm_context() -> String:
	return Warmup.world_context(GameState.quality)

func _warm_up(term: Node) -> void:
	get_viewport().disable_3d = false
	for l in Warmup.lights_under(self):   # the world's lights never reach a warm-up proxy (Warmup.PROXY_LAYER)
		Warmup.exclude_proxy_layer(l)
	for c in creatures:   # a capture's dissolve sprite, per species colour, made now (none on first use)
		if not (c is Colossus):
			ToolFX.dissolve_quad(Color(c.species["color"]))
	if ground_cover != null:   # its grass, pebbles and shards placed around the landing spot (the first frame draws them)
		ground_cover.update(player.global_position, 0.0)
	var draws := Warmup.draws(self, warm_context())
	Warmup.begin_landing()
	if term != null and term.has_method("warm_up"):
		term.warm_up()
	Warmup.stamp("warm_world")
	var screen_fx := Warmup.canvas_rig(self, _loading.layer if _loading else 50)   # hidden screen effects (under water ...)
	var first := {}   # what the first frame draws (the idle warm-up does their other light states early)
	for sig in Warmup.seen(player.camera, draws, sky.sun):
		first[sig] = true
	var groups := first_frame_draws(draws)
	var at_hand := [tools.fx, player]
	# (a phone: the light states the lights near the landing give; the tool lights add theirs elsewhere)
	var hand_states: Array = Warmup.STATES if ExplorerTools.lights_on() else Warmup.states_near(player.global_position, ExplorerTools.RANGE["laser"], Warmup.lights_under(self))
	var hand := Warmup.hand_groups(draws, at_hand, groups, hand_states)
	if ExplorerTools.lights_on():   # (final review #1) the world in view, as the tools' own lights light it
		var lit := tool_light_draws(draws, groups)
		for st in lit:
			if not hand.has(st):
				hand[st] = []
			hand[st].append_array(lit[st])
	PerfMarks.mark("warm_lists")   # (v4.7.1 P: what listing the draws costs, apart from drawing them)
	# v4.7 P: then the view all round the landing spot (what turning around brings into view)
	var around := around_draws(draws, [groups, hand]) if warms_around() else {}
	PerfMarks.mark("warm_around")
	# the first frame's draws, then (v4.5) what the explorer has at hand in the light states it may meet
	# near the landing: the tool effects, waiting hidden until used. A tool used in the first second after
	# landing — while moving, when the idle warm-up rests — finds its shaders compiled (spec v4.5 §1); the
	# idle warm-up does its other light states first. v4.7.1 P5: one run of frames per light state.
	var passes := warm_passes([groups, hand, around])
	warm_frames_without_around = 0
	for p in passes:
		warm_frames_without_around += ceili(p[1].size() / float(WARM_PER_FRAME))
	around_filled = _fill_around(passes, draws) if fills_around() else 0
	var total := 0
	for p in passes:
		total += p[1].size()
	warm_frames = 0
	warm_counts = {}
	if total == 0 and screen_fx != null:
		await get_tree().process_frame
	if total > 0:
		var stage := Warmup.stage(self, player.global_position)
		(stage.get_node("WarmCam") as Camera3D).current = true
		var done := 0
		for p in passes:
			var st: String = p[0]
			var list: Array = p[1]
			warm_counts[st] = list.size()
			var i := 0
			while i < list.size():   # a few per frame, so the bar keeps moving while the shaders compile
				_set_loading(0.96 + 0.04 * done / maxf(1.0, total), "탐사 장비 준비 중…")
				var batch := list.slice(i, i + WARM_PER_FRAME)
				Warmup.stage_draw(stage, batch, "" if st == "shadow" else st, p[2])
				i += batch.size()
				done += batch.size()
				warm_frames += 1
				await get_tree().process_frame
		player.camera.current = true
		stage.queue_free()
	if screen_fx != null:
		screen_fx.queue_free()
	if term != null and term.has_method("warm_up"):
		term.cool_down()
	Warmup.retain(self, draws)
	_hold_world(false)
	PerfMarks.mark("warmup")
	Warmup.stamp("warm_idle")
	warm_idle = WarmupIdle.new()
	warm_idle.setup(self, draws, player.global_position, at_hand, first, idle_soon(around))
	add_child(warm_idle)

## At high quality the tools light the world: the scanner's cone (a spot light, as far as it reaches) and
## the laser's flash and impact (omni lights, where the beam lands). The first frame's draws within reach,
## in the light states those lights add to the state they are in, less what `planned` (first_frame_draws)
## or the session already drew — {state: [draws]}, each list closest first. A scan or shot in the first
## second after landing then finds the ground, water and plants it lights compiled.
func tool_light_draws(draws: Array, planned: Dictionary) -> Dictionary:
	var seen := Warmup.seen(player.camera, draws, sky.sun)
	var lights := Warmup.lights_in_view(player.camera, Warmup.lights_under(self))
	var eye := player.camera.global_position
	var have := {}
	for st in planned:
		for e in planned[st]:
			have[st + "|" + e["sig"]] = true
	var out := {}
	var dist := {}
	var near_states := []
	for e in draws:
		var nodes: Array = seen.get(e["sig"], [])
		if nodes.is_empty() or Warmup.under_any(e, [tools.fx, player]):
			continue   # (shadow casters out of view take no light; what is at hand has its own pass)
		var d := Warmup.distance_of({"nodes": nodes}, eye)
		# v4.6 §C: animals walk into the scanner's cone after landing (twice as many now): an animal's
		# draw in view takes the tool lights' states wherever it stands
		var roams := _on_animal(nodes)
		var adds := []
		if d < ExplorerTools.RANGE["scanner"] or roams:
			adds.append("s")
		if d < ExplorerTools.RANGE["laser"] + 7.0 or roams:
			adds.append("o")
		var states: Array = Warmup.lit_states(nodes, lights)
		if roams:   # (and it may come to stand in any light the lamps near the landing give)
			if near_states.is_empty():
				near_states = Warmup.states_near(player.global_position, ExplorerTools.RANGE["laser"], Warmup.lights_under(self))
			for st in near_states:
				if not states.has(st):
					states.append(st)
		for st in states:
			for a in adds:
				var st2 := ("o" if st.contains("o") or a == "o" else "") + ("s" if st.contains("s") or a == "s" else "")
				if have.has(st2 + "|" + e["sig"]) or Warmup.drawn_in(e["sig"], st2):
					continue
				have[st2 + "|" + e["sig"]] = true
				dist[e["sig"]] = d
				if not out.has(st2):
					out[st2] = []
				out[st2].append(e)
	for st in out:
		out[st].sort_custom(func(a, b): return dist[a["sig"]] < dist[b["sig"]])
	return out

## Whether one of `nodes` belongs to an animal (a Creature, not a colossus).
static func _on_animal(nodes: Array) -> bool:
	for n in nodes:
		var p: Node = n
		while p != null:
			if p is Creature:
				return not (p is Colossus)
			p = p.get_parent()
	return false

## v4.7 P: the view all round the landing spot — what the explorer's eye, turned about in AROUND_STEPS
## steps (its pitch kept), draws and the first frame does not, by light state as first_frame_draws gives
## them, less the (state, draw) pairs the `planned` groups hold; the nearest turns first. A draw seen lit
## in some turn is not also listed for its shadow pass alone (its lit draw compiles that too). The
## loading screen draws them after the first frame's and what is at hand (warms_around). Measured on a
## visit without the intro (a second visit): turning right in the first half-minute of play compiled the
## draws beside and behind the landing view in place, about 60 GL links in one 8–11 s frame on a computer
## (docs/perf/v4.7-first-run.md).
const AROUND_STEPS := 8
## Whether this landing's loading screen draws the view all round (around_draws): at high quality (a
## computer), unless the intro's held cuts warmed this map (its planet's main map) this session — they warm its view all
## round right after the first frame's draws (WarmupPre.build_queue), and drawing what they left here too
## made a first visit's loading screen longer than before v4.7 (measured: +1.7 s on a computer). At low
## (a phone) not: measured, a first visit compiled nothing turning round, and warming the view all round
## at the landing doubled a second visit's loading screen (7 → 15 s) for a longest frame of 1.0–3.4 s.
func warms_around() -> bool:
	# v4.7.1: the intro warms the start planet's main map (WarmupPre: planet_view(planet, "main")), so another
	# region of that planet draws its view all round here too
	return WarmupPre.AROUND_EARLY.has(GameState.quality) and (Warmup.cut_planet != planet_id or region_id != Regions.MAIN)
func around_draws(draws: Array, planned: Array = []) -> Dictionary:
	var have := {}
	for groups in planned:
		for st in groups:
			for e in groups[st]:
				have[st + "|" + e["sig"]] = true
	var lit := {}   # sigs listed lit (planned or here)
	for key in have:
		if not key.begins_with("shadow|"):
			lit[key.substr(key.find("|") + 1)] = true
	var out := {}
	var yaw0 := player.yaw
	var pitch0 := player.pitch
	for k in range(1, AROUND_STEPS):
		# right and left in turn, the nearest turns first: 45° right, 45° left, 90° right ... behind
		var turn := TAU / AROUND_STEPS * floorf((k + 1) / 2.0) * (1.0 if k % 2 == 1 else -1.0)
		player.set_look(yaw0 - turn, pitch0)
		var g := first_frame_draws(draws)
		for st in g:
			for e in g[st]:
				if have.has(st + "|" + e["sig"]):
					continue
				have[st + "|" + e["sig"]] = true
				if st != "shadow":
					lit[e["sig"]] = true
				if not out.has(st):
					out[st] = []
				out[st].append(e)
	player.set_look(yaw0, pitch0)
	if out.has("shadow"):
		out["shadow"] = out["shadow"].filter(func(e): return not lit.has(e["sig"]))
		if out["shadow"].is_empty():
			out.erase("shadow")
	return out

## v4.7.1 P5: the loading screen's passes from its lists ([the first frame's, what is at hand, the view all
## round], each {state: [draws]}): one per light state, in the order the states first come, each the lists'
## draws in that order — [state, draws, shadow-only sigs]. Measured on a second visit (software GL): a pass
## per list and state drew twelve frames where eight do, and a frame costs 0.25–0.5 s besides its compiles.
## The shadow passes (a draw only casting the sun's shadow into the view) are one pass of their own.
static func warm_passes(lists: Array) -> Array:
	var by := {}
	var order := []
	for groups in lists:
		for st in groups:
			if not by.has(st):
				by[st] = []
				order.append(st)
			by[st].append_array(groups[st])
	var out := []
	for st in order:
		var only := {}
		if st == "shadow":
			for e in by[st]:
				only[e["sig"]] = true
		out.append([st, by[st], only])
	return out

## v4.7.1 P1/P3: whether the loading screen fills its frames' room with the recorded view all round (it
## does not draw the whole of it, warms_around): at high, after the intro's held cuts warmed this map (what
## they left of it); at low, when the intro did not warm it this session (a second visit) — after the
## intro a phone's first visit compiled nothing turning round (v4.7).
func fills_around() -> bool:
	if warms_around() or region_id != Regions.MAIN or not AROUND_FILL.has(GameState.quality):
		return false
	return GameState.quality == "high" or Warmup.cut_planet != planet_id

## The recorded view all round this landing spot (data/warm_draws.json "around", the start planets' main
## maps): {sig: [light states]}; {} elsewhere.
func recorded_around() -> Dictionary:
	var out := {}
	if region_id != Regions.MAIN:
		return out
	for r in Warmup.recorded(str(GameState.quality)):
		var sts: Array = r.get("around", {}).get(planet_id, [])
		if not sts.is_empty():
			out[r["sig"]] = sts
	return out

## v4.7.1 P2/P3: what the idle warm-up does right after the first frame's other light states, before the
## warp ({sig: [states]}, WarmupIdle.setup's `soon`): the view all round the landing spot (`around`, the
## loading screen's list, or else the record). At high every light state left — turning round and scanning
## or shooting there puts its draws in the tool lights' states (the scanner's spot, the laser's omni). At
## low (the tool lights stay off on a phone) the states it is recorded in: what the loading screen left.
func idle_soon(around: Dictionary) -> Dictionary:
	var sigs := {}
	for st in around:
		for e in around[st]:
			sigs[e["sig"]] = []
	if sigs.is_empty():
		sigs = recorded_around()
	if GameState.quality == "high":
		for sig in sigs:
			sigs[sig] = Warmup.STATES + ["shadow"]
	return sigs

## Puts draws of the recorded view all round (the world's own draws, in a recorded light state not drawn
## nor listed yet, closest to the landing spot first) in the room each light state's last frame leaves,
## AROUND_FILL[quality] at most in all. Returns how many.
func _fill_around(passes: Array, draws: Array) -> int:
	var rec := recorded_around()
	if rec.is_empty():
		return 0
	var listed := {}
	for p in passes:
		for e in p[1]:
			listed[p[0] + "|" + e["sig"]] = true
	var eye := player.camera.global_position
	var cand := draws.filter(func(e): return rec.has(e["sig"]))
	var dist := {}
	for e in cand:
		dist[e["sig"]] = Warmup.distance_of(e, eye)
	cand.sort_custom(func(a, b): return dist[a["sig"]] < dist[b["sig"]])
	var most: int = AROUND_FILL[GameState.quality]
	var n := 0
	for p in passes:
		var st: String = p[0]
		var room: int = (WARM_PER_FRAME - p[1].size() % WARM_PER_FRAME) % WARM_PER_FRAME
		if st == "shadow" or room == 0:
			continue
		for e in cand:
			if room == 0 or n >= most:
				break
			if rec[e["sig"]].has(st) and not listed.has(st + "|" + e["sig"]) and not Warmup.drawn_in(e["sig"], st):
				p[1].append(e)
				listed[st + "|" + e["sig"]] = true
				room -= 1
				n += 1
	return n

## The draws (from Warmup.draws) the first frame from the explorer's eye draws and has not drawn in that
## light state this session, by light state ("", "o", "s", "os"; "shadow": only casting a shadow into
## the view), each list closest first.
func first_frame_draws(draws: Array) -> Dictionary:
	var seen := Warmup.seen(player.camera, draws, sky.sun)
	var lights := Warmup.lights_in_view(player.camera, Warmup.lights_under(self))
	var eye := player.camera.global_position
	var groups := {}
	var dist := {}
	for e in draws:
		if not seen.has(e["sig"]):
			continue
		var states := ["shadow"]
		if not seen[e["sig"]].is_empty():
			states = Warmup.lit_states(seen[e["sig"]], lights)   # each a variant of its own
		for st in states:
			if Warmup.drawn_in(e["sig"], st):
				continue
			dist[e["sig"]] = Warmup.distance_of(e, eye)
			if not groups.has(st):
				groups[st] = []
			groups[st].append(e)
	for st in groups:
		groups[st].sort_custom(func(a, b): return dist[a["sig"]] < dist[b["sig"]])
	return groups

func _show_loading() -> void:
	SceneCover.drop(get_tree())   # v4.5 §1: the loading screen takes the place of a scene change's cover
	_loading = CanvasLayer.new()
	_loading.layer = 50
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.04, 0.08)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading.add_child(bg)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER)
	v.offset_left = -220
	v.offset_right = 220
	v.offset_top = -40
	_loading.add_child(v)
	var t := UIStyle.label("%s · %s 착륙 중" % [planet["name"], region_name()], 22, Color.WHITE)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var sub := UIStyle.label(planet["desc"] if region_id == "main" else Regions.get_region(planet_id, region_id)["desc"], 13, UIStyle.MUTED)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.custom_minimum_size = Vector2(440, 0)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(sub)
	_loading_bar = UIStyle.bar(UIStyle.CYAN)
	v.add_child(_loading_bar)
	_loading_status = UIStyle.label("", 12, UIStyle.MUTED)
	v.add_child(_loading_status)
	add_child(_loading)

func _set_loading(f: float, status: String) -> void:
	if _loading:
		_loading_bar.value = f * 100.0
		_loading_status.text = status

func _hide_loading() -> void:
	if _loading:
		_loading.queue_free()
		_loading = null

## The explorer went down: no more control, and the slot holds the cargo loss at once (v4.5 #9).
func _on_explorer_down(_cause: String) -> void:
	if player != null:
		player.controls_enabled = false
	GameState.save_after_death()
