class_name Warmup
extends RefCounted
## v4.2 §8 shader warm-up. A GL shader compiles (each variant it is drawn with) the first time
## something draws with it, and it stays compiled only while its shader lives. Before v4.2 every planet
## load freed the world's shaders with the world, the first frame after the loading screen compiled
## them all again (seconds on the web), and the first laser / capture / scan / warp compiled their
## materials in the middle of play.
##
## A draw is told apart by its material's shader key (signature), how it is drawn (kind: mesh,
## multimesh, particles, label) and the scene it belongs to (context: "world:<quality>", "warp:<quality>"
## — the environment and the lights pick the shader variants). A proxy is a tiny copy of a draw (its
## material on its mesh) drawn for one frame; it compiles what the draw would compile.
##
## T7b, where each draw is warmed (the session's first landing no slower than before T7):
##  * the title / intro screen (`Pre`): planet-independent draws from a list recorded from the real
##    worlds (data/warm_draws.json: the tools' effects, the pod, the sky, terrain, water, plants, rocks,
##    creatures, the city, the warp scene), behind the opaque title, one proxy at a time;
##  * the loading screen: only what the first frame at the landing spot draws (`seen()`: in view, or
##    casting a shadow into it), lit as the lights there light it — closest first;
##  * after landing (`Idle`): everything else, closest first, one proxy per idle frame, hidden under the
##    ground in front of the explorer (the terrain hides it; the frame's buffers are the real ones, so
##    renderers that build code per draw state build it here too), pausing while a tool is used, a
##    hostile is engaging, a menu is open or the warp starts.
## `retain()` keeps each warmed shader for the session (the Shader of a ShaderMaterial; for a
## StandardMaterial3D one drawn material per shader key, which holds its generated shader), so the next
## landing, the cave and the way back compile nothing they compiled before.
##
## Light states: a positional light (omni, spot) changes the variant of what it lights. At low quality
## (no sun shadows) lights are drawn in the base pass, so each of none / omni / spot / both is its own
## variant; at high each light is an additive pass of its own and one proxy lit by both compiles them.

const PROXY_SIZE := 0.1         # m: each proxy's largest side
const GRID := 14
## every proxy is turned toward the eye at a slant, so flat meshes (a scorch plane, a quad) cover
## pixels whatever way they lie: renderers that build a shader's pixel code on first use (software
## WebGL, some phone drivers) build it here too
const PROXY_TILT := Vector3(1.05, 0.5, 0.0)
## T7 (the warp's rig): [omni on, spot on] for each light state
const LIGHT_STATES := [[false, false], [true, false], [false, true], [true, true]]
const STATES := ["", "o", "s", "os"]
const STEADY_STATES := ["os"]   # v4.8 P3: high quality (SteadyLights: both kinds of light reach every draw)
const _BIT := {"": 1, "o": 2, "s": 4, "os": 8, "shadow": 16}   # "shadow": its shadow pass (any state's draw has it)
## m: the world drawn from far above while the loading screen warms (its camera sees only proxies)
const STAGE_UP := 4000.0
## A recorded draw list (tools/warm_draws.gd): planet-independent draws the title screen warms.
const RECORD_PATH := "res://data/warm_draws.json"

const PROXY_LAYER := 1 << 19     # render layer 20: warm-up proxies only (the warm lights reach only it)
static var world_scans := 0      # whole-world draws() scans (tests: the idle warm-up does not repeat them)
static var _kept := {}           # signature -> Resource kept alive for the session
static var _drawn := {}          # signature -> light states drawn (bits of _BIT)
static var last_proxies := 0     # proxies the last rig drew
static var landing_proxies := 0  # proxies drawn behind the loading screen since begin_landing() (tests)
static var idle_proxies := 0     # proxies drawn after landing (Idle) this session
static var pre_proxies := 0      # proxies drawn on the title / intro screen (Pre) this session
static var cut_proxies := 0      # of them drawn while the intro held a cut black (v4.6: the title then rests)
static var cut_planet := ""      # the start planet the intro warmed at its cuts, if it ran to its end (the title rests on it)
static var shared := {}          # path (or key) -> Resource: planet-independent assets made once a session
static var trace := false        # perf probe: print each proxy and phase with a wall-clock stamp (GL shim logs)

## perf probe: "PROBE_T <label> <unix ms>" (tools/perf/gl_programs.py splits the GL log there).
static func stamp(label: String) -> void:
	if trace:
		print("PROBE_T %s %.1f" % [label, Time.get_unix_time_from_system() * 1000.0])

static func _trace(e: Dictionary, state: String, where: String) -> void:
	if trace:
		var n = e.get("node")
		var path := str(n.get_path()) if n is Node and (n as Node).is_inside_tree() else ""
		print("WARM_P %.1f %s %s [%s] %s %s" % [Time.get_unix_time_from_system() * 1000.0, where, e["kind"], state, path, e["sig"]])

## The context of a world draw at this quality.
static func world_context(quality: String) -> String:
	return "world:" + quality

## The quality a draw was recorded for (its context's suffix).
static func _quality_of(sig: String) -> String:
	return sig.get_slice("|", 0).get_slice(":", 1)

# ------------------------------------------------------------------ signatures and draws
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
## and its texture slots (whether one is set) — from the class, not from one material: a material's own
## property list hides what its modes leave unused (an unshaded one has no emission, normal map, rim
## ...), and signatures made with that shorter list let shaded materials of different shaders collide.
static func _key_props_of(m: Material) -> PackedStringArray:
	var out := PackedStringArray()
	for p in ClassDB.class_get_property_list(m.get_class()):
		if p["usage"] & PROPERTY_USAGE_STORAGE == 0 or p["name"] == "render_priority" or String(p["name"]).begins_with("resource_"):
			continue
		if p["type"] == TYPE_BOOL or p["type"] == TYPE_INT or (p["type"] == TYPE_OBJECT and String(p["hint_string"]).contains("Texture")):
			out.append(p["name"])
	return out

## A mesh's vertex layout (its first surface's attributes and flags; PRIMITIVE_FORMAT for a primitive
## mesh). The same material on another layout compiles no new GL program, but renderers that build
## code per draw state (software WebGL, llvmpipe, ANGLE's per-layout vertex shaders) build it again.
const PRIMITIVE_FORMAT := 4119   # vertex, normal, tangent, uv, index
static func mesh_format(mesh: Mesh) -> int:
	if mesh is ArrayMesh and (mesh as ArrayMesh).get_surface_count() > 0:
		return (mesh as ArrayMesh).surface_get_format(0) & ((1 << 35) - 1)
	return PRIMITIVE_FORMAT

## Every distinct draw under root: [{"sig", "kind" (mesh | multi | particles | label), "mat", "mesh",
## "node" (the first), "nodes" (all that draw it), "cast", "colors", "custom", "label"}], next passes
## included; hidden nodes too (the tool effects wait hidden until used).
## `context`: the scene the draws belong to (its environment and lights pick the shader variants):
## a draw warmed for the planet is not warm for the warp.
static func draws(root: Node, context: String = "world:high") -> Array:
	if root.has_method("warm_context"):
		world_scans += 1
	var out := []
	var at := {}     # key -> its entry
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
			if at.has(key):
				at[key]["nodes"].append(n)
			else:
				var lp := {}
				for k in ["billboard", "shaded", "double_sided", "no_depth_test", "alpha_cut", "font", "font_size", "outline_size"]:
					lp[k] = n.get(k)
				at[key] = {"sig": key, "kind": "label", "mat": null, "mesh": null, "node": n, "nodes": [n], "cast": n.cast_shadow, "label": lp}
				out.append(at[key])
			continue
		elif n is Sprite3D:   # (a hostile's warning glow: shown only when it threatens)
			var sm: Material = (n as Sprite3D).material_override
			var key := "%s|SP:%s|%s|%s|%s|%s" % [context, signature(sm) if sm else "", n.billboard, n.shaded, n.no_depth_test, n.alpha_cut]
			if at.has(key):
				at[key]["nodes"].append(n)
			else:
				var sp := {}
				for k in ["texture", "billboard", "shaded", "double_sided", "no_depth_test", "alpha_cut", "transparent"]:
					sp[k] = n.get(k)
				at[key] = {"sig": key, "kind": "sprite", "mat": sm, "mesh": null, "node": n, "nodes": [n], "cast": n.cast_shadow, "sprite": sp}
				out.append(at[key])
			continue
		else:
			continue
		var fmt := mesh_format(mesh)
		for m in mats:
			var guard := 0
			while m is Material and guard < 4:
				var id: int = (m as Material).get_instance_id()
				if not sigs.has(id):
					sigs[id] = signature(m)
				var key: String = context + "|" + sigs[id] + "|" + kind + "|f%d" % fmt
				if at.has(key):
					at[key]["nodes"].append(n)
				else:
					var e := {"sig": key, "kind": kind, "mat": m, "mesh": mesh, "node": n, "nodes": [n], "cast": (n as GeometryInstance3D).cast_shadow}
					if kind == "multi":
						e["colors"] = (n as MultiMeshInstance3D).multimesh.use_colors
						e["custom"] = (n as MultiMeshInstance3D).multimesh.use_custom_data
					elif kind == "particles":
						e["colors"] = true
						e["custom"] = true
					at[key] = e
					out.append(e)
				m = (m as Material).next_pass
				guard += 1
	return out

# ------------------------------------------------------------------ what has been drawn
## The light states a draw is warmed in: none, omni, spot, both (each its own variant at both
## qualities: measured with the GL shim, T7b — at high too the base pass changes with the lights that
## reach a draw, besides the sun's shadowed pass). v4.8 P3: at high quality only the last — the steady
## lights (SteadyLights) reach every draw, so no draw is ever in another state.
static func states_for(quality: String) -> Array:
	return STEADY_STATES if quality == "high" else STATES

## Bits a draw in `state` covers: its own variant, and its shadow pass (16).
static func _bits(state: String, _quality: String) -> int:
	if state == "shadow":
		return 16
	return _BIT[state] | 16

## Draws not drawn yet this session (a shadow pass alone does not count).
static func pending(entries: Array) -> Array:
	return entries.filter(func(e): return _drawn.get(e["sig"], 0) & 15 == 0)

## The light states of the draw (its context's quality) not drawn yet.
static func states_left(sig: String) -> Array:
	var q := _quality_of(sig)
	var have: int = _drawn.get(sig, 0)
	return states_for(q).filter(func(s): return have & _bits(s, q) != _bits(s, q))

## The warm-up steps left for a draw: its light states not drawn yet, and first — when it casts the
## sun's shadow (high) and has not been drawn — its shadow pass on a frame of its own ("shadow"), so
## no one frame compiles all of a material's variants (the title and idle warm-ups: one step a frame).
static func steps_left(sig: String, cast: int) -> Array:
	var left := states_left(sig)
	if cast != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF and _quality_of(sig) == "high" and not left.is_empty() and _drawn.get(sig, 0) & 16 == 0:
		left.push_front("shadow")
	return left

static func is_done(sig: String) -> bool:
	return states_left(sig).is_empty()

static func begin_landing() -> void:
	landing_proxies = 0

## Drawn in some light state (its shadow pass alone does not count).
static func is_drawn(sig: String) -> bool:
	return _drawn.get(sig, 0) & 15 != 0

static func drawn_in(sig: String, state: String) -> bool:
	var b := _bits(state, _quality_of(sig))
	return _drawn.get(sig, 0) & b == b

static func mark_drawn(sig: String, state: String = "") -> void:
	_drawn[sig] = _drawn.get(sig, 0) | _bits(state, _quality_of(sig))

# ------------------------------------------------------------------ what the first frame draws
## The draws the first frame from `cam` draws: {sig: [the nodes in view]} — a node shown, in the
## camera's frustum, within its far plane and its own visibility range ([] : none in view, but one
## casts the sun's shadow into the view). A multimesh with no instances placed yet (ground cover that
## fills in around the explorer, a crowd that walks in once the world runs) is left out: where it will
## draw is not known yet (measured: taking them in warmed a market crowd the first frame does not
## draw); the title screen warms the ground cover first, the background warm-up next. A particle
## system that is not emitting draws nothing.
## `shadow_dist` 0: no sun shadows; `sun_dir`: the way the sunlight travels.
static func seen(cam: Camera3D, entries: Array, sun: DirectionalLight3D = null) -> Dictionary:
	var out := {}
	var planes: Array[Plane] = cam.get_frustum()
	var volumes := shadow_volumes(cam, sun)
	var eye := cam.global_position
	for e in entries:
		var shown := []
		var shadow := false
		for n in e["nodes"]:
			if not is_instance_valid(n) or not (n as Node3D).is_visible_in_tree():
				continue
			if n is CPUParticles3D and not (n as CPUParticles3D).emitting:
				continue
			var box := _world_aabb(n)
			if n is MultiMeshInstance3D and box.size.length() < 0.01:
				continue   # nothing placed yet
			var d := _distance_to(box, eye)
			if d > cam.far or not _in_range(n, box, eye):
				continue
			var cast: int = (n as GeometryInstance3D).cast_shadow
			if cast != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY and _in_frustum(box, planes):
				shown.append(n)
			elif not shadow and cast != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				for v in volumes:
					if _in_frustum(box, v):
						shadow = true
						break
		if not shown.is_empty() or shadow:
			out[e["sig"]] = shown
	return out

## The sun's shadow volumes for this view, culled as the engine culls a directional light's casters:
## per split, the box in light space around that slice of the view (its eight corners), open toward the
## sun. A caster inside one is drawn into the shadow map whether or not its shadow falls into the view
## (beside it, behind the explorer). [] when the sun casts no shadows.
static func shadow_volumes(cam: Camera3D, sun: DirectionalLight3D) -> Array:
	if sun == null or not is_instance_valid(sun) or not sun.shadow_enabled or not sun.is_visible_in_tree():
		return []
	var max_d := minf(sun.directional_shadow_max_distance, cam.far)
	var dist := [cam.near]
	match sun.directional_shadow_mode:
		DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS:
			dist.append(max_d * sun.directional_shadow_split_1)
		DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS:
			for f in [sun.directional_shadow_split_1, sun.directional_shadow_split_2, sun.directional_shadow_split_3]:
				dist.append(max_d * f)
	dist.append(max_d)
	var b := sun.global_transform.basis.orthonormalized()
	var size := cam.get_viewport().get_visible_rect().size
	var corners := [Vector2.ZERO, Vector2(size.x, 0), Vector2(0, size.y), size]
	var out := []
	for i in dist.size() - 1:
		var near_d: float = dist[i - 1] if i > 0 and sun.directional_shadow_blend_splits else dist[i]
		var lo := Vector3(INF, INF, INF)
		var hi := -lo
		for depth in [near_d, dist[i + 1]]:
			for c in corners:
				var p := cam.project_position(c, depth)
				var q := Vector3(b.x.dot(p), b.y.dot(p), b.z.dot(p))
				lo = Vector3(minf(lo.x, q.x), minf(lo.y, q.y), minf(lo.z, q.z))
				hi = Vector3(maxf(hi.x, q.x), maxf(hi.y, q.y), maxf(hi.z, q.z))
		var v: Array[Plane] = [Plane(b.x, hi.x), Plane(-b.x, -lo.x), Plane(b.y, hi.y), Plane(-b.y, -lo.y), Plane(-b.z, -lo.z)]
		out.append(v)
	return out

## The light states the draw is in where `nodes` are (each node: which of `lights` reach it): a list
## of distinct states, "" (unlit) first.
static func lit_states(nodes: Array, lights: Array) -> Array:
	var out := []
	for n in nodes:
		var st := lit_state([n], lights)
		if not out.has(st):
			out.append(st)
	out.sort()
	return out

## The light state of the nodes together: which of `lights` (positional, shown) reach any of them.
static func lit_state(nodes: Array, lights: Array) -> String:
	var omni := false
	var spot := false
	for n in nodes:
		if not is_instance_valid(n) or not (n as Node3D).is_visible_in_tree():
			continue
		var box := _world_aabb(n)
		var layers: int = (n as VisualInstance3D).layers
		for l in lights:
			if not is_instance_valid(l) or not (l as Light3D).is_visible_in_tree():
				continue
			if (l as Light3D).light_cull_mask & layers == 0:
				continue   # its cull mask leaves this draw out
			if light_box(l).intersects(box):   # as the engine pairs lights with draws
				omni = omni or l is OmniLight3D
				spot = spot or l is SpotLight3D
				if omni and spot:
					return "os"
	return ("o" if omni else "") + ("s" if spot else "")

## v4.5 §1: the draws under `roots` (what the explorer has at hand: the tool effects, waiting hidden until
## used, and the explorer's own) by the warm-up steps they have left in `states` — {state: [draws]},
## "shadow" for a shadow pass alone — less the (state, draw) pairs `planned` already holds (the first
## frame's groups). The landing's loading screen draws them: a tool used in its first second finds them
## compiled.
static func hand_groups(entries: Array, roots: Array, planned: Dictionary = {}, states: Array = STATES) -> Dictionary:
	var have := {}
	for st in planned:
		for e in planned[st]:
			have[st + "|" + e["sig"]] = true
	var out := {}
	for e in entries:
		if not under_any(e, roots):
			continue
		for st in steps_left(e["sig"], e["cast"]):
			if have.has(st + "|" + e["sig"]) or (st != "shadow" and not states.has(st)):
				continue
			if not out.has(st):
				out[st] = []
			out[st].append(e)
	return out

## v4.5 §1: the light states a tool used within `reach` m of `at` can be drawn in: unlit, and each mix of
## the omni and spot lights shown whose bounds come that near (the pod's lamp, a city's, the flashlight
## at night). On a phone the tool lights stay off, so these are all a first use near the landing meets;
## the idle warm-up does the others.
static func states_near(at: Vector3, reach: float, lights: Array) -> Array:
	var box := AABB(at - Vector3.ONE * reach, Vector3.ONE * reach * 2.0)
	return _states_from(lights.filter(func(l): return is_instance_valid(l) and (l as Light3D).is_visible_in_tree() and light_box(l).intersects(box)))

## v4.5 §1: the light states a scene's draws can meet: unlit, and each mix of the kinds of positional
## light it has, shown now or not (a scene's lights switch on in turn). The warp's are all omni lights —
## its engines, arcs and the jump's wash — so its draws never take a spot-lit variant.
static func states_of(lights: Array) -> Array:
	return _states_from(lights.filter(func(l): return is_instance_valid(l)))

static func _states_from(lights: Array) -> Array:
	if SteadyLights.among(lights):
		return STEADY_STATES
	var omni := false
	var spot := false
	for l in lights:
		omni = omni or l is OmniLight3D
		spot = spot or l is SpotLight3D
	var out := [""]
	if omni:
		out.append("o")
	if spot:
		out.append("s")
	if omni and spot:
		out.append("os")
	return out

## Whether one of the draw's nodes is one of `roots` or under one.
static func under_any(e: Dictionary, roots: Array) -> bool:
	for n in e["nodes"]:
		for root in roots:
			if is_instance_valid(root) and is_instance_valid(n) and (n == root or (root as Node).is_ancestor_of(n)):
				return true
	return false

## The warp's draws its warm-up draws: on a phone (low quality) not the ship model's textured ones — the
## ship's textures are let go after each warp, so their shaders would not stay compiled anyway (#11).
static func warp_draws(w: Node, entries: Array, low: bool) -> Array:
	if not low or w.get("_ship") == null:
		return entries
	var ship: Node = w.get("_ship")
	return entries.filter(func(e): return not ((e["node"] == ship or ship.is_ancestor_of(e["node"])) and holds_texture(e["mat"])))

## Whether a material holds a texture (a phone lets the warp ship's go after each warp).
static func holds_texture(m: Material) -> bool:
	if m is BaseMaterial3D:
		for p in _key_props_of(m):
			if m.get(p) is Texture:
				return true
	elif m is ShaderMaterial and (m as ShaderMaterial).shader != null:
		for u in (m as ShaderMaterial).shader.get_shader_uniform_list():
			if (m as ShaderMaterial).get_shader_parameter(u["name"]) is Texture:
				return true
	return false

## A positional light's bounds as the engine pairs it with draws: a cube around an omni light, the box
## around a spot light's cone (wider than the light's reach: the engine lights what overlaps them).
static func light_box(l: Light3D) -> AABB:
	var local := AABB()
	if l is OmniLight3D:
		var r := (l as OmniLight3D).omni_range
		local = AABB(-Vector3.ONE * r, Vector3.ONE * r * 2.0)
	elif l is SpotLight3D:
		var length := (l as SpotLight3D).spot_range
		var size := tan(deg_to_rad(minf((l as SpotLight3D).spot_angle, 89.0))) * length
		local = AABB(Vector3(-size, -size, -length), Vector3(size * 2.0, size * 2.0, length))
	return l.global_transform * local

## The lights that can light anything in this camera's view (the engine culls the others for the frame).
static func lights_in_view(cam: Camera3D, lights: Array) -> Array:
	var planes: Array[Plane] = cam.get_frustum()
	return lights.filter(func(l): return is_instance_valid(l) and (l as Node3D).is_visible_in_tree() and _in_frustum(light_box(l), planes))

## The positional lights under root that light the world (not the warm-up's own).
static func lights_under(root: Node) -> Array:
	var out := []
	for l in root.find_children("*", "Light3D", true, false):
		if (l is OmniLight3D or l is SpotLight3D) and not l.has_meta("warmup_proxy"):
			out.append(l)
	return out

## Distance from p to the nearest of the draw's nodes (hidden effects: 0, they wait at hand).
static func distance_of(e: Dictionary, p: Vector3) -> float:
	var best := INF
	for n in e["nodes"]:
		if not is_instance_valid(n):
			continue
		if not (n as Node3D).is_visible_in_tree() or (n is CPUParticles3D and not (n as CPUParticles3D).emitting):
			return 0.0
		var box := _world_aabb(n)
		if n is MultiMeshInstance3D and box.size.length() < 0.01:
			return 0.0   # fills in around the explorer (ground cover) once the world runs
		best = minf(best, _distance_to(box, p))
	return best

static func _world_aabb(n: Node) -> AABB:
	var g := n as GeometryInstance3D
	var box: AABB = g.get_aabb() if g.has_method("get_aabb") else AABB()
	if n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh != null and (n as MultiMeshInstance3D).multimesh.custom_aabb.size != Vector3.ZERO:
		box = (n as MultiMeshInstance3D).multimesh.custom_aabb   # (set bounds: what the engine culls with, on any renderer)
	if g.custom_aabb.size != Vector3.ZERO:
		box = g.custom_aabb
	if n is CPUParticles3D:
		box = AABB(Vector3(-4, -4, -4), Vector3(8, 8, 8))
	if g.extra_cull_margin > 0.0:
		box = box.grow(g.extra_cull_margin)   # the engine culls and pairs lights with the grown bounds
	return g.global_transform * box

static func _distance_to(box: AABB, p: Vector3) -> float:
	var q := p.clamp(box.position, box.end)
	return q.distance_to(p)

static func _in_range(n: Node, box: AABB, eye: Vector3) -> bool:
	var g := n as GeometryInstance3D
	if g.visibility_range_end <= 0.0 and g.visibility_range_begin <= 0.0:
		return true
	var d := box.get_center().distance_to(eye)
	if g.visibility_range_end > 0.0 and d > g.visibility_range_end + g.visibility_range_end_margin + 2.0:
		return false
	return not (g.visibility_range_begin > 0.0 and d < g.visibility_range_begin - g.visibility_range_begin_margin - 2.0)

static func _in_frustum(box: AABB, planes: Array[Plane]) -> bool:
	for pl in planes:
		# the box corner farthest along the plane's normal: outside if even that one is in front of it
		var far := Vector3(box.end.x if pl.normal.x < 0.0 else box.position.x,
			box.end.y if pl.normal.y < 0.0 else box.position.y,
			box.end.z if pl.normal.z < 0.0 else box.position.z)
		if pl.is_point_over(far):
			return false
	return true

# ------------------------------------------------------------------ proxies
## A rig of proxies for (at most `at_most` of) the draws not drawn yet this session, as a child of
## `cam` (in view, never culled). Free it once a frame has been drawn; they count as drawn (state "").
## `lit`: the rig brings its own omni and spot light (state "os").
static func rig(cam: Camera3D, entries: Array, at_most: int = 1 << 30, lit: bool = true) -> Node3D:
	var r := Node3D.new()
	r.name = "WarmupRig"
	r.set_meta("warmup_proxy", true)
	var todo := pending(entries).slice(0, at_most)
	_grid(r, todo, "os" if lit else "", "rig")
	if last_proxies > 0 and lit:
		_light_rig(r)
	cam.add_child(r)
	return r

## The draws in a grid 1.2 m in front of r's origin, marked drawn in `state`.
static func _grid(r: Node3D, todo: Array, state: String, where: String, shadow_only := {}) -> void:
	var rows := int(ceil(todo.size() / float(GRID)))
	var i := 0
	for e in todo:
		var p := proxy(e)
		if p == null:
			continue
		var col := i % GRID
		var row := i / GRID
		p.position = Vector3((col - GRID * 0.5 + 0.5) * PROXY_SIZE * 1.5, (row - (rows - 1) * 0.5) * PROXY_SIZE * 1.5, -1.2)
		p.rotation = PROXY_TILT
		if shadow_only.has(e["sig"]) and p is GeometryInstance3D:
			(p as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		r.add_child(p)
		mark_drawn(e["sig"], "shadow" if shadow_only.has(e["sig"]) else state)
		keep_drawn(e["mat"])
		_trace(e, "shadow" if shadow_only.has(e["sig"]) else state, where)
		i += 1
	last_proxies = i

## The warm-up lights (an omni and a spot, both on) as a child of cam: add before the first rig of a
## run drawn over several frames (a light added in the frame it is first needed may come a frame late).
static func lights_for(cam: Node3D) -> Node3D:
	var n := Node3D.new()
	n.name = "WarmupLights"
	n.set_meta("warmup_proxy", true)
	_light_rig(n)
	cam.add_child(n)
	return n

static func set_lights(lights: Node, state) -> void:
	if state is String:
		state = [String(state).contains("o"), String(state).contains("s")]
	if lights.has_node("WarmOmni"):
		(lights.get_node("WarmOmni") as Light3D).visible = state[0]
		(lights.get_node("WarmSpot") as Light3D).visible = state[1]

## A positional light draws each material it touches in a variant (low) or a pass (high) of its own:
## an omni and a spot light over the proxies compile those too (the tool lights, the flashlight, the
## pod light...), shadowless like every positional light in the game.
static func _light_rig(r: Node3D, reach: float = 4.0) -> void:
	var omni := OmniLight3D.new()
	omni.name = "WarmOmni"
	omni.omni_range = reach
	omni.light_energy = 0.01
	omni.shadow_enabled = false
	omni.position = Vector3(0, 0, -0.9) * reach / 4.0
	omni.light_cull_mask = PROXY_LAYER   # the proxies only: no world draw takes a variant from it
	omni.layers = PROXY_LAYER            # and seen by a camera that sees only the proxies (a light is culled too)
	omni.set_meta("warmup_proxy", true)
	r.add_child(omni)
	var spot := SpotLight3D.new()
	spot.name = "WarmSpot"
	spot.spot_range = reach
	spot.spot_angle = 80.0
	spot.light_energy = 0.01
	spot.shadow_enabled = false
	spot.light_cull_mask = PROXY_LAYER
	spot.layers = PROXY_LAYER
	spot.set_meta("warmup_proxy", true)
	r.add_child(spot)   # at r's origin, looking ahead (-Z) at the proxies

## A tiny copy of the draw (its material on its mesh, scaled to PROXY_SIZE).
## On PROXY_LAYER only: the warm lights reach it and nothing else, and no world light reaches it
## (exclude_proxy_layer), so it compiles exactly the light state it is drawn for (review B, I1·I2).
static func proxy(e: Dictionary) -> Node3D:
	var p := _proxy(e)
	if p != null:
		p.set_meta("warmup_proxy", true)
		(p as VisualInstance3D).layers = PROXY_LAYER
	return p

## A world light (omni, spot) does not light warm-up proxies.
static func exclude_proxy_layer(l: Light3D) -> void:
	l.light_cull_mask &= ~PROXY_LAYER

## The material a proxy drew holds its shader: keep that one for the session (a material of the same
## key that was only listed first may never have been drawn — review B, I5).
static func keep_drawn(m: Material) -> void:
	if m == null:
		return
	var sig := signature(m)
	if _kept_drawn.has(sig):
		return
	if m is ShaderMaterial:
		if (m as ShaderMaterial).shader == null:
			return
		_kept[sig] = (m as ShaderMaterial).shader
	elif m is BaseMaterial3D:
		_kept[sig] = m
	else:
		return
	_kept_drawn[sig] = true

static var _kept_drawn := {}     # signature -> true once the kept one is a material a proxy drew

static func _proxy(e: Dictionary) -> Node3D:
	match e["kind"]:
		"sprite":
			var s := Sprite3D.new()
			for k in e["sprite"]:
				if e["sprite"][k] != null:
					s.set(k, e["sprite"][k])
			s.material_override = e["mat"]
			var tex: Texture2D = s.texture
			s.pixel_size = PROXY_SIZE / maxf(float(tex.get_width()) if tex else 1.0, 1.0)
			s.cast_shadow = e["cast"]
			return s
		"label":
			var l := Label3D.new()
			for k in e["label"]:
				if e["label"][k] != null:
					l.set(k, e["label"][k])
			l.text = "가"
			l.pixel_size = 0.0005
			return l
		"mesh":
			var mi := MeshInstance3D.new()
			mi.mesh = e["mesh"]
			mi.material_override = _draw_material(e["mat"])
			var s := _scale_for(e["mesh"])
			mi.scale = Vector3.ONE * s
			mi.custom_aabb = (e["mesh"] as Mesh).get_aabb()
			mi.extra_cull_margin = 0.0
			mi.cast_shadow = e["cast"]
			return mi
		"multi", "particles":
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = e.get("colors", false)
			mm.use_custom_data = e.get("custom", false)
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
			mmi.material_override = _draw_material(e["mat"])
			mmi.custom_aabb = AABB(-Vector3.ONE * PROXY_SIZE, Vector3.ONE * PROXY_SIZE * 2.0)   # its one instance
			mmi.cast_shadow = e["cast"]
			return mmi
	return null

## The material a proxy draws with: the draw's own, except that a far-LOD model's (rock, tree: lod_mode
## 2 collapses its vertices near the camera) has its LOD switch off — the same shader and program, but
## the proxy beside the camera then draws pixels, and a software renderer builds its pixel code (#13).
static func _draw_material(m: Material) -> Material:
	if not (m is ShaderMaterial) or (m as ShaderMaterial).shader == null or not _has_uniform((m as ShaderMaterial).shader, "lod_mode"):
		return m
	var lod = (m as ShaderMaterial).get_shader_parameter("lod_mode")   # (null: the shader's default, 0)
	if lod != null and int(lod) != 0:
		var d := (m as ShaderMaterial).duplicate() as ShaderMaterial
		d.set_shader_parameter("lod_mode", 0)
		return d
	return m

static var _uniforms := {}   # shader instance id -> {uniform name: true}

static func _has_uniform(sh: Shader, u: String) -> bool:
	var id := sh.get_instance_id()
	if not _uniforms.has(id):
		var names := {}
		for d in sh.get_shader_uniform_list():
			names[d["name"]] = true
		_uniforms[id] = names
	return _uniforms[id].has(u)

static func _scale_for(mesh: Mesh) -> float:
	return PROXY_SIZE / maxf(mesh.get_aabb().get_longest_axis_size(), 0.001)

## A draw shows through everything (no depth test): it cannot be hidden under the ground.
static func shows_through(e: Dictionary) -> bool:
	if e["kind"] == "label":
		return bool(e["label"].get("no_depth_test", false))
	if e["kind"] == "sprite" and bool(e["sprite"].get("no_depth_test", false)):
		return true
	var m = e["mat"]
	return m is BaseMaterial3D and (m as BaseMaterial3D).no_depth_test

# ------------------------------------------------------------------ recorded draws (the title screen)
const WORLD_FONT := "gen:world_font"   # in a record: the world labels' font (ModelLib.korean_font, made in code)
## A draw as plain data (data/warm_draws.json, tools/warm_draws.gd): its material rebuilt from its
## shader file (ShaderMaterial) or from its key flags and texture slots (BaseMaterial3D) compiles the same
## shader variants on any mesh. {} when it cannot be rebuilt (a shader made in code).
static func recipe(e: Dictionary) -> Dictionary:
	var r := {"sig": e["sig"], "kind": e["kind"], "cast": int(e["cast"])}
	if e["kind"] == "sprite":
		var sp := {}
		for k in e["sprite"]:
			var v = e["sprite"][k]
			sp[k] = _tex_ref(v) if v is Texture else v
		r["sprite"] = sp
		if e["mat"] is BaseMaterial3D:
			var mr := recipe({"sig": "", "kind": "mesh", "cast": 0, "mat": e["mat"], "mesh": null})
			r["base"] = mr.get("base", {})
		return r
	if e["kind"] == "label":
		var lp := {}
		for k in e["label"]:
			var v = e["label"][k]
			if v is Font and v == ModelLib.korean_font():
				v = WORLD_FONT
			elif v is Resource:
				if (v as Resource).resource_path == "" or (v as Resource).resource_path.contains("::"):
					return {}   # another font made in code
				v = (v as Resource).resource_path
			lp[k] = v
		r["label"] = lp
		return r
	if e.has("colors"):
		r["colors"] = e["colors"]
		r["custom"] = e["custom"]
	r["fmt"] = mesh_format(e["mesh"])
	var m = e["mat"]
	if m is ShaderMaterial:
		var sh: Shader = (m as ShaderMaterial).shader
		if sh == null or sh.resource_path == "" or sh.resource_path.contains("::"):
			return {}
		r["shader"] = sh.resource_path
		var tex := {}
		for u in sh.get_shader_uniform_list():
			var v = (m as ShaderMaterial).get_shader_parameter(u["name"])
			if v is Texture:
				tex[u["name"]] = _tex_ref(v)
		r["tex"] = tex
	elif m is BaseMaterial3D:
		var cls: String = (m as Material).get_class()
		signature(m)   # (fills the key property list of its class)
		var props := {}
		var tex := {}
		for p in _key_props[cls]:
			var v = m.get(p)
			if v == null or v is Object:   # a texture slot: whether it is set (and which file, for its format)
				if v != null:
					tex[p] = _tex_ref(v)
			else:
				props[p] = v
		r["base"] = {"class": cls, "props": props, "tex": tex}
	else:
		return {}
	return r

## A texture as recorded: its file, or "gen:<class>" for one made in code.
static func _tex_ref(t) -> String:
	var p: String = (t as Resource).resource_path
	return p if p.begins_with("res://") and not p.contains("::") else "gen:" + (t as Object).get_class()

static var _meshes := {}         # vertex layout -> a one-triangle mesh with it
static var _tex: Texture2D = null
static var _tex_l8: Texture2D = null

## A texture for a recorded one: the file itself (renderers that build code per texture format build
## the same), or a small texture of the format a generated one has.
static func _tex_of(ref: String) -> Texture:
	if ref.begins_with("res://") and ResourceLoader.exists(ref):
		return load(ref)
	if _tex == null:
		var img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		_tex = ImageTexture.create_from_image(img)
		var l8 := Image.create(2, 2, false, Image.FORMAT_L8)
		_tex_l8 = ImageTexture.create_from_image(l8)
	return _tex_l8 if ref == "gen:NoiseTexture2D" else _tex

## A small texture standing in for any (kept materials hold this, not the big ones).
static func placeholder_texture() -> Texture2D:
	_tex_of("gen:")
	return _tex

## A one-triangle mesh with this vertex layout (attributes, compression, custom formats).
static func mesh_of(fmt: int) -> Mesh:
	if _meshes.has(fmt):
		return _meshes[fmt]
	var mesh: Mesh = null
	if fmt == PRIMITIVE_FORMAT or fmt <= 0:
		mesh = BoxMesh.new()
	else:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, -0.5, 0), Vector3(0.5, -0.5, 0), Vector3(0, 0.5, 0.2)])
		if fmt & Mesh.ARRAY_FORMAT_NORMAL:
			a[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
		if fmt & Mesh.ARRAY_FORMAT_TANGENT:
			a[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1])
		if fmt & Mesh.ARRAY_FORMAT_COLOR:
			a[Mesh.ARRAY_COLOR] = PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE])
		if fmt & Mesh.ARRAY_FORMAT_TEX_UV:
			a[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0)])
		if fmt & Mesh.ARRAY_FORMAT_TEX_UV2:
			a[Mesh.ARRAY_TEX_UV2] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0)])
		var sizes := [4, 4, 4, 8, 4, 8, 12, 16]   # bytes per vertex of each custom format
		for c in 4:
			if fmt & (Mesh.ARRAY_FORMAT_CUSTOM0 << c):
				var cf := (fmt >> (Mesh.ARRAY_FORMAT_CUSTOM_BASE + c * Mesh.ARRAY_FORMAT_CUSTOM_BITS)) & Mesh.ARRAY_FORMAT_CUSTOM_MASK
				if cf >= Mesh.ARRAY_CUSTOM_R_FLOAT:
					var f := PackedFloat32Array()
					f.resize(3 * sizes[cf] / 4)
					a[Mesh.ARRAY_CUSTOM0 + c] = f
				else:
					var bytes := PackedByteArray()
					bytes.resize(3 * sizes[cf])
					a[Mesh.ARRAY_CUSTOM0 + c] = bytes
		var per := 8 if fmt & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS else 4
		if fmt & Mesh.ARRAY_FORMAT_BONES:
			var b := PackedInt32Array()
			b.resize(3 * per)
			a[Mesh.ARRAY_BONES] = b
		if fmt & Mesh.ARRAY_FORMAT_WEIGHTS:
			var w := PackedFloat32Array()
			w.resize(3 * per)
			for i in 3:
				w[i * per] = 1.0
			a[Mesh.ARRAY_WEIGHTS] = w
		if fmt & Mesh.ARRAY_FORMAT_INDEX:
			a[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
		var flags := fmt & (Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES | Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
		for c in 4:
			flags |= fmt & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << (Mesh.ARRAY_FORMAT_CUSTOM_BASE + c * Mesh.ARRAY_FORMAT_CUSTOM_BITS))
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a, [], {}, flags)
		mesh = am
	_meshes[fmt] = mesh
	return mesh

## The draw a recipe describes (a one-triangle mesh of its layout with its material), ready for proxy().
static func entry_of(r: Dictionary) -> Dictionary:
	var e := {"sig": r["sig"], "kind": r["kind"], "cast": int(r.get("cast", 1)), "node": null, "nodes": [], "mat": null, "mesh": null}
	if r["kind"] == "sprite":
		var sp := {}
		for k in r["sprite"]:
			var v = r["sprite"][k]
			sp[k] = _tex_of(v) if k == "texture" and v is String else (int(v) if v is float else v)
		e["sprite"] = sp
		if r.has("base") and not r["base"].is_empty():
			e["mat"] = entry_of({"sig": "", "kind": "mesh", "base": r["base"]})["mat"]
		return e
	if r["kind"] == "label":
		var lp := {}
		for k in r["label"]:
			var v = r["label"][k]
			if v is String and v == WORLD_FONT:
				v = ModelLib.korean_font()
			lp[k] = load(v) if v is String and String(v).begins_with("res://") else (int(v) if v is float else v)
		e["label"] = lp
		return e
	e["mesh"] = mesh_of(int(r.get("fmt", PRIMITIVE_FORMAT)))
	e["colors"] = bool(r.get("colors", false))
	e["custom"] = bool(r.get("custom", false))
	if r.has("shader"):
		if not ResourceLoader.exists(r["shader"]):
			return {}
		var sm := ShaderMaterial.new()
		sm.shader = load(r["shader"])
		for u in r.get("tex", {}):
			sm.set_shader_parameter(u, _tex_of(r["tex"][u]))
		e["mat"] = sm
	elif r.has("base"):
		var b: Dictionary = r["base"]
		if not ClassDB.can_instantiate(b["class"]):
			return {}
		var m: BaseMaterial3D = ClassDB.instantiate(b["class"])
		for p in b["props"]:
			var v = b["props"][p]
			m.set(p, int(v) if v is float else v)
		var tex = b["tex"]
		for p in tex:
			m.set(p, _tex_of(tex[p] if tex is Dictionary else ""))
		e["mat"] = m
	else:
		return {}
	return e

## The recorded draws for a quality: [{"sig", "kind", ..., "planets": {id: distance from the landing
## spot}}] (data/warm_draws.json), or [] when there is none.
static func recorded(quality: String) -> Array:
	if not shared.has(RECORD_PATH):
		var f := FileAccess.open(RECORD_PATH, FileAccess.READ)
		shared[RECORD_PATH] = JSON.parse_string(f.get_as_text()) if f else {}
	var d = shared[RECORD_PATH]
	return d.get(quality, []) if d is Dictionary else []

# ------------------------------------------------------------------ the loading screen's stage
## A stage for proxies far above the world (`STAGE_UP` over `at`): its own camera, which sees only
## the proxies in front of it (and the sky), and the warm-up lights. The world's environment and sun
## pick the variants as they will for the world. Make its camera current while it warms.
static func stage(parent: Node3D, at: Vector3) -> Node3D:
	var st := Node3D.new()
	st.name = "WarmupStage"
	st.set_meta("warmup_proxy", true)
	st.top_level = true
	parent.add_child(st)
	st.global_transform = Transform3D(Basis.IDENTITY, at + Vector3(0, STAGE_UP, 0))
	var cam := Camera3D.new()
	cam.name = "WarmCam"
	cam.near = 0.05
	cam.far = 6.0
	cam.set_meta("warmup_proxy", true)
	st.add_child(cam)
	lights_for(cam)
	var r := Node3D.new()
	r.name = "Rig"
	r.set_meta("warmup_proxy", true)
	cam.add_child(r)
	return st

## Puts these draws on the stage (the last ones are freed) in light state `state`.
static func stage_draw(st: Node3D, todo: Array, state: String, shadow_only := {}) -> void:
	var cam: Camera3D = st.get_node("WarmCam")
	var r: Node3D = cam.get_node("Rig")
	for c in r.get_children():
		c.queue_free()
	set_lights(cam.get_node("WarmupLights"), state)
	_grid(r, todo, state, "stage", shadow_only)
	landing_proxies += last_proxies

# ------------------------------------------------------------------ hidden screen effects
## The canvas shaders under root that wait hidden (the underwater screen ...): a 1-pixel copy of each
## not drawn yet this session, on a layer under `cover_layer` (the loading screen hides it), drawn for
## a frame. Returns the layer to free after that frame (null when none).
static func canvas_rig(root: Node, cover_layer: int) -> CanvasLayer:
	var todo := []
	for c in root.find_children("*", "CanvasItem", true, false):
		var m = (c as CanvasItem).material
		if m is ShaderMaterial and (m as ShaderMaterial).shader != null and not (c as CanvasItem).is_visible_in_tree():
			var sig := "canvas|" + signature(m)
			if not is_drawn(sig):
				mark_drawn(sig)
				_keep(m)
				todo.append(m)
	if todo.is_empty():
		return null
	var layer := CanvasLayer.new()
	layer.name = "WarmupCanvas"
	layer.layer = cover_layer - 1
	for m in todo:
		var r := ColorRect.new()
		r.size = Vector2(1, 1)
		r.material = m
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(r)
	root.add_child(layer)
	return layer

# ------------------------------------------------------------------ keeping shaders
## Keeps the shaders of the draws (from draws(); default: every draw under root) and of root's canvas
## and sky materials for the session (drawn or not: the ones drawn later stay compiled too).
## `skip`: draws under this node are not kept (the warp ship on phones: its textures are let go).
static func retain(root: Node, entries = null, skip: Node = null) -> int:
	var n := 0
	for e in (entries if entries is Array else draws(root)):
		if e["mat"] == null or (skip != null and (e["node"] == skip or skip.is_ancestor_of(e["node"]))):
			continue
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
	_kept_drawn.clear()
	_drawn.clear()
	shared.clear()
	last_proxies = 0
	idle_proxies = 0
	pre_proxies = 0
	cut_proxies = 0
	cut_planet = ""
	_meshes.clear()
	_tex = null
	_tex_l8 = null
