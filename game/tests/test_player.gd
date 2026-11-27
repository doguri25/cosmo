extends "res://tests/test_case.gd"
const Planets = preload("res://data/planets.gd")

func _make_world(planet: String) -> Array:
	var hf := HeightField.load_planet(planet)
	var tc := TerrainChunks.new()
	tc.setup(hf, StandardMaterial3D.new(), "low")
	tree.root.add_child(tc)
	tc.set_process(false)
	var p := Player.new()
	p.configure(Planets.get_planet(planet))
	tree.root.add_child(p)
	return [hf, tc, p]

func test_player_lands_on_terrain() -> void:
	var w := _make_world("aether")
	var hf: HeightField = w[0]
	var p: Player = w[2]
	p.global_position = Vector3(10, hf.height_at(10, 10) + 6.0, 10)
	for i in 120:
		await tree.physics_frame
	assert_true(p.is_on_floor(), "on floor after falling")
	assert_near(p.global_position.y, hf.height_at(p.global_position.x, p.global_position.z) + Player.CAPSULE_HALF_HEIGHT, 0.4, "rests on terrain")
	w[1].queue_free(); p.queue_free()

func test_push_moves_player() -> void:
	var w := _make_world("aether")
	var hf: HeightField = w[0]
	var p: Player = w[2]
	p.global_position = Vector3(0, hf.height_at(0, 0) + Player.CAPSULE_HALF_HEIGHT + 0.05, 0)
	for i in 10:
		await tree.physics_frame
	var x0 := p.global_position.x
	for i in 60:
		p.push(Vector3(5, 0, 0))
		await tree.physics_frame
	assert_true(p.global_position.x - x0 > 3.0, "pushed along +x")
	w[1].queue_free(); p.queue_free()

func test_player_clamped_inside_world() -> void:
	var w := _make_world("aether")
	var p: Player = w[2]
	p.global_position = Vector3(800, 200, -800)
	await tree.physics_frame
	await tree.physics_frame
	assert_true(absf(p.global_position.x) <= Player.WORLD_LIMIT and absf(p.global_position.z) <= Player.WORLD_LIMIT, "clamped")
	w[1].queue_free(); p.queue_free()

func test_hud_builds() -> void:
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	assert_true(hud.get_node_or_null("Root/LeftColumn/StatusPanel") != null, "status panel exists")
	hud.queue_free()
