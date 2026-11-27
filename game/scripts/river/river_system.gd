class_name RiverSystem
extends Node3D
## World hook: builds the planet's dangerous river (ribbon mesh, crossings) and applies
## current / fluid damage to the player. Frees itself on planets without a river.

const Planets = preload("res://data/planets.gd")

const LIQUID := {
	"tidal": ["#1aa3b8", "#0e7490", 0.35],
	"blackwater": ["#2a1d0c", "#3f5212", 0.4],
	"flashflood": ["#8a6a3a", "#3a2a14", 0.1],
	"lava": ["#ff5a14", "#ff3d00", 1.6],
	"acid": ["#c9d43a", "#7f8b10", 0.6],
	"methane": ["#7aa8e8", "#3b6fd0", 0.5],
	"plasma": ["#c084fc", "#a855f7", 1.4],
}
const SHADER_KIND := {"tidal": 0, "blackwater": 4, "flashflood": 0, "lava": 1, "acid": 5, "methane": 2, "plasma": 3}

var world: Node = null
var river: River
var mesh_inst: MeshInstance3D
var mat: ShaderMaterial
var _was_inside := false
var _noted := false

## crossing plan: deadly rivers only get bridges
static func crossing_type(layout_type: String, kind: String) -> String:
	if kind in ["lava", "methane", "plasma"]:
		return "bridge"
	return layout_type

func setup(w: Node) -> void:
	world = w
	var hf: HeightField = w.hf
	if hf.river_line.size() < 2:
		queue_free()
		return
	name = "RiverSystem"
	var kind: String = Planets.get_planet(w.planet_id)["river"]["kind"]
	var lay: Dictionary = w.layout["river"]
	river = River.new()
	river.name = "River"
	river.setup(hf.river_line, float(lay["width"]), kind)
	add_child(river)
	_build_mesh()
	for c in lay["crossings"]:
		_build_crossing(Vector2(c[0], c[1]), crossing_type(c[2], kind))
	w.set_meta("river", river)

func _build_mesh() -> void:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var n := river.pts.size()
	var half := river.width * 0.5 + 1.5
	var along := 0.0
	for i in n:
		var p := river.pts[i]
		var a := river.pts[maxi(i - 1, 0)]
		var b := river.pts[mini(i + 1, n - 1)]
		var t := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var nrm := Vector3(-t.z, 0, t.x)
		if i > 0:
			along += Vector2(p.x - river.pts[i - 1].x, p.z - river.pts[i - 1].z).length()
		verts.append(Vector3(p.x, p.y, p.z) + nrm * half)
		verts.append(Vector3(p.x, p.y, p.z) - nrm * half)
		uvs.append(Vector2(0, along / 10.0))
		uvs.append(Vector2(1, along / 10.0))
		if i < n - 1:
			var k := i * 2
			idx.append_array([k, k + 1, k + 2, k + 1, k + 3, k + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mat = ShaderMaterial.new()
	mat.shader = load("res://shaders/river.gdshader")
	var l: Array = LIQUID[river.kind]
	mat.set_shader_parameter("liquid_color", Color(l[0]))
	mat.set_shader_parameter("emissive_color", Color(l[1]))
	mat.set_shader_parameter("emission_strength", l[2])
	mat.set_shader_parameter("kind", SHADER_KIND[river.kind])
	mat.set_shader_parameter("noise_tex", Water.noise_tex())
	am.surface_set_material(0, mat)
	mesh_inst = MeshInstance3D.new()
	mesh_inst.name = "RiverMesh"
	mesh_inst.mesh = am
	mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_inst)
	if river.kind in ["lava", "plasma"]:
		# glow lights along the river
		for i in range(0, n, 24):
			var ol := OmniLight3D.new()
			ol.light_color = Color(l[1])
			ol.omni_range = 26.0
			ol.light_energy = 1.4
			ol.position = river.pts[i] + Vector3(0, 3, 0)
			add_child(ol)

func _build_crossing(c: Vector2, kind: String) -> void:
	var cl := river.closest(Vector3(c.x, 0, c.y))
	var t: Vector3 = cl["tangent"]
	var nrm := Vector3(-t.z, 0, t.x)
	var centre: Vector3 = cl["point"]
	var hf: HeightField = world.hf
	var style: Dictionary = PropsScatter.STYLE.get(world.planet_id, PropsScatter.STYLE["aether"])
	if kind == "bridge":
		var span := river.width + 16.0
		var bl := hf.height_at(centre.x + nrm.x * span * 0.5, centre.z + nrm.z * span * 0.5)
		var br := hf.height_at(centre.x - nrm.x * span * 0.5, centre.z - nrm.z * span * 0.5)
		var deck_y := maxf(centre.y + river.SURGE_HEIGHT + 1.2, (bl + br) * 0.5 + 0.3)
		var b := ModelLib.instance_tinted("res://assets/models/props/bridge_architect.glb", Color(style["rock"]).lightened(0.2), Color(style["glow"]))
		b.position = Vector3(centre.x, deck_y, centre.z)
		# deck runs along local Z: align it with the river normal
		b.rotation.y = atan2(nrm.x, nrm.z)
		add_child(b)
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(4.0, 0.6, 34.0)
		cs.shape = sh
		body.add_child(cs)
		body.position = b.position
		body.rotation.y = b.rotation.y
		add_child(body)
		# ramps down to the banks
		for side in [-1, 1]:
			var end: Vector3 = b.position + nrm * side * 17.0
			var ground := hf.height_at(end.x, end.z)
			if deck_y - ground > 0.4:
				var ramp := StaticBody3D.new()
				var rcs := CollisionShape3D.new()
				var rsh := BoxShape3D.new()
				var run := 8.0
				rsh.size = Vector3(4.0, 0.4, sqrt(run * run + pow(deck_y - ground, 2)))
				rcs.shape = rsh
				ramp.add_child(rcs)
				ramp.position = (end + nrm * side * run * 0.5)
				ramp.position.y = (deck_y + ground) * 0.5
				ramp.rotation.y = b.rotation.y
				ramp.rotate_object_local(Vector3.RIGHT, side * atan2(deck_y - ground, run))
				add_child(ramp)
		var tag := ModelLib.label3d("설계자 다리", 34, Color(style["glow"]))
		tag.position = b.position + Vector3(0, 4, 0)
		tag.visibility_range_end = 90.0
		add_child(tag)
	else:
		var count := 7
		for k in count:
			var off := (float(k) / (count - 1) - 0.5) * (river.width + 4.0)
			var p := centre + nrm * off
			var top := centre.y + 0.35
			var s := ModelLib.instance_tinted("res://assets/models/props/stepping_stone.glb", Color(style["rock"]), Color(style["glow"]))
			s.position = Vector3(p.x, top - 0.6, p.z)
			add_child(s)
			var body := StaticBody3D.new()
			var cs := CollisionShape3D.new()
			var sh := CylinderShape3D.new()
			sh.radius = 1.3
			sh.height = 1.2
			cs.shape = sh
			body.add_child(cs)
			body.position = Vector3(p.x, top - 0.6, p.z)
			add_child(body)

func _physics_process(dt: float) -> void:
	if world == null or world.player == null or river == null:
		return
	mesh_inst.visible = not river.is_dry()
	mesh_inst.position.y = river.surge * River.SURGE_HEIGHT
	var sp := float(river.spec()["push"]) if river.surge < 0.5 else float(river.spec()["surge_push"])
	mat.set_shader_parameter("speed", sign(sp) * clampf(absf(sp) * 0.12, 0.15, 1.6))
	var pl: Player = world.player
	var feet := pl.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
	var inside := river.is_inside(feet)
	if inside:
		var fx := river.effects(feet)
		pl.push(fx["push"])
		pl.slow_factor = minf(pl.slow_factor, 0.6)
		var drown := 0.0
		if pl.camera.global_position.y < river.surface_at(feet) and river.kind in ["tidal", "blackwater", "flashflood"]:
			drown = 8.0
		GameState.apply_damage(fx["suit"] * dt, (fx["o2"] + drown) * dt, Planets.get_planet(world.planet_id)["river"]["name"])
		if river.spec().has("lift"):
			pl.push(Vector3(0, river.spec()["lift"], 0))
		if not _was_inside:
			Events.notify("%s 진입 — 위험!" % Planets.get_planet(world.planet_id)["river"]["name"])
			if not GameState.seen_notes.has("river_" + river.kind):
				GameState.seen_notes["river_" + river.kind] = true
				Events.science_note.emit("river_" + river.kind)
	_was_inside = inside
