"""v4.5 science illustrations (spec 2026-12-05-exolens-v4.5-design.md §3, plan task A).

34 textbook pictures for the picture cards: 16 new elementary cards and 18 existing concept cards.
Each is an original Blender scene built with illustration_kit.py and rendered with Cycles to
game/assets/illustrations/<id>.jpg (1024 x 640, JPEG ~88) with <id>.json beside it: the points the
game's labels point at ({"size": [1024, 640], "anchors": {key: [x, y]}}, 0..1 from the top-left).
The anchor keys are a fixed contract with the labels (data/illustrations.gd, written by the education
task): KEYS below is the plan's table. No words, letters or numbers are drawn in any picture.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v45_illustrations.py [id ...] [options]
  (no ids = all 34)
  --preview       half size, few samples, into --out (default <tmp>/v45-illustrations-preview): layout checks
  --out=DIR       write somewhere else than game/assets/illustrations
  --samples=N     Cycles samples (default 24, adaptive, denoised)
  --threads=N     render threads (default 4)
  --sheet         also make docs/shots/v4.5/illustrations-sheet.jpg from the pictures in --out
  --sheet-only    only make the contact sheet
Then make the small copies the banners and the gallery use: python3 tools/blender/make_illustration_thumbs.py
Fixed seeds (crc32 of the id): the same pictures on every run.
"""
import math
import pathlib
import sys
import tempfile
import time
import zlib

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402,F401  (bpy first: it provides mathutils)
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import illustration_kit as K  # noqa: E402
from illustration_kit import (anchor, arc_pts, arrow, backdrop, box, camera, capsule, cloud, crystals,  # noqa: E402,F401
                              critter, cyl, disc, drops, explorer, fish, glow, group, halo, ico, join,
                              leaf, lights, mat, molecule, mushroom, no_line, plant, point_lamp, ramp_mat,
                              ribbon, see_through, slab, sphere, stripes_mat, sun_disc, sun_lamp, tile,
                              torus, tree, tube, wavy, world_point, zigzag)

ROOT = pathlib.Path(__file__).resolve().parents[2]
SHEET = ROOT / "docs" / "shots" / "v4.5" / "illustrations-sheet.jpg"
PREVIEW = pathlib.Path(tempfile.gettempdir()) / "v45-illustrations-preview"

## id -> its anchor keys (the plan's table, task A). The labels in data/illustrations.gd use these keys.
KEYS = {
    "water_cycle": ["sea", "evaporation", "cloud", "rain", "river", "mountain"],
    "strata_fossils": ["layer_old", "layer_new", "fossil", "cliff"],
    "rocks_minerals": ["crystal", "sulfur", "basalt", "sandstone"],
    "food_chain": ["sun", "plant", "grazer", "hunter", "decomposer"],
    "animal_life_cycle": ["egg", "larva", "pupa", "adult"],
    "plant_growth": ["light", "water", "air", "soil", "leaf", "root"],
    "solar_system": ["star", "rocky_planet", "gas_giant", "orbit", "moon"],
    "day_night": ["sun", "day_side", "night_side", "axis"],
    "seasons": ["sun", "tilt", "summer_side", "winter_side", "orbit"],
    "shadow_sun": ["sun_high", "sun_low", "shadow_short", "shadow_long"],
    "light_reflection": ["light_source", "mirror", "ray_in", "ray_out", "moon"],
    "acid_base": ["acid", "neutral", "base", "litmus"],
    "camouflage": ["hidden_animal", "visible_animal", "background"],
    "fire_needs": ["fuel", "oxygen", "heat", "flame"],
    "breathing": ["nose", "lungs", "oxygen_in", "co2_out", "tank"],
    "habitats": ["desert_animal", "ice_animal", "water_animal", "fur", "fins"],
    "gravity": ["scale_light", "scale_heavy", "small_planet", "big_planet"],
    "atmosphere": ["air_layer", "planet", "space", "gas"],
    "radiation": ["star", "shield_rock", "explorer", "rays"],
    "states_of_matter": ["ice", "water", "vapor", "steam", "heat"],
    "tides": ["moon", "bulge", "low_tide", "high_tide"],
    "photosynthesis": ["sun", "leaf", "co2", "water", "oxygen", "sugar"],
    "classification": ["group_legs", "group_wings", "group_plants", "tree"],
    "volcanoes": ["magma", "vent", "lava", "ash", "crust"],
    "star_life": ["red_dwarf", "sun_like", "giant", "pulsar"],
    "planet_sky": ["moon_full", "moon_half", "moon_new", "sunlight"],
    "magnetism": ["compass", "field_lines", "aurora", "pole"],
    "sound": ["source", "waves", "ear", "no_air"],
    "weather": ["cloud", "wind", "rain", "sun"],
    "electricity": ["crystal", "spark", "charge"],
    "rocket": ["thrust", "exhaust", "gravity_pull"],
    "bioluminescence": ["glow_organ", "light", "deep_sea"],
    "ocean_life": ["gills", "buoyancy", "pressure", "deep_glow"],
    "earth_hazards": ["quake", "tsunami", "meteor"],
}

PICTURES = {}


def picture(fn):
    PICTURES[fn.__name__] = fn
    return fn


def sstep(e0, e1, x):
    t = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


def gauss(x, y, cx, cy, sx, sy):
    return math.exp(-((x - cx) / sx) ** 2 - ((y - cy) / sy) ** 2)


V = Vector


# ====================================================================== the new elementary cards

@picture
def water_cycle():
    """A cutaway landscape: the sun warms the sea, water rises as vapour (wavy arrows), becomes a
    cloud, drifts to the mountain, rains, and the river carries it back to the sea."""
    def base(x):
        return -1.15 + 1.5 * sstep(-4.6, -0.4, x)

    def f(x, y):
        return base(x) + 2.9 * gauss(x, y, 4.4, 0.8, 1.55, 1.8) + 0.07 * math.sin(1.7 * x + 0.9 * y)

    X0, X1, Y0, Y1 = -8.5, 8.5, -1.6, 2.8
    camera((0, -15, 5.0), (0, 0, 1.45), lens=40)
    lights(elev=55, azim=-40)
    backdrop("#BFE6FF", "#FFF8EC")
    land = ramp_mat([(-1.3, "sand"), (0.12, "sand"), (0.32, "grass"), (1.8, "grass"), (2.35, "#A08F72"),
                     (2.7, "snow")])
    g1 = lambda x, y: -0.65 + 0.12 * math.sin(0.8 * x)  # noqa: E731
    slab(X0, X1, Y0, Y1, f, lambda x, y: f(x, y) - 0.16, land, nx=170, ny=30, name="Land")
    slab(X0, X1, Y0, Y1, lambda x, y: f(x, y) - 0.16, lambda x, y: min(f(x, y) - 0.21, g1(x, y)), mat("soil", rough=0.9),
         nx=170, ny=6, name="Soil", smooth_top=False)
    slab(X0, X1, Y0, Y1, lambda x, y: min(f(x, y) - 0.21, g1(x, y)), -4.0, mat("#9C7B5C", rough=0.9),
         nx=120, ny=4, name="Rock", smooth_top=False)
    sea = ramp_mat([(-1.3, "water_deep"), (0.05, "water")], rough=0.3, spec=0.45)
    slab(X0, -0.9, Y0 - 0.003, Y1, lambda x, y: 0.03 * math.sin(2.3 * x + 1.4 * y), lambda x, y: f(x, y) - 0.05, sea,
         nx=120, ny=20, name="Sea")
    river = [(3.4, 0.45), (2.6, 0.05), (1.7, 0.45), (0.7, -0.15), (-0.4, 0.25), (-1.4, -0.35), (-2.3, -0.2)]
    ribbon(river, 0.34, mat("water", rough=0.3, spec=0.45), surface=f, lift=0.02)
    for x, y, h in ((0.9, 2.0, 1.3), (-0.1, 1.6, 1.0), (1.9, 1.9, 1.1), (7.0, 1.4, 1.2)):
        tree((x, y, f(x, y) - 0.05), h, seed=int(x * 10))
    sun_disc((-5.7, 1.6, 4.55), 0.55)
    evap = "#4FB3EE"
    for i, x in enumerate((-5.1, -3.95, -2.8)):
        arrow(wavy((x, -0.3, 0.3), (x + 0.15, -0.3, 2.75), 0.14, 1.5, side=(1, 0, 0)), 0.075, mat(evap, rough=0.5),
              name="Evap%d" % i)
    cloud((-1.4, 0.7, 4.05), 0.95, seed=1)
    arrow([(-0.15, 0.6, 4.3), (0.85, 0.6, 4.55), (1.95, 0.6, 4.42)], 0.07, mat("#7E9BB8", rough=0.5), name="Drift")
    cloud((3.4, 0.7, 4.3), 1.05, color="cloud_rain", seed=2)
    pts = []
    for row, z in enumerate((3.55, 3.0, 2.45, 1.9)):
        for k in range(5):
            x = 2.45 + k * 0.42 + (0.2 if row % 2 else 0.0)
            y = 0.3
            if z > f(x, y) + 0.45:
                pts.append((x, y, z))
    drops(pts, 0.075, color="blue")
    rp = [V((p[0], p[1], f(p[0], p[1]) + 0.5)) for p in ((0.2, 0.0), (-0.8, 0.0), (-1.9, -0.25))]
    arrow(rp, 0.07, mat("blue", rough=0.5), name="Flow")
    anchor("sea", (-4.4, Y0, -0.5))
    anchor("evaporation", (-3.9, -0.3, 1.55))
    anchor("cloud", (-1.4, 0.4, 4.1))
    anchor("rain", (2.95, 0.3, 3.0))
    anchor("river", (1.55, 0.35, f(1.55, 0.35) + 0.02))
    anchor("mountain", (5.4, 0.3, f(5.4, 0.3)))


def _bones(parts_mat, pts, r):
    return tube(pts, r, parts_mat, name="Bone")


@picture
def strata_fossils():
    """A canyon cliff cut open: rock layers piled up over time (the oldest at the bottom), a fish
    skeleton and a spiral shell turned to stone in the old layers."""
    camera((4.4, -13.5, 3.0), (-0.4, 0, -0.75), lens=37)
    lights(elev=50, azim=-30)
    backdrop("#BFE6FF", "#FFF8EC")
    cols = ["#7E6E93", "#C77B5C", "#E7BE7E", "#A3B98C", "#E99F62", "#F3DDAA"]   # oldest -> newest
    bnd = [-6.0, -2.5, -1.45, -0.45, 0.45, 1.2, 1.85]

    def b(k):
        if k == 0:
            return lambda x, y: bnd[0]
        return lambda x, y, k=k: bnd[k] + 0.11 * math.sin(0.55 * x + 1.3 * k) + 0.04 * math.sin(1.7 * y + k)

    XC, VAL = 1.7, -1.75
    X0, X2, Y0, Y1 = -8.5, 9.0, -1.6, 2.6
    for k in range(2):   # the two oldest layers run under the valley too
        top = b(k + 1)
        bot = b(k)
        slab(X0, X2, Y0, Y1, (lambda x, y, t=top: t(x, y) if x < XC else min(t(x, y), VAL - 0.12)),
             (lambda x, y, t=top, bb=bot: bb(x, y) if x < XC else min(bb(x, y), VAL - 0.13)),
             mat(cols[k], rough=0.85), nx=350, ny=6, name="Layer%d" % k, smooth_top=False)
    for k in range(2, 6):
        slab(X0, XC, Y0, Y1, b(k + 1), b(k), mat(cols[k], rough=0.85), nx=200, ny=6, name="Layer%d" % k,
             smooth_top=False)
    slab(X0, XC, Y0, Y1, lambda x, y: b(6)(x, y) + 0.14, b(6), mat("grass", rough=0.8), nx=200, ny=12, name="Grass")
    slab(XC + 0.002, X2, Y0, Y1, VAL, lambda x, y: min(b(2)(x, y), VAL - 0.12), mat("#D9C49A", rough=0.9),
         nx=80, ny=8, name="ValleyFloor")
    rr = K.ST.rnd
    for i in range(6):
        K.blob((XC + 0.35 + rr.uniform(0, 1.2), rr.uniform(-1.2, 2.0), VAL + 0.12), rr.uniform(0.18, 0.4),
               mat(cols[rr.randrange(2, 6)], rough=0.9), seed=i, amount=0.3, scale=(1, 1, 0.7))
    for x, y in ((-6.4, 1.4), (-4.2, 2.0), (-1.6, 1.6)):
        tree((x, y, b(6)(x, y) + 0.1), 1.3, seed=int(-x * 10))
    tree((6.0, 1.8, VAL), 1.4, seed=3)
    # the fish fossil on the cut face of the second-oldest layer
    bone = mat("#FFF3D6", rough=0.6)
    yf = Y0 - 0.03
    fx, fz = -2.4, -1.98
    sp = [(fx - 0.95, yf, fz + 0.05), (fx - 0.3, yf, fz - 0.03), (fx + 0.4, yf, fz + 0.02), (fx + 0.85, yf, fz + 0.0)]
    parts = [_bones(bone, sp, 0.045)]
    for i in range(6):
        x = fx - 0.6 + i * 0.25
        h = 0.32 * (1 - abs(i - 2.5) / 4.0)
        parts.append(_bones(bone, [(x - 0.06, yf, fz + h), (x + 0.02, yf, fz + h * 0.45), (x, yf, fz)], 0.025))
        parts.append(_bones(bone, [(x - 0.06, yf, fz - h), (x + 0.02, yf, fz - h * 0.45), (x, yf, fz)], 0.025))
    parts.append(sphere((fx + 1.05, yf, fz + 0.03), 0.22, bone, scale=(1.3, 0.25, 1.0)))
    parts.append(_bones(bone, [(fx - 0.95, yf, fz + 0.05), (fx - 1.3, yf, fz + 0.32)], 0.035))
    parts.append(_bones(bone, [(fx - 0.95, yf, fz + 0.05), (fx - 1.3, yf, fz - 0.22)], 0.035))
    join(parts, "FishFossil")
    eye_pit = sphere((fx + 1.12, yf - 0.03, fz + 0.08), 0.06, mat("#8C6A4E"), scale=(1, 0.3, 1))
    eye_pit.name = "EyePit"
    # a spiral shell in the middle layer
    sx, sz = -5.6, -0.95
    spiral = []
    for i in range(90):
        a = i / 89 * 3.2 * math.pi
        rr_ = 0.06 + 0.42 * i / 89
        spiral.append((sx + math.cos(a) * rr_, yf, sz + math.sin(a) * rr_))
    tube(list(reversed(spiral)), 0.05, bone, smooth=False, name="Shell")
    # the explorer in the valley, looking at the cliff
    p, _ = explorer()
    group(p, (4.1, -0.3, VAL), rot_z=math.radians(-40), scale=0.85)
    anchor("layer_new", (-5.2, Y0, 1.5))
    anchor("layer_old", (-5.0, Y0, -3.6))
    anchor("fossil", (fx - 0.1, yf, fz))
    anchor("cliff", (XC, 0.4, 0.3))


def bipyramid(loc, r, h, m, rot=(0, 0, 0)):
    a = cyl((0, 0, h / 4), r, h / 2, m, r2=0.0, verts=4, smooth=False)
    b_ = cyl((0, 0, -h / 4), r, h / 2, m, r2=0.0, verts=4, smooth=False, rot=(math.pi, 0, 0))
    o = join([a, b_], "Bipyramid")
    o.location = loc
    o.rotation_euler = rot
    return o


@picture
def rocks_minerals():
    """Four specimens on a museum shelf: a clear crystal cluster, yellow sulfur crystals, dark basalt
    columns from cooled lava and a striped sandstone."""
    camera((0, -8.4, 3.3), (0, 0, 0.55), lens=40)
    lights(elev=55, azim=-30)
    backdrop("#DDF1FF", "#FFF6E6")
    box((0, 0.6, -2.0), (12, 4.0, 4.0), mat("#E9C99A", rough=0.7), bevel=0.06)
    xs = [-3.0, -1.0, 1.0, 3.0]
    for x in xs:
        cyl((x, 0, 0.06), 0.88, 0.12, mat("#FFFFFF", rough=0.45))
    x = xs[0]
    K.blob((x, 0, 0.2), 0.55, mat("#B8B2C8", rough=0.8), seed=1, amount=0.25, scale=(1.2, 1, 0.5))
    crystals((x, 0, 0.25), "#9FE3F5", n=7, h=1.3, r=0.2, spread=0.36, tilt=0.42, seed=3)
    x = xs[1]
    K.blob((x, 0, 0.2), 0.6, mat("#E8E2C8", rough=0.85), seed=2, amount=0.3, scale=(1.2, 1, 0.45))
    sm = mat("#F7D50A", rough=0.3, spec=0.5)
    for i, (dx, dy, s, rz) in enumerate(((0, 0, 1.0, 0.2), (-0.42, 0.1, 0.7, 0.9), (0.4, -0.05, 0.75, 1.4),
                                         (0.1, 0.38, 0.6, 0.5), (-0.15, -0.35, 0.55, 1.1))):
        bipyramid((x + dx, dy, 0.42 + 0.42 * s), 0.36 * s, 1.0 * s, sm, rot=(0.25 * (i % 2), -0.2 * (i % 3 - 1), rz))
    x = xs[2]
    bm = mat("#4F5763", rough=0.7)
    hexes = [(0, 0, 1.55)] + [(math.cos(a) * 0.5, math.sin(a) * 0.5, h) for a, h in
                              zip([k * math.pi / 3 + math.pi / 6 for k in range(6)], (1.15, 0.95, 1.3, 0.85, 1.05, 1.2))]
    for dx, dy, h in hexes:
        cyl((x + dx, dy, 0.12 + h / 2), 0.27, h, bm, verts=6, smooth=False, rot=(0, 0, math.pi / 6))
    x = xs[3]
    ss = K.blob((x, 0, 0.62), 0.62, stripes_mat(["#E9B872", "#D98E54", "#F3D3A0", "#C9784A"], axis="Z", scale=7.0,
                                                 warp=0.12), seed=4, amount=0.12, scale=(1.25, 0.95, 0.85), sub=4,
                smooth=True)
    ss.name = "Sandstone"
    anchor("crystal", (xs[0] - 0.05, -0.2, 1.15))
    anchor("sulfur", (xs[1], -0.2, 0.85))
    anchor("basalt", (xs[2], -0.3, 1.25))
    anchor("sandstone", (xs[3], -0.5, 0.65))


def meadow(X=9.5, Y0=-2.4, Y1=3.0, f=None, skin="grass", soil="soil", depth=-4.0):
    f = f or (lambda x, y: 0.05 * math.sin(0.8 * x + 0.4 * y))
    slab(-X, X, Y0, Y1, f, lambda x, y: f(x, y) - 0.14, mat(skin, rough=0.8), nx=120, ny=20, name="Grass")
    slab(-X, X, Y0, Y1, lambda x, y: f(x, y) - 0.14, depth, mat(soil, rough=0.9), nx=60, ny=4, name="Soil",
         smooth_top=False)
    return f


@picture
def food_chain():
    """Energy passes along: the sun feeds the plant, the plant feeds a grazer, the grazer feeds a
    hunter, and decomposers (mushrooms, a worm) return what is left to the soil for the plant."""
    camera((0, -12, 3.0), (0, 0, 1.0), lens=44)
    lights(elev=55, azim=-35)
    backdrop("#BFE6FF", "#FFF8EC")
    meadow()
    sun_disc((-4.25, 1.0, 3.3), 0.5)
    plant((-3.05, 0.3, 0), 2.35, leaves=6, flower="pink", seed=2, leaf_len=1.05)
    p, gi = critter("#FFC26B", legs=4, ears="round", ear_color="#F59E4C", belly="#FFF1D6", body=(0.6, 0.42, 0.42),
                    head=0.36, horns="#7DCB5A")
    g = group(p, (-0.55, -0.3, 0.05), rot_z=math.radians(205), scale=1.0)
    p, hi = critter("#7C6CF0", legs=4, ears="point", tail="long", belly="#CFC8FF", body=(0.78, 0.44, 0.46), head=0.4,
                    snout=True, leg_len=0.32)
    hh = group(p, (2.85, 0.3, 0.05), rot_z=math.radians(195), scale=1.1)
    log = cyl((0.85, -1.5, 0.22), 0.24, 1.6, mat("wood", rough=0.8), rot=(0, math.pi / 2, 0.15))
    log.name = "Log"
    for dx, h in ((-0.35, 0.5), (0.1, 0.65), (0.5, 0.42)):
        mushroom((0.85 + dx, -1.48, 0.36), h)
    tube([(1.95, -1.95, 0.06), (2.2, -2.1, 0.12), (2.45, -1.95, 0.06), (2.7, -2.1, 0.1)], 0.06,
         mat("#F2A0A8", rough=0.5), name="Worm")
    sphere((2.72, -2.11, 0.12), 0.075, mat("#F2A0A8"))
    food = mat("orange", rough=0.5)
    arrow([(-3.85, 0.7, 2.85), (-3.55, 0.5, 2.6), (-3.2, 0.35, 2.3)], 0.07, mat("yellow", rough=0.5), name="Sunlight")
    arrow([(-2.4, 0, 2.15), (-1.55, 0, 2.6), (-0.8, 0, 1.75)], 0.08, food, name="Eat1")
    arrow([(0.15, 0, 1.85), (1.15, 0, 2.55), (2.05, 0, 2.1)], 0.08, food, name="Eat2")
    brown = mat("#9C6B3E", rough=0.6)
    arrow([(2.75, -1.2, 0.9), (2.45, -1.65, 0.85), (1.85, -1.8, 0.75)], 0.07, brown, name="ToDecomposer")
    arrow([(-0.1, -1.9, 0.2), (-1.5, -1.75, 0.25), (-2.6, -0.95, 0.3)], 0.07, brown, name="ToSoil")
    anchor("sun", (-4.25, 1.0, 3.3))
    anchor("plant", (-3.25, 0.2, 1.25))
    anchor("grazer", world_point(g, gi["body"]))
    anchor("hunter", world_point(hh, hi["body"]))
    anchor("decomposer", (0.95, -1.6, 0.78))


@picture
def animal_life_cycle():
    """An alien insect's life as a loop: eggs on a leaf, a caterpillar-like larva, a pupa hanging from a
    twig, the winged adult — and the adult lays eggs again."""
    camera((0, -8.6, 7.6), (0, 0.15, 0.1), lens=38)
    lights(elev=62, azim=-30)
    backdrop("#DDF5E2", "#FFF9EC")
    tile((0, 0, 0), 4.6, top="#9ED67A", side="soil", h=0.5)
    R = 2.55
    pos = {k: V((R * math.cos(math.radians(a)), R * math.sin(math.radians(a)), 0.08)) for k, a in
           (("egg", 140), ("larva", 40), ("pupa", -40), ("adult", -140))}
    # eggs on a leaf
    e = pos["egg"]
    leaf(e + V((-0.9, -0.1, 0.02)), (1, 0.15, 0.08), 1.8, 0.7, mat("leaf_dark", rough=0.6), droop=0.0, cup=0.12)
    em = mat("#FFF0B8", rough=0.35, spec=0.5)
    for i, (dx, dy) in enumerate(((0, 0), (0.28, 0.05), (-0.27, 0.05), (0.13, 0.27), (-0.13, 0.27), (0.13, -0.22),
                                  (-0.13, -0.22))):
        sphere(e + V((dx, dy, 0.22)), 0.15, em, scale=(1, 1, 1.15))
    # the larva: a chain of segments with a face
    l = pos["larva"]
    lm = mat("#8BD45A", rough=0.55)
    segs = []
    for i in range(7):
        t = i / 6
        segs.append(sphere(l + V((-0.75 + 1.4 * t, 0.25 * math.sin(t * 5), 0.2 + 0.03 * math.sin(t * 9))), 0.2 + 0.05 * t, lm))
    join(segs, "Larva")
    head = l + V((0.85, 0.3, 0.32))
    sphere(head, 0.3, mat("#6DBE45", rough=0.55))
    for s in (-1, 1):
        K.eye(head + V((0.12, -0.2 + s * 0.13, 0.12)), 0.09, (0.3, -1, 0.3))
    for i in range(7):
        sphere(l + V((-0.75 + 1.4 * i / 6, 0.25 * math.sin(i / 6 * 5) - 0.17, 0.32)), 0.05, mat("#F5E663"))
    # the pupa hanging from a twig
    p = pos["pupa"]
    tube([p + V((-0.7, 0.2, 0.0)), p + V((-0.6, 0.2, 1.1)), p + V((0.1, 0.2, 1.55)), p + V((0.8, 0.2, 1.5))], 0.07,
         mat("wood", rough=0.8), name="Twig")
    pm = mat("#C7B45A", rough=0.5)
    tube([p + V((0.25, 0.2, 1.52)), p + V((0.25, 0.2, 1.3))], 0.03, pm, name="Silk")
    sphere(p + V((0.25, 0.2, 0.95)), 0.24, pm, scale=(1, 1, 1.6))
    for z in (0.75, 0.95, 1.15):
        torus(p + V((0.25, 0.2, z)), 0.22 * (1.0 - abs(z - 0.95) * 0.9), 0.02, mat("#A8963E"))
    # the adult with four wings
    a = pos["adult"]
    bm_ = mat("#5B3C88", rough=0.5)
    body = capsule(a + V((-0.45, 0, 0.3)), a + V((0.45, 0, 0.3)), 0.13, bm_)
    hd = sphere(a + V((0.6, 0, 0.32)), 0.17, bm_)
    join([body, hd], "AdultBody")
    wm = mat("#FF9F43", rough=0.45)
    tip = mat("#9B51E0", rough=0.45)
    for s in (-1, 1):
        sphere(a + V((0.12, s * 0.62, 0.36)), 1.0, wm, scale=(0.48, 0.55, 0.05), rot=(s * 0.15, 0, s * 0.35))
        sphere(a + V((-0.38, s * 0.5, 0.33)), 1.0, wm, scale=(0.34, 0.42, 0.05), rot=(s * 0.15, 0, -s * 0.3))
        sphere(a + V((0.22, s * 0.88, 0.4)), 0.14, tip, scale=(1, 1, 0.3))
        tube([a + V((0.7, s * 0.06, 0.4)), a + V((0.95, s * 0.2, 0.75)), a + V((1.05, s * 0.32, 0.85))], 0.022,
             mat("dark"), name="Antenna")
        sphere(a + V((1.05, s * 0.32, 0.85)), 0.06, tip)
    for s in (-1, 1):
        K.eye(a + V((0.68, s * 0.1, 0.42)), 0.06, (0.4, -0.6, 0.6))
    # the loop: four arrows round the circle, clockwise seen from above
    am = mat("orange", rough=0.5)
    for k, (a0, a1) in enumerate(((112, 68), (18, -18), (-68, -112), (-162, -198))):
        arrow([V((R * math.cos(math.radians(t)), R * math.sin(math.radians(t)), 0.35)) for t in
               np.linspace(a0, a1, 7)], 0.085, am, name="Loop%d" % k)
    anchor("egg", e + V((0, -0.1, 0.3)))
    anchor("larva", l + V((-0.1, 0.0, 0.3)))
    anchor("pupa", p + V((0.25, 0.1, 0.95)))
    anchor("adult", a + V((0.0, -0.55, 0.35)))


@picture
def plant_growth():
    """What a plant needs: light from the sun, water through the roots, air around the leaves and soil
    to hold it. The ground is cut open to show the roots."""
    camera((0, -12.5, 2.8), (0, 0, 0.45), lens=40)
    lights(elev=55, azim=-40)
    backdrop("#BFE6FF", "#FFF8EC")
    Y0 = -1.4
    f = meadow(Y0=Y0)
    for y in (-1.6, -2.4, -3.2):
        pass
    yr = Y0 - 0.025
    rm = mat("#F3E1BE", rough=0.6)
    tube([(0, yr, 0.05), (0.05, yr, -0.7), (-0.1, yr, -1.5), (0.0, yr, -2.4)], 0.075, rm, name="Root")
    for (x0, z0), (x1, z1), (x2, z2) in (((0.03, -0.4), (-0.6, -0.8), (-1.2, -1.0)), ((0.03, -0.5), (0.7, -0.9), (1.25, -1.0)),
                                         ((-0.05, -1.1), (-0.65, -1.6), (-1.0, -2.0)), ((-0.05, -1.2), (0.55, -1.7), (0.95, -2.1)),
                                         ((-0.02, -1.9), (-0.35, -2.3), (-0.55, -2.6))):
        tube([(x0, yr, z0), (x1, yr, z1), (x2, yr, z2)], 0.04, rm, name="Root")
    plant((0, Y0 + 0.18, 0), 2.9, leaves=6, seed=5, leaf_len=1.3)
    sun_disc((-4.85, 1.0, 3.1), 0.5)
    arrow([(-4.1, 0.6, 2.75), (-2.75, 0.3, 2.4), (-1.2, 0.0, 2.0)], 0.08, mat("yellow", rough=0.5), name="Light")
    cloud((3.9, 0.8, 3.15), 0.9, color="cloud_rain", seed=5)
    pts = [(3.1 + 0.4 * k + (0.2 if r % 2 else 0), 0.4, 2.5 - 0.5 * r) for r in range(4) for k in range(4)]
    drops([p for p in pts if p[2] > 0.5], 0.07, color="blue")
    arrow([(3.6, yr - 0.02, -0.35), (2.6, yr - 0.02, -0.95), (1.45, yr - 0.02, -1.2)], 0.075, mat("blue", rough=0.5),
          name="WaterIn")
    airm = mat("#5FD0E6", rough=0.5)
    arrow(arc_pts((2.0, -0.4, 2.35), 0.5, 200, -70, n=30, plane="XZ"), 0.06, airm, name="Air1")
    arrow(arc_pts((2.5, -0.4, 1.15), 0.4, 160, -110, n=30, plane="XZ"), 0.06, airm, name="Air2")
    anchor("light", (-2.75, 0.3, 2.4))
    anchor("water", (2.55, yr, -0.95))
    anchor("air", (2.0, -0.4, 2.85))
    anchor("soil", (-3.8, Y0, -1.7))
    anchor("leaf", (-0.75, Y0 + 0.1, 1.45))
    anchor("root", (0.0, yr, -1.75))


def space(stars=0.12, strength=0.2):
    backdrop("space_top", "space_bottom", ambient="#8899CC", strength=strength, stars=stars)


def star_ball(loc, r, color="sun", halo_r=2.3, opacity=0.55):
    s = sphere(loc, r, glow(color, 1.0), name="Star")
    s.visible_shadow = False
    halo(loc, r * halo_r, color, opacity=opacity, power=2.0)
    return s


def bright(color):
    """A material for arrows and marks in dark (space) pictures: lit, plus its own glow."""
    return mat(color, rough=0.5, emit=0.75)


def orbit_ring(center, rx, ry=None, color="#A9BCFF", r=0.025, rot=None):
    pts = arc_pts(center, rx, 0, 360, n=180, plane="XY", ry=ry)
    o = tube(pts, r, glow(color, 1.0), smooth=False, name="Orbit")
    o.visible_shadow = False
    return no_line(o)


def planet_ball(loc, r, m, rot=(0, 0, 0)):
    return sphere(loc, r, m, rot=rot, seg=64, rings=32, name="Planet")


@picture
def solar_system():
    """A star and its family: a small rocky planet close in, a big banded gas giant with a ring far
    out, a moon going round the gas giant, and the paths (orbits) they follow."""
    camera((1.0, -13.5, 6.2), (0.4, 0, -0.3), lens=38)
    space()
    S = V((-3.8, 0.8, 0))
    star_ball(S, 1.25)
    orbit_ring(S, 2.4)
    orbit_ring(S, 3.9)
    orbit_ring(S, 6.4)
    rock = S + V((2.4 * math.cos(math.radians(-38)), 2.4 * math.sin(math.radians(-38)), 0))
    K.light_from(S, [planet_ball(rock, 0.42, K.patch_mat("#3E8FE0", "#7BC46A", scale=2.2, cut=0.52))], 3.2)
    red = S + V((3.9 * math.cos(math.radians(32)), 3.9 * math.sin(math.radians(32)), 0))
    K.light_from(S, [planet_ball(red, 0.3, mat("#D9734E", rough=0.8))], 3.2)
    gg = S + V((6.4 * math.cos(math.radians(-12)), 6.4 * math.sin(math.radians(-12)), 0))
    g = planet_ball(gg, 1.05, stripes_mat(["#F2C38B", "#E39B62", "#F7DDB4", "#D98A5A"], axis="Z", scale=4.0, warp=0.1),
                    rot=(0.25, 0, 0))
    ring = torus(gg, 1.62, 0.3, mat("#E8D3A8", rough=0.6), rot=(0.25, 0, 0), seg=96)
    ring.scale = (1, 1, 0.08)
    K.light_from(S, [g, ring], 3.2)
    mo = gg + V((2.2 * math.cos(math.radians(-58)), 2.2 * math.sin(math.radians(-58)), 0.0))
    orbit_ring(gg, 2.2, color="#C8D4FF", r=0.018)
    K.light_from(S, [planet_ball(mo, 0.2, mat("#C9CCD6", rough=0.85))], 3.2)
    anchor("star", S + V((0.2, -1.0, 0.6)))
    anchor("rocky_planet", rock)
    anchor("gas_giant", gg + V((0, -0.6, 0.6)))
    o = S + V((3.9 * math.cos(math.radians(-70)), 3.9 * math.sin(math.radians(-70)), 0))
    anchor("orbit", o)
    anchor("moon", mo)


def spin_arrow(center, axis, radius, a0, a1, m, r=0.05):
    """A curved arrow going round an axis (a planet's spin)."""
    ax = V(axis).normalized()
    u = ax.cross(V((0, -1, 0)))
    if u.length < 1e-3:
        u = ax.cross(V((1, 0, 0)))
    u.normalize()
    w = ax.cross(u).normalized()
    pts = [V(center) + (u * math.cos(math.radians(t)) + w * math.sin(math.radians(t))) * radius for t in
           np.linspace(a0, a1, 40)]
    return arrow(pts, r, m, name="Spin")


@picture
def day_night():
    """The sun lights one half of a turning planet: that half has day, the other half night. The
    planet spins round its axis, so every place passes from day to night."""
    camera((0, -12.5, 3.4), (0.3, 0, 0.2), lens=40)
    space(strength=0.16)
    sun = V((-4.2, 1.2, 0.5))
    star_ball(sun, 1.2)
    sun_lamp(4, -90, 3.2, soft=1.0)
    P = V((2.1, 0, 0))
    r = 2.05
    tilt = math.radians(-15)
    planet_ball(P, r, K.patch_mat("#3E8FE0", "#7BC46A", scale=1.6, cut=0.53, seed=2.0), rot=(0, tilt, 0))
    ax = V((math.sin(tilt), 0, math.cos(tilt)))
    capsule(P - ax * (r + 0.75), P + ax * (r + 0.75), 0.05, mat("#E6E9F2", rough=0.4))
    spin_arrow(P + ax * (r + 0.3), ax, 0.95, 150, 420, bright("orange"), r=0.06)
    rr = K.ST.rnd
    dots = []
    for i in range(16):
        d = V((rr.uniform(0.35, 1.0), rr.uniform(-1.0, -0.2), rr.uniform(-0.7, 0.7))).normalized()
        if d.x > 0.35:
            dots.append(sphere(P + d * (r + 0.005), 0.05, glow("#FFE27A", 1.0), seg=10, rings=5))
    no_line(join(dots, "CityLights"))
    for z in (1.25, 0.25, -0.75):
        arrow([(-2.75, -0.3, z + 0.1), (-0.35, -0.3, z * 0.9)], 0.07, glow("yellow"), smooth=False, name="Ray")
    anchor("sun", sun + V((0.0, -1.0, 0.0)))
    anchor("day_side", P + V((-0.75, -0.95, 0.35)).normalized() * r)
    anchor("night_side", P + V((0.8, -0.85, -0.25)).normalized() * r)
    anchor("axis", P + ax * (r + 0.72))


def cap(loc, r, m, zcut, rot=(0, 0, 0)):
    """The part of a sphere above local z = zcut * r (a polar snow cap)."""
    o = sphere(loc, r, m, rot=rot, seg=64, rings=32, name="Cap")
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < zcut * r], context="VERTS")
    bm.to_mesh(o.data)
    bm.free()
    return o


@picture
def seasons():
    """The planet's axis is tilted and keeps pointing the same way as it goes round the sun. On one side
    of the orbit its top half leans toward the sun (summer, green); on the other side away (winter, snow)."""
    camera((0, -14.5, 5.6), (0, 0.4, -0.2), lens=36)
    space(strength=0.07)
    S = V((0, 0.9, 0))
    star_ball(S, 1.15)
    orbit_ring(S, 5.1, ry=2.8)
    tilt = math.radians(23.5)
    ax = V((math.sin(tilt), 0, math.cos(tilt)))
    r = 1.45
    land = K.patch_mat("#3E8FE0", "#7BC46A", scale=1.8, cut=0.52, seed=4.0)
    ray = glow("#FFD54A")
    for side, x in (("summer", -5.1), ("winter", 5.1)):
        P = S + V((x, 0, 0))
        parts = [planet_ball(P, r, land, rot=(0, tilt, 0)),
                 capsule(P - ax * (r + 0.55), P + ax * (r + 0.55), 0.045, mat("#E6E9F2", rough=0.4))]
        eq = torus(P, r * 1.015, 0.03, mat("#FFE27A", rough=0.5), rot=(0, tilt, 0))
        eq.name = "Equator"
        parts.append(eq)
        if side == "winter":
            parts.append(cap(P, r * 1.012, mat("snow", rough=0.7, emit=0.35), 0.5, rot=(0, tilt, 0)))
        K.light_from(S, parts, 5.0, soft=1.0)
        sx = 1 if x > 0 else -1
        for dz in (0.55, 0.0, -0.55):
            arrow([S + V((sx * 1.55, -0.3, dz * 0.9)), P + V((-sx * (r + 0.35), -0.3, dz))], 0.05, ray,
                  smooth=False, name="SunRay")
    L = S + V((-5.1, 0, 0))
    R_ = S + V((5.1, 0, 0))
    anchor("sun", S + V((0, -1.0, 0.4)))
    anchor("orbit", S + V((0, -2.8, 0)))
    anchor("summer_side", L + V((0.55, -0.55, 0.62)).normalized() * r)
    anchor("winter_side", R_ + V((0.0, -0.62, 0.78)).normalized() * r)
    anchor("tilt", R_ - ax * (r + 0.5))


def _proj(S, P, z0):
    """Where the ray from the light S through P meets the ground z = z0."""
    S, P = V(S), V(P)
    k = (S.z - z0) / (S.z - P.z)
    return S + (P - S) * k


@picture
def shadow_sun():
    """The same tree at noon and in the evening: when the sun is high the shadow is short, when it is
    low the shadow is long. The yellow line is the sunlight that just passes the top of the tree."""
    camera((0, -11.5, 5.2), (0, 0.9, 1.35), lens=38)
    sun_lamp(62, -20, 2.4, shadow=False, name="Key")
    sun_lamp(28, 130, 0.5, soft=20, shadow=False, name="Fill")
    backdrop("#BFE6FF", "#FFF8EC")
    z0 = 0.075
    shade = mat("#4C8A43", rough=0.95)
    out = {}
    h = 1.45
    r = h * 0.32
    for side, cx, base, tip_dir, elev, color, rays in (
            ("short", -2.95, V((-3.05, 1.0, 0.06)), V((0.55, -0.83, 0)), 66, "sun", "yellow"),
            ("long", 2.95, V((4.1, 1.55, 0.06)), V((-0.7, -0.72, 0)), 24, "#FFB347", "#FF9F43")):
        tile((cx, 0.6, 0), 2.4, top="grass", h=0.5)
        tree(tuple(base), h, seed=11)
        C = base + V((0, 0, h * 0.62 + r * 0.6))
        d = tip_dir.normalized()
        e = math.radians(elev)
        # a far light from elevation `elev`, coming from the side opposite the shadow
        Cp = C + V((d.x, d.y, 0)) * ((C.z - z0) / math.tan(e))
        Cp.z = z0
        a = r / math.sin(e)
        tip = Cp + d * a
        trunk_top = base + d * (h * 0.6 / math.tan(e))
        trunk_top.z = z0
        n = V((-d.y, d.x, 0))
        w = h * 0.07
        b0 = V((base.x, base.y, z0))
        strip = K.mesh_from([b0 + n * w, b0 - n * w, trunk_top - n * w * 0.8, trunk_top + n * w * 0.8],
                            [(0, 1, 2, 3)], shade, "TrunkShadow")
        ell = disc((0, 0, 0), 1.0, shade, verts=48)
        ell.scale = (a, r * 1.05, 1)
        ell.rotation_euler = (0, 0, math.atan2(d.y, d.x))
        ell.location = Cp
        no_line(strip, ell)
        # the sun sits on the ray that grazes the treetop and ends at the shadow's tip
        up = (V((-d.x, -d.y, 0)) * math.cos(e) + V((0, 0, math.sin(e)))).normalized()
        T = C + V((0, 0, r))
        S = tip + up * ((T - tip).length + (1.6 if side == "short" else 1.35))
        sun_disc(tuple(S), 0.42, color=color, ray_color=rays, glow_r=2.2)
        ray = tube([S, tip + V((0, 0, 0.02))], 0.024, glow("#FFC83D"), smooth=False, name="Ray")
        ray.visible_shadow = False
        no_line(ray)
        out[side] = (S, base, Cp, tip)
    S1, b1, c1, t1 = out["short"]
    S2, b2, c2, t2 = out["long"]
    anchor("sun_high", S1)
    anchor("sun_low", S2)
    anchor("shadow_short", c1 + V((0, -0.05, 0)))
    anchor("shadow_long", b2 + (t2 - b2) * 0.55)


def _orient(o, normal):
    o.rotation_euler = V((0, 0, 1)).rotation_difference(V(normal).normalized()).to_euler()
    return o


@picture
def light_reflection():
    """A torch shines on a mirror and the light bounces off at the same angle. The moon shines the same
    way: it has no light of its own, it sends back the sunlight."""
    camera((0, -11, 4.8), (0.2, 0, 1.25), lens=38)
    backdrop("#26306E", "#6474BE", ambient="#B8C4F0", strength=0.5, stars=0.09)
    lights(elev=50, azim=-20, key=1.6, fill=0.5)
    f = lambda x, y: 0.05 * math.sin(0.9 * x + 0.5 * y)  # noqa: E731
    slab(-9, 9, -2.6, 3.2, f, -3.5, mat("#6E7AA0", rough=0.9), nx=60, ny=10, name="Ground")
    rr = K.ST.rnd
    for i in range(7):
        x = rr.uniform(-6, 6)
        K.blob((x, rr.uniform(0.8, 2.8), 0.05), rr.uniform(0.2, 0.45), mat("#858FB2", rough=0.9), seed=i, amount=0.3,
               scale=(1.2, 1, 0.7))
    K.blob((-4.2, 0.3, 0.25), 0.6, mat("#858FB2", rough=0.9), seed=9, amount=0.25, scale=(1.3, 1.0, 0.75))
    M = V((0.3, -0.2, 0.45))
    nrm = V((-0.22, -0.3, 1.0)).normalized()
    F = V((-3.55, 0.1, 1.45))
    dvec = (M - F).normalized()
    # the torch, pointing at the mirror
    tb = cyl((0, 0, 0), 0.2, 1.0, mat("#FF8A3D", rough=0.5), rot=(0, math.pi / 2, 0))
    th = cyl((0.6, 0, 0), 0.2, 0.35, mat("#FF8A3D", rough=0.5), r2=0.3, rot=(0, math.pi / 2, 0))
    lensd = cyl((0.79, 0, 0), 0.27, 0.04, glow("#FFF6C8"), rot=(0, math.pi / 2, 0))
    sw = box((0.05, 0, 0.21), (0.2, 0.12, 0.08), mat("dark"), bevel=0.02)
    torch = group([tb, th, lensd, sw], F - dvec * 0.8, rot=V((1, 0, 0)).rotation_difference(dvec).to_euler())
    TC = F - dvec * 0.8
    stand = mat("#5A6386", rough=0.5)
    capsule((TC.x, TC.y + 0.05, 0.05), (TC.x, TC.y + 0.05, TC.z - 0.22), 0.06, stand)
    cyl((TC.x, TC.y + 0.05, 0.05), 0.32, 0.1, stand)
    # the mirror on a stand, facing up toward the torch and the sky
    frame = box((0, 0, 0), (1.9, 1.25, 0.1), mat("wood", rough=0.6), bevel=0.04)
    glass = box((0, 0, 0.055), (1.68, 1.05, 0.02), mat("#CFEAFF", rough=0.08, spec=0.9, metal=0.5))
    gl1 = box((-0.35, 0, 0.07), (0.08, 0.9, 0.01), glow("white"), rot=(0, 0, -0.6))
    gl2 = box((-0.12, 0, 0.07), (0.04, 0.9, 0.01), glow("white"), rot=(0, 0, -0.6))
    no_line(gl1, gl2)
    mg = group([frame, glass, gl1, gl2], M, rot=V((0, 0, 1)).rotation_difference(nrm).to_euler())
    cyl((M.x, M.y + 0.1, 0.18), 0.12, 0.36, mat("wood_dark", rough=0.6))
    ray_in = glow("#FFD54A")
    arrow([F + dvec * 0.1, M + nrm * 0.08], 0.075, ray_in, smooth=False, name="RayIn")
    rv = dvec - 2 * dvec.dot(nrm) * nrm
    E = M + nrm * 0.08 + rv * 3.6
    arrow([M + nrm * 0.08, E], 0.075, ray_in, smooth=False, name="RayOut")
    moon = V((4.6, 1.6, 3.6))
    sphere(moon, 0.72, K.phase_mat((-1.0, -0.35, 0.25), lit="#FFF4CF", dark="#46507E"), name="Moon")
    halo(moon, 1.5, "#FFF4CF", opacity=0.35)
    anchor("light_source", F - dvec * 0.75)
    anchor("mirror", M + V((0.55, -0.15, 0.0)))
    anchor("ray_in", F + (M - F) * 0.45)
    anchor("ray_out", M + rv * 2.1)
    anchor("moon", moon)


def beaker(loc, liquid, strip_wet, h=1.7, r=0.78):
    x, y, z = loc
    g = cyl((x, y, z + h / 2), r, h, mat("#EAF7FF", rough=0.05, spec=0.6, alpha=0.22), verts=64)
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(g.data)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.normal.z > 0.9], context="FACES")
    bm.to_mesh(g.data)
    bm.free()
    g.name = "Beaker"
    see_through(g)
    rim = torus((x, y, z + h), r, 0.035, mat("#FFFFFF", rough=0.2, alpha=0.6))
    see_through(rim)
    liq = cyl((x, y, z + 0.52), r * 0.93, 1.0, mat(liquid, rough=0.15, spec=0.5), verts=64, name="Liquid")
    # the litmus strip: wet end in the liquid, dry end above the rim
    wet = box((0, 0, -0.3), (0.34, 0.035, 1.2), mat(strip_wet, rough=0.7))
    dry = box((0, 0, 0.62), (0.34, 0.035, 0.64), mat("#B69BDB", rough=0.8))
    s = group([wet, dry], (x + 0.12, y - 0.3, z + 1.15), rot=(0.12, 0.25, 0))
    return liq, s


@picture
def acid_base():
    """Three liquids tested with indicator paper: an acid like lemon juice turns it red, plain water stays
    in the middle (green), a base like soap turns it blue."""
    camera((0, -8.4, 3.5), (0, 0, 0.95), lens=40)
    lights(elev=55, azim=-25)
    backdrop("#E3F6EF", "#FFF9EE")
    box((0, 0.8, -1.5), (12, 4.2, 3.0), mat("#F4E6CF", rough=0.6), bevel=0.05)
    xs = [-2.55, 0.0, 2.55]
    for x, c, wet in zip(xs, ("#FFE680", "#BFE6FF", "#C8F2E4"), ("#EE3B4B", "#B69BDB", "#2F62E8")):
        beaker((x, 0, 0), c, wet)
    # a lemon by the acid, soap and bubbles by the base
    sphere((-3.15, -1.05, 0.3), 0.3, mat("#FFE14D", rough=0.5), scale=(1.35, 1, 1))
    sl = cyl((-2.5, -1.3, 0.06), 0.3, 0.1, mat("#FFF3A6", rough=0.5), verts=40)
    sl.name = "Slice"
    cyl((-2.5, -1.3, 0.112), 0.24, 0.01, mat("#FFE680", rough=0.5), verts=40)
    sphere((3.0, -1.1, 0.2), 1.0, mat("#8FD3FF", rough=0.4), scale=(0.48, 0.3, 0.2), name="Soap")
    for p, r in (((2.6, -1.25, 0.6), 0.16), ((2.9, -1.2, 0.9), 0.12), ((3.25, -1.15, 0.62), 0.14), ((3.45, -1.1, 0.95), 0.1)):
        see_through(sphere(p, r, mat("#FFFFFF", rough=0.05, spec=0.8, alpha=0.3)))
    anchor("acid", (xs[0] - 0.25, -0.72, 0.55))
    anchor("neutral", (xs[1] - 0.25, -0.72, 0.55))
    anchor("base", (xs[2] - 0.25, -0.72, 0.55))
    anchor("litmus", (xs[0] + 0.5, -0.32, 2.05))


@picture
def camouflage():
    """Two animals of the same kind on one branch: the green one matches the leaves and is hard to see,
    the bright one stands out."""
    camera((0, -9.5, 2.7), (0, 0.5, 1.45), lens=40)
    lights(elev=55, azim=-30)
    backdrop("#E6F6D8", "#FFF9EC")
    slab(-9, 9, 1.3, 2.6, lambda x, y: 6.0 + 0.4 * math.sin(1.2 * x), -3.5, mat("#3E8E48", rough=0.8), nx=40, ny=4,
         name="Hedge")
    rr = K.ST.rnd
    greens = [mat("#5CC25A", rough=0.6), mat("#3E9B4F", rough=0.6), mat("#7DCB5A", rough=0.6)]
    for i in range(150):
        x = rr.uniform(-6.2, 6.2)
        z = rr.uniform(-0.4, 4.4)
        a = rr.uniform(0, 2 * math.pi)
        leaf((x, 1.25 - rr.uniform(0, 0.25), z), (math.cos(a), -0.15, math.sin(a)), rr.uniform(0.7, 1.1),
             rr.uniform(0.28, 0.4), greens[i % 3], up=(0, -1, 0), droop=0.0, cup=0.1)
    tube([(-7, 0.1, 0.75), (-3.5, 0.0, 1.0), (0, 0.1, 0.9), (3.5, 0.0, 1.05), (7, 0.1, 0.85)], 0.17,
         mat("wood", rough=0.8), name="Branch")
    hide = K.patch_mat("#5CC25A", "#3E9B4F", scale=5.0, cut=0.5, rough=0.6, seed=3.0)
    p, hi = critter(hide, legs=4, tail="long", body=(0.62, 0.32, 0.3), head=0.3, leg_len=0.18, snout=True,
                    eye_size=0.85)
    h = group(p, (-2.1, 0.0, 0.82), rot_z=math.radians(-15), scale=1.0)
    p, vi = critter("#FF5E7E", legs=4, tail="long", body=(0.62, 0.32, 0.3), head=0.3, leg_len=0.18, snout=True,
                    spots="#FFD93D", eye_size=0.85)
    v = group(p, (2.4, 0.0, 0.95), rot_z=math.radians(195), scale=1.0)
    anchor("hidden_animal", world_point(h, hi["body"]))
    anchor("visible_animal", world_point(v, vi["body"]))
    anchor("background", (4.0, 1.2, 3.3))


@picture
def fire_needs():
    """The fire triangle: a fire needs fuel (wood), oxygen (air) and heat at the same time. Take one
    away and the flame goes out."""
    camera((0, -12, 4.6), (0, 0, 1.5), ortho=10.8)
    lights(elev=50, azim=-25)
    backdrop("#FFF1DD", "#FFF9F0")
    T, BL, BR = V((0, 0.7, 4.0)), V((-4.0, 0.7, -0.45)), V((4.0, 0.7, -0.45))
    tm = mat("#E9B27A", rough=0.6)
    tube([T, BL, BR, T, BL], 0.11, tm, smooth=False, name="Triangle")
    for c in (T, BL, BR):
        sphere(c, 0.11, tm)
    # the campfire in the middle
    stones = [K.blob((math.cos(a) * 1.05, math.sin(a) * 0.55, 0.42), 0.2, mat("#A7A2A8", rough=0.9), seed=k,
                     amount=0.2) for k, a in enumerate(np.linspace(0, 2 * math.pi, 10, endpoint=False))]
    join(stones, "Stones")
    for a in (0.0, 1.05, 2.1):
        cyl((0, 0, 0.62), 0.16, 1.7, mat("wood", rough=0.8), rot=(0, math.pi / 2, a))
    for c, s, y, top in (("#FF6A1A", 1.0, 0.0, 2.95), ("#FFB21F", 0.7, -0.25, 2.45), ("#FFF09A", 0.42, -0.45, 1.95)):
        b_ = sphere((0, y, 1.35), 0.62 * s, glow(c), scale=(1, 0.8, 0.95))
        tp = cyl((0, y, 1.35 + (top - 1.35) / 2), 0.6 * s, top - 1.35, glow(c), r2=0.0, verts=40)
        fl = join([b_, tp], "Flame")
        fl.visible_shadow = False
    halo((0, 0.3, 1.8), 2.2, "#FFB21F", opacity=0.45)
    # fuel: a pile of logs at the lower left corner
    logs = []
    for i, (x, z) in enumerate(((-0.35, 0), (0.35, 0), (0.0, 0.32))):
        x, z = x * 1.35, z * 1.35
        logs.append(cyl((BL.x + 0.3 + x, -0.1, BL.z + 0.22 + z), 0.23, 1.3, mat("wood", rough=0.8), rot=(math.pi / 2, 0, 0.25)))
        disc((BL.x + 0.3 + x + 0.16, -0.76, BL.z + 0.22 + z), 0.18, mat("#E8C38E"), rot=(math.pi / 2, 0, 0.25))
    # oxygen: air with oxygen molecules at the lower right corner
    for p, rt in (((BR.x - 0.3, -0.2, BR.z + 0.25), 0.3), ((BR.x + 0.25, -0.2, BR.z + 0.65), 1.2),
                  ((BR.x + 0.35, -0.2, BR.z - 0.05), 2.0)):
        K.o2(p, 0.17, rot=rt)
    airm = mat("#5FD0E6", rough=0.5)
    arrow(arc_pts((BR.x - 0.1, -0.3, BR.z + 0.35), 0.75, 30, 250, n=30, plane="XZ"), 0.055, airm, name="Air")
    # heat: a thermometer with warm waves at the top corner
    th = [capsule((0, 0, 0.15), (0, 0, 1.0), 0.1, mat("#FFFFFF", rough=0.3)),
          capsule((0, -0.06, 0.15), (0, -0.06, 0.8), 0.05, mat("red", rough=0.4)),
          sphere((0, -0.03, 0.08), 0.17, mat("red", rough=0.4))]
    group(th, (T.x - 0.45, 0.0, T.z - 0.95), rot_z=0, rot=(0, -0.35, 0), scale=1.45)
    for k, dx in enumerate((0.45, 0.75)):
        tube(wavy((T.x + dx, 0, T.z - 0.6), (T.x + dx + 0.05, 0, T.z + 0.35), 0.08, 1.5, side=(1, 0, 0)), 0.04,
             mat("#FF6B3D", rough=0.5), name="HeatWave")
    am = mat("#D9534F", rough=0.5)
    arrow([(-2.95, -0.3, 0.3), (-2.0, -0.3, 0.55), (-1.25, -0.3, 0.95)], 0.08, mat("#9C6B3E", rough=0.5), name="FuelIn")
    arrow([(2.95, -0.3, 0.3), (2.0, -0.3, 0.55), (1.25, -0.3, 0.95)], 0.08, airm, name="OxygenIn")
    arrow([(0.55, -0.3, 3.25), (0.8, -0.3, 2.85), (0.62, -0.3, 2.35)], 0.08, am, name="HeatIn")
    anchor("fuel", (BL.x + 0.3, -0.7, BL.z + 0.45))
    anchor("oxygen", (BR.x + 0.25, -0.2, BR.z + 0.5))
    anchor("heat", (T.x - 0.55, -0.1, T.z - 0.15))
    anchor("flame", (0, -0.45, 1.55))


@picture
def breathing():
    """Breathing in brings oxygen to the lungs; breathing out lets carbon dioxide go. Where there is no
    air to breathe, the explorer carries oxygen in a tank."""
    camera((0, -6.6, 2.5), (-0.1, 0, 1.95), lens=40)
    lights(elev=50, azim=-30)
    backdrop("#E2F2FF", "#FFF9EE")
    box((0, 1, -0.5), (14, 6, 1.0), mat("#DCE6EE", rough=0.8))
    skin = mat("#F7C59F", rough=0.6)
    shirt = mat("#8CCBFF", rough=0.25, spec=0.4, alpha=0.3)
    pants = mat("#5468A8", rough=0.7)
    parts = []
    for s in (-1, 1):
        parts.append(capsule((s * 0.2, 0, 0.12), (s * 0.2, 0, 0.85), 0.13, pants))
        parts.append(sphere((s * 0.2, -0.08, 0.08), 0.15, mat("#3D3550"), scale=(1, 1.5, 0.6)))
    parts.append(sphere((0, 0, 0.95), 0.36, pants, scale=(1.05, 0.8, 0.55)))
    torso = sphere((0, 0, 1.5), 1.0, shirt, scale=(0.56, 0.4, 0.68))
    see_through(torso)
    parts.append(torso)
    for s in (-1, 1):
        parts.append(capsule((s * 0.56, 0, 1.95), (s * 0.72, -0.05, 1.1), 0.1, shirt))
        parts.append(sphere((s * 0.74, -0.05, 1.02), 0.12, skin))
    lungm = mat("#FF8FA3", rough=0.5)
    lungs = [K.blob((s * 0.23, 0.0, 1.55), 0.25, lungm, seed=s + 3, amount=0.08, scale=(1.0, 0.8, 1.6), smooth=True, sub=3)
             for s in (-1, 1)]
    parts.append(join(lungs, "Lungs"))
    pipe = mat("#F2B3C0", rough=0.5)
    parts.append(tube([(0, 0, 2.3), (0, 0, 1.95), (0, 0, 1.82)], 0.045, pipe, name="Windpipe"))
    for s in (-1, 1):
        parts.append(tube([(0, 0, 1.84), (s * 0.12, 0, 1.76), (s * 0.2, 0, 1.68)], 0.035, pipe, name="Bronchus"))
    parts.append(capsule((0, 0, 2.05), (0, 0, 2.3), 0.13, skin))
    head = sphere((0, 0, 2.72), 0.46, skin)
    parts.append(head)
    parts.append(cap((0, 0.02, 2.74), 0.475, mat("#5B3A29", rough=0.7), 0.25, rot=(-0.4, 0, 0)))
    parts.append(sphere((0, -0.47, 2.66), 0.095, skin, scale=(0.85, 1.25, 1.0)))
    for s in (-1, 1):
        parts.extend(K.eye((s * 0.16, -0.38, 2.82), 0.075, (0, -1, 0)))
    parts.append(sphere((0, -0.42, 2.48), 0.07, mat("#9C3B4A", rough=0.5), scale=(1.3, 0.5, 0.75)))
    tank = capsule((0, 0.55, 1.15), (0, 0.55, 1.95), 0.24, mat("#38C8E8", rough=0.35, spec=0.5))
    parts.append(tank)
    parts.append(cyl((0, 0.55, 2.25), 0.08, 0.18, mat("#9AA3AE", rough=0.3, metal=0.6)))
    hose = mat("#4A5568", rough=0.5)
    parts.append(tube([(0, 0.55, 2.32), (0.3, 0.45, 2.75), (0.42, -0.1, 2.85), (0.22, -0.5, 2.62)], 0.04, hose,
                      name="Hose"))
    parts.append(sphere((0.17, -0.53, 2.6), 0.055, mat("#9AA3AE", metal=0.6, rough=0.3)))
    g = group(parts, (0.45, 0, 0), rot_z=math.radians(-52))
    blue = mat("blue", rough=0.5)
    W = lambda p: world_point(g, p)  # noqa: E731
    arrow([W((0, -0.2, 2.15)), W((0, -0.22, 1.95)), W((-0.12, -0.25, 1.68))], 0.05, blue, name="OxygenIn")
    grey = mat("#8C95A3", rough=0.5)
    arrow([W((-0.08, -0.55, 2.45)), W((-0.45, -0.95, 2.3)), W((-0.95, -1.15, 2.32))], 0.06, grey, name="Out")
    K.co2(W((-1.3, -1.25, 2.45)), 0.11, rot=0.3)
    K.co2(W((-1.05, -1.3, 1.95)), 0.1, rot=1.1)
    anchor("nose", W((0, -0.52, 2.67)))
    anchor("lungs", W((0.25, -0.3, 1.45)))
    anchor("oxygen_in", W((0, -0.22, 2.0)))
    anchor("co2_out", W((-0.7, -1.05, 2.3)))
    anchor("tank", W((0.1, 0.75, 1.5)))


@picture
def habitats():
    """Bodies that fit their homes: big ears that shed heat in the desert, thick fur in the ice, fins and
    a smooth body in the water."""
    camera((0, -11.8, 4.4), (0, 0.3, 0.75), lens=38)
    lights(elev=55, azim=-30)
    backdrop("#DDF0FF", "#FFF9EE")
    # desert
    D = V((-3.95, 0.4, 0))
    tile(D, 1.85, top="sand", side="sand_dark", h=0.5)
    cm_ = mat("#4FAE5A", rough=0.6)
    join([capsule((D.x - 0.9, D.y + 0.7, 0.05), (D.x - 0.9, D.y + 0.7, 1.4), 0.2, cm_),
          capsule((D.x - 0.9, D.y + 0.7, 0.75), (D.x - 1.25, D.y + 0.7, 0.85), 0.12, cm_),
          capsule((D.x - 1.25, D.y + 0.7, 0.85), (D.x - 1.25, D.y + 0.7, 1.2), 0.12, cm_)], "Cactus")
    sun_disc((D.x + 0.9, 1.5, 3.3), 0.32, glow_r=2.0)
    p, di = critter("#E8B86A", legs=4, ears="big", ear_color="#F3C987", body=(0.5, 0.3, 0.32), head=0.3,
                    leg_len=0.42, tail="long", belly="#FFF0D2")
    dg = group(p, (D.x + 0.2, D.y - 0.35, 0.06), rot_z=math.radians(200), scale=1.12)
    # ice
    I = V((0.0, 0.4, 0))
    tile(I, 1.85, top="snow", side="#9FD8F0", h=0.5)
    icem = mat("#BDEBFF", rough=0.1, spec=0.6, alpha=0.75)
    for p_, s in (((I.x - 1.0, I.y + 0.8, 0.35), 0.6), ((I.x - 0.45, I.y + 1.05, 0.25), 0.45), ((I.x + 1.0, I.y + 0.9, 0.3), 0.5)):
        box(p_, (s, s, s * 1.1), icem, rot=(0, 0, 0.4), bevel=0.05)
    p, ii = critter("#F1F3FA", legs=4, ears="round", ear_color="#D9DEEC", body=(0.62, 0.5, 0.5), head=0.34,
                    leg_len=0.14, fluffy=True)
    ig = group(p, (I.x + 0.1, I.y - 0.35, 0.06), rot_z=math.radians(205), scale=1.2)
    # water: a cut-open block of sea with a fish
    Wx0, Wx1 = 2.0, 4.8
    slab(Wx0, Wx1, -1.3, 2.1, -0.25, -0.5, mat("sand", rough=0.9), nx=10, ny=4, name="SeaFloor")
    wm = mat("#4FB3F6", rough=0.15, spec=0.4, alpha=0.38)
    see_through(slab(Wx0, Wx1, -1.3, 2.1, 1.45, -0.25, wm, nx=10, ny=4, name="SeaWater"))
    for k, x in enumerate((2.4, 4.45)):
        tube([(x, 1.4, -0.25), (x + 0.15, 1.4, 0.4), (x - 0.1, 1.4, 0.9), (x + 0.05, 1.4, 1.2)], 0.06,
             mat("#2FA35A", rough=0.6), name="Weed")
    p, fi = fish("#FF9F43", fin_color="#FF6B6B", length=0.7, height=0.36)
    fg = group(p, (3.4, 0.1, 0.62), rot_z=math.radians(-18), scale=1.05)
    anchor("desert_animal", world_point(dg, di["body"]))
    anchor("ice_animal", world_point(ig, ii["head"]))
    anchor("fur", world_point(ig, (-0.58, -0.35, ii["top"].z * 0.75)))
    anchor("water_animal", world_point(fg, fi["body"]))
    anchor("fins", world_point(fg, fi["tail"]))


# ====================================================================== the existing concept cards

def scale_dial(loc, needle_deg, s=1.0):
    """A platform scale with a big round dial on its front: the needle leans further the heavier
    the push. No numbers: green, yellow and red bands show light to heavy."""
    x, y, z = loc
    body = box((x, y, z + 0.45 * s), (1.15 * s, 0.85 * s, 0.9 * s), mat("#5B8DEF", rough=0.45), bevel=0.08 * s)
    top = box((x, y, z + 0.95 * s), (1.3 * s, 0.95 * s, 0.1 * s), mat("#E8EEF8", rough=0.5), bevel=0.04 * s)
    fy = y - 0.43 * s
    rot = (math.pi / 2, 0, 0)
    face = cyl((x, fy - 0.02 * s, z + 0.45 * s), 0.36 * s, 0.04 * s, mat("white", rough=0.4), rot=rot, verts=48)
    rim = torus((x, fy - 0.04 * s, z + 0.45 * s), 0.36 * s, 0.03 * s, mat("dark", rough=0.5), rot=rot)
    bands = []
    for a0, a1, c in ((-70, -25, "#6FCF5B"), (-25, 25, "#F7C948"), (25, 70, "#EB5757")):
        pts = [V((x + math.sin(math.radians(a)) * 0.27 * s, fy - 0.05 * s, z + 0.45 * s + math.cos(math.radians(a)) * 0.27 * s))
               for a in np.linspace(a0, a1, 12)]
        bands.append(tube(pts, 0.035 * s, mat(c, rough=0.5), smooth=False, caps=False, name="Band"))
    no_line(*bands)
    a = math.radians(needle_deg)
    c0 = V((x, fy - 0.08 * s, z + 0.45 * s))
    needle = capsule(c0, c0 + V((math.sin(a), 0, math.cos(a))) * 0.29 * s, 0.025 * s, mat("red", rough=0.4))
    hub = sphere(c0, 0.05 * s, mat("dark"))
    return [body, top, face, rim, needle, hub] + bands, c0, z + 1.0 * s


@picture
def gravity():
    """The same explorer on two planets: on the small planet the scale needle hardly moves (light), on
    the big planet it swings far (heavy). The explorer is the same; the planet's pull is not."""
    camera((0, -15, 1.6), (0, 0, 0.1), lens=40)
    space(stars=0.1, strength=0.35)
    lights(elev=45, azim=-40, key=2.2, fill=0.6)
    small = K.patch_mat("#D9A877", "#B9835A", scale=2.2, cut=0.55, seed=2.0)
    big = K.patch_mat("#5FB0E8", "#7CC46A", scale=1.3, cut=0.55, seed=7.0)
    SP, sr = V((-3.6, 0, -1.75)), 1.65
    BP, br = V((3.1, 0.6, -5.2)), 4.4
    sphere(SP, sr, small, seg=64, rings=32, name="SmallPlanet")
    sphere(BP, br, big, seg=96, rings=48, name="BigPlanet")
    out = {}
    for key, P, r, deg, L in (("light", SP, sr, -52, 0.75), ("heavy", BP, br, 55, 1.85)):
        topz = P.z + math.sqrt(r * r - P.y * P.y) - 0.08
        base = V((P.x, 0, topz))
        parts, dial, zt = scale_dial(base, deg, s=1.0)
        p, ei = explorer(pose="stand")
        group(p, (P.x, 0, zt), rot_z=0, scale=0.95)
        ax = P.x + 1.15
        arrow([(ax, -0.4, zt + 1.25), (ax, -0.4, zt + 1.25 - L)], 0.09, mat("#FF7A45", rough=0.5), name="Pull")
        out[key] = (dial, P, r)
    anchor("scale_light", out["light"][0] + V((0, 0, -0.18)))
    anchor("scale_heavy", out["heavy"][0] + V((0, 0, -0.18)))
    anchor("small_planet", SP + V((0.3, -sr * 0.9, -0.45)))
    anchor("big_planet", V((4.9, -1.8, -2.0)))


@picture
def atmosphere():
    """A planet's edge seen from space: a thin blanket of air (the blue layer) wraps the ground. The
    air is made of gas particles, crowded low down and fewer higher up; above it is empty space."""
    camera((0, -16, 2.0), (0, 0, 1.6), lens=40)
    space(stars=0.14, strength=0.3)
    lights(elev=40, azim=-30, key=2.0, fill=0.5)
    C, R = V((0, 6, -13.0)), 13.0
    sphere(C, R, K.patch_mat("#4FA0E6", "#78C25E", scale=0.45, cut=0.52, seed=1.0), seg=160, rings=80, name="Planet")
    shell = sphere(C, R + 2.7, mat("#8FD8FF", rough=0.3, spec=0.2, alpha=0.25, emit=0.25), seg=160, rings=80, name="Air")
    see_through(shell)
    inner = sphere(C, R + 1.2, mat("#BDEBFF", rough=0.3, spec=0.2, alpha=0.16, emit=0.2), seg=160, rings=80, name="AirLow")
    see_through(inner)
    no_line(inner)
    yl = C.y - 2.0
    rl = math.sqrt(R * R - (yl - C.y) ** 2)

    def at(x, hgt):
        return V((x, yl, C.z + math.sqrt(max(0.0, (rl + hgt) ** 2 - x * x))))
    for x, s in ((-3.6, 0.5), (2.9, 0.45), (6.2, 0.4)):
        cloud(at(x, 0.45), s, seed=int(x * 10))
    rr = K.ST.rnd
    n2 = mat("#5B8DEF", rough=0.35, spec=0.5)
    o2m = mat("red", rough=0.35, spec=0.5)
    mols = []
    for i in range(34):
        x = rr.uniform(-7.5, 7.5)
        hgt = rr.random() ** 1.7 * 2.4 + 0.25
        P_ = at(x, hgt)
        if abs(x - 0.6) < 0.5 and hgt < 1.2:
            continue
        a = rr.uniform(0, math.pi)
        o = V((math.cos(a), 0, math.sin(a))) * 0.11
        m_ = o2m if i % 4 == 0 else n2
        mols.append(sphere(P_ + o, 0.1, m_, seg=16, rings=8))
        mols.append(sphere(P_ - o, 0.1, m_, seg=16, rings=8))
    join(mols, "Gas")
    G = at(0.6, 0.7)
    K.o2(G + V((0, -0.2, 0)), 0.17, rot=0.3)
    anchor("air_layer", at(-4.6, 1.9))
    anchor("planet", (-1.5, 0.75, -1.2))
    anchor("space", (3.8, 0, 5.4))
    anchor("gas", G + V((0, -0.2, 0)))


@picture
def radiation():
    """A bright star sends out strong invisible rays (the purple wavy arrows). A big rock stops them,
    so the explorer stays safe in the rock's shade."""
    camera((0, -12, 3.6), (0.4, 0, 1.3), lens=40)
    backdrop("#251D52", "#6A4F9E", ambient="#C8B8F0", strength=0.45, stars=0.1)
    sun_lamp(27, -108, 2.6, soft=3, name="Key")
    sun_lamp(40, 60, 0.45, soft=20, shadow=False, name="Fill")
    f = lambda x, y: 0.06 * math.sin(0.9 * x + 0.6 * y) + 0.04 * math.sin(2.1 * x - 1.3 * y)  # noqa: E731
    slab(-9, 9, -2.8, 4.0, f, -3.0, mat("#B7A4C9", rough=0.95), nx=80, ny=14, name="Ground")
    rr = K.ST.rnd
    for i in range(9):
        x = rr.uniform(-6.5, 6.5)
        y = rr.uniform(0.5, 3.6)
        K.blob((x, y, f(x, y)), rr.uniform(0.15, 0.38), mat("#9C88B3", rough=0.9), seed=i, amount=0.3, scale=(1.2, 1, 0.7))
    S = V((-4.2, 2.0, 3.55))
    star_ball(S, 0.72, color="#FFF2B0", halo_r=2.6, opacity=0.6)
    rock = K.blob((0.6, 0.4, 0.95), 1.35, mat("#8A7A9E", rough=0.9), seed=5, amount=0.22, scale=(1.05, 0.85, 1.0),
                  sub=4)
    rock.name = "ShieldRock"
    p, ei = explorer(pose="stand")
    e = group(p, (2.35, 0.05, 0.02), rot_z=math.radians(-18), scale=1.0)
    ray = mat("#C77DFF", rough=0.4, emit=1.2)
    ends = [V((-0.55, -0.2, 1.55)), V((-0.7, -0.15, 0.85)), V((-0.2, -0.3, 2.05))]
    for i, E in enumerate(ends):
        st = S + (E - S).normalized() * 1.3
        arrow(wavy(st, E, 0.12, 4.5, side=(0.3, -1, 0.6)), 0.06, ray, name="Ray%d" % i)
    E = V((-1.6, -0.4, 0.25))
    st = S + (E - S).normalized() * 1.3
    arrow(wavy(st, E, 0.12, 5.5, side=(0.3, -1, 0.6)), 0.06, ray, name="RayGround")
    anchor("star", S)
    anchor("shield_rock", (0.75, -0.8, 1.15))
    anchor("explorer", world_point(e, ei["body"]))
    anchor("rays", S + (ends[0] - S) * 0.55)


def beaker_open(loc, h, r, liquid=None, level=0.55, name="Beaker"):
    """A clear glass with an open top and, optionally, a liquid inside."""
    x, y, z = loc
    g = cyl((x, y, z + h / 2), r, h, mat("#EAF7FF", rough=0.05, spec=0.6, alpha=0.22), verts=64)
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(g.data)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.normal.z > 0.9], context="FACES")
    bm.to_mesh(g.data)
    bm.free()
    g.name = name
    see_through(g)
    rim = torus((x, y, z + h), r, 0.03, mat("#FFFFFF", rough=0.2, alpha=0.6))
    see_through(rim)
    liq = None
    if liquid:
        liq = cyl((x, y, z + h * level / 2 + 0.02), r * 0.93, h * level, mat(liquid, rough=0.15, spec=0.5), verts=64,
                  name="Liquid")
    return g, liq


@picture
def states_of_matter():
    """The same water three ways: solid ice cubes, liquid water in a glass, and gas rising from water heated
    on a burner. Heat turns ice into water and water into vapour. v4.8.1: the vapour itself cannot be seen, so
    it is only hinted at (faint dashes); what one sees is the steam above it, droplets again."""
    camera((0, -10.6, 3.7), (0, 0, 1.55), lens=38)
    lights(elev=55, azim=-30)
    backdrop("#E6F3FF", "#FFF9EE")
    box((0, 0.9, -1.5), (13, 4.4, 3.0), mat("#F2E2C8", rough=0.6), bevel=0.05)
    # solid: ice cubes on a plate
    cyl((-3.6, 0.0, 0.03), 1.05, 0.06, mat("#E3ECF5", rough=0.4))
    icem = mat("#BDEBFF", rough=0.12, spec=0.6, emit=0.15)
    for p, rz in (((-3.95, 0.05, 0.36), 0.3), ((-3.25, -0.2, 0.36), -0.25), ((-3.55, 0.35, 0.98), 0.7)):
        box(p, (0.62, 0.62, 0.62), icem, rot=(0, 0, rz), bevel=0.09)
    # liquid: a glass of water
    beaker_open((0, 0, 0.0), 1.7, 0.72, liquid="#56B6F7", level=0.6, name="Glass")
    # gas: a pot on a burner with steam
    bx = 3.45
    box((bx, 0.1, 0.25), (1.5, 1.2, 0.5), mat("#8C95A3", rough=0.4, metal=0.3), bevel=0.08)
    for i, dx in enumerate((-0.35, 0.0, 0.35)):
        fl = cyl((bx + dx, -0.1, 0.72), 0.12, 0.42, glow("#FF8A1F" if i != 1 else "#FFB21F"), r2=0.0, verts=24)
        fl.visible_shadow = False
    halo((bx, -0.2, 0.75), 0.9, "#FFB21F", opacity=0.5)
    pot = cyl((bx, 0.1, 1.45), 0.78, 1.0, mat("#E85D5D", rough=0.4), verts=64)
    pot.name = "Pot"
    cyl((bx, 0.1, 1.97), 0.72, 0.04, mat("#56B6F7", rough=0.15, spec=0.5), verts=64)
    unseen = mat("#8FC3EA", rough=0.6, alpha=0.45, emit=0.4)
    for i, dx in enumerate((-0.42, 0.05, 0.5)):
        p0 = V((bx + dx, -0.1, 2.12))
        path = wavy(p0, p0 + V((0.05, 0, 1.0)), 0.1, 1.2, side=(1, 0, 0))
        for a in range(4, 74, 20):
            dash = tube(path[a:a + 10], 0.045, unseen, smooth=False, name="Vapour%d_%d" % (i, a))
            dash.visible_shadow = False
            no_line(dash)
    cloud((bx + 0.1, 0.1, 3.55), 0.5, seed=4)
    heat = mat("#FF7A45", rough=0.5)
    arrow([(-2.35, -0.6, 1.25), (-1.65, -0.6, 1.7), (-0.95, -0.6, 1.5)], 0.07, heat, name="Melt")
    arrow([(1.0, -0.6, 1.5), (1.75, -0.6, 2.0), (2.5, -0.6, 1.8)], 0.07, heat, name="Boil")
    anchor("ice", (-3.6, -0.2, 0.65))
    anchor("water", (0, -0.75, 0.6))
    anchor("vapor", (bx + 0.05, -0.1, 2.6))
    anchor("steam", (bx + 0.1, -0.3, 3.6))
    anchor("heat", (bx, -0.65, 0.7))


@picture
def tides():
    """The moon's pull stretches the ocean: the water piles up into a bulge on the side facing the
    moon (and on the far side) - high tide there - and is shallow in between - low tide."""
    camera((0, -15, 3.4), (0.6, 0, 0), lens=40)
    space(stars=0.12, strength=0.3)
    lights(elev=40, azim=-25, key=1.8, fill=0.6)
    P = V((-1.6, 0, 0))
    sphere(P, 2.05, K.patch_mat("#4F9BE0", "#7CC46A", scale=1.4, cut=0.52, seed=3.0), seg=72, rings=36, name="Planet")
    # the stretched water drawn the textbook way: an oval of sea behind the round planet, thick toward
    # the moon and on the far side, thin above and below
    cam = bpy.context.scene.camera
    sea = disc(P + V((0.2, 0.3, 0)), 1.0, mat("#8FDBFA", rough=0.3, spec=0.3, emit=0.15), verts=96, name="Ocean")
    sea.rotation_euler = (cam.location - P).to_track_quat("Z", "Y").to_euler()
    sea.scale = (3.15, 2.38, 1.0)
    M = V((5.6, 0.0, 0.25))
    sphere(M, 0.8, mat("#E8E4DC", rough=0.8), seg=48, rings=24, name="Moon")
    for dx, dz, rr_ in ((0.25, 0.3, 0.14), (-0.3, -0.2, 0.1), (0.1, -0.4, 0.08)):
        sphere(M + V((dx, -0.7, dz)), rr_, mat("#C9C3B8", rough=0.9), scale=(1, 0.4, 1))
    pull = mat("#FFB347", rough=0.5, emit=0.6)
    arrow([P + V((3.35, -0.1, 0.1)), M + V((-1.05, -0.1, 0.0))], 0.08, pull, name="Pull")
    anchor("moon", M)
    anchor("bulge", P + V((2.75, -1.0, 0.0)))
    anchor("high_tide", P + V((-2.85, -1.0, 0.0)))
    anchor("low_tide", P + V((0.0, -1.2, 2.0)))


@picture
def photosynthesis():
    """A leaf is a little food factory: with sunlight it takes in carbon dioxide from the air and water
    from the roots, makes sugar (food) and gives off oxygen."""
    camera((0, -11.6, 2.6), (0.2, 0, 1.15), lens=40)
    lights(elev=55, azim=-30)
    backdrop("#BFE6FF", "#FFF8EC")
    meadow(Y0=-0.26, Y1=3.0, depth=-2.4)
    stem_m = mat("leaf_dark", rough=0.6)
    stem = [(0.4, -0.3, -1.2), (0.35, -0.3, 0.0), (0.3, -0.3, 1.3), (0.45, -0.3, 2.0)]
    tube(stem, 0.09, stem_m, name="Stem")
    for d, l in (((-1.0, 0.0, -0.45), 0.55), ((0.9, 0.0, -0.5), 0.5), ((0.1, 0, -1), 0.5)):
        tube([V(stem[0]), V(stem[0]) + V(d) * l, V(stem[0]) + V(d) * l * 1.6 + V((0, 0, -0.2))], 0.035,
             mat("#E8D5B0", rough=0.7), name="Root")
    leaf((0.45, -0.3, 2.0), (0.55, -0.15, 0.4), 2.7, 1.35, mat("leaf", rough=0.5), up=(0, -1, 0.2), droop=0.1, cup=0.15)
    leaf((0.32, -0.3, 1.1), (-0.8, -0.1, 0.35), 1.3, 0.6, mat("leaf", rough=0.5), up=(0, -1, 0.2), droop=0.15)
    sun_disc((-4.25, 1.0, 3.75), 0.55)
    arrow([(-3.55, 0.2, 3.5), (-1.6, -0.3, 3.2), (0.65, -0.6, 2.9)], 0.07, glow("#FFC83D"), smooth=False, name="Light")
    for p, rt in (((-3.4, -0.5, 1.8), 0.2), ((-2.6, -0.5, 2.35), 1.1), ((-3.0, -0.5, 1.15), 2.0)):
        K.co2(p, 0.15, rot=rt)
    arrow([(-2.0, -0.5, 1.75), (-1.0, -0.5, 2.05), (0.15, -0.5, 2.35)], 0.06, mat("#8C95A3", rough=0.5), name="CO2In")
    for p, rt in (((3.95, -0.5, 3.0), 0.3), ((4.6, -0.5, 2.45), 1.2), ((4.1, -0.5, 1.95), 2.2)):
        K.o2(p, 0.16, rot=rt)
    arrow([(2.6, -0.55, 2.55), (3.05, -0.55, 2.6), (3.5, -0.55, 2.5)], 0.06, mat("#5FD0E6", rough=0.5), name="O2Out")
    arrow([(0.62, -0.42, -0.9), (0.6, -0.42, 0.2), (0.55, -0.42, 1.3)], 0.06, mat("blue", rough=0.5), name="WaterUp")
    drops([(0.95, -0.5, -0.95), (1.2, -0.5, -0.7), (0.0, -0.5, -0.85)], 0.07, color="blue")
    sug = mat("#FFFFFF", rough=0.5, emit=0.1)
    for p, rz in (((1.45, -0.75, 2.8), 0.3), ((1.85, -0.75, 2.95), -0.2), ((1.65, -0.75, 3.2), 0.6)):
        box(p, (0.24, 0.24, 0.24), sug, rot=(0.3, 0.2, rz), bevel=0.03)
    anchor("sun", (-4.25, 1.0, 3.75))
    anchor("leaf", (1.2, -0.7, 2.2))
    anchor("co2", (-3.0, -0.5, 1.75))
    anchor("water", (0.6, -0.5, -0.3))
    anchor("oxygen", (4.2, -0.5, 2.5))
    anchor("sugar", (1.7, -0.9, 3.0))


@picture
def classification():
    """Sorting living things into groups by what they share: one branch for animals with legs, one for
    animals with wings, one for plants. The branching tree shows how the groups split."""
    camera((0, -12.0, 4.5), (0, 0, 1.75), lens=40)
    lights(elev=55, azim=-30)
    backdrop("#E3F4FF", "#FFF9EE")
    wood = mat("#B98A5E", rough=0.7)
    root = V((0, 0.4, -0.35))
    node = V((0, 0.4, 1.0))
    tube([root, node], 0.16, wood, smooth=False, name="Trunk")
    sphere(node, 0.24, mat("#F2994A", rough=0.5), name="Node")
    tops = {"legs": V((-3.75, 0.4, 2.2)), "wings": V((0, 0.4, 2.45)), "plants": V((3.75, 0.4, 2.2))}
    for k, T in tops.items():
        mid = node + (T - node) * 0.5 + V((0, 0, 0.35))
        tube([node, mid, T - V((0, 0, 0.12))], 0.11, wood, name="Branch_" + k)
    cols = {"legs": ("#FFE3B8", "#F2B66D"), "wings": ("#D8ECFF", "#86B8F0"), "plants": ("#DDF5CF", "#8ED07A")}
    for k, T in tops.items():
        tile(T, 1.45, top=cols[k][0], side=cols[k][1], h=0.3)
    L, W_, P = tops["legs"], tops["wings"], tops["plants"]
    p, a1 = critter("#FFB45C", legs=4, ears="round", ear_color="#F59E4C", belly="#FFF1D6", tail=True,
                    body=(0.5, 0.34, 0.34), head=0.3)
    g1 = group(p, L + V((-0.55, -0.2, 0.06)), rot_z=math.radians(215), scale=0.95)
    p, a2 = critter("#8F7CF0", legs=6, antennae=True, body=(0.5, 0.3, 0.26), head=0.26, leg_len=0.2, spots="#FFD93D")
    group(p, L + V((0.65, 0.15, 0.06)), rot_z=math.radians(200), scale=0.85)
    p, b1 = critter("#5FC7F0", legs=2, wings="bird", wing_color="#3FA0D8", body=(0.42, 0.32, 0.36), head=0.28,
                    leg_len=0.24, snout=False, tail=True)
    g2 = group(p, W_ + V((-0.5, -0.15, 0.06)), rot_z=math.radians(210), scale=0.95)
    p, b2 = critter("#FF8FB1", legs=6, wings="bug", wing_color="#FFFFFF", antennae=True, body=(0.38, 0.24, 0.22),
                    head=0.22, leg_len=0.16)
    group(p, W_ + V((0.7, 0.2, 0.75)), rot_z=math.radians(200), scale=0.85)
    plant(P + V((-0.6, -0.15, 0.06)), 1.35, leaves=4, flower="pink", seed=3, leaf_len=0.6)
    tree(P + V((0.55, 0.35, 0.06)), 1.4, seed=5)
    anchor("group_legs", world_point(g1, a1["body"]))
    anchor("group_wings", world_point(g2, b1["wing"]))
    anchor("group_plants", P + V((-0.55, -0.4, 0.8)))
    anchor("tree", node + V((0, -0.3, -0.45)))


@picture
def volcanoes():
    """A volcano cut open: hot melted rock (magma) waits in a chamber under the ground, pushes up the
    vent and pours out as lava; ash and gas puff out of the top. The ground is made of layers (crust)."""
    H, R0 = 3.0, 3.7

    def f(x, y):
        r = math.hypot(x, y)
        h = H * max(0.0, 1 - r / R0) ** 1.15
        if r < 0.55:
            h -= 0.45 * (1 - r / 0.55) ** 2
        return h + 0.04 * math.sin(1.3 * x + 0.8 * y)
    camera((0.5, -14.0, 6.2), (0.3, 0, 0.55), lens=40)
    lights(elev=50, azim=-35)
    backdrop("#FFE7C9", "#FFF7EC")
    skin = ramp_mat([(0.0, "#7DBA5A"), (0.5, "#93A85A"), (1.1, "#8C6A52"), (3.0, "#6E5040")])
    slab(-8.5, 8.5, 0.0, 4.5, f, -3.6, skin, nx=170, ny=45, name="Ground")
    # the cut face, drawn as layers just in front of it
    bands = [(0.0, -0.75, "#C69C6D"), (-0.75, -1.6, "#A97A55"), (-1.6, -2.5, "#8A5F45"), (-2.5, -3.6, "#6B4A3A")]
    for z1, z0, c in bands:
        box((0, -0.012, (z0 + z1) / 2), (17.0, 0.02, z1 - z0), mat(c, rough=0.9), name="Layer")
    cone = [V((x, -0.02, f(x, 0.0) - 0.02)) for x in np.linspace(-R0, R0, 61)]
    faces = [(i, i + 1, len(cone) + i + 1, len(cone) + i) for i in range(len(cone) - 1)]
    base = [V((x, -0.02, 0.0)) for x in np.linspace(-R0, R0, 61)]
    K.mesh_from(base + cone, faces, mat("#B48A66", rough=0.9), "ConeCut", smooth=False)
    hot = glow("#FF5A1F")
    sphere((0, -0.04, -2.05), 1.0, hot, scale=(1.7, 0.02, 0.55), name="MagmaChamber")
    inner = sphere((0, -0.05, -2.05), 1.0, glow("#FFB21F"), scale=(1.0, 0.02, 0.28), name="MagmaCore")
    no_line(inner)
    vent = [V((-0.22, -0.035, -1.6)), V((0.22, -0.035, -1.6)), V((0.17, -0.035, f(0.1, 0) - 0.2)),
            V((-0.17, -0.035, f(-0.1, 0) - 0.2))]
    K.mesh_from(vent, [(0, 1, 2, 3)], hot, "Vent", smooth=False)
    up = mat("#FFD23F", rough=0.5, emit=1.0)
    arrow([(0, -0.08, -1.3), (0, -0.08, 0.3), (0, -0.08, 1.8)], 0.06, up, name="Rise")
    lava = glow("#FF6A1F")
    flow = [(0.45, 0.35), (1.0, 0.3), (1.6, 0.45), (2.3, 0.35), (3.0, 0.5), (3.7, 0.4), (4.5, 0.55)]
    ribbon(flow, 0.75, lava, surface=f, lift=0.04)
    halo((0, 0.2, H - 0.1), 1.3, "#FF8A3D", opacity=0.5)
    ash = mat("#8A8F99", rough=0.9)
    for p, s in (((0.15, 0.4, 3.2), 0.5), ((-0.65, 0.6, 3.55), 0.58), ((0.6, 0.6, 3.7), 0.6), ((-0.1, 0.7, 4.0), 0.52)):
        cloud(p, s, m=ash, seed=int(p[2] * 10))
    rr = K.ST.rnd
    for i in range(6):
        a = rr.uniform(0.3, 2.8)
        sphere((math.cos(a) * rr.uniform(0.8, 1.6), 0.3, 3.0 + math.sin(a) * rr.uniform(0.2, 0.8)), 0.08, glow("#FF7A1A"))
    for x, h in ((-6.0, 1.0), (-5.0, 0.8), (5.9, 0.9), (6.8, 1.1)):
        tree((x, 1.6, f(x, 1.6)), h, seed=int(x * 7))
    anchor("magma", (0.95, -0.05, -2.05))
    anchor("vent", (0, -0.05, 2.5))   # the crater (v4.8: it was at the foot of the conduit)
    anchor("lava", (2.3, 0.35, f(2.3, 0.35) + 0.05))
    anchor("ash", (-0.65, 0.4, 3.55))
    anchor("crust", (-5.4, -0.05, -1.15))


@picture
def star_life():
    """Stars come in many sizes and colours: a small cool red dwarf, a middle-sized yellow star like
    our sun, a huge red giant, and a tiny spinning pulsar that sweeps out beams of light."""
    camera((0, -15, 0.6), (0, 0, 0.0), lens=40)
    space(stars=0.16, strength=0.2)
    rd = V((-5.0, 0, -0.4))
    star_ball(rd, 0.42, color="#FF6B4A", halo_r=2.4, opacity=0.55)
    sl = V((-3.1, 0, -0.1))
    star_ball(sl, 0.78, color="#FFD23F", halo_r=2.2, opacity=0.55)
    gi = V((1.25, 0.4, 0.0))
    star_ball(gi, 2.55, color="#FF9A4A", halo_r=1.45, opacity=0.55)
    pu = V((5.1, 0, 0.1))
    s = sphere(pu, 0.2, glow("#DDF3FF", 1.0), name="Pulsar")
    s.visible_shadow = False
    halo(pu, 0.75, "#9FD8FF", opacity=0.7)
    beam = mat("#9FD8FF", rough=0.5, emit=1.0, alpha=0.55)
    ax = V((math.sin(0.45), 0, math.cos(0.45)))
    for sgn in (1, -1):
        c = cyl(pu + ax * sgn * 0.95, 0.0, 1.5, beam, r2=0.26, verts=32)
        c.rotation_euler = V((0, 0, 1)).rotation_difference(ax * sgn).to_euler()
        c.visible_shadow = False
        see_through(c)
    spin = mat("#9FD8FF", rough=0.5, emit=0.8)
    arrow(arc_pts(pu, 0.55, 200, 480, n=40, plane="XY"), 0.03, spin, name="Spin")
    anchor("red_dwarf", rd)
    anchor("sun_like", sl)
    anchor("giant", gi + V((0.3, -2.5, -0.6)))
    anchor("pulsar", pu)


@picture
def planet_sky():
    """Evening on a hilly world: the sunlight comes from the setting sun on the right. The same moon
    looks different by where it is: full when it is opposite the sun, half at the side, new (dark)
    when it is close to the sun."""
    camera((0, -14, 1.6), (0, 0, 2.4), lens=40)
    backdrop("#283A82", "#FFB27A", ambient="#FFD9B8", strength=0.5, stars=0.08, mid=(0.45, "#8E6FB8"),
             glow=((0.92, 0.3), 0.32, "#FFE7A3", 0.85))
    sun_lamp(12, 75, 1.6, soft=6, color="#FFD8A8", name="Key")
    sun_lamp(50, -40, 0.5, soft=20, shadow=False, name="Fill")
    hill = lambda x, y: 0.6 * math.sin(0.45 * x + 0.3) + 0.35 * math.sin(1.1 * x + 1.7) + 0.5  # noqa: E731
    slab(-12, 12, 1.0, 1.6, lambda x, y: hill(x, y), -2.0, mat("#5A4A8A", rough=0.9), nx=120, ny=2, name="FarHills")
    near = lambda x, y: 0.25 * math.sin(0.7 * x - 0.4) - 0.2  # noqa: E731
    slab(-12, 12, -1.6, 0.6, lambda x, y: near(x, y), -3.0, mat("#3E6B5A", rough=0.9), nx=120, ny=4, name="Hills")
    sun_disc((5.6, 1.4, 0.6), 0.75, color="#FFC86B", rays=0, glow_r=2.4)
    moons = ((-4.3, 4.3, (0, -1, 0.05)), (-0.6, 4.75, (1.0, -0.15, 0.1)), (3.0, 4.2, (0.5, 1.0, 0.1)))
    keys = ("moon_full", "moon_half", "moon_new")
    for (x, z, ld), k in zip(moons, keys):
        M = V((x, 0.0, z))
        sphere(M, 0.62, K.phase_mat(ld, lit="#FFF4CF", dark="#3A3F70", soft=0.06), seg=48, rings=24, name="Moon")
        if k == "moon_full":
            halo(M, 1.35, "#FFF4CF", opacity=0.3)
        anchor(k, M + V((0, -0.62, 0)))
    ray = glow("#FFD27A")
    arrow([(4.6, 0.3, 1.4), (2.0, 0.3, 2.05), (-0.9, 0.3, 2.6)], 0.06, ray, smooth=True, name="Sunlight")
    for x in (-5.5, -3.0, 1.5, 4.0):
        tree((x, -0.6, near(x, -0.6)), 0.85, crown="#2F6B4F", seed=int(x * 10), kind="pine")
    anchor("sunlight", (1.4, 0.3, 2.15))


def field_line(center, L, phi, rad, n=60):
    """A loop of the planet's magnetic field: r = L sin^2(theta), from pole to pole (planet radii)."""
    t0 = math.asin(math.sqrt(1.0 / L))
    pts = []
    for t in np.linspace(t0, math.pi - t0, n):
        r = L * math.sin(t) ** 2 * rad
        pts.append(V(center) + V((r * math.sin(t) * math.cos(phi), r * math.sin(t) * math.sin(phi), r * math.cos(t))))
    return pts


@picture
def magnetism():
    """A planet is a giant magnet: invisible field lines loop from pole to pole. Where they dive in at
    the poles, glowing auroras appear, and a compass needle turns to point along them."""
    camera((0, -14, 1.4), (0.4, 0, 0.2), lens=40)
    space(stars=0.12, strength=0.3)
    lights(elev=35, azim=-40, key=2.2, fill=0.6)
    P, r = V((-1.4, 0.6, 0.35)), 1.55
    sphere(P, r, K.patch_mat("#4F9BE0", "#7CC46A", scale=1.6, cut=0.52, seed=6.0), seg=72, rings=36, name="Planet")
    fm = glow("#39B8F2", 1.2)
    for L in (1.8, 2.5, 3.3):
        for phi in (0.0, math.pi):
            o = tube(field_line(P, L, phi, r), 0.04, fm, smooth=True, name="Field")
            o.visible_shadow = False
            no_line(o)
    aur = glow("#5CFFB0", 1.0)
    for sgn in (1, -1):
        th = math.radians(22)
        c = P + V((0, 0, sgn * r * math.cos(th) * 1.02))
        t = torus(c, r * math.sin(th) * 1.05, 0.08, aur)
        t.visible_shadow = False
        halo(c + V((0, -0.3, 0)), 1.1, "#5CFFB0", opacity=0.6)
    top = P + V((0, 0, r))
    capsule(top, top + V((0, 0, 0.75)), 0.03, mat("#E6E9F2"))
    flag = K.mesh_from([top + V((0, 0, 0.75)), top + V((0.45, 0, 0.62)), top + V((0, 0, 0.48))], [(0, 1, 2)],
                       mat("red", rough=0.5), "Flag", smooth=False)
    flag.data.polygons[0].use_smooth = False
    # a big compass in front: the red end points along the field, toward the pole
    C = V((3.9, -1.6, -1.15))
    tilt = (math.radians(62), 0, 0)
    case = cyl(C, 1.0, 0.22, mat("#F2B33D", rough=0.35, metal=0.4), rot=tilt, verts=64)
    face = cyl(C + V((0, -0.11 * math.sin(tilt[0]), 0.11 * math.cos(tilt[0]))), 0.86, 0.02, mat("white", rough=0.4),
               rot=tilt, verts=64)
    nrm = V((0, -math.sin(tilt[0]), math.cos(tilt[0])))
    up_in_face = V((0, math.cos(tilt[0]), math.sin(tilt[0])))
    right = V((1, 0, 0))
    d = (up_in_face * 0.85 + right * -0.53).normalized()
    hub = C + nrm * 0.16
    side = nrm.cross(d).normalized()
    redm, whm = mat("red", rough=0.4), mat("#E6E9F2", rough=0.4)
    K.mesh_from([hub + side * 0.13, hub + d * 0.72, hub - side * 0.13], [(0, 1, 2)], redm, "NeedleN", smooth=False)
    K.mesh_from([hub - side * 0.13, hub - d * 0.72, hub + side * 0.13], [(0, 1, 2)], whm, "NeedleS", smooth=False)
    sphere(hub + nrm * 0.02, 0.07, mat("dark"))
    anchor("compass", C + nrm * 0.1 + d * -0.45)
    anchor("field_lines", P + V((2.15 * r, -0.5, 0.25)))
    anchor("aurora", P + V((-r * math.sin(math.radians(22)) * 1.05, -0.4, r * 0.95)))
    anchor("pole", top + V((0.25, 0, 0.62)))


@picture
def sound():
    """Sound is a shaking that travels: the drum skin shakes the air, waves spread out and reach the
    animal's ear. In the jar the air has been pumped out, so the bell rings but makes no sound."""
    camera((0, -11.5, 3.4), (0.2, 0, 1.25), lens=40)
    lights(elev=55, azim=-30)
    backdrop("#EAF2FF", "#FFF9EE")
    box((0, 1.0, -1.5), (14, 5, 3.0), mat("#E9DCC6", rough=0.6), bevel=0.05)
    # the drum
    D = V((-4.0, 0.1, 0))
    cyl(D + V((0, 0, 0.55)), 0.85, 1.1, stripes_mat(["#E85D5D", "#FFFFFF"], axis="Z", scale=2.2), verts=64)
    cyl(D + V((0, 0, 1.12)), 0.88, 0.06, mat("#FFF4E0", rough=0.5), verts=64)
    torus(D + V((0, 0, 1.13)), 0.88, 0.05, mat("#F2B33D", rough=0.4))
    torus(D + V((0, 0, 0.02)), 0.88, 0.05, mat("#F2B33D", rough=0.4))
    capsule(D + V((0.4, -0.3, 1.25)), D + V((1.1, -0.6, 1.95)), 0.05, mat("wood", rough=0.6))
    sphere(D + V((0.4, -0.3, 1.25)), 0.1, mat("#FFF4E0"))
    for k in range(3):
        a = 0.4 + k * 0.9
        tube(arc_pts(D + V((0, 0, 1.2)), 0.35 + 0.2 * k, 20, 160, n=20, plane="XZ"), 0.025, mat("#FF8A3D", rough=0.5),
             smooth=False, name="Shake")
    # the waves going right
    wm = mat("#4F8DF7", rough=0.5, emit=0.4)
    for k in range(4):
        rad = 1.2 + 0.62 * k
        pts = [V((D.x + math.cos(math.radians(t)) * rad, -0.2, D.z + 1.15 + math.sin(math.radians(t)) * rad))
               for t in np.linspace(-38, 38, 24)]
        o = tube(pts, 0.05, wm, smooth=False, name="Wave%d" % k)
        o.visible_shadow = False
    # the listener with big ears, facing the drum
    p, li = critter("#FFC26B", legs=4, ears="big", ear_color="#FFD9A0", belly="#FFF1D6", body=(0.5, 0.38, 0.4),
                    head=0.38, tail=True)
    g = group(p, (0.65, 0.1, 0.05), rot_z=math.radians(170), scale=1.25)
    # the bell in a jar with no air
    J = V((3.7, 0.4, 0))
    cyl(J + V((0, 0, 0.08)), 1.15, 0.16, mat("#8C95A3", rough=0.4, metal=0.3), verts=64)
    dome = cyl(J + V((0, 0, 1.05)), 0.95, 1.8, mat("#EAF7FF", rough=0.05, spec=0.6, alpha=0.2), verts=64)
    see_through(dome)
    top = sphere(J + V((0, 0, 1.95)), 0.95, mat("#EAF7FF", rough=0.05, spec=0.6, alpha=0.2), scale=(1, 1, 0.45))
    see_through(top)
    capsule(J + V((0, 0, 2.35)), J + V((0, 0, 1.75)), 0.03, mat("dark"))
    bell = cyl(J + V((0, 0, 1.4)), 0.2, 0.55, mat("#F2C94C", rough=0.3, metal=0.6), r2=0.42, verts=48)
    sphere(J + V((0, 0, 1.6)), 0.21, mat("#F2C94C", rough=0.3, metal=0.6))
    sphere(J + V((0.05, 0, 1.05)), 0.08, mat("dark"))
    tube([J + V((1.1, 0, 0.1)), J + V((1.35, 0.5, 0.12)), J + V((1.3, 1.1, 0.3))], 0.06, mat("#4A5568", rough=0.5),
         name="PumpHose")
    box(J + V((1.3, 1.3, 0.4)), (0.6, 0.5, 0.75), mat("#5B8DEF", rough=0.45), bevel=0.06)
    anchor("source", D + V((0.0, -0.9, 0.6)))
    anchor("waves", D + V((2.45, -0.2, 1.15)))
    anchor("ear", world_point(g, li["head"]) + V((0, 0, 0.45)))
    anchor("no_air", J + V((0, -0.95, 1.25)))


@picture
def weather():
    """Why the wind blows and rain falls: the sun warms the land more than the sea; warm air rises
    over the land (red arrow), cool air from the sea moves in to take its place (the wind), and the
    rising air cools into a cloud that rains."""
    camera((0, -14, 3.8), (0.2, 0, 1.7), lens=40)
    lights(elev=55, azim=-30)
    backdrop("#BFE6FF", "#FFF8EC")

    def land(x, y):
        return -0.25 + 0.55 * sstep(-0.6, 0.6, x) + 0.35 * gauss(x, y, 5.6, 1.6, 1.6, 1.5) + 0.04 * math.sin(1.4 * x + y)
    X0, X1, Y0, Y1 = -8.5, 8.5, -1.5, 3.2
    lm = ramp_mat([(-0.3, "sand"), (0.12, "sand"), (0.25, "grass"), (1.5, "grass")])
    slab(X0, X1, Y0, Y1, land, lambda x, y: land(x, y) - 0.16, lm, nx=140, ny=20, name="Land")
    slab(X0, X1, Y0, Y1, lambda x, y: land(x, y) - 0.16, -2.6, mat("soil", rough=0.9), nx=70, ny=4, name="Soil",
         smooth_top=False)
    sea = ramp_mat([(-2.4, "water_deep"), (0.0, "water")], rough=0.3, spec=0.45)
    slab(X0, -0.3, Y0 - 0.003, Y1, lambda x, y: 0.02 * math.sin(2.3 * x + 1.4 * y), lambda x, y: land(x, y) - 0.05, sea,
         nx=90, ny=16, name="Sea")
    for x, y, h in ((2.0, 1.8, 1.0), (3.1, 2.4, 1.2), (6.6, 1.2, 1.1), (7.3, 2.4, 0.9)):
        tree((x, y, land(x, y) - 0.04), h, seed=int(x * 10))
    sun_disc((6.0, 2.2, 4.3), 0.55)
    warm, cool, wind = mat("#FF7A45", rough=0.5), mat("#5B8DEF", rough=0.5), mat("#38C8E8", rough=0.5)
    arrow([(2.2, -0.4, 0.95), (2.35, -0.4, 2.0), (2.25, -0.4, 3.05)], 0.09, warm, name="Rise")
    arrow([(1.6, -0.4, 3.75), (-0.6, -0.4, 4.05), (-2.9, -0.4, 3.7)], 0.08, mat("#B7C3D6", rough=0.5), name="Aloft")
    arrow([(-3.55, -0.4, 3.15), (-3.65, -0.4, 2.1), (-3.5, -0.4, 1.0)], 0.09, cool, name="Sink")
    arrow([(-2.9, -0.4, 0.45), (-0.9, -0.4, 0.55), (1.3, -0.4, 0.8)], 0.1, wind, name="Wind")
    cloud((3.7, 0.6, 3.75), 1.0, color="cloud_rain", seed=3)
    pts = []
    for row, z in enumerate((3.05, 2.5, 1.95)):
        for k in range(5):
            x = 3.0 + k * 0.38 + (0.19 if row % 2 else 0.0)
            pts.append((x, 0.4, z))
    drops(pts, 0.07, color="blue")
    anchor("sun", (6.0, 2.2, 4.3))
    anchor("cloud", (3.6, 0.2, 4.0))
    anchor("rain", (3.75, 0.4, 2.5))
    anchor("wind", (-0.9, -0.4, 0.55))


@picture
def electricity():
    """A storm cloud builds up electric charge (the blue dots); when there is too much, it jumps to
    the ground as a giant spark: lightning. It strikes the tall Aether crystal, which holds charge
    too (the orange dots)."""
    camera((0, -12, 2.8), (0.2, 0, 1.9), lens=40)
    backdrop("#22264F", "#6A6FA8", ambient="#B8C0F0", strength=0.45, stars=0.0)
    lights(elev=55, azim=-30, key=1.4, fill=0.6)
    f = lambda x, y: 0.05 * math.sin(0.9 * x + 0.6 * y)  # noqa: E731
    slab(-9, 9, -2.2, 4.0, f, -3.0, mat("#5E5A8E", rough=0.9), nx=70, ny=10, name="Ground")
    rr = K.ST.rnd
    for i in range(6):
        x = rr.uniform(-6.5, 6.5)
        K.blob((x, rr.uniform(0.8, 3.4), 0.0), rr.uniform(0.2, 0.4), mat("#77729F", rough=0.9), seed=i, amount=0.3,
               scale=(1.2, 1, 0.7))
    cm = mat("#59607F", rough=0.9)
    cloud((-1.3, 0.8, 4.0), 1.55, m=cm, seed=8, puffs=7)
    cloud((2.6, 1.6, 4.4), 1.05, m=cm, seed=9)
    neg = glow("#7FC8FF", 1.0)
    dots = []
    for i in range(9):
        dots.append(sphere((-2.6 + 0.33 * i + rr.uniform(-0.08, 0.08), -0.25, 3.62 + rr.uniform(-0.12, 0.1)), 0.08, neg,
                           seg=12, rings=6))
    no_line(join(dots, "Charge"))
    C = V((1.65, 0.3, 0.0))
    cr = crystals(C, "#7FE3FF", n=6, h=2.1, r=0.3, seed=4, spread=0.45, tilt=0.3, emit=0.35)
    pos = glow("#FFB347", 1.0)
    pd = [sphere(C + V((math.cos(a) * 0.25, -0.35, 2.15 + 0.12 * math.sin(3 * a))), 0.075, pos, seg=12, rings=6)
          for a in np.linspace(0.3, 2.8, 4)]
    no_line(join(pd, "PlusCharge"))
    halo(C + V((0, 0, 1.5)), 1.5, "#7FE3FF", opacity=0.4)
    top = V((-0.9, 0.1, 3.4))
    tip = C + V((0, 0, 2.62))
    bolt = zigzag(top, tip, 7, 0.28, seed=3, side=(1, 0, 0.2))
    b = tube(bolt, 0.075, glow("#FFF27A", 1.4), smooth=False, name="Bolt")
    b.visible_shadow = False
    halo((top + tip) * 0.5, 1.6, "#FFF6B0", opacity=0.45)
    for k, d in enumerate((V((-0.7, 0, 0.5)), V((0.6, 0, 0.7)), V((0.75, 0, -0.1)))):
        s = tip + V((0, -0.2, 0.05))
        o = tube([s, s + d * 0.55], 0.03, glow("#FFF27A", 1.2), smooth=False, name="Spark")
        o.visible_shadow = False
    anchor("charge", (-1.3, -0.25, 3.55))
    anchor("spark", bolt[len(bolt) // 2])
    anchor("crystal", C + V((0.1, -0.5, 1.0)))


def rocket_model():
    body = mat("#F4F6FA", rough=0.4, spec=0.4)
    red = mat("#EB5757", rough=0.45)
    parts = [cyl((0, 0, 1.3), 0.45, 2.0, body, verts=48)]
    parts.append(cyl((0, 0, 2.75), 0.45, 0.9, red, r2=0.0, verts=48))
    parts.append(cyl((0, 0, 0.22), 0.34, 0.3, mat("#8C95A3", rough=0.3, metal=0.5), r2=0.45, verts=32))
    for a in (0, 120, 240):
        t = math.radians(a)
        fin = box((math.cos(t) * 0.55, math.sin(t) * 0.55, 0.55), (0.42, 0.06, 0.7), red, rot=(0, 0, t))
        parts.append(fin)
    win = cyl((0, -0.44, 1.75), 0.18, 0.06, mat("#7FD3FF", rough=0.1, spec=0.8, coat=0.5), rot=(math.pi / 2, 0, 0))
    ring = torus((0, -0.47, 1.75), 0.18, 0.035, mat("#8C95A3", rough=0.3, metal=0.5), rot=(math.pi / 2, 0, 0))
    parts += [win, ring]
    return parts


@picture
def rocket():
    """A rocket pushes hot gas down hard (the exhaust), and the gas pushes the rocket up: the thrust.
    It lifts off when the push up is bigger than gravity pulling it down."""
    camera((0, -11.5, 2.4), (0, 0, 2.35), lens=40)
    lights(elev=50, azim=-35)
    backdrop("#8CCFFF", "#EAF7FF")
    f = lambda x, y: 0.0  # noqa: E731
    slab(-9, 9, -2.0, 4.0, f, -2.5, mat("#C9C2B5", rough=0.9), nx=10, ny=4, name="Ground")
    cyl((0, 0.2, 0.15), 1.5, 0.3, mat("#8C95A3", rough=0.5), verts=64)
    group(rocket_model(), (0, 0.2, 1.95), name="Rocket")
    flame = [cyl((0, 0.2, 1.35), 0.42, 1.5, glow("#FF7A1A"), r2=0.0, rot=(math.pi, 0, 0), verts=32),
             cyl((0, 0.15, 1.5), 0.28, 1.0, glow("#FFD23F"), r2=0.0, rot=(math.pi, 0, 0), verts=32)]
    for fl in flame:
        fl.visible_shadow = False
    halo((0, 0.0, 1.0), 1.2, "#FFB21F", opacity=0.55)
    sm = mat("#F2F2F2", rough=0.9)
    for x, s in ((-1.7, 0.55), (-0.9, 0.5), (0.95, 0.55), (1.8, 0.6), (-2.6, 0.4), (2.7, 0.45)):
        cloud((x, -0.2, 0.25), s, m=sm, seed=int(x * 10) + 50)
    arrow([(-1.35, -0.6, 2.5), (-1.35, -0.6, 4.9)], 0.14, mat("#3CC46A", rough=0.5), smooth=False, name="Thrust")
    arrow([(1.35, -0.6, 3.5), (1.35, -0.6, 2.5)], 0.11, mat("#EB5757", rough=0.5), smooth=False, name="Gravity")
    anchor("thrust", (-1.35, -0.6, 3.9))
    anchor("gravity_pull", (1.35, -0.6, 2.75))
    anchor("exhaust", (0.0, -0.4, 0.95))


def jellyfish(loc, color, glow_color, s=1.0):
    x, y, z = loc
    bell = cap((x, y, z), 0.75 * s, mat(color, rough=0.3, spec=0.4, emit=0.6, alpha=0.85), -0.05)
    bell.scale = (1, 1, 0.85)
    see_through(bell)
    rim = torus((x, y, z - 0.02 * s), 0.72 * s, 0.05 * s, glow(glow_color, 1.0))
    parts = [bell, rim]
    for k in range(6):
        a = 2 * math.pi * k / 6 + 0.3
        p0 = V((x + math.cos(a) * 0.45 * s, y + math.sin(a) * 0.45 * s, z - 0.05 * s))
        t = tube(wavy(p0, p0 + V((0.05, 0, -1.5 * s)), 0.08 * s, 2.0, side=(1, 0, 0)), 0.03 * s,
                 glow(glow_color, 0.8), smooth=False, name="Tentacle")
        parts.append(no_line(t))
    return parts


@picture
def bioluminescence():
    """Deep in the dark sea, some animals make their own light: the little anglerfish glows from the
    lure on its head (and spots on its side) to draw food close, and the jellyfish shines all over."""
    camera((0, -12, 0.8), (0.3, 0, 0.7), lens=40)
    backdrop("#1B2E72", "#070E30", ambient="#4A5FB0", strength=0.4, stars=0.0)
    lights(elev=60, azim=-30, key=0.7, fill=0.35, key_color="#BFD4FF")
    f = lambda x, y: -2.55 + 0.15 * math.sin(0.8 * x + 0.5 * y)  # noqa: E731
    slab(-9, 9, -1.5, 4.0, f, -4.5, mat("#2E3566", rough=0.95), nx=60, ny=8, name="Floor")
    rr = K.ST.rnd
    for i in range(5):
        x = rr.uniform(-6, 6)
        K.blob((x, rr.uniform(0.5, 3.0), f(x, 1.0)), rr.uniform(0.25, 0.5), mat("#3D4580", rough=0.9), seed=i,
               amount=0.3, scale=(1.3, 1, 0.7))
    p, fi = fish("#5E6FD8", fin_color="#4655B8", gills=False, length=0.8, height=0.5, lure="#7FFFE0",
                 glow_spots="#7FFFE0")
    g = group(p, (-1.6, 0, 0.3), rot_z=0, scale=1.9)
    lure = world_point(g, (0.8 * 1.25, 0, 0.5 * 1.35))
    halo(lure, 1.6, "#7FFFE0", opacity=0.4)
    p, si = fish("#FFB15E", fin_color="#FF8A4A", gills=False, length=0.45, height=0.24)
    group(p, (1.55, -0.2, 1.55), rot_z=math.radians(180), scale=1.1)
    J = V((3.7, 0.6, 1.9))
    jellyfish(J, "#FF9BE0", "#FFB8F0", s=1.0)
    halo(J + V((0, -0.3, -0.3)), 1.9, "#FF9BE0", opacity=0.35)
    dots = []
    for i in range(30):
        dots.append(sphere((rr.uniform(-6.5, 6.5), rr.uniform(-0.5, 3.0), rr.uniform(-2.0, 3.5)), rr.uniform(0.03, 0.06),
                           glow("#7FFFE0", 0.9), seg=8, rings=4))
    no_line(join(dots, "Plankton"))
    anchor("glow_organ", lure)
    anchor("light", J + V((0, -0.6, 0.15)))
    anchor("deep_sea", (-4.8, 1.0, 3.0))


@picture
def ocean_life():
    """Life in a column of sea water, from the bright top to the dark bottom: fish breathe the water
    through gills, water pushes floating things up (buoyancy), the deeper you go the harder the water
    squeezes from every side (pressure), and far down some animals glow."""
    camera((0, -12.5, 0.7), (0, 0, 0.6), lens=40)
    backdrop("#C8EEFF", "#071A52", ambient="#9FC8F0", strength=0.55, stars=0.0, mid=(0.84, "#4FB3EE"))
    lights(elev=70, azim=-20, key=1.6, fill=0.55, key_color="#E8F6FF")
    surf = [V((x, 0.6, 3.25 + 0.08 * math.sin(2.2 * x))) for x in np.linspace(-8, 8, 120)]
    s = tube(surf, 0.045, mat("white", rough=0.4), smooth=False, name="Surface")
    no_line(s)
    for k, x in enumerate((-4.5, -1.0, 2.5)):
        beam = cyl((x, 1.5, 1.3), 0.0, 4.2, mat("#FFFFFF", rough=0.5, emit=0.0, alpha=0.1), r2=0.7, verts=32,
                   rot=(math.pi, 0.15, 0))
        beam.visible_shadow = False
        no_line(see_through(beam))
    f = lambda x, y: -2.6 + 0.12 * math.sin(0.9 * x + 0.5 * y)  # noqa: E731
    slab(-9, 9, -1.0, 4.0, f, -4.5, mat("#3A3F6E", rough=0.95), nx=60, ny=8, name="Floor")
    p, fi = fish("#FF9F43", fin_color="#FF6B6B", gills=True, length=0.75, height=0.4)
    g = group(p, (-3.0, 0, 2.05), rot_z=0, scale=1.6)
    # a round floater with the push of the water under it
    fl = sphere((1.0, 0.2, 1.75), 0.5, mat("#FFD23F", rough=0.4), name="Floater")
    for sgn in (-1, 1):
        sphere((1.0 + sgn * 0.18, -0.25, 1.9), 0.09, mat("white"))
        sphere((1.0 + sgn * 0.18, -0.32, 1.9), 0.045, mat("dark"))
    arrow([(1.0, -0.2, 0.55), (1.0, -0.2, 1.15)], 0.08, mat("#3CC46A", rough=0.5, emit=0.3), smooth=False, name="Buoy")
    # deep down: a little ball squeezed from every side
    B = V((-0.6, 0.0, -1.35))
    sphere(B, 0.42, mat("#E85D5D", rough=0.4), name="Squeezed")
    pm = mat("#FFFFFF", rough=0.5, emit=0.5)
    for a in range(0, 360, 45):
        t = math.radians(a)
        d = V((math.cos(t), 0, math.sin(t)))
        arrow([B + d * 1.15 + V((0, -0.3, 0)), B + d * 0.55 + V((0, -0.3, 0))], 0.045, pm, smooth=False, name="Press")
    J = V((3.6, 0.3, -1.4))
    jellyfish(J, "#3F8CFF", "#9AD2FF", s=0.75)   # (blue: the light that gets farthest through water)
    halo(J + V((0, -0.3, -0.2)), 1.4, "#4FA0FF", opacity=0.55)
    anchor("gills", world_point(g, fi["gills"]))
    anchor("buoyancy", (1.0, -0.2, 0.85))
    anchor("pressure", B + V((0.85, -0.3, 0.85)))
    anchor("deep_glow", J + V((0, -0.55, -0.1)))


def house(loc, rot_z=0.0, wall="#FFE3B8", roof="#E85D5D", s=1.0):
    x, y, z = loc
    w = box((0, 0, 0.3 * s), (0.7 * s, 0.6 * s, 0.6 * s), mat(wall, rough=0.6), bevel=0.02)
    # a gable roof: the ridge runs along x, the slopes face the front and the back
    a, b, h0, h1 = 0.42 * s, 0.4 * s, 0.6 * s, 0.98 * s
    r = K.mesh_from([(-a, -b, h0), (a, -b, h0), (a, b, h0), (-a, b, h0), (-a, 0, h1), (a, 0, h1)],
                    [(0, 1, 5, 4), (2, 3, 4, 5), (3, 0, 4), (1, 2, 5), (0, 3, 2, 1)], mat(roof, rough=0.5), "Roof",
                    smooth=False)
    d = box((0, -0.305 * s, 0.17 * s), (0.18 * s, 0.02 * s, 0.32 * s), mat("wood_dark", rough=0.6))
    return group([w, r, d], (x, y, z), rot_z=rot_z, name="House")


@picture
def earth_hazards():
    """Dangers from the ground and the sky: an earthquake breaks and shakes the ground (waves spread
    out from deep below), a tsunami is a giant wave from the sea (first the water pulls back from the
    beach), and a meteor is a rock from space burning as it falls."""
    camera((0, -14.5, 4.2), (0.3, 0, 0.85), lens=40)
    lights(elev=55, azim=-30)
    backdrop("#BFE6FF", "#FFF8EC")
    X0, X1, Y0, Y1 = -8.5, 8.5, -1.6, 3.0

    def L(x, y):
        return 0.35 - 1.85 * sstep(0.8, 4.0, x) + 0.04 * math.sin(1.3 * x + y) * (1 - sstep(0.5, 1.5, x))
    lm = ramp_mat([(-1.6, "sand_dark"), (0.05, "sand"), (0.22, "grass"), (1.0, "grass")])
    slab(X0, X1, Y0, Y1, L, lambda x, y: L(x, y) - 0.2, lm, nx=170, ny=20, name="Land")
    slab(X0, X1, Y0, Y1, lambda x, y: L(x, y) - 0.2, -3.0, mat("#B8824F", rough=0.9), nx=90, ny=4, name="Soil",
         smooth_top=False)

    def hump(x):
        w = 0.55 if x < 4.7 else 1.2
        return math.exp(-((x - 4.7) / w) ** 2)

    def T(x, y):
        return -0.2 + 1.45 * hump(x) + 0.03 * math.sin(2.1 * x + 1.3 * y)
    sea = ramp_mat([(-1.6, "water_deep"), (0.2, "water"), (1.2, "#7FD3F7")], rough=0.3, spec=0.45)
    slab(2.05, X1, Y0 - 0.003, Y1, T, lambda x, y: L(x, y) - 0.05, sea, nx=140, ny=16, name="Sea")
    crest = [V((4.45, y, T(4.45, y) + 0.06)) for y in np.linspace(Y0, Y1, 30)]
    no_line(tube(crest, 0.09, mat("white", rough=0.5), smooth=False, name="Foam"))
    arrow([(6.1, -1.3, 1.85), (4.9, -1.3, 2.0), (3.4, -1.3, 1.75)], 0.08, mat("#2F80ED", rough=0.5), name="WaveGo")
    house((1.6, 1.6, L(1.6, 1.6)), rot_z=0.2, s=1.0)
    # the earthquake: a crack across the ground, the ground jolted, waves spreading from below
    cx = -3.2
    crack = zigzag((cx, Y0 - 0.01, L(cx, Y0) + 0.02), (cx + 0.3, Y1, L(cx, Y1) + 0.02), 9, 0.18, seed=2,
                   side=(1, 0, 0))
    tube(crack, 0.06, mat("dark", rough=0.8), smooth=False, name="Crack")
    F = V((cx + 0.2, Y0 - 0.02, -2.0))
    down = zigzag((cx, Y0 - 0.015, L(cx, Y0)), (F.x, Y0 - 0.015, F.z + 0.2), 6, 0.12, seed=5, side=(1, 0, 0))
    tube(down, 0.04, mat("dark", rough=0.8), smooth=False, name="Fault")
    qm = mat("#FF7A45", rough=0.5, emit=0.4)
    for k, rad in enumerate((0.45, 0.85, 1.25)):
        o = tube(arc_pts(F, rad, 25, 155, n=30, plane="XZ"), 0.045, qm, smooth=False, name="Quake%d" % k)
        no_line(o)
    sphere(F, 0.13, glow("#FF7A45"))
    house((cx - 1.4, 1.0, L(cx - 1.4, 1.0)), rot_z=-0.25, wall="#D8ECFF", roof="#5B8DEF")
    house((cx + 1.3, 1.5, L(cx + 1.3, 1.5)), rot_z=0.3, wall="#FFF1D6", roof="#F2994A")
    for sgn in (-1, 1):
        for k in range(2):
            tube(arc_pts((cx - 1.4 + sgn * 0.6, 0.6, 0.75 + 0.18 * k), 0.25, 60, 120, n=8, plane="XZ"), 0.02,
                 mat("dark"), smooth=False, name="Shake")
    for x, y, h in ((-6.4, 2.2, 1.1), (-0.8, 2.4, 1.0)):
        tree((x, y, L(x, y) - 0.04), h, seed=int(x * 10))
    # the meteor
    M = V((-1.3, 1.5, 3.55))
    sphere(M, 0.3, glow("#FFE08A", 1.2), name="Meteor")
    halo(M, 1.0, "#FF9A3D", opacity=0.6)
    trail = [M + V((-0.2, 0, 0.15)), M + V((-1.2, 0, 0.75)), M + V((-2.4, 0, 1.4))]
    t = tube(trail, 0.24, glow("#FF8A3D", 1.0), smooth=False, name="Trail", taper=lambda u: 1.0 - 0.9 * u)
    t.visible_shadow = False
    anchor("quake", F + V((0.0, 0, 0.95)))
    anchor("tsunami", (4.45, -1.0, T(4.45, -1.0) + 0.1))
    anchor("meteor", M)


# ====================================================================== contact sheet

FONT = {
    "a": ".###.|#...#|#...#|#####|#...#|#...#|#...#", "b": "####.|#...#|#...#|####.|#...#|#...#|####.",
    "c": ".###.|#...#|#....|#....|#....|#...#|.###.", "d": "####.|#...#|#...#|#...#|#...#|#...#|####.",
    "e": "#####|#....|#....|####.|#....|#....|#####", "f": "#####|#....|#....|####.|#....|#....|#....",
    "g": ".###.|#...#|#....|#.###|#...#|#...#|.###.", "h": "#...#|#...#|#...#|#####|#...#|#...#|#...#",
    "i": ".###.|..#..|..#..|..#..|..#..|..#..|.###.", "j": "..###|...#.|...#.|...#.|#..#.|#..#.|.##..",
    "k": "#...#|#..#.|#.#..|##...|#.#..|#..#.|#...#", "l": "#....|#....|#....|#....|#....|#....|#####",
    "m": "#...#|##.##|#.#.#|#.#.#|#...#|#...#|#...#", "n": "#...#|##..#|#.#.#|#..##|#...#|#...#|#...#",
    "o": ".###.|#...#|#...#|#...#|#...#|#...#|.###.", "p": "####.|#...#|#...#|####.|#....|#....|#....",
    "q": ".###.|#...#|#...#|#...#|#.#.#|#..#.|.##.#", "r": "####.|#...#|#...#|####.|#.#..|#..#.|#...#",
    "s": ".####|#....|#....|.###.|....#|....#|####.", "t": "#####|..#..|..#..|..#..|..#..|..#..|..#..",
    "u": "#...#|#...#|#...#|#...#|#...#|#...#|.###.", "v": "#...#|#...#|#...#|#...#|#...#|.#.#.|..#..",
    "w": "#...#|#...#|#...#|#.#.#|#.#.#|##.##|#...#", "x": "#...#|#...#|.#.#.|..#..|.#.#.|#...#|#...#",
    "y": "#...#|#...#|.#.#.|..#..|..#..|..#..|..#..", "z": "#####|....#|...#.|..#..|.#...|#....|#####",
    "_": ".....|.....|.....|.....|.....|.....|#####", "2": ".###.|#...#|....#|...#.|..#..|.#...|#####",
    "0": ".###.|#..##|#.#.#|#.#.#|##..#|#...#|.###.", "1": "..#..|.##..|..#..|..#..|..#..|..#..|.###.",
}


def _text(img, x, y, s, color, scale=2):
    """Draw lower-case text into an (h, w, 3) array (row 0 = top) with the 5x7 font."""
    for ch in s:
        g = FONT.get(ch)
        if g:
            for r, row in enumerate(g.split("|")):
                for c, v in enumerate(row):
                    if v == "#":
                        img[y + r * scale:y + (r + 1) * scale, x + c * scale:x + (c + 1) * scale] = color
        x += 6 * scale
    return x


def _resize(a, w, h):
    """Box-filter resize of an (H, W, 3) array to (h, w, 3)."""
    H_, W_ = a.shape[:2]
    ys = (np.arange(h + 1) * H_ / h).astype(int)
    xs = (np.arange(w + 1) * W_ / w).astype(int)
    c = np.cumsum(np.cumsum(np.pad(a, ((1, 0), (1, 0), (0, 0))), 0), 1)
    tot = c[ys[1:]][:, xs[1:]] - c[ys[:-1]][:, xs[1:]] - c[ys[1:]][:, xs[:-1]] + c[ys[:-1]][:, xs[:-1]]
    area = ((ys[1:] - ys[:-1])[:, None] * (xs[1:] - xs[:-1])[None, :])[..., None]
    return tot / area


def _dot(img, cx, cy, r, color):
    h, w = img.shape[:2]
    yy, xx = np.ogrid[:h, :w]
    d = (yy - cy) ** 2 + (xx - cx) ** 2
    img[d <= (r + 2) ** 2] = (1, 1, 1)
    img[d <= r ** 2] = color


def sheet(src_dir, out_path, ids):
    """The contact sheet: every picture at 448 x 280 with its label points as dots and their keys,
    and the same picture at the thumbnail size (256 x 160) beside it."""
    import json
    cw, ch, tw, th, pad = 448, 280, 256, 160, 14
    cols = 2
    cellw = cw + tw + pad * 3
    cellh = ch + 34 + pad
    rows = (len(ids) + cols - 1) // cols
    img = np.full((rows * cellh + pad, cols * cellw + pad, 3), 0.93, np.float32)
    for n, pid in enumerate(ids):
        p = pathlib.Path(src_dir) / (pid + ".jpg")
        if not p.exists():
            continue
        a = K._read(p)[::-1, :, :3]   # row 0 = top
        big = _resize(a, cw, ch)
        small = _resize(a, tw, th)
        x0 = pad + (n % cols) * cellw
        y0 = pad + (n // cols) * cellh
        _text(img, x0, y0, pid, (0.15, 0.12, 0.25))
        y0 += 22
        pts = json.loads((pathlib.Path(src_dir) / (pid + ".json")).read_text())["anchors"]
        for k, (x, y) in pts.items():
            _dot(big, x * cw, y * ch, 4, (0.9, 0.1, 0.35))
        for k, (x, y) in pts.items():
            tx = int(min(cw - 6 * len(k) - 2, max(2, x * cw + 7)))
            ty = int(min(ch - 9, max(2, y * ch - 4)))
            big[ty - 1:ty + 8, tx - 1:tx + 6 * len(k)] = big[ty - 1:ty + 8, tx - 1:tx + 6 * len(k)] * 0.35 + 0.65
            _text(big, tx, ty, k, (0.55, 0.0, 0.2), scale=1)
        img[y0:y0 + ch, x0:x0 + cw] = big
        img[y0:y0 + th, x0 + cw + pad:x0 + cw + pad + tw] = small
    K.write_jpeg(img[::-1], out_path, quality=85)
    print("sheet", out_path)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opt = dict(a[2:].split("=", 1) for a in sys.argv[1:] if a.startswith("--") and "=" in a)
    flags = {a for a in sys.argv[1:] if a.startswith("--") and "=" not in a}
    preview = "--preview" in flags
    out = pathlib.Path(opt["out"]) if "out" in opt else (PREVIEW if preview else K.OUT)
    samples = int(opt.get("samples", 24))
    threads = int(opt.get("threads", 4))
    ids = args or list(KEYS)
    for pid in ids:
        if pid not in KEYS:
            sys.exit("unknown picture " + pid)
    problems = {}
    if "--sheet-only" not in flags:
        for pid in ids:
            if pid not in PICTURES:
                print("not built yet:", pid)
                continue
            t = time.time()
            K.new_scene(zlib.crc32(pid.encode()) & 0x7FFFFFFF, samples=samples, threads=threads)
            PICTURES[pid]()
            bad = K.render(pid, out, preview=preview, keys=KEYS[pid])
            if bad:
                problems[pid] = bad
            print("%-18s %5.1f s" % (pid, time.time() - t), flush=True)
    if "--sheet" in flags or "--sheet-only" in flags:
        sheet(out, SHEET if out == K.OUT else out / "sheet.jpg", [i for i in KEYS if (out / (i + ".jpg")).exists()])
    for pid, bad in problems.items():
        for b in bad:
            print("PROBLEM", pid, b)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
