class_name SteadyLights
extends Node3D
## v4.8 P3: at high quality, one omni and one spot light in every 3D scene (a planet, a cave, the warp)
## that reach all of it and are too dim to see. The compatibility renderer compiles a variant of each
## material for each mix of the kinds of positional light that reach what it draws: none, omni, spot, both.
## Passing the pod's lamp, switching on the flashlight, firing the scanner or the laser each asked for
## variants of the ground, the rocks, the plants and the animals of their own, up to four per material. With
## these two always there every draw is lit by both kinds, always: one variant per material, and no light
## that comes near compiles anything.
##
## Measured (docs/perf/v4.8.md): on a computer's software GL the first landing's loading screen took 5.7 s
## instead of 16.6 s, a second visit's 18.9 s instead of 26.4 s, ordinary frames 3–5 % longer (each pixel
## adds one omni and one spot light). Not at low quality: a phone's loading screen is short already, and
## there the two lights cost each pixel more than that (the same pace took a fifth fewer pixels).
##
## rendering/limits/opengl/max_lights_per_object counts them (project.godot adds their places).

const REACH := 12000.0    # m: past anything a scene draws
const ENERGY := 0.0001

func _init() -> void:
	name = "SteadyLights"
	var omni := OmniLight3D.new()
	omni.name = "SteadyOmni"
	omni.omni_range = REACH
	_dim(omni)
	var spot := SpotLight3D.new()
	spot.name = "SteadySpot"
	spot.spot_range = REACH
	spot.spot_angle = 80.0
	spot.position = Vector3(0, REACH * 0.5, 0)   # far above, looking down: its cone's box holds the scene
	spot.rotation = Vector3(-PI / 2.0, 0, 0)
	_dim(spot)

func _dim(l: Light3D) -> void:
	l.light_energy = ENERGY
	l.light_specular = 0.0
	l.shadow_enabled = false
	add_child(l)

## Adds them to a scene drawn at this quality (once, high only).
static func add(parent: Node, quality: String) -> void:
	if quality == "high" and not parent.has_node("SteadyLights"):
		parent.add_child(SteadyLights.new())

## Whether these lights (Warmup.lights_under) hold the steady ones.
static func among(lights: Array) -> bool:
	return lights.any(func(l): return is_instance_valid(l) and (l as Node).get_parent() is SteadyLights)
