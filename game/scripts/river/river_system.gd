class_name RiverSystem
extends Node3D
## World hook: builds the planet's dangerous river (ribbon mesh, crossings) and applies
## current / fluid damage to the player. Frees itself on planets without a river.

const Planets = preload("res://data/planets.gd")
const Items = preload("res://data/items.gd")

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
## Methane bubbles rise from the blackwater where the air is rich enough to burn them
## (Verdant, O₂ 29%); the laser ignites a spot (spec §4.5).
const BUBBLE_PLANETS := ["verdant"]
const BUBBLE_SPACING := 70.0   # m along the river between spots
const BUBBLE_HIT_R := 2.2      # the laser line must pass this close to a spot
const BUBBLE_REGROW := 25.0    # s until a spent spot bubbles again
const BLAST_R := 7.0
const BLAST_SUIT := 25.0       # suit damage at the centre (heat channel), half at the edge
const BLAST_PUSH := 12.0
## Natural rock arch (spec §4.5 "자연 아치"): a walkable stone span from bank to bank.
const ARCH_WIDTH := 5.0
const ARCH_MAX_SLOPE := 0.9    # steepest walkway (rise/run), under the player's 52° floor limit
const ARCH_CLEARANCE := 3.0    # m above the flood level
const FORD_SLOW := 0.85        # extra wading slow-down in a ford; the "shallow" surface (v4) adds × 0.6
const WATER_RIVER_SLOW := 1.0  # v4: water-like rivers slow you through their "shallow" surface (× 0.6)
const HOT_RIVER_SLOW := 0.6    # lava and plasma are no surface you wade on: they slow you here

var world: Node = null
var river: River
var mesh_inst: MeshInstance3D
var mat: ShaderMaterial
var bubbles: Array = []        # [{pos: Vector3 (surface), fx: CPUParticles3D, regrow: float}]
var arches: Array = []         # [{centre: Vector3 (river surface), nrm: Vector3 (across), half: float, top: float}]
var creek: River = null         # a planet's second, small river (layout "creek": Pyro's acid creek)
var creek_mat: ShaderMaterial
var creek_name := ""
var creek_note := ""
var _was_inside := false
var _was_wading := false
var _in_creek := false
var _noted := false

## crossing plan: deadly rivers only get bridges (no wading, no open rock span)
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
	if kind == "blackwater" and w.planet_id in BUBBLE_PLANETS:
		_build_bubbles(lay["crossings"])
	w.set_meta("river", river)
	var cl: Dictionary = w.layout.get("creek", {})
	if hf.creek_line.size() >= 2 and not cl.is_empty():
		creek = River.new()
		creek.name = "Creek"
		creek.setup(hf.creek_line, float(cl["width"]), cl["kind"])
		add_child(creek)
		creek_name = cl.get("name", "개울")
		creek_note = cl.get("note", "")
		var cm := _ribbon(creek, 1.5, "CreekMesh")
		creek_mat = cm.mesh.surface_get_material(0)
		w.set_meta("creek", creek)

func _build_mesh() -> void:
	mesh_inst = _ribbon(river, 1.5, "RiverMesh")
	mat = mesh_inst.mesh.surface_get_material(0)
	var l: Array = LIQUID[river.kind]
	var n := river.pts.size()
	if river.kind in ["lava", "plasma"]:
		# glow lights along the river
		for i in range(0, n, 24):
			var ol := OmniLight3D.new()
			ol.light_color = Color(l[1])
			ol.omni_range = 26.0
			ol.light_energy = 1.4
			ol.position = river.pts[i] + Vector3(0, 3, 0)
			add_child(ol)

## Flowing liquid ribbon along r's centreline (margin m wider than the channel on each side),
## drawn with the river shader in r.kind's colours.
func _ribbon(r: River, margin: float, mesh_name: String) -> MeshInstance3D:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var n := r.pts.size()
	var half := r.width * 0.5 + margin
	var along := 0.0
	for i in n:
		var p := r.pts[i]
		var a := r.pts[maxi(i - 1, 0)]
		var b := r.pts[mini(i + 1, n - 1)]
		var t := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var nrm := Vector3(-t.z, 0, t.x)
		if i > 0:
			along += Vector2(p.x - r.pts[i - 1].x, p.z - r.pts[i - 1].z).length()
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
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/river.gdshader")
	var l: Array = LIQUID[r.kind]
	m.set_shader_parameter("liquid_color", Color(l[0]))
	m.set_shader_parameter("emissive_color", Color(l[1]))
	m.set_shader_parameter("emission_strength", l[2])
	m.set_shader_parameter("kind", SHADER_KIND[r.kind])
	m.set_shader_parameter("noise_tex", Water.noise_tex())
	am.surface_set_material(0, m)
	var mi := MeshInstance3D.new()
	mi.name = mesh_name
	mi.mesh = am
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi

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
	elif kind == "arch":
		_build_arch(centre, nrm, t, style)
	elif kind == "ford":
		_build_ford(centre, nrm, t, style)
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

## Height of the arch walkway at s in [-1, 1] (bank to bank): rising from the bank ground g0/g1
## by `rise` at the middle; past |s| > 1 it dips into the ground so the ends meet the bank.
static func arch_height(g0: float, g1: float, rise: float, s: float) -> float:
	return lerpf(g0, g1, (s + 1.0) * 0.5) + rise * (1.0 - s * s)

func _build_arch(centre: Vector3, nrm: Vector3, t: Vector3, style: Dictionary) -> void:
	var hf: HeightField = world.hf
	var half := river.width * 0.5 + 10.0
	var g0 := 0.0
	var g1 := 0.0
	var top := 0.0
	var rise := 0.0
	for _pass in 4:
		g0 = hf.height_at(centre.x - nrm.x * half, centre.z - nrm.z * half)
		g1 = hf.height_at(centre.x + nrm.x * half, centre.z + nrm.z * half)
		top = maxf(centre.y + River.SURGE_HEIGHT + ARCH_CLEARANCE, maxf(g0, g1) + 2.0)
		rise = top - (g0 + g1) * 0.5
		var need := (2.0 * rise + absf(g1 - g0) * 0.5) / ARCH_MAX_SLOPE
		if need <= half:
			break
		half = need
	var rock := StandardMaterial3D.new()
	rock.albedo_color = Color(style["rock"]).lightened(0.12)
	rock.roughness = 1.0
	var body := StaticBody3D.new()
	body.name = "NaturalArch"
	add_child(body)
	var n_seg := 16
	for k in n_seg:
		var s0 := -1.12 + 2.24 * k / n_seg
		var s1 := -1.12 + 2.24 * (k + 1) / n_seg
		var p0 := Vector3(centre.x, 0, centre.z) + nrm * half * s0
		var p1 := Vector3(centre.x, 0, centre.z) + nrm * half * s1
		p0.y = arch_height(g0, g1, rise, s0)
		p1.y = arch_height(g0, g1, rise, s1)
		var dir := p1 - p0
		var mid := (p0 + p1) * 0.5
		var basis := Basis.looking_at(dir.normalized(), Vector3.UP)
		var seg_len := dir.length() + 0.4
		# collision slab: its top face lies on the walkway line
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(ARCH_WIDTH, 1.0, seg_len)
		cs.shape = sh
		cs.transform = Transform3D(basis, mid - basis.y * 0.5)
		body.add_child(cs)
		# rock mass, thicker toward the feet like a weathered sandstone arch
		var thick := lerpf(1.8, 5.0, clampf(absf(s0 + s1) * 0.5, 0.0, 1.0))
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(ARCH_WIDTH + 0.8, thick, seg_len)
		bm.material = rock
		mi.mesh = bm
		mi.transform = Transform3D(basis, mid - basis.y * thick * 0.5)
		add_child(mi)
	for side in [-1.0, 1.0]:
		var foot: Vector3 = Vector3(centre.x, 0, centre.z) + nrm * half * side + t * (ARCH_WIDTH * 0.5 + 2.5)
		var r := ModelLib.instance_tinted("res://assets/models/props/rock_b.glb", Color(style["rock"]), Color(style["glow"]))
		r.position = Vector3(foot.x, hf.height_at(foot.x, foot.z) - 0.3, foot.z)
		r.scale = Vector3.ONE * 2.2
		add_child(r)
	var tag := ModelLib.label3d("자연 아치", 34, Color(style["glow"]))
	tag.position = Vector3(centre.x, top + 3.5, centre.z)
	tag.visibility_range_end = 90.0
	add_child(tag)
	arches.append({"centre": centre, "nrm": nrm, "half": half, "top": top})

func _build_ford(centre: Vector3, nrm: Vector3, t: Vector3, style: Dictionary) -> void:
	river.fords.append(Vector2(centre.x, centre.z))
	# low flat stones mark the up- and downstream edges of the wading stretch
	for edge in [-1.0, 1.0]:
		for k in 4:
			var off := (float(k) / 3.0 - 0.5) * (river.width - 2.0)
			var p: Vector3 = centre + t * edge * (River.FORD_R - 1.0) + nrm * off
			var s := ModelLib.instance_tinted("res://assets/models/props/stepping_stone.glb", Color(style["rock"]), Color(style["glow"]))
			s.position = Vector3(p.x, world.hf.height_at(p.x, p.z) - 0.35, p.z)
			s.scale = Vector3(0.8, 0.4, 0.8)
			add_child(s)
	var tag := ModelLib.label3d("얕은 여울 · 걸어서 건널 수 있음", 30, Color(style["glow"]))
	tag.position = centre + Vector3(0, 3.0, 0)
	tag.visibility_range_end = 70.0
	add_child(tag)

# ------------------------------------------------------------------ methane bubbles
func _build_bubbles(crossings: Array) -> void:
	var n := river.pts.size()
	var total := 0.0
	for i in range(1, n):
		total += Vector2(river.pts[i].x - river.pts[i - 1].x, river.pts[i].z - river.pts[i - 1].z).length()
	var along := 0.0
	var next := BUBBLE_SPACING * 0.5
	var side := 1.0
	for i in range(1, n - 1):
		var p := river.pts[i]
		along += Vector2(p.x - river.pts[i - 1].x, p.z - river.pts[i - 1].z).length()
		if along < next or along < total * 0.08 or along > total * 0.92:
			continue
		var clear := true
		for c in crossings:
			if Vector2(p.x, p.z).distance_to(Vector2(float(c[0]), float(c[1]))) < 22.0:
				clear = false
		if not clear:
			continue
		next = along + BUBBLE_SPACING
		var a := river.pts[i - 1]
		var b := river.pts[i + 1]
		var tan := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var pos := p + Vector3(-tan.z, 0, tan.x) * side * river.width * 0.25
		pos.y = river.surface_at(pos)
		side = -side
		var fx := CPUParticles3D.new()
		fx.position = pos
		fx.amount = 16
		fx.lifetime = 1.4
		fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		fx.emission_sphere_radius = 1.4
		fx.direction = Vector3.UP
		fx.spread = 10.0
		fx.gravity = Vector3(0, 1.2, 0)
		fx.initial_velocity_min = 0.2
		fx.initial_velocity_max = 0.6
		fx.scale_amount_min = 0.6
		fx.scale_amount_max = 1.4
		var sm := SphereMesh.new()
		sm.radius = 0.12
		sm.height = 0.24
		sm.radial_segments = 8
		sm.rings = 4
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.75, 0.8, 0.45, 0.7)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.roughness = 0.1
		sm.material = m
		fx.mesh = sm
		fx.visibility_range_end = 120.0
		add_child(fx)
		bubbles.append({"pos": pos, "fx": fx, "regrow": 0.0})

## The laser beam runs from..to: the first live bubble spot on the line (with clear terrain in
## between) ignites. Returns true when something exploded.
func on_laser(from: Vector3, to: Vector3) -> bool:
	for b in bubbles:
		if b["regrow"] > 0.0:
			continue
		var p: Vector3 = b["pos"]
		var q := Geometry3D.get_closest_point_to_segment(p, from, to)
		if q.distance_to(p) > BUBBLE_HIT_R or not _clear_line(from, q):
			continue
		explode(b)
		return true
	return false

func _clear_line(from: Vector3, to: Vector3) -> bool:
	var hf: HeightField = world.hf
	for k in range(1, 8):
		var s := from.lerp(to, k / 8.0)
		if s.y < hf.height_at(s.x, s.z) - 0.5:
			return false
	return true

func explode(b: Dictionary) -> void:
	var p: Vector3 = b["pos"]
	b["regrow"] = BUBBLE_REGROW
	(b["fx"] as CPUParticles3D).emitting = false
	var flash := OmniLight3D.new()
	flash.name = "MethaneBlast"
	flash.light_color = Color(1.0, 0.65, 0.25)
	flash.omni_range = 22.0
	flash.light_energy = 9.0
	flash.position = p + Vector3(0, 1.5, 0)
	add_child(flash)
	var ball := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(1.0, 0.6, 0.2, 0.85)
	sm.material = m
	ball.mesh = sm
	ball.position = p + Vector3(0, 1.0, 0)
	add_child(ball)
	var tw := create_tween()
	tw.tween_property(flash, "light_energy", 0.0, 0.7)
	tw.parallel().tween_property(ball, "scale", Vector3.ONE * 4.5, 0.5)
	tw.parallel().tween_property(m, "albedo_color:a", 0.0, 0.6)
	tw.tween_callback(func(): flash.queue_free(); ball.queue_free())
	var pl: Player = world.player
	var d := pl.global_position.distance_to(p)
	if d < 80.0:
		Audio.play_at("hit", p, 2.0, 120.0)
	if d < BLAST_R:
		var item := Items.resist_item_for("heat")
		var resist := Items.RESIST_FACTOR if item != "" and GameState.has_item(item) else 1.0
		GameState.apply_damage(BLAST_SUIT * (1.0 - 0.5 * d / BLAST_R) * resist, 0.0, "메탄 폭발")
		var away := Vector3(pl.global_position.x - p.x, 0, pl.global_position.z - p.z)
		away = away.normalized() if away.length() > 0.1 else Vector3.FORWARD
		pl.add_impulse(away * BLAST_PUSH + Vector3(0, 6.0, 0))
		pl.shake = maxf(pl.shake, 0.12)
		Events.screen_flash.emit(Color(1.0, 0.6, 0.2), 0.5)
	Events.notify("메탄 거품 폭발!")
	if not GameState.seen_notes.has("methane_bubble"):
		GameState.seen_notes["methane_bubble"] = true
		Events.science_note.emit("methane_bubble")

func _tick_bubbles(dt: float) -> void:
	for b in bubbles:
		if b["regrow"] > 0.0:
			b["regrow"] -= dt
			if b["regrow"] <= 0.0:
				(b["fx"] as CPUParticles3D).emitting = true

func _physics_process(dt: float) -> void:
	if world == null or world.player == null or river == null:
		return
	_tick_bubbles(dt)
	mesh_inst.visible = not river.is_dry()
	mesh_inst.position.y = river.surge * River.SURGE_HEIGHT
	var sp := float(river.spec()["push"]) if river.surge < 0.5 else float(river.spec()["surge_push"])
	mat.set_shader_parameter("speed", sign(sp) * clampf(absf(sp) * 0.12, 0.15, 1.6))
	var pl: Player = world.player
	var feet := pl.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
	if not river.is_dry():   # the river is heard along its whole bank, louder in a surge
		Audio.spot("river", Audio.river_sound(river.kind), river.closest(feet)["point"], 6.0 * river.surge, 110.0, river.width * 0.5)
	var inside := river.is_inside(feet)
	var wading := inside and river.in_ford(feet)
	if wading:
		# shallow ford: slow going and a gentle current, but no fluid damage
		pl.slow_factor = minf(pl.slow_factor, FORD_SLOW)
		pl.push(river.flow_force(feet) * 0.25)
		if not _was_wading:
			Events.notify("얕은 여울 — 천천히 걸어서 건너세요")
		inside = false
	_was_wading = wading
	if inside:
		var fx := river.effects(feet)
		pl.push(fx["push"])
		pl.slow_factor = minf(pl.slow_factor, HOT_RIVER_SLOW if river.kind in ["lava", "plasma"] else WATER_RIVER_SLOW)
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
	_apply_creek(pl, feet, dt)

## The second river is shallow: no drowning, just its fluid (acid: suit corrosion) and a current.
func _apply_creek(pl: Player, feet: Vector3, dt: float) -> void:
	if creek == null:
		return
	var in_creek := creek.is_inside(feet)
	if in_creek:
		var fx := creek.effects(feet)
		pl.push(fx["push"])
		pl.slow_factor = minf(pl.slow_factor, HOT_RIVER_SLOW if creek.kind in ["lava", "plasma"] else WATER_RIVER_SLOW)
		GameState.apply_damage(fx["suit"] * dt, fx["o2"] * dt, creek_name)
		if not _in_creek:
			Events.notify("%s 진입 — 슈트 부식!" % creek_name)
			if creek_note != "" and not GameState.seen_notes.has(creek_note):
				GameState.seen_notes[creek_note] = true
				Events.science_note.emit(creek_note)
	_in_creek = in_creek
