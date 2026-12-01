class_name Warmup
extends RefCounted
## v4.2 §8 shader warm-up. A GL shader compiles (with all its variants) the first time something
## draws with it, and it stays compiled only while its shader lives. Before this, every planet load
## freed the world's shaders with the world and the first frame after the loading screen compiled
## them all again (seconds on the web), and the first laser / capture / scan compiled the tools'
## effect materials in the middle of play.
##
## Now, behind the loading screen:
##  * `rig()` puts a tiny proxy of every draw the world can make — every material on every mesh,
##    multimesh and particle system, the hidden tool effects included — in front of the camera for
##    one frame, under an omni and a spot light (their passes compile too), so they all compile
##    while the loading screen is still up;
##  * `retain()` keeps each of those shaders for the session (the Shader of a ShaderMaterial; for
##    StandardMaterial3D one drawn material per shader key, which holds its generated shader), so
##    the next landing, the cave and the way back compile nothing they compiled before.
## A draw is told apart by its material's shader key (signature) and how it is drawn (kind).

const PROXY_SIZE := 0.1         # m: each proxy's largest side, in a grid 1.2 m in front of the eye
const GRID := 14
## every proxy is turned toward the eye at a slant, so flat meshes (a scorch plane, a quad) cover
## pixels whatever way they lie: renderers that build a shader's pixel code on first use (software
## WebGL, some phone drivers) build it here too
const PROXY_TILT := Vector3(1.05, 0.5, 0.0)

static var _kept := {}           # signature -> Resource kept alive for the session
static var _drawn := {}          # signature|kind -> true once a proxy drew it (or the world did)
static var last_proxies := 0     # proxies the last rig() drew
static var landing_proxies := 0  # proxies drawn since the last begin_landing() (tests)
static var shared := {}          # path (or key) -> Resource: planet-independent assets made once a session

## A key for the shader a material compiles: the Shader of a ShaderMaterial; for a BaseMaterial3D
## its storage flags and modes (the engine's shader key is built from those) and which textures it has.
static func signature(m: Material) -> String:
	if m is ShaderMaterial:
		var sh: Shader = (m as ShaderMaterial).shader
		return "S:" + (sh.resource_path if sh and sh.resource_path != "" else str(sh.get_instance_id() if sh else 0))
	if m is BaseMaterial3D:
		var cls := m.get_class()
		if not _key_props.has(cls):
			_key_props[cls] = _key_props_of(m)
		var parts := PackedStringArray([cls])
		for p in _key_props[cls]:
			var v = m.get(p)
			parts.append(str(v) if not (v is Object) else str(int(v != null)))
		return "B:" + ";".join(parts)
	return "M:%d" % m.get_instance_id()

static var _key_props := {}      # material class -> property names that make up its shader key

## The stored flags and modes of a BaseMaterial3D class (the engine builds its shader key from those)
## and its texture slots (whether one is set).
static func _key_props_of(m: Material) -> PackedStringArray:
	var out := PackedStringArray()
	for p in m.get_property_list():
		if p["usage"] & PROPERTY_USAGE_STORAGE == 0 or p["name"] == "render_priority" or String(p["name"]).begins_with("resource_"):
			continue
		if p["type"] == TYPE_BOOL or p["type"] == TYPE_INT or (p["type"] == TYPE_OBJECT and String(p["hint_string"]).contains("Texture")):
			out.append(p["name"])
	return out

## Every distinct draw under root: [{"sig", "kind" (mesh | multi | particles | label), "mat", "mesh", "node"}],
## next passes included; hidden nodes too (the tool effects wait hidden until used).
## `context`: the scene the draws belong to (its environment and lights pick the shader variants):
## a draw warmed for the planet is not warm for the warp.
static func draws(root: Node, context: String = "world") -> Array:
	var out := []
	var seen := {}
	var sigs := {}   # material instance -> signature (many nodes share a material)
	var nodes: Array = root.find_children("*", "GeometryInstance3D", true, false)
	if root is GeometryInstance3D:
		nodes.push_front(root)
	var vp := root.get_viewport()
	for n in nodes:
		if n.has_meta("warmup_proxy") or (vp != null and n.get_viewport() != vp):   # another viewport: another scene
			continue
		var kind := ""
		var mesh: Mesh = null
		var mats := []
		if n is MeshInstance3D and n.mesh != null:
			kind = "mesh"
			mesh = n.mesh
			for s in mesh.get_surface_count():
				mats.append(n.get_active_material(s))
			if n.material_overlay != null:
				mats.append(n.material_overlay)
		elif n is MultiMeshInstance3D and n.multimesh != null and n.multimesh.mesh != null:
			kind = "multi"
			mesh = n.multimesh.mesh
			for s in mesh.get_surface_count():
				mats.append(n.material_override if n.material_override else mesh.surface_get_material(s))
		elif n is CPUParticles3D and n.mesh != null:
			kind = "particles"
			mesh = n.mesh
			for s in mesh.get_surface_count():
				mats.append(n.material_override if n.material_override else mesh.surface_get_material(s))
		elif n is Label3D:
			var key := "%s|L:%s|%s|%s|%s|%s" % [context, n.billboard, n.shaded, n.double_sided, n.no_depth_test, n.alpha_cut]
			if not seen.has(key):
				seen[key] = true
				out.append({"sig": key, "kind": "label", "mat": null, "mesh": null, "node": n})
			continue
		else:
			continue
		for m in mats:
			var guard := 0
			while m is Material and guard < 4:
				var id: int = (m as Material).get_instance_id()
				if not sigs.has(id):
					sigs[id] = signature(m)
				var key: String = context + "|" + sigs[id] + "|" + kind
				if not seen.has(key):
					seen[key] = true
					out.append({"sig": key, "kind": kind, "mat": m, "mesh": mesh, "node": n})
				m = (m as Material).next_pass
				guard += 1
	return out

## Draws not yet drawn this session.
static func pending(entries: Array) -> Array:
	return entries.filter(func(e): return not _drawn.has(e["sig"]))

static func begin_landing() -> void:
	landing_proxies = 0

static func is_drawn(sig: String) -> bool:
	return _drawn.has(sig)

static func mark_drawn(sig: String) -> void:
	_drawn[sig] = true

## A rig of proxies for (at most `at_most` of) the draws (from draws()) not drawn yet this session, as
## a child of `cam` (in view, never culled). Free it once a frame has been drawn; they count as drawn.
## `lit`: the rig brings its own omni and spot light (else the caller lights it: lights_for()).
static func rig(cam: Camera3D, entries: Array, at_most: int = 1 << 30, lit: bool = true) -> Node3D:
	var r := Node3D.new()
	r.name = "WarmupRig"
	r.set_meta("warmup_proxy", true)
	var todo := pending(entries).slice(0, at_most)
	return _rig_of(r, cam, todo, lit)

## A rig of proxies for these draws, drawn or not (to show them again under each of LIGHT_STATES).
static func rig_all(cam: Camera3D, entries: Array) -> Node3D:
	var r := Node3D.new()
	r.name = "WarmupRigAll"
	r.set_meta("warmup_proxy", true)
	return _rig_of(r, cam, entries, false)

## The light states a material is drawn under: none, omni only, spot only, both. Where positional
## lights are drawn in the base pass (low quality: a sun without shadows) each state picks its own
## shader variant; with the sun's shadows (high) each light is a pass of its own, which the lit rig
## covers in one go (light_states: [] then).
const LIGHT_STATES := [[false, false], [true, false], [false, true], [true, true]]

static func light_states(quality: String) -> Array:
	return LIGHT_STATES if quality == "low" else []

static func set_lights(lights: Node, state: Array) -> void:
	if lights.has_node("WarmOmni"):
		(lights.get_node("WarmOmni") as Light3D).visible = state[0]
		(lights.get_node("WarmSpot") as Light3D).visible = state[1]

static func _rig_of(r: Node3D, cam: Camera3D, todo: Array, lit: bool) -> Node3D:
	var rows := int(ceil(todo.size() / float(GRID)))
	var i := 0
	for e in todo:
		var p := _proxy(e)
		if p == null:
			continue
		p.set_meta("warmup_proxy", true)
		var col := i % GRID
		var row := i / GRID
		p.position = Vector3((col - GRID * 0.5 + 0.5) * PROXY_SIZE * 1.5, (row - (rows - 1) * 0.5) * PROXY_SIZE * 1.5, -1.2)
		p.rotation = PROXY_TILT
		r.add_child(p)
		_drawn[e["sig"]] = true
		i += 1
	last_proxies = i
	landing_proxies += i
	if i > 0 and lit:
		_light_rig(r)
	cam.add_child(r)
	return r

## The warm-up lights on their own, for rigs drawn over several frames (a light added in the frame it
## is first needed may come a frame late): add it before the first rig, free it after the last.
static func lights_for(cam: Camera3D) -> Node3D:
	var n := Node3D.new()
	n.name = "WarmupLights"
	n.set_meta("warmup_proxy", true)
	_light_rig(n)
	cam.add_child(n)
	return n

## A positional light draws each material it touches in a pass of its own (omni, spot): an omni and
## a spot light over the proxies compile those passes too (the tool lights, the flashlight, the pod
## light...), shadowless like every positional light in the game.
static func _light_rig(r: Node3D) -> void:
	var omni := OmniLight3D.new()
	omni.name = "WarmOmni"
	omni.omni_range = 4.0
	omni.light_energy = 0.01
	omni.shadow_enabled = false
	omni.position = Vector3(0, 0, -0.9)
	r.add_child(omni)
	var spot := SpotLight3D.new()
	spot.name = "WarmSpot"
	spot.spot_range = 4.0
	spot.spot_angle = 80.0
	spot.light_energy = 0.01
	spot.shadow_enabled = false
	r.add_child(spot)   # at the eye, looking ahead (-Z) at the proxies

static func _proxy(e: Dictionary) -> Node3D:
	var src: Node = e["node"]
	match e["kind"]:
		"label":
			var l := Label3D.new()
			for k in ["billboard", "shaded", "double_sided", "no_depth_test", "alpha_cut", "font", "font_size", "outline_size", "pixel_size"]:
				l.set(k, src.get(k))
			l.text = "가"
			l.pixel_size = 0.0005
			return l
		"mesh":
			var mi := MeshInstance3D.new()
			mi.mesh = e["mesh"]
			mi.material_override = e["mat"]
			_fit(mi, e["mesh"])
			mi.cast_shadow = (src as GeometryInstance3D).cast_shadow
			return mi
		"multi", "particles":
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			if e["kind"] == "particles":
				mm.use_colors = true
				mm.use_custom_data = true
			else:
				var smm: MultiMesh = (src as MultiMeshInstance3D).multimesh
				mm.use_colors = smm.use_colors
				mm.use_custom_data = smm.use_custom_data
			mm.mesh = e["mesh"]
			mm.instance_count = 1
			var s := _scale_for(e["mesh"])
			mm.set_instance_transform(0, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * s), -(e["mesh"] as Mesh).get_aabb().get_center() * s))
			if mm.use_colors:
				mm.set_instance_color(0, Color.WHITE)
			if mm.use_custom_data:
				mm.set_instance_custom_data(0, Color(0, 0, 0, 0))
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.material_override = e["mat"]
			mmi.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
			mmi.cast_shadow = (src as GeometryInstance3D).cast_shadow
			return mmi
	return null

static func _scale_for(mesh: Mesh) -> float:
	return PROXY_SIZE / maxf(mesh.get_aabb().get_longest_axis_size(), 0.001)

static func _fit(mi: MeshInstance3D, mesh: Mesh) -> void:
	var s := _scale_for(mesh)
	mi.scale = Vector3.ONE * s
	mi.custom_aabb = mesh.get_aabb()
	mi.extra_cull_margin = 4.0

## Keeps the shaders of the draws (from draws(); default: every draw under root) and of root's canvas
## and sky materials for the session.
## `skip`: draws under this node are not kept (the warp ship on phones: its textures are let go).
static func retain(root: Node, entries = null, skip: Node = null) -> int:
	var n := 0
	for e in (entries if entries is Array else draws(root)):
		if e["mat"] == null or (skip != null and (e["node"] == skip or skip.is_ancestor_of(e["node"]))):
			continue
		_drawn[e["sig"]] = true
		n += int(_keep(e["mat"]))
	for c in root.find_children("*", "CanvasItem", true, false):
		if (c as CanvasItem).material is ShaderMaterial:
			n += int(_keep((c as CanvasItem).material))
	for we in root.find_children("*", "WorldEnvironment", true, false):
		var env: Environment = (we as WorldEnvironment).environment
		if env and env.sky and env.sky.sky_material:
			n += int(_keep(env.sky.sky_material))
	return n

static func _keep(m: Material) -> bool:
	if m == null:
		return false
	var sig := signature(m)
	if _kept.has(sig):
		return false
	if m is ShaderMaterial:
		if (m as ShaderMaterial).shader == null:
			return false
		_kept[sig] = (m as ShaderMaterial).shader
	elif m is BaseMaterial3D:
		# the material itself, one per shader key: a copy does not always hold the engine's generated
		# shader (it is made when a material is drawn), the drawn original does
		_kept[sig] = m
	else:
		return false
	return true

static func kept_count() -> int:
	return _kept.size()

## A planet-independent asset (water ripples, reed atlas ...), loaded once a session instead of on
## every landing (the world that held it is freed between landings).
static func load_shared(path: String) -> Resource:
	if not shared.has(path):
		shared[path] = load(path)
	return shared[path]

## Lets everything go (test runner exit: no resources reported in use).
static func release() -> void:
	_kept.clear()
	_drawn.clear()
	shared.clear()
	last_proxies = 0
