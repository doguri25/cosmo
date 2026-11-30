extends RefCounted
## v4.2 §5b: the 14 worlds seen from space. Their surfaces are baked in Blender
## (tools/blender/gen_v42_sky.py → assets/textures/planets/globe_<id>.png: RGB colour, A = liquid /
## glowing mask) and share one cloud map (globe_clouds.png: one cloud style per channel — 0 cyclones
## and fronts, 1 zonal bands, 2 patchy convection, 3 thin wisps). The warp arrival planet
## (warp.gd + warp_planet.gdshader) and the planet icons (tools/planet_icons.gd) use them.
##   clouds: cover 0..1 · cloud: channel · cloud_col: cloud colour (default: white toward the sky)
##   glow: emission of the masked liquid / lines on the night side · day_glow: share of it by day
##   glint: sun glint on the masked liquid · locked: tidally locked, the day side (lon 180°) faces the sun

const DIR := "res://assets/textures/planets/"
const CLOUDS := DIR + "globe_clouds.png"
const LOOK := {
	"novaterra": {"clouds": 0.42, "cloud": 0, "glow": 0.2, "glint": 1.0},
	"aether": {"clouds": 0.36, "cloud": 3, "glow": 0.6, "glint": 0.8},
	"verdant": {"clouds": 0.48, "cloud": 0, "glow": 0.15, "glint": 0.8},
	"solaris": {"clouds": 0.08, "cloud": 3, "glow": 0.1, "glint": 0.6},
	"pyro": {"clouds": 0.16, "cloud": 1, "cloud_col": "#6b605a", "glow": 1.4, "day_glow": 0.55, "glint": 0.0},
	"glacies": {"clouds": 0.3, "cloud": 3, "glow": 0.15, "glint": 0.6},
	"architect": {"clouds": 0.16, "cloud": 1, "glow": 1.2, "day_glow": 0.2, "glint": 0.6},
	"mnemosyne": {"clouds": 0.16, "cloud": 3, "glow": 0.2, "glint": 0.8},
	"abyssia": {"clouds": 0.2, "cloud": 3, "cloud_col": "#a898c8", "glow": 0.9, "glint": 0.5},
	"terminus": {"clouds": 0.14, "cloud": 1, "glow": 0.1, "glint": 0.7, "locked": true},
	"lumen": {"clouds": 0.12, "cloud": 3, "glow": 1.1, "day_glow": 0.3, "glint": 0.8},
	"thalassia": {"clouds": 0.4, "cloud": 0, "glow": 0.25, "glint": 1.0},
	"meteora": {"clouds": 0.05, "cloud": 3, "glow": 0.1, "glint": 0.5},
	"nyx": {"clouds": 0.12, "cloud": 3, "cloud_col": "#8a7a9a", "glow": 1.3, "day_glow": 0.25, "glint": 0.4},
}

static func path(id: String) -> String:
	return DIR + "globe_%s.png" % id

static func look(id: String) -> Dictionary:
	var d := {"clouds": 0.3, "cloud": 0, "glow": 0.2, "day_glow": 0.0, "glint": 0.8, "locked": false}
	d.merge(LOOK.get(id, {}), true)
	return d

## The cloud map channel as a mask (dot with the cloud texel).
static func cloud_mask(ch: int) -> Color:
	return Color(1.0 if ch == 0 else 0.0, 1.0 if ch == 1 else 0.0, 1.0 if ch == 2 else 0.0, 1.0 if ch == 3 else 0.0)
