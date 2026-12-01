class_name Lighting
extends Node
## Shared light FX for planet and cave worlds (spec v2 §3): god-ray beams, creature rim
## light, emissive pulse, screen post-processing and the lens flare. 'low' quality skips
## post-processing, the flare and god-ray dust.

const GODRAY := preload("res://shaders/godray.gdshader")
const RIM := preload("res://shaders/rim.gdshader")
const POSTFX := preload("res://shaders/postfx.gdshader")
const LensFlareScript := preload("res://scripts/world/lens_flare.gd")
const POSTFX_LAYER := 5          # under the HUD (10), terminal (20) and map (19)

var world: Node = null
var quality := "high"
var postfx: ColorRect = null
var _pulse: Array = []           # [{"mat": StandardMaterial3D, "base": float, "phase": float}]
var _t := 0.0
var _edge := 0.0
var pulse_ticks := 0             # tests: emissive pulse updates
const MOBILE_PULSE_HZ := 10.0    # v4.3: a phone updates the pulse at this rate (a 4 s swell)
var _mobile := RenderBudget.is_mobile()
var _pulse_acc := 0.0

static func fx_enabled(q: String) -> bool:
	return q != "low"

## Additive light column centred on its own origin (place it at base + height/2).
static func godray(color: Color, height: float, r_bottom: float, r_top: float, intensity: float,
		q: String, max_dist: float = 400.0, fade_top: float = 0.6, fade_bottom: float = 0.1) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.height = height
	cm.bottom_radius = r_bottom
	cm.top_radius = r_top
	cm.cap_top = false
	cm.cap_bottom = false
	cm.radial_segments = 24
	cm.rings = 1
	var m := ShaderMaterial.new()
	m.shader = GODRAY
	m.set_shader_parameter("beam_color", color)
	m.set_shader_parameter("intensity", intensity)
	m.set_shader_parameter("height", height)
	m.set_shader_parameter("fade_top", fade_top)
	m.set_shader_parameter("fade_bottom", fade_bottom)
	m.set_shader_parameter("dust_amount", 1.0 if fx_enabled(q) else 0.0)
	m.set_shader_parameter("max_dist", max_dist)
	cm.material = m
	var mi := MeshInstance3D.new()
	mi.name = "GodRay"
	mi.mesh = cm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.add_to_group("godray")
	return mi

## Adds a fresnel rim pass to every tinted surface under root (materials are per-instance).
static func add_rim(root: Node, color: Color, strength: float = 0.8) -> void:
	if not fx_enabled(GameState.quality):
		return
	var rim := ShaderMaterial.new()
	rim.shader = RIM
	rim.set_shader_parameter("rim_color", color)
	rim.set_shader_parameter("rim_strength", strength)
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var mat: Material = mi.get_surface_override_material(s)
			if mat != null and mat.next_pass == null:
				mat.next_pass = rim

func setup(w: Node, q: String, with_flare: bool) -> void:
	world = w
	quality = q
	if fx_enabled(q):
		var layer := CanvasLayer.new()
		layer.name = "PostFX"
		layer.layer = POSTFX_LAYER
		postfx = ColorRect.new()
		postfx.set_anchors_preset(Control.PRESET_FULL_RECT)
		postfx.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var m := ShaderMaterial.new()
		m.shader = POSTFX
		postfx.material = m
		layer.add_child(postfx)
		if with_flare:
			var flare: Control = LensFlareScript.new()
			flare.name = "LensFlare"
			flare.world = w
			layer.add_child(flare)
		add_child(layer)
	if fx_enabled(q):
		collect_pulse(w)
	if not Events.screen_flash.is_connected(_on_flash):
		Events.screen_flash.connect(_on_flash)

## Gathers emissive materials (crystals, cores, ruin glyphs) outside creatures.
func collect_pulse(root: Node) -> void:
	var seen := {}
	for n in root.find_children("*", "GeometryInstance3D", true, false):
		if _under_creature(n, root):
			continue
		var mats := []
		if n is GeometryInstance3D and n.material_override:
			mats.append(n.material_override)
		if n is MeshInstance3D and n.mesh:
			for s in n.mesh.get_surface_count():
				mats.append(n.get_surface_override_material(s))
				mats.append(n.mesh.surface_get_material(s))
		elif n is MultiMeshInstance3D and n.multimesh and n.multimesh.mesh:
			for s in n.multimesh.mesh.get_surface_count():
				mats.append(n.multimesh.mesh.surface_get_material(s))
		for m in mats:
			if m is StandardMaterial3D and m.emission_enabled and m.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED and not seen.has(m):
				seen[m] = true
				if not m.has_meta("pulse_base"):
					m.set_meta("pulse_base", m.emission_energy_multiplier)
				_pulse.append({"mat": m, "base": float(m.get_meta("pulse_base")), "phase": randf() * TAU})

func _under_creature(n: Node, root: Node) -> bool:
	var p := n.get_parent()
	while p and p != root:
		if p is Creature:
			return true
		p = p.get_parent()
	return false

func pulse_count() -> int:
	return _pulse.size()

func pulse_material(i: int) -> StandardMaterial3D:
	return _pulse[i]["mat"]

func _on_flash(color: Color, strength: float) -> void:
	_edge = clampf(strength * 1.4, 0.0, 1.0)
	if postfx:
		(postfx.material as ShaderMaterial).set_shader_parameter("edge_color", color)

func _process(dt: float) -> void:
	_t += dt
	_pulse_acc += dt
	if not _mobile or _pulse_acc >= 1.0 / MOBILE_PULSE_HZ - 0.001:
		_pulse_acc = 0.0
		pulse_ticks += 1
		for p in _pulse:
			var k := 0.72 + 0.42 * (0.5 + 0.5 * sin(_t * 1.6 + float(p["phase"])))
			(p["mat"] as StandardMaterial3D).emission_energy_multiplier = float(p["base"]) * k
	if postfx:
		_edge = maxf(0.0, _edge - dt * 1.6)
		(postfx.material as ShaderMaterial).set_shader_parameter("edge", _edge)

func _exit_tree() -> void:
	for p in _pulse:
		(p["mat"] as StandardMaterial3D).emission_energy_multiplier = float(p["base"])
	if Events.screen_flash.is_connected(_on_flash):
		Events.screen_flash.disconnect(_on_flash)
