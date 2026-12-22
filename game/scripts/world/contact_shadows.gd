class_name ContactShadows
extends MultiMeshInstance3D
## v4.8 §G6: round shadows where things stand: rocks, trees, the pod, the animals — one MultiMesh (one
## draw call) laid on the terrain by its shader (shaders/contact_shadow.gdshader), at both qualities.
## Phones have no real shadows, so there each also throws a soft streak away from the sun; on a computer
## the sun's real shadows do that and only the dark foot is drawn (the animals, which cast no real
## shadow, keep the streak).
##
## The things that stand still are sorted into GRID m squares once; the nearest within the reach are laid
## out again when the explorer has walked STEP m. The animals near the explorer follow every frame.
## Nothing is drawn for a thing in water, and a flier's shadow fades with its height.

const GRID := 32.0
const STEP := 5.0
const REACH := {"high": 100.0, "low": 95.0}
const MAX_STILL := {"high": 72, "low": 48}
const MAX_ALIVE := {"high": 24, "low": 14}
const FLY_FADE := 16.0          # m above the ground a flier's shadow is gone
## height of a thing in its footprint's radii (how far its shadow falls), by model; others 1.4
const TALL := {"alien_tree_jungle": 7.0, "alien_tree_mushroom": 5.0, "cactus_prism": 5.0, "obsidian_pillar": 3.0, "ice_spire": 2.8,
	"monolith": 3.0, "obelisk_glyph": 3.5, "rock_c": 1.8, "crystal_cluster": 1.6, "rock_a": 0.9, "rock_b": 0.9, "rib_fossil": 0.8, "basalt_columns": 1.5}
## a tree's footprint is its trunk: its shadow is its crown's
const SPREAD := {"alien_tree_jungle": 4.6, "alien_tree_mushroom": 3.2, "cactus_prism": 2.2}

var world: Node = null
var mat: ShaderMaterial
var still: Array = []            # [x, z, radius, height in radii]: everything that stands on this map
var _cells := {}                 # Vector2i -> Array of indices into still
var _reach := 60.0
var _max_still := 48
var _max_alive := 14
var spots := PackedVector3Array()   # [x, z, radius] of each instance drawn, in order (tests, tools)
var _still_shown := 0
var _alive_shown := 0
var _last := Vector3(1e9, 0, 0)
var _alive_strength := 0.8
var _sky_key := ""

func setup(w: Node) -> void:
	world = w
	name = "ContactShadows"
	var q := "low" if GameState.quality == "low" else "high"
	_reach = REACH[q]
	_max_still = MAX_STILL[q]
	_max_alive = MAX_ALIVE[q]
	_gather()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = make_mesh()
	mm.instance_count = _max_still + _max_alive
	mm.visible_instance_count = 0
	spots.resize(mm.instance_count)
	# (always round the explorer: the shader lays each on the ground, so the engine cannot know the box)
	mm.custom_aabb = AABB(Vector3(-HeightField.HALF, -60, -HeightField.HALF), Vector3(HeightField.SIZE, 260, HeightField.SIZE))
	multimesh = mm
	mat = ShaderMaterial.new()
	mat.shader = load("res://shaders/contact_shadow.gdshader")
	mat.render_priority = -1   # under the water, the light shafts and every other see-through thing
	mat.set_shader_parameter("height_tex", GroundLook.height_texture(w.hf))
	mat.set_shader_parameter("cell", HeightField.STEP * (2.0 if q == "low" else 1.0))
	mat.set_shader_parameter("reach", _reach)
	material_override = mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sync_light()
	var at: Vector3 = w.player.global_position if w.get("player") != null else Vector3.ZERO
	refresh(at)

## Everything that stands on the map: the props (PropsScatter.feet) and the pod.
func _gather() -> void:
	var props = world.get("props")
	if props != null:
		for f in props.feet:
			var wide := float(SPREAD.get(f[3], 1.4))
			_add(f[0], f[1], f[2] * wide, float(TALL.get(f[3], 1.4)) / wide)
	if world.has_method("pod_position"):
		var p: Vector3 = world.pod_position()
		_add(p.x, p.z, 5.2, 1.0)

func _add(x: float, z: float, r: float, tall: float) -> void:
	var hf: HeightField = world.hf
	if hf.height_at(x, z) < hf.water_level + 0.1:
		return   # it stands in the water: the ground under it is not seen
	var k := Vector2i(floori(x / GRID), floori(z / GRID))
	if not _cells.has(k):
		_cells[k] = []   # (a plain Array: a packed one taken out of the Dictionary is a copy)
	_cells[k].append(still.size())
	still.append([x, z, minf(r, 9.0), tall])

func _process(_dt: float) -> void:
	if world == null or world.player == null:
		return
	sync_light()
	var p: Vector3 = world.player.global_position
	if Vector2(p.x - _last.x, p.z - _last.z).length() > STEP:
		refresh(p)
	else:
		_show_alive(p)

## Lays the nearest still things' shadows out again round `at`, then the animals'.
func refresh(at: Vector3) -> void:
	_last = at
	var near := []
	var n := int(ceil(_reach / GRID))
	var c := Vector2i(floori(at.x / GRID), floori(at.z / GRID))
	for dz in range(-n, n + 1):
		for dx in range(-n, n + 1):
			for i in _cells.get(c + Vector2i(dx, dz), []):
				var s: Array = still[i]
				var d := Vector2(s[0] - at.x, s[1] - at.z).length_squared()
				if d < _reach * _reach:
					near.append([d, i])
	near.sort_custom(func(a, b): return a[0] < b[0])
	_still_shown = mini(near.size(), _max_still)
	for k in _still_shown:
		var s: Array = still[near[k][1]]
		_put(k, s[0], s[1], s[2], 1.0, s[3] if _still_streak() else 0.0)
	_show_alive(at)

## (a computer's sun draws the real shadow of what stands still)
func _still_streak() -> bool:
	return GameState.quality == "low"

func _show_alive(at: Vector3) -> void:
	var hf: HeightField = world.hf
	var k := 0
	for c in world.creatures:
		if k >= _max_alive:
			break
		if not is_instance_valid(c) or c is Colossus or not c.visible:
			continue
		var p: Vector3 = c.global_position
		if absf(p.x - at.x) > _reach or absf(p.z - at.z) > _reach:
			continue
		var g := hf.height_at(p.x, p.z)
		if g < hf.water_level + 0.1:
			continue
		var up := maxf(p.y - g, 0.0)
		var a := 1.0 - up / FLY_FADE
		if a <= 0.0:
			continue
		_put(_still_shown + k, p.x, p.z, c.radius * (1.0 + up * 0.06), a * _alive_strength, 1.2 if up < 0.6 else 0.0)
		k += 1
	_alive_shown = k
	multimesh.visible_instance_count = _still_shown + k

func _put(i: int, x: float, z: float, r: float, strength: float, tall: float) -> void:
	spots[i] = Vector3(x, z, r)
	multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(x, 0.0, z)))
	multimesh.set_instance_custom_data(i, Color(r, strength, tall, 0.0))

## The sun's side and strength: a high sun throws short dark shadows, a cloudy sky hardly any streak.
func sync_light() -> void:
	var sky = world.get("sky")
	if sky == null or sky.sun == null:
		return
	var key := "%s|%s|%.1f" % [sky.weather, sky.time_slot, sky.sun.light_energy]
	if key == _sky_key:
		return
	_sky_key = key
	var to_sun: Vector3 = sky.sun.basis.z.normalized()
	var flat := Vector2(-to_sun.x, -to_sun.z)
	mat.set_shader_parameter("away", flat.normalized() if flat.length() > 0.01 else Vector2(0, 1))
	mat.set_shader_parameter("streak", clampf(flat.length() / maxf(to_sun.y, 0.2), 0.0, 2.2))
	var hard := clampf(sky.sun.light_energy / 1.5, 0.0, 1.0)
	var low := GameState.quality == "low"
	mat.set_shader_parameter("core_strength", lerpf(0.42, 0.74 if low else 0.55, hard))
	mat.set_shader_parameter("streak_strength", lerpf(0.0, 0.6, smoothstep(0.3, 0.9, hard)))
	mat.set_shader_parameter("tint", Color(sky.env.fog_light_color).darkened(0.86))

# ------------------------------------------------------------------ queries (tests, tools)
func shown() -> int:
	return _still_shown + _alive_shown

func shown_alive() -> int:
	return _alive_shown

## A flat square of 6 x 6 cells, -1..1: enough vertices to lie on uneven ground.
static func make_mesh() -> ArrayMesh:
	const K := 6
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	for z in K + 1:
		for x in K + 1:
			v.append(Vector3(x * 2.0 / K - 1.0, 0, z * 2.0 / K - 1.0))
	for z in K:
		for x in K:
			var i := z * (K + 1) + x
			idx.append_array([i, i + 1, i + K + 1, i + 1, i + K + 2, i + K + 1])
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m
