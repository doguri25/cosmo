extends RefCounted
## Ground surfaces (spec v4 §1): how fast you walk on them, how well your boots grip (friction
## coefficient μ, close to real values: it limits acceleration and braking to μ·g, PlayerPhysics)
## and which footstep sound plays (assets/audio/step_<sound>*.ogg).
## TerrainSurface.at(world, pos) decides which one is under the boots, with the same rules the
## terrain shader uses to paint the ground (GroundLook material roles), so what you see, how it
## moves and how it sounds agree.

const ALL := {
	"rock": {"name": "암석", "speed": 1.0, "mu": 0.8, "sound": "rock"},
	"metal": {"name": "금속 갑판", "speed": 1.0, "mu": 0.8, "sound": "metal"},
	"grass": {"name": "풀·이끼", "speed": 0.95, "mu": 0.7, "sound": "grass"},
	"gravel": {"name": "자갈", "speed": 0.9, "mu": 0.6, "sound": "gravel"},
	"sand": {"name": "모래", "speed": 0.78, "mu": 0.5, "sound": "sand", "feel": "발이 빠짐"},
	"snow": {"name": "눈", "speed": 0.7, "mu": 0.35, "sound": "snow"},
	"mud": {"name": "진흙", "speed": 0.65, "mu": 0.3, "sound": "mud", "feel": "질척임"},
	"ash": {"name": "화산재", "speed": 0.8, "mu": 0.45, "sound": "ash"},
	"ice": {"name": "얼음", "speed": 1.0, "mu": 0.08, "sound": "ice", "feel": "미끄러움"},
	"shallow": {"name": "얕은 물", "speed": 0.6, "mu": 0.5, "sound": "water", "feel": "물보라"},
}
## Deep liquid is not a surface: you swim (PlayerPhysics) at this share of walking speed.
const SWIM_SPEED := 0.45

static func get_surface(id: String) -> Dictionary:
	return ALL.get(id, ALL["rock"])

## Footstep sound of a surface (step_<sound>).
static func sound(id: String) -> String:
	return get_surface(id)["sound"]

## Status-panel line (spec v4 §1 HUD): "얼음 · 미끄러움", "모래 · 이동 78%".
## factor: the move factor actually applied (surface × slope × liquid).
static func hud_text(id: String, factor: float) -> String:
	var s := get_surface(id)
	if float(s["mu"]) < 0.2:
		return "%s · %s" % [s["name"], s.get("feel", "미끄러움")]
	if factor > 0.995:
		return "%s · 이동 100%%" % s["name"]
	return "%s · 이동 %d%%" % [s["name"], int(round(factor * 100.0))]
