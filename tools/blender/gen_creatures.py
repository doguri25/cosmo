"""The v1-v3 creature archetypes, rebuilt in v4.2 as detailed organic models (spec v4.2 §6.1).
Run: /root/tools/bpyenv/bin/python tools/blender/gen_creatures.py [archetype ...]   (no arguments = all)
Then import in Godot once (tools/godot.sh --headless --path game --import): the atlas PNGs come with
VRAM-compressed .import settings (creature_kit.externalize_images).

Every model is made with tools/blender/creature_kit.py (smooth metaball / lofted anatomy, a baked
albedo + normal atlas, vertex ambient occlusion, a one-piece far LOD) and keeps what the game drives
(game/scripts/creatures/creature.gd): the node names Head, Wing_L / Wing_R, Leg_0..n and Pulse with their
pivots, the size and proportions of the v1-v3 models, and the material rule ("Skin*" takes the species
colour, "Glow*" the glow colour, other names keep their colour).
Heads point toward Blender -Y (Godot +Z); left = +X; feet / base at z = 0 (fliers: the body centre).

  creature_beetle      Head (neck), Leg_0..Leg_5 (even = left)     rhinoceros scarab, glowing horn lamp
  creature_mantis      Head (neck), Arm_L / Arm_R, Leg_0..Leg_3     raptorial forelegs with glowing blades
  creature_drake       Head (neck base), Wing_L (-X) / Wing_R (+X)  scaled glider, bat-like wings
  creature_manta       Wing_L (-X) / Wing_R (+X)                    flying ray, glowing wing margins
  creature_jelly       Body (see-through bell), Tentacles           canals, gonads, oral arms
  creature_flower      Body (petals), Core (glow), Stem             lotus on a lily pad
  creature_mushroom    Body (caps), Stalks, Spots (glow)            gilled cluster on mycelium
  creature_cactus      Body, Tips (glow)                            ribbed column with arms and spines
  creature_worm        Body (glowing plumes), Tubes                 tube-worm colony on a crust mound
  creature_ooze        Body (see-through), Core (glow)              viscous slime with nuclei
  creature_leviathan   Body, Leg_0..Leg_5 (hips)                    colossal hunched walker
  creature_eye_flower  Head (stalk top), Stalk                      one great eye in a bulb of petals
  creature_flesh_tree  Trunk, Pulse (pods)                          sinewy trunk cradling glowing pods
  creature_void_jelly  Body                                         giant floating jelly (origin = bell)
  creature_sentinel    Body, Head (neck)                            weathered stone guardian, glowing runes
"""
import math
import random
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402,F401
from mathutils import Euler, Vector  # noqa: E402

import creature_kit as K  # noqa: E402

TAU = math.tau
V = Vector


def insect_leg(i, hip, knee, ankle, foot, radii, material, tris=420, spines=3, side=1):
    """Leg_i: a jointed chitin leg with tibial spines and paired tarsal claws (pivot at the hip)."""
    leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=tris)
    leg.limb([hip, knee, ankle, foot], radii, material, style="chitin", n=7, per=3, bulge=0.22)
    for k in range(spines):
        t = (k + 1) / (spines + 1)
        p = knee + (ankle - knee) * t
        leg.horn(p, V((side * 0.5, 0.0, 0.35)), radii[2] * 1.2, radii[2] * 0.25, material, n=4, per=2, lod=False)
    out = (foot - ankle).normalized()
    for c in (-1, 1):
        leg.horn(foot, out + V((0, c * 0.6, -0.4)), radii[-1] * 4.0, radii[-1] * 0.6, material, bend=(0, 0, -0.02), n=4, per=2,
                 lod=False)
    return leg


# ================================================================== beetle
def beetle():
    """Rhinoceros scarab: domed, striated elytra over a dark segmented abdomen, a pronotum shield with
    a forward horn, a head with a long curved horn ending in a glowing lamp, compound eyes, clubbed
    antennae, mandibles and six jointed legs with spined tibiae."""
    K.begin("creature_beetle", seed=3)
    K.mat("Skin", K.chitin(back=0.6, belly=0.9, gloss_bands=0.08, pits=0.7, mottle=0.22, striae=0.85, striae_scale=36.0), rough=0.28, bump=1.3)
    K.mat("Dark", K.chitin(back=0.9, belly=1.0, gloss_bands=0.25, band_scale=9.0, pits=0.4, color=(0.075, 0.06, 0.055)), rough=0.4)
    K.mat("Glow", K.glow_veins(0.8, 0.35, 9.0), glow=True)
    K.mat("Eye", K.compound_eye(), rough=0.12, cavity=0.0)

    body = K.Part("Body", tris=2500)
    body.blob([K.ellip((0, 0.45, 0.6), 0.36, (2.0, 2.4, 1.0)), K.ellip((0, -0.45, 0.62), 0.3, (1.7, 1.4, 1.1)),
               K.ball((0, -0.85, 0.62), 0.24)], "Dark", res=0.04, tris=600)
    for k in range(5):   # abdominal sternites showing under the elytra
        y = 0.0 + k * 0.24
        body.tube([(-0.62 + k * 0.03, y, 0.5), (0, y, 0.3 - k * 0.01), (0.62 - k * 0.03, y, 0.5)], 0.06, "Dark", n=6, per=3, lod=False)

    def elytron(side):
        y0, y1, gap = -0.32, 1.38, 0.014

        def f(u, v):
            p = max(0.04, math.sqrt(max(0.0, 1 - ((u - 0.33) / 0.67) ** 2)))
            th = v * 1.78
            x = side * (gap + 0.84 * p * math.sin(th))
            z = 0.6 + 0.78 * p ** 0.6 * math.cos(th) + 0.02 * (1 - v) ** 6
            return (x, y0 + (y1 - y0) * u, z)
        return K.sheet(f if side > 0 else (lambda u, v: f(u, 1 - v)), "Skin", nu=20, nv=11, thick=0.045)
    body.add(elytron(1), elytron(-1))
    body.tube([(0, -0.3, 1.4), (0, 0.4, 1.41), (0, 1.0, 1.16), (0, 1.33, 0.76)], 0.016, "Glow", n=5, per=4)
    for k in range(4):   # glowing spiracles along the flanks
        for s in (1, -1):
            body.ellipsoid((s * 0.8, 0.05 + k * 0.28, 0.62), (0.03, 0.05, 0.025), "Glow", seg=8, rings=5, lod=False)

    def pronotum(u, v):
        th = (v * 2 - 1) * 1.62
        p = math.sin(math.pi * (0.18 + 0.82 * u)) ** 0.45
        y = -0.98 + 0.7 * u
        x = 0.68 * p * math.sin(th) * (0.82 + 0.18 * u)
        z = 0.66 + (0.42 + 0.22 * u) * p ** 0.7 * math.cos(th)
        return (x, y, z)
    body.sheet(lambda u, v: pronotum(u, 1 - v), "Skin", nu=14, nv=14, thick=0.05)
    # the pronotal horn: long, flattened, reaching forward over the head with a downturned tip
    body.tube([(0, -0.5, 1.22), (0, -0.95, 1.3), (0, -1.35, 1.26), (0, -1.6, 1.1), (0, -1.66, 0.98)],
              [0.15, 0.11, 0.08, 0.045, 0.0], "Skin", n=10, per=4, cap1=None, up=(0, 0, 1), sx=0.75, sy=1.0)

    head = K.Part("Head", pivot=(0, -0.9, 0.6), uv=1.4, tris=1250)
    head.blob([K.ellip((0, -1.12, 0.58), 0.22, (1.3, 1.15, 0.95)), K.ellip((0, -1.32, 0.52), 0.13, (1.6, 1.0, 0.6))], "Dark",
              res=0.025, tris=420)
    hp = [(0, -1.26, 0.64), (0, -1.58, 0.74), (0, -1.86, 0.95), (0, -1.98, 1.22), (0, -1.9, 1.42)]
    head.tube(hp, [0.15, 0.12, 0.08, 0.05, 0.0], "Skin", n=10, per=4, cap1=None,
              prof=lambda u, v: 1.0 + 0.05 * math.cos(u * TAU * 2) * (1 - v))
    head.tube(hp[2:], [0.085, 0.055, 0.02], "Glow", n=8, per=4, cap0=None, cap1="round")   # the glowing horn lamp
    for s in (1, -1):
        head.eye((s * 0.24, -1.12, 0.66), 0.075, (s * 0.8, -0.6, 0.15), "Eye", seg=12, rings=8)
        a0 = V((s * 0.17, -1.3, 0.62))
        head.tube([a0, a0 + V((s * 0.14, -0.12, 0.05)), a0 + V((s * 0.3, -0.24, 0.0)), a0 + V((s * 0.38, -0.33, -0.04))],
                  [0.016, 0.014, 0.012, 0.012], "Dark", n=5, per=3)
        for j in range(3):   # lamellate club
            head.ellipsoid(a0 + V((s * (0.39 + j * 0.02), -0.35 - j * 0.02, -0.05 + j * 0.03)), (0.045, 0.012, 0.03), "Dark",
                           seg=8, rings=4, rot=(0.3, 0.0, s * 0.6), lod=False)
        head.horn((s * 0.1, -1.36, 0.47), (s * 0.15, -1.0, -0.15), 0.18, 0.04, "Dark", bend=(-s * 0.08, 0, 0), n=6)

    for i, (y, s) in enumerate([(-0.62, 1), (-0.62, -1), (-0.15, 1), (-0.15, -1), (0.32, 1), (0.32, -1)]):
        fy = {-0.62: -0.32, -0.15: 0.02, 0.32: 0.38}[y]
        hip = V((s * 0.34, y, 0.5))
        insect_leg(i, hip, V((s * 0.82, y + fy * 0.4, 0.74)), V((s * 1.1, y + fy * 1.0, 0.18)), V((s * 1.3, y + fy * 1.25, 0.0)),
                   [0.07, 0.058, 0.036, 0.016], "Dark", tris=380, side=s)
    K.finish(tex=512, ground=True)


# ================================================================== mantis
def mantis():
    """Raptorial predator: a long prothorax, a segmented abdomen under folded leaf-veined wings, a
    triangular head with big compound eyes, ocelli, antennae and mandibles, spined raptorial forelegs
    (Arm_L / Arm_R) whose blades glow, and four slender walking legs."""
    K.begin("creature_mantis", seed=5)
    K.mat("Skin", K.chitin(back=0.62, belly=1.0, gloss_bands=0.2, band_scale=12.0, pits=0.35, mottle=0.3), rough=0.42)
    K.mat("SkinWing", K.membrane(base=0.9, veins=0.4, vein_scale=7.0), rough=0.3, bump=0.8)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 14.0), glow=True)
    K.mat("Eye", K.compound_eye(color=(0.1, 0.12, 0.08), sheen=(0.45, 0.5, 0.3), facets=200.0), rough=0.1, cavity=0.0)
    K.mat("Dark", K.keratin((0.12, 0.1, 0.08)), rough=0.45)

    body = K.Part("Body", tris=2300)
    body.blob([K.ellip((0, 0.12, 1.12), 0.15, (1.1, 1.6, 1.0))], "Skin", res=0.025, tris=300)
    body.tube([(0, 0.0, 1.12), (0, -0.32, 1.3), (0, -0.62, 1.55)], [0.12, 0.08, 0.09], "Skin", n=10, per=4,
              prof=lambda u, v: 1.0 + 0.08 * math.exp(-((v - 0.85) / 0.1) ** 2))
    body.tube([(0, 0.15, 1.08), (0, 0.6, 1.02), (0, 1.1, 1.08), (0, 1.48, 1.22), (0, 1.62, 1.3)],
              [0.14, 0.28, 0.27, 0.17, 0.04], "Skin", n=14, per=4, up=(0, 0, 1), sx=0.8, sy=1.0,
              prof=lambda u, v: 1.0 - 0.07 * abs(math.sin(v * math.pi * 7)) ** 3)
    for k in range(6):   # tergite seams
        y = 0.4 + k * 0.17
        body.tube([(-0.28, y, 1.02), (0, y + 0.01, 1.2 + k * 0.01), (0.28, y, 1.02)], 0.012, "Dark", n=4, per=3, lod=False)
    for s in (1, -1):   # folded tegmina lying over the abdomen

        def teg(u, v, s=s):
            w = 0.2 * math.sin(math.pi * min(1.0, u ** 0.7)) ** 0.7
            x = s * (0.02 + w * v * 1.6)
            z = 1.3 - 0.12 * u - 0.12 * (v * 1.6) ** 2 * math.sin(math.pi * min(1.0, u ** 0.7))
            return (x, 0.05 + 1.5 * u, z + 0.05 * (1 - u) * (1 - v))
        body.sheet(teg if s > 0 else (lambda u, v, f=teg: f(u, 1 - v)), "SkinWing", nu=14, nv=5, thick=0.018)
    for k in range(3):
        body.ellipsoid((0, 0.55 + k * 0.32, 0.81), (0.06, 0.05, 0.025), "Glow", seg=8, rings=5)

    head = K.Part("Head", pivot=(0, -0.66, 1.58), uv=1.5, tris=1300)
    head.blob([K.ellip((0, -0.8, 1.72), 0.13, (1.5, 0.9, 1.25)), K.ellip((0, -0.9, 1.6), 0.08, (1.0, 0.8, 1.4))], "Skin",
              res=0.018, tris=420)
    for s in (1, -1):
        head.eye((s * 0.18, -0.8, 1.8), (0.1, 0.09, 0.11), (s * 0.9, -0.45, 0.25), "Eye", seg=14, rings=9)
        a = V((s * 0.04, -0.88, 1.86))
        head.tube([a, a + V((s * 0.08, -0.1, 0.22)), a + V((s * 0.22, -0.05, 0.5)), a + V((s * 0.38, 0.1, 0.66))],
                  [0.012, 0.009, 0.006, 0.003], "Dark", n=4, per=3, lod=False)
        head.horn((s * 0.04, -0.93, 1.5), (-s * 0.25, -0.7, -0.5), 0.12, 0.022, "Dark", n=5)
    for k, (x, z) in enumerate(((0.0, 1.88), (0.05, 1.84), (-0.05, 1.84))):
        head.ellipsoid((x, -0.89, z), 0.014, "Glow", seg=6, rings=4, lod=False)

    for s, nm in ((-1, "Arm_L"), (1, "Arm_R")):
        arm = K.Part(nm, pivot=(s * 0.08, -0.5, 1.45), uv=1.0, tris=700)
        cx = V((s * 0.09, -0.5, 1.45))
        fem0 = V((s * 0.14, -0.62, 1.12))
        fem1 = V((s * 0.16, -0.98, 1.48))
        tib1 = V((s * 0.15, -0.78, 1.12))
        arm.limb([cx, fem0], [0.06, 0.05], "Skin", style="flesh", n=8, per=3)
        arm.tube([fem0, (fem0 + fem1) / 2 + V((0, 0, 0.03)), fem1], [0.055, 0.07, 0.045], "Skin", n=9, per=3, up=(s, 0, 0),
                 sx=0.65, sy=1.0)
        arm.tube([fem1, (fem1 + tib1) / 2, tib1], [0.04, 0.035, 0.02], "Skin", n=8, per=3)
        arm.horn(tib1, V((0, 0.4, -0.6)), 0.12, 0.018, "Dark", n=5)
        for k in range(6):   # the glowing blade: spines along the femur's inner edge
            t = 0.12 + k * 0.15
            p = fem0 + (fem1 - fem0) * t + V((0, 0, -0.05))
            arm.horn(p, V((0, 0.3, -1.0)), 0.07 + 0.03 * (k % 2), 0.014, "Glow", n=4, per=2)
        for k in range(4):
            t = 0.2 + k * 0.2
            p = fem1 + (tib1 - fem1) * t + V((0, -0.03, 0))
            arm.horn(p, V((0, -1.0, -0.2)), 0.05, 0.01, "Glow", n=4, per=2, lod=False)

    for i, (y, s, fy) in enumerate([(0.0, 1, -0.3), (0.0, -1, -0.3), (0.24, 1, 0.45), (0.24, -1, 0.45)]):
        hip = V((s * 0.1, y, 1.04))
        insect_leg(i, hip, V((s * 0.62, y + fy * 0.5, 1.28)), V((s * 0.95, y + fy * 1.2, 0.14)), V((s * 1.02, y + fy * 1.4, 0.0)),
                   [0.04, 0.035, 0.022, 0.01], "Skin", tris=340, spines=2, side=s)
    K.finish(tex=512, ground=True)


# ================================================================== drake
def drake():
    """Scaled glider: a deep-keeled chest, tucked hind legs, a long tail ending in a glowing spade,
    a neck and horned head with slit-pupilled eyes and teeth (Head, pivot at the neck base), and
    bat-like wings: arm and finger bones with a veined membrane and glowing joints."""
    K.begin("creature_drake", seed=7)
    K.mat("Skin", K.scales(size=0.045, back=0.58, belly=1.0, rim=0.4, mottle=0.25, spots=0.25, spot_scale=3.0), rough=0.45, bump=1.2)
    K.mat("SkinWing", K.membrane(base=0.85, veins=0.5, vein_scale=3.0), rough=0.5)
    K.mat("Glow", K.glow_veins(0.8, 0.3, 8.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.95, 0.55, 0.1), pupil="slit"), rough=0.06, cavity=0.0)
    K.mat("Dark", K.keratin((0.16, 0.13, 0.1)), rough=0.4)

    body = K.Part("Body", tris=2300)
    els = [K.ellip((0, -0.35, 0.05), 0.4, (1.0, 1.25, 1.0)), K.ellip((0, 0.3, 0.0), 0.34, (1.0, 1.4, 0.9)),
           K.ellip((0, -0.45, -0.18), 0.28, (0.7, 1.0, 1.0)), K.ball((0, -0.75, 0.18), 0.26)]
    els += K.chain([(0, 0.7, 0.0), (0, 1.3, 0.02), (0, 2.0, 0.08), (0, 2.7, 0.06), (0, 3.25, 0.0)], [0.26, 0.17, 0.1, 0.06, 0.035])
    for s in (1, -1):   # tucked hind legs: thigh, shin, foot
        els += [K.ellip((s * 0.3, 0.45, -0.12), 0.17, (0.8, 1.3, 1.0)), K.capsule((s * 0.33, 0.55, -0.22), (s * 0.3, 0.85, -0.3), 0.07)]
    body.blob(els, "Skin", res=0.035, tris=1500, wobble=0.01)
    for k in range(14):   # dorsal spines down the back and tail
        t = k / 13
        y = -0.6 + t * 3.6
        z = 0.42 - 0.3 * t if t < 0.3 else 0.33 - 0.25 * (t - 0.3)
        body.horn((0, y, z), (0, 0.6, 1.0), 0.14 * (1 - 0.6 * t), 0.035 * (1 - 0.5 * t), "Dark", n=5, per=2)
    for s in (1, -1):
        for j in range(3):
            body.horn((s * 0.32, 0.86 + j * 0.02, -0.32), (s * 0.2 * (j - 1), 0.6, -0.4), 0.09, 0.016, "Dark", n=4, per=2, lod=False)
    # the glowing tail spade
    body.sheet(lambda u, v: (0.22 * math.sin(math.pi * u ** 0.8) * (v * 2 - 1), 3.2 + 0.4 * u, 0.0), "Glow", nu=6, nv=4, thick=0.03)

    head = K.Part("Head", pivot=(0, -0.85, 0.22), uv=1.6, tris=1700)
    neck = [(0, -0.8, 0.2), (0, -1.12, 0.32), (0, -1.38, 0.48), (0, -1.6, 0.58)]
    hel = K.chain(neck, [0.19, 0.15, 0.13, 0.12])
    hel += [K.ellip((0, -1.75, 0.63), 0.15, (1.15, 1.2, 0.95)),   # cranium
            K.ellip((0, -2.0, 0.58), 0.1, (0.95, 1.9, 0.7)),     # snout
            K.ellip((0, -1.9, 0.48), 0.08, (1.0, 2.1, 0.55)),    # lower jaw
            K.ellip((0, -2.26, 0.6), 0.045, (1.2, 1.0, 0.9))]
    for s in (1, -1):
        hel += [K.ball((s * 0.11, -1.86, 0.71), 0.055)]   # brow ridges
    head.blob(hel, "Skin", res=0.02, tris=900)
    for s in (1, -1):
        head.eye((s * 0.115, -1.92, 0.68), 0.04, (s * 0.85, -0.5, 0.15), "Eye", seg=12, rings=8)
        head.horn((s * 0.08, -1.7, 0.74), (s * 0.3, 0.9, 0.35), 0.38, 0.04, "Dark", bend=(0, 0, 0.08), n=6)
        head.horn((s * 0.14, -1.66, 0.66), (s * 0.6, 0.9, 0.1), 0.2, 0.025, "Dark", n=5)
        for k in range(5):   # teeth
            y = -1.92 - k * 0.07
            head.horn((s * (0.06 - k * 0.006), y, 0.5), (0, 0, -1), 0.05, 0.011, "Dark", n=4, per=2, lod=False)
        head.ellipsoid((s * 0.03, -2.3, 0.63), (0.012, 0.02, 0.01), "Dark", seg=6, rings=4, lod=False)   # nostril
    for k in range(4):   # glowing crest frill
        head.horn((0, -1.62 + k * 0.09, 0.78 - k * 0.04), (0, 0.4, 1.0), 0.12 - k * 0.02, 0.02, "Glow", n=4, per=2)

    wl = K.Part("Wing_L", pivot=(-0.4, -0.1, 0.25), uv=0.8, tris=1000)
    sh, el, wr = V((-0.36, -0.15, 0.24)), V((-1.15, 0.1, 0.42)), V((-1.75, -0.25, 0.5))
    tips = [V((-3.35, 0.15, 0.32)), V((-2.9, 0.9, 0.2)), V((-2.1, 1.25, 0.12))]
    wl.limb([sh, el, wr], [0.09, 0.06, 0.045], "Skin", style="flesh", n=8, per=3, bulge=0.25)
    for t in tips:
        wl.tube([wr, wr + (t - wr) * 0.5 + V((0, -0.05, 0.04)), t], [0.035, 0.022, 0.006], "Skin", n=6, per=3)
    wl.horn(wr, V((0.2, -1.0, 0.4)), 0.16, 0.025, "Dark", n=5)
    lead = [sh, el, wr, tips[0]]
    trail = [V((-0.3, 0.75, 0.1)), V((-1.0, 1.15, 0.12)), V((-1.8, 1.3, 0.12)), tips[2], tips[1], tips[0]]
    wl.membrane_wing(lead, [trail[0], trail[1], trail[2], tips[0]], "SkinWing", nu=16, nv=7, thick=0.02, billow=0.05,
                     scallop=0.12, fingers=3)
    for p in (el, wr):
        wl.ellipsoid(p + V((0, 0, 0.02)), 0.05, "Glow", seg=8, rings=5)
    for t in tips:
        wl.ellipsoid(wr + (t - wr) * 0.62, 0.028, "Glow", seg=6, rings=4)
    wr_part = K.Part("Wing_R", pivot=(0.4, -0.1, 0.25), uv=0.8, tris=1000)
    wl.build()
    wr_part.add(K.mirror_x([wl.obj]))
    K.finish(tex=512, ground=False)


# ================================================================== manta
def manta():
    """Flying ray: a flattened body with rolled cephalic fins, side eyes and gill slits, thick
    pectoral wings thinning to curled tips with glowing margins and spots (Wing_L at -X, Wing_R at
    +X, pivots at the wing roots) and a long whip tail with a small dorsal fin."""
    K.begin("creature_manta", seed=11)
    K.mat("Skin", K.skin(back=0.55, belly=1.0, mottle=0.3, mottle_scale=2.0, wrinkle=0.35, pores=0.5, spots=0.35, spot_scale=5.0),
          rough=0.4)
    K.mat("Glow", K.glow_veins(0.85, 0.25, 6.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.2, 0.5, 0.55), pupil="round"), rough=0.05, cavity=0.0)
    K.mat("Dark", K.flat((0.08, 0.08, 0.09)), rough=0.5)

    body = K.Part("Body", tris=2000)
    body.blob([K.ellip((0, 0.0, 0.0), 0.55, (1.05, 1.6, 0.36)), K.ellip((0, -0.55, 0.02), 0.4, (1.2, 1.0, 0.4)),
               K.ellip((0, 0.65, 0.0), 0.3, (0.9, 1.4, 0.4))] +
              K.chain([(0, 0.95, 0.0), (0, 1.5, 0.02), (0, 2.1, 0.03), (0, 2.75, 0.02)], [0.12, 0.06, 0.03, 0.012]),
              "Skin", res=0.025, tris=1000)
    for s in (1, -1):   # cephalic fins, rolled forward
        body.tube([(s * 0.33, -0.75, 0.02), (s * 0.4, -1.05, 0.0), (s * 0.34, -1.25, -0.02), (s * 0.27, -1.3, 0.04)],
                  [0.09, 0.08, 0.06, 0.02], "Skin", n=9, per=3, up=(0, 0, 1), sx=0.7, sy=1.2)
        body.eye((s * 0.46, -0.72, 0.07), 0.05, (s * 1.0, -0.3, 0.1), "Eye", seg=12, rings=8)
        for k in range(5):   # gill slits underneath
            body.tube([(s * 0.18, -0.35 + k * 0.1, -0.17), (s * 0.3, -0.33 + k * 0.1, -0.165)], 0.012, "Dark", n=4, per=2, lod=False)
    body.sheet(lambda u, v: (0.0, 1.55 + 0.25 * u, 0.04 + 0.16 * math.sin(math.pi * u) * v), "Skin", nu=4, nv=4, thick=0.025)
    for k in range(7):   # glowing dorsal spots
        a = k / 7 * TAU
        body.ellipsoid((0.22 * math.cos(a), 0.1 + 0.35 * math.sin(a), 0.2), (0.04, 0.04, 0.012), "Glow", seg=8, rings=4)

    wl = K.Part("Wing_L", pivot=(-0.45, 0.0, 0.0), uv=0.9, tris=1300)

    def wing(u, v):
        x = -0.4 - 2.45 * u
        lead = -0.78 + 0.9 * u ** 1.4 - 0.25 * math.sin(math.pi * u)
        trail = 0.85 - 0.45 * u ** 0.8 + 0.15 * math.sin(math.pi * u * 1.2)
        y = lead + (trail - lead) * v
        z = 0.06 * math.sin(math.pi * u) - 0.02 * u + 0.35 * u ** 4 * (1 - v * 0.6) + 0.05 * math.sin(math.pi * v) * (1 - u)
        return (x, y, z)
    wl.sheet(wing, "Skin", nu=18, nv=8, thick=lambda u, v: 0.22 * (1 - u) ** 1.6 * math.sin(math.pi * (0.08 + 0.84 * v)) ** 0.6 + 0.012)
    wl.tube([wing(u / 6, 0.03) for u in range(7)], 0.022, "Glow", n=5, per=2)   # glowing leading margin
    for k in range(5):
        u = 0.2 + k * 0.15
        p = V(wing(u, 0.45))
        wl.ellipsoid(p + V((0, 0, 0.11 * (1 - u) ** 1.6 + 0.005)), (0.045, 0.06, 0.01), "Glow", seg=8, rings=4)
    wr = K.Part("Wing_R", pivot=(0.45, 0.0, 0.0), uv=0.9, tris=1300)
    wl.build()
    wr.add(K.mirror_x([wl.obj]))
    K.finish(tex=512, ground=False)


# ================================================================== jelly
def jelly():
    """Floating jelly: a see-through bell with a scalloped margin and radial canals, four glowing
    gonads and a glowing rim inside, frilled oral arms and long marginal tentacles."""
    K.begin("creature_jelly", seed=13)
    K.mat("Skin", K.gel(base=0.95, veins=0.3, vein_scale=4.0, specks=0.2), rough=0.12, alpha=0.62, cavity=0.2)
    K.mat("SkinArm", K.gel(base=0.85, veins=0.45, vein_scale=9.0, specks=0.35), rough=0.25)
    K.mat("Glow", K.glow_veins(0.8, 0.35, 10.0), glow=True)

    body = K.Part("Body", tris=2400)
    n = 32
    body.lathe([(0.0, 1.5), (0.55, 1.44), (0.86, 1.33), (0.99, 1.27), (1.03, 1.42), (0.98, 1.72), (0.8, 1.98), (0.48, 2.17),
                (0.0, 2.25)], "Skin", n=n, per=3, k=lambda u, v: 1.0 + (0.05 * abs(math.cos(8 * u * math.pi)) if v < 0.35 else 0.0))
    for k in range(4):   # glowing gonads, horseshoe-shaped, inside the bell
        a = k / 4 * TAU + 0.4
        pts = [(0.42 * math.cos(a + d), 0.42 * math.sin(a + d), 1.66 + 0.05 * math.cos(d * 2)) for d in (-0.55, -0.25, 0.05, 0.35, 0.6)]
        body.tube(pts, [0.04, 0.07, 0.08, 0.07, 0.04], "Glow", n=8, per=3)
    for k in range(16):   # radial canals under the bell skin
        a = k / 16 * TAU
        body.tube([(0.1 * math.cos(a), 0.1 * math.sin(a), 2.12), (0.6 * math.cos(a), 0.6 * math.sin(a), 2.0),
                   (0.92 * math.cos(a), 0.92 * math.sin(a), 1.6), (0.97 * math.cos(a), 0.97 * math.sin(a), 1.34)], 0.016, "Glow", n=4, per=3,
                  lod=False)
    body.lathe([(0.97, 1.26), (1.02, 1.25), (1.025, 1.3), (0.98, 1.31)], "Glow", n=n, per=1, cap=False,
               k=lambda u, v: 1.0 + 0.05 * abs(math.cos(8 * u * math.pi)))   # rim ring on the margin
    body.blob([K.ellip((0, 0, 1.33), 0.2, (1.0, 1.0, 1.4))], "SkinArm", res=0.03, tris=200)   # manubrium

    tent = K.Part("Tentacles", uv=0.6, tris=2600)
    rnd = random.Random(13)
    for k in range(4):   # frilled oral arms spiralling down
        a = k / 4 * TAU + 0.8

        def arm(u, v, a=a):
            r = 0.12 + 0.06 * math.sin(u * 9 + a)
            ang = a + u * 1.3
            w = 0.16 * (1 - u * 0.6)
            c = V((r * math.cos(ang), r * math.sin(ang), 1.28 - 1.4 * u))
            out = V((math.cos(ang), math.sin(ang), 0.0))
            return c + out * (v * 2 - 1) * w + V((0, 0, 0.05 * math.sin((v * 2 - 1) * 9 + u * 20)))
        tent.sheet(arm, "SkinArm", nu=18, nv=5, thick=0.02)
    for k in range(16):   # long marginal tentacles
        a = k / 16 * TAU + rnd.uniform(-0.05, 0.05)
        L = rnd.uniform(1.25, 1.6)
        c = [V((0.97 * math.cos(a), 0.97 * math.sin(a), 1.3))]
        for j in range(1, 6):
            f = j / 5
            c.append(V(((0.97 - 0.14 * f) * math.cos(a) + 0.06 * math.sin(f * 6 + k), (0.97 - 0.14 * f) * math.sin(a) + 0.06 * math.cos(f * 5 + k),
                        1.3 - L * f)))
        tent.tube(c, [0.022, 0.018, 0.014, 0.011, 0.008, 0.004], "SkinArm", n=5, per=3, prof=lambda u, v: 1.0 + 0.25 * max(0, math.sin(v * 70)))
    K.finish(tex=512, ground=False)


# ================================================================== flower
def flower():
    """Lotus on a lily pad: a notched, veined pad, a jointed stem with sepals, three whorls of thick
    cupped petals with radial veins, a seed-pod heart that glows and a ring of glowing stamens."""
    K.begin("creature_flower", seed=17)
    K.mat("Skin", K.petals(base=0.6, tip=1.0, veins=0.3, count=46.0, radius=1.0), rough=0.45)
    K.mat("Stalk", K.membrane(base=0.95, veins=0.35, vein_scale=4.0, color=(0.13, 0.3, 0.15)), rough=0.5)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 18.0), glow=True)

    stem = K.Part("Stem", uv=0.7, tris=1700)

    def pad(cx, cy, R, notch_a, z=0.02):
        def f(u, v):
            a = notch_a + 0.12 + v * (TAU - 0.24)
            r = R * u
            return (cx + r * math.cos(a), cy + r * math.sin(a), z + 0.06 * u ** 4 - 0.01 * math.sin(u * 7) * u)
        return K.sheet(f, "Stalk", nu=5, nv=22, thick=0.03)
    stem.add(pad(0.0, 0.0, 1.1, 0.5), pad(0.95, 0.75, 0.45, 2.6, 0.01))
    stem.tube([(0, 0, 0.02), (0.05, 0.03, 0.5), (-0.04, 0.02, 1.05), (0, 0, 1.52)], [0.07, 0.065, 0.06, 0.075], "Stalk", n=10, per=4,
              prof=lambda u, v: 1.0 + 0.12 * math.exp(-((v - 0.5) / 0.04) ** 2))
    for k in range(5):   # sepals
        a = k / 5 * TAU
        d = V((math.cos(a), math.sin(a), 0.0))
        stem.petal(V((0, 0, 1.5)) + d * 0.05, d + V((0, 0, 0.6)), "Stalk", length=0.32, width=0.16, cup=0.03, curl=-0.06, thick=0.02,
                   nu=6, nv=4, lod=False)

    body = K.Part("Body", tris=2800)
    for layer, (cnt, L, W, rise, cup, z) in enumerate(((9, 0.82, 0.42, 0.35, 0.1, 1.56), (7, 0.66, 0.36, 0.95, 0.12, 1.6),
                                                       (5, 0.46, 0.28, 2.0, 0.1, 1.64))):
        for k in range(cnt):
            a = k / cnt * TAU + layer * 0.37
            d = V((math.cos(a), math.sin(a), 0.0))
            body.petal(d * (0.08 + 0.04 * layer) + V((0, 0, z)), d + V((0, 0, rise)), "Skin", length=L, width=W, cup=cup,
                       curl=-0.08 if layer == 0 else 0.03, up=(0, 0, 1), thick=0.035, nu=8, nv=5)
    core = K.Part("Core", uv=0.8, tris=1300)
    core.lathe([(0.0, 1.6), (0.18, 1.62), (0.22, 1.72), (0.2, 1.8), (0.0, 1.82)], "Glow", n=20, per=2)
    for k in range(24):   # stamens
        a = k / 24 * TAU
        b = V((0.2 * math.cos(a), 0.2 * math.sin(a), 1.66))
        t = b + V((0.12 * math.cos(a), 0.12 * math.sin(a), 0.2))
        core.tube([b, (b + t) / 2 + V((0, 0, 0.03)), t], 0.008, "Stalk", n=4, per=2, lod=False)
        core.ellipsoid(t, (0.022, 0.022, 0.035), "Glow", seg=6, rings=4, lod=False)
    K.finish(tex=512, ground=False)


# ================================================================== mushroom
def mushroom():
    """A cluster of gilled mushrooms on a mycelium mat: bulbous fibrous stalks with ring skirts,
    domed caps with rolled rims and radial gills, glowing warts on the caps."""
    K.begin("creature_mushroom", seed=19)
    K.mat("Skin", K.skin(back=0.7, belly=1.0, mottle=0.35, mottle_scale=4.0, wrinkle=0.3, pores=0.6, spots=0.2, spot_scale=7.0), rough=0.55)
    K.mat("Stalk", K.bark(back=0.95, belly=0.9, fibre=0.6, axis=(1.0, 1.0, 0.12), ridges=0.25, knots=0.0, color=(0.86, 0.82, 0.74)), rough=0.7)
    K.mat("Glow", K.glow_veins(0.9, 0.25, 20.0), glow=True)
    rnd = random.Random(2)
    caps, stalks, spots = K.Part("Body", tris=2600), K.Part("Stalks", uv=0.8, tris=2000), K.Part("Spots", uv=0.4, tris=900)
    stalks.blob([K.ellip((0, 0, 0.0), 0.5, (2.4, 2.2, 0.18))], "Stalk", res=0.05, tris=200)
    shrooms = [(0.0, 0.0, 2.2, 0.0)]
    for k in range(4):
        a = k / 4 * TAU + rnd.uniform(-0.3, 0.3)
        d = rnd.uniform(0.6, 1.1)
        shrooms.append((math.cos(a) * d, math.sin(a) * d, rnd.uniform(0.8, 1.5), a))
    for i, (x, y, h, a) in enumerate(shrooms):
        R = 0.3 + h * 0.22
        lean = V((math.cos(a), math.sin(a), 0.0)) * (0.0 if i == 0 else 0.12 * h)
        top = V((x, y, h)) + lean
        base = V((x, y, 0.0))
        r0 = 0.12 + h * 0.03
        stalks.tube([base + V((0, 0, -0.02)), base + V((0, 0, 0.12)), base + (top - base) * 0.5, top - V((0, 0, R * 0.25))],
                    [r0 * 1.9, r0 * 1.5, r0, r0 * 0.9], "Stalk", n=12, per=3, cap0="flat", cap1=None,
                    prof=lambda u, v: 1.0 + 0.04 * math.sin(u * TAU * 7))
        ring_z = top.z - R * 0.45
        stalks.lathe([(r0 * 0.95, ring_z), (r0 * 1.8, ring_z - 0.08), (r0 * 1.7, ring_z - 0.12), (r0 * 0.9, ring_z - 0.04)], "Stalk",
                     n=14, per=1, M=K.xform((top.x, top.y, 0)), cap=False, lod=False)
        cap = caps.lathe([(0.0, -0.06), (R * 0.4, -0.08), (R * 0.85, -0.06), (R * 1.0, 0.0), (R * 0.98, R * 0.22), (R * 0.75, R * 0.48),
                    (R * 0.35, R * 0.6), (0.0, R * 0.62)], "Skin", n=24, per=2, M=K.xform(top),
                   k=lambda u, v: 1.0 + 0.03 * math.sin(u * TAU * 5 + i))
        for g in range(18):   # gills
            ga = g / 18 * TAU
            d = V((math.cos(ga), math.sin(ga), 0.0))
            caps.sheet(lambda u, v, d=d, top=top: top + d * (R * (0.18 + 0.78 * u)) + V((0, 0, -0.06 - 0.08 * v * math.sin(math.pi * u))),
                       "Skin", nu=3, nv=1, thick=0.012, lod=False)
        for (p, nrm) in K.surface_points(cap, 7 + int(R * 8), seed=i * 7, where=lambda p, n: n.z > 0.35):
            spots.ellipsoid(p, (0.04 + rnd.uniform(0, 0.03), 0.04 + rnd.uniform(0, 0.03), 0.02), "Glow", seg=8, rings=4,
                            rot=K.aim(nrm))
    K.finish(tex=512, ground=True)


# ================================================================== cactus
def cactus():
    """Ribbed column cactus: a trunk and two upturned arms with deep ribs, areoles with spine tufts
    along the ribs, a woody base and glowing flower buds at the tips."""
    K.begin("creature_cactus", seed=23)
    K.mat("Skin", K.skin(back=0.75, belly=0.95, mottle=0.25, mottle_scale=3.0, wrinkle=0.5, pores=0.5, stripes=0.15, stripe_scale=8.0,
                         stripe_axis=(0, 0, 1)), rough=0.5)
    K.mat("Spine", K.keratin((0.86, 0.82, 0.7), rings=0.1), rough=0.5)
    K.mat("Bark", K.bark(back=0.9, belly=0.9, color=(0.34, 0.27, 0.2)), rough=0.85)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 14.0), glow=True)
    ribs = 12
    body = K.Part("Body", tris=4200)
    trunk = [(0, 0, -0.05), (0.02, 0, 0.8), (-0.02, 0.01, 1.6), (0, 0, 2.3)]
    arms = [[(0.15, 0, 0.95), (0.6, 0, 1.0), (0.85, 0, 1.3), (0.86, 0, 1.95)], [(-0.15, 0, 1.35), (-0.62, 0, 1.4), (-0.9, 0, 1.75), (-0.9, 0, 2.38)]]
    els = K.chain(trunk, [0.38, 0.37, 0.35, 0.3], k=4.0)
    for arm in arms:
        els += K.chain(arm, [0.2, 0.21, 0.21, 0.19], k=4.0)
    cb = body.blob(els, "Skin", res=0.03, tris=None)
    K.groove(cb, [trunk] + [arm[1:] for arm in arms], count=ribs, amp=0.045, mode="ribs")
    K.decimate(cb, 3000)
    body.lathe([(0.0, -0.02), (0.5, -0.02), (0.46, 0.08), (0.4, 0.22), (0.0, 0.25)], "Bark", n=20, per=2)
    spines = K.Part("Spines", uv=0.2, tris=1300)
    # areoles: spine tufts along the rib crests of the trunk
    for k in range(ribs):
        a = k / ribs * TAU
        for j in range(6):
            z = 0.4 + j * 0.3
            p = V((math.cos(a) * 0.4, math.sin(a) * 0.4, z))
            d = V((math.cos(a), math.sin(a), 0.25))
            spines.horn(p, d, 0.12, 0.008, "Spine", n=3, per=1, lod=False)
    tips = K.Part("Tips", uv=0.6, tris=900)
    for x, z, r in ((0, 2.6, 0.16), (0.86, 2.13, 0.12), (-0.9, 2.56, 0.13)):
        for k in range(5):
            a = k / 5 * TAU
            d = V((math.cos(a), math.sin(a), 1.2))
            tips.petal(V((x, 0, z - 0.06)), d, "Glow", length=r * 1.6, width=r, cup=0.03, curl=0.02, thick=0.02, nu=5, nv=4)
        tips.ellipsoid((x, 0, z), r * 0.6, "Glow", seg=10, rings=6)
    K.finish(tex=512, ground=True)


# ================================================================== worm
def worm():
    """Tube-worm colony on a mound of mineral crust: ringed chitin tubes with flared lips, glowing
    feathery gill plumes on the open ones (Body), two tubes closed."""
    K.begin("creature_worm", seed=29)
    K.mat("Stalk", K.bark(back=0.95, belly=0.9, fibre=0.35, axis=(1.0, 1.0, 0.3), ridges=0.6, ridge_scale=14.0, knots=0.0,
                          color=(0.9, 0.86, 0.78)), rough=0.55)
    K.mat("Rock", K.stone(color=(0.24, 0.21, 0.2), cracks=0.5, grain=0.8, scale=0.6), rough=0.9)
    K.mat("Glow", K.glow_veins(0.9, 0.35, 22.0), glow=True)
    rnd = random.Random(7)
    tubes = K.Part("Tubes", tris=3200)
    tubes.blob([K.ellip((0.1, 0.0, 0.02), 0.32, (2.2, 1.9, 0.6)), K.ball((0.4, 0.3, 0.12), 0.25), K.ball((-0.25, -0.2, 0.1), 0.22)],
               "Rock", res=0.04, tris=500, wobble=0.04, wobble_scale=6.0)
    plumes = K.Part("Body", tris=2600)
    for k in range(8):
        a = rnd.uniform(0, TAU)
        d = 0.0 if k == 0 else rnd.uniform(0.25, 0.8)
        h = rnd.uniform(1.0, 2.1)
        x, y = math.cos(a) * d, math.sin(a) * d
        lean = V((rnd.uniform(-0.12, 0.12), rnd.uniform(-0.12, 0.12), 0))
        pts = [V((x, y, 0.0)), V((x, y, h * 0.35)) + lean * 0.3, V((x, y, h * 0.7)) + lean * 0.8, V((x, y, h)) + lean]
        r = 0.1 + rnd.uniform(-0.015, 0.02)
        tubes.tube(pts, [r * 1.15, r, r, r * 1.08], "Stalk", n=12, per=4, cap0="flat", cap1=None,
                   prof=lambda u, v: 1.0 + 0.07 * max(0.0, math.sin(v * 40)) ** 4)
        top = pts[-1]
        tubes.lathe([(r * 1.05, -0.02), (r * 1.25, 0.03), (r * 1.18, 0.05), (r * 0.82, 0.01), (r * 0.8, -0.1)], "Stalk", n=12, per=1,
                    M=K.xform(top), cap=False, lod=False)
        if k in (3, 6):
            tubes.ellipsoid(top + V((0, 0, -0.02)), (r * 0.85, r * 0.85, 0.04), "Stalk", seg=10, rings=5)   # closed
            continue
        plumes.tube([top - V((0, 0, 0.1)), top + V((0, 0, 0.1)), top + V((0, 0, 0.24))], [r * 0.6, r * 0.9, r * 0.3], "Glow", n=8, per=2)
        for j in range(14):   # gill lamellae fanning out
            ja = j / 14 * TAU
            dd = V((math.cos(ja), math.sin(ja), 1.4 + 0.3 * math.sin(j * 1.7)))
            plumes.petal(top + V((0, 0, 0.08)), dd, "Glow", length=0.26 + 0.05 * math.sin(j * 2.3), width=0.07, cup=0.01, curl=-0.05,
                         thick=0.01, nu=5, nv=2, lod=False)
    K.finish(tex=512, ground=True)


# ================================================================== ooze
def ooze():
    """Viscous slime: a see-through, glossy blob flowing out in pseudopods and drips, with glowing
    nuclei and bubbles suspended inside."""
    K.begin("creature_ooze", seed=31)
    K.mat("Skin", K.gel(base=0.95, veins=0.25, vein_scale=3.0, specks=0.3, depth=0.3), rough=0.06, alpha=0.82, cavity=0.15)
    K.mat("Glow", K.glow_veins(0.85, 0.4, 12.0), glow=True)
    rnd = random.Random(5)
    body = K.Part("Body", tris=2600)
    els = [K.ellip((0, 0, 0.55), 0.55, (1.2, 1.0, 1.1)), K.ellip((0.08, 0.1, 0.16), 0.6, (1.55, 1.35, 0.32)),
           K.ellip((-0.25, -0.15, 0.7), 0.3, (1.0, 1.0, 0.8))]
    for k in range(5):   # slumped lobes and short pseudopods
        a = k / 5 * TAU + rnd.uniform(-0.4, 0.4)
        d = V((math.cos(a), math.sin(a), 0))
        reach = rnd.uniform(0.75, 1.05)
        els += K.chain([d * 0.55 + V((0, 0, 0.22)), d * reach + V((0, 0, 0.1))], [0.3, 0.16], k=2.5)
    for k in range(3):   # drips running down the sides
        a = rnd.uniform(0, TAU)
        d = V((math.cos(a), math.sin(a), 0))
        els.append(K.ellip(d * 0.68 + V((0, 0, 0.45)), 0.1, (1.0, 1.0, 2.2), k=2.5))
    body.blob(els, "Skin", res=0.035, tris=2000, wobble=0.025, wobble_scale=2.5)
    for k in range(12):   # surface bubbles
        p = V((rnd.uniform(-0.8, 0.8), rnd.uniform(-0.6, 0.6), 0))
        hit = K.on_surface(body.pieces[0], p + V((0, 0, 3)), (0, 0, -1))
        if hit:
            body.ellipsoid(hit[0], 0.03 + rnd.uniform(0, 0.03), "Skin", seg=10, rings=6, lod=False)
    core = K.Part("Core", uv=0.6, tris=1200)
    core.blob([K.ball((0, 0, 0.58), 0.22), K.ball((0.14, 0.05, 0.68), 0.13), K.ball((-0.1, -0.08, 0.46), 0.1)], "Glow", res=0.025, tris=450)
    for k in range(9):   # floating nuclei
        core.ellipsoid((rnd.uniform(-0.55, 0.55), rnd.uniform(-0.45, 0.45), rnd.uniform(0.2, 0.65)), 0.04 + rnd.uniform(0, 0.04), "Glow",
                       seg=10, rings=6)
    K.finish(tex=512, ground=True)


# ================================================================== leviathan
def leviathan():
    """Colossal hunched walker (species scale 10): a long humped body whose ribs and dorsal plates
    show through folded skin, glowing flank pores, a drooping head with a cluster of glowing eyes
    and a beard of tentacles, and six spindly, knobbed legs (Leg_0..Leg_5, even = left)."""
    K.begin("creature_leviathan", seed=37)
    K.mat("Skin", K.skin(back=0.55, belly=1.0, mottle=0.35, mottle_scale=1.0, wrinkle=0.8, pores=0.6, scale=1.8, stripes=0.2,
                         stripe_scale=1.6, stripe_axis=(0, 1, 0)), rough=0.6, bump=1.3)
    K.mat("Dark", K.keratin((0.16, 0.14, 0.18), rings=0.3, ring_scale=8.0), rough=0.5)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 4.0), glow=True)
    spine = [(0, 3.3, 1.75), (0, 2.6, 2.3), (0, 1.8, 2.85), (0, 0.9, 3.22), (0, -0.1, 3.28), (0, -1.0, 3.0), (0, -1.65, 2.5),
             (0, -2.1, 2.0)]
    rr = [0.05, 0.42, 0.64, 0.74, 0.7, 0.56, 0.4, 0.3]
    body = K.Part("Body", tris=3600)
    els = []
    P = K.catmull(spine, 2)
    R = K.resample(rr, len(P))
    for i in range(len(P) - 1):
        els.append(K.ellip((P[i] + P[i + 1]) / 2, (R[i] + R[i + 1]) / 2, (1.0, 1.25, 0.85), k=2.6))
    hc = V((0, -2.5, 1.75))
    els += [K.ellip(hc, 0.5, (1.0, 1.35, 0.9), rot=(0.6, 0, 0)), K.ellip(hc + V((0, -0.45, -0.25)), 0.3, (1.1, 1.0, 0.8), rot=(0.6, 0, 0))]
    for yh in (-1.2, 0.05, 1.3):   # leg sockets
        zs = min(P, key=lambda p: abs(p.y - yh)).z
        for s in (1, -1):
            els.append(K.ball((s * 0.5, yh, zs - 0.25), 0.28))
    body.blob(els, "Skin", res=0.06, tris=2000, wobble=0.04, wobble_scale=1.5)
    for i in range(2, len(P) - 2):   # ribs under the skin
        if i % 2:
            continue
        c, r = P[i], R[i]
        body.tube([c + V((-r * 0.95, 0, -r * 0.35)), c + V((-r * 1.02, 0, r * 0.3)), c + V((0, 0, r * 0.93)), c + V((r * 1.02, 0, r * 0.3)),
                   c + V((r * 0.95, 0, -r * 0.35))], 0.07, "Skin", n=6, per=3)
        body.horn(c + V((0, 0, r * 0.82)), (0, 0.55, 0.9), 0.5 * r / 0.7, 0.14 * r / 0.7, "Dark", n=6, per=2)
    for i in range(3, len(P) - 3, 2):   # glowing flank pores
        for s in (1, -1):
            body.ellipsoid(P[i] + V((s * R[i] * 0.86, 0, -R[i] * 0.3)), (0.04, 0.09, 0.07), "Glow", seg=8, rings=5)
    R6 = Euler((0.6, 0, 0)).to_matrix()
    eyes = [(0, 0.14, 0.15), (-0.2, 0.25, 0.11), (0.2, 0.25, 0.11), (-0.11, 0.46, 0.085), (0.11, 0.46, 0.085),
            (-0.36, 0.08, 0.08), (0.36, 0.08, 0.08), (0, 0.6, 0.065), (-0.27, -0.1, 0.06), (0.27, -0.1, 0.06)]
    hr = (0.5, 0.72, 0.46)
    for dx, dz, r in eyes:
        d = V((dx, -1.0, dz))
        t = 1.0 / math.sqrt((d.x / hr[0]) ** 2 + (d.y / (hr[1] * 0.94)) ** 2 + (d.z / hr[2]) ** 2)
        p = hc + R6 @ (d * t)
        body.ellipsoid(p, r, "Glow", seg=10, rings=6)
        body.lathe([(r * 0.95, -r * 0.2), (r * 1.35, 0.0), (r * 1.2, r * 0.35), (r * 0.9, r * 0.3)], "Skin", n=10, per=1,
                   M=K.xform(p, K.aim(R6 @ V((dx, -1.0, dz)))), cap=False)
    base = hc + R6 @ V((0, -0.25, -0.3))
    for k in range(9):   # beard of tentacles
        a = k / 9 * TAU + 0.2
        ox, oy = math.cos(a) * 0.22, math.sin(a) * 0.16
        L = 1.05 + 0.25 * math.sin(k * 2.3)
        p0 = base + V((ox, oy, 0))
        cc = [p0, p0 + V((ox * 0.6, oy * 0.6 - 0.08, -L * 0.35)), p0 + V((ox * 1.1, oy * 0.8 - 0.04, -L * 0.7)),
              p0 + V((ox * 1.3 + 0.05 * math.sin(k * 3.1), oy - 0.1, -L * 0.95)), p0 + V((ox * 1.15, oy - 0.27, -L * 1.06))]
        body.tube(cc, [0.08, 0.065, 0.05, 0.03, 0.012], "Skin", n=7, per=3, prof=lambda u, v: 1.0 + 0.12 * max(0, math.sin(v * 30)) ** 6)
        body.ellipsoid(cc[-1], 0.04, "Glow", seg=6, rings=4)
    idx = 0
    for yh, fy in ((-1.2, -1.0), (0.05, 0.0), (1.3, 1.0)):
        zs = min(P, key=lambda p: abs(p.y - yh)).z
        for s in (1, -1):
            hip = V((s * 0.5, yh, zs - 0.25))
            knee = V((s * 1.3, yh + fy * 0.35, hip.z + 0.65))
            ank = V((s * 2.15, yh + fy * 0.8, 0.5))
            foot = V((s * 2.42, yh + fy * 1.05, 0.0))
            leg = K.Part("Leg_%d" % idx, pivot=hip, uv=0.7, tris=620)
            leg.limb([hip, knee, ank, foot], [0.17, 0.12, 0.07, 0.05], "Skin", style="flesh", n=9, per=4, bulge=0.3)
            for p, r in ((knee, 0.14), (ank, 0.09)):
                leg.ellipsoid(p, r, "Skin", seg=10, rings=6)
                leg.ellipsoid(p + V((s * r * 0.6, 0, r * 0.5)), r * 0.45, "Glow", seg=8, rings=5)
            for c in (-1, 0, 1):   # toes
                leg.horn(foot + V((0, 0, 0.04)), V((s * 0.4, fy * 0.3 + c * 0.5, -0.3)), 0.22, 0.04, "Dark", n=5, per=2)
            idx += 1
    K.finish(tex=1024, ground=True)


# ================================================================== eye flower
def eye_flower():
    """A fleshy stalk with broad leaves and a bulb (Head, pivot at the stalk top) of thick lid petals
    around one great glossy eye: a veined sclera, a glowing iris ring and a deep pupil."""
    K.begin("creature_eye_flower", seed=41)
    K.mat("Skin", K.skin(back=0.7, belly=1.0, mottle=0.3, mottle_scale=5.0, wrinkle=0.45, pores=0.4, spots=0.25, spot_scale=12.0), rough=0.5)
    K.mat("Stalk", K.bark(back=0.95, belly=0.9, fibre=0.5, axis=(1.0, 1.0, 0.2), ridges=0.3, knots=0.0, color=(0.16, 0.3, 0.2)), rough=0.55)
    K.mat("Leaf", K.membrane(base=0.95, veins=0.35, vein_scale=5.0, color=(0.13, 0.32, 0.16)), rough=0.5)
    K.mat("Eye", K.eyeball(iris=(0.05, 0.05, 0.05), pupil="round", sclera=(0.92, 0.88, 0.84)), rough=0.05, cavity=0.0)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 30.0), glow=True)
    st = K.Part("Stalk", tris=2200)
    pts = [(0, 0, 0), (0.07, 0.03, 0.45), (-0.06, 0.05, 1.0), (0.04, 0.0, 1.55), (0, 0, 2.02)]
    st.tube(pts, [0.11, 0.085, 0.07, 0.06, 0.065], "Stalk", n=12, per=4, cap0="flat", cap1=None,
            prof=lambda u, v: 1.0 + 0.05 * math.sin(u * TAU * 5 + v * 9))
    st.lathe([(0.0, 0.0), (0.34, 0.0), (0.22, 0.07), (0.1, 0.16), (0.0, 0.18)], "Stalk", n=14, per=2)
    for a, z, L in ((0.3, 0.06, 0.8), (2.4, 0.08, 0.7), (4.3, 0.05, 0.75), (1.3, 0.95, 0.5), (3.6, 1.45, 0.38)):
        d = V((math.cos(a), math.sin(a), 0))
        st.petal(V((0.0, 0.0, z)) + d * 0.06, d + V((0, 0, 0.45)), "Leaf", length=L, width=L * 0.45, cup=0.05, curl=-0.22 * L,
                 thick=0.025, nu=10, nv=5)
    head = K.Part("Head", pivot=(0, 0, 2.0), uv=1.6, tris=2400)
    top = V((0, 0, 2.0))
    for k in range(5):   # sepals
        a = k / 5 * TAU + 0.3
        d = V((math.cos(a), math.sin(a), 0))
        head.petal(top + d * 0.04, d + V((0, 0, 1.2)), "Skin", length=0.34, width=0.18, cup=0.04, curl=0.06, thick=0.03, nu=6, nv=4)
    head.blob([K.ellip((0, 0.06, 2.27), 0.29, (1.0, 1.0, 1.04)), K.ellip((0, 0.0, 2.1), 0.14, (1.0, 1.0, 1.0))], "Skin", res=0.025, tris=600)
    ec = V((0, -0.12, 2.27))
    head.eye(ec, 0.235, (0, -1, 0), "Eye", seg=24, rings=14)
    head.lathe([(0.11, -0.005), (0.135, 0.0), (0.12, 0.012), (0.075, 0.01)], "Glow", n=24, per=1, M=K.xform(ec + V((0, -0.205, 0)), K.aim((0, -1, 0))),
               cap=False)   # the glowing iris ring on the cornea
    for k in range(8):   # lid petals around the eye
        a = k / 8 * TAU + TAU / 16
        rd = V((math.cos(a), 0, math.sin(a)))
        head.petal(ec + rd * 0.2 + V((0, 0.05, 0)), rd + V((0, -0.55, 0)), "Skin", length=0.34, width=0.2, cup=0.05, curl=0.1,
                   up=(0, -1, 0), thick=0.035, nu=7, nv=5)
    K.finish(tex=512, ground=True)


# ================================================================== flesh tree
def flesh_tree():
    """A sinewy, twisted trunk of muscle bundles with gripping roots and dark veins; five branches
    curl up like fingers around a cluster of translucent glowing pods (Pulse) with seeds inside."""
    K.begin("creature_flesh_tree", seed=43)
    K.mat("Skin", K.bark(back=0.75, belly=0.95, fibre=0.8, axis=(1.0, 1.0, 0.3), ridges=0.45, ridge_scale=6.0, knots=0.35), rough=0.45,
          bump=1.3)
    K.mat("Vein", K.flat((0.3, 0.05, 0.12), 0.25), rough=0.3)
    K.mat("Glow", K.glow_veins(0.85, 0.4, 9.0), glow=True)
    trunk = K.Part("Trunk", tris=4800)
    rib = lambda u, v: 1.0 + 0.1 * math.cos(u * TAU * 6) + 0.04 * math.cos(u * TAU * 13)  # noqa: E731
    trunk.tube([(0, 0, -0.1), (0.12, 0.05, 0.7), (-0.12, 0.12, 1.5), (0.06, -0.06, 2.2), (0, 0, 2.7)], [0.62, 0.42, 0.34, 0.3, 0.26],
               "Skin", n=30, per=5, twist=1.2, prof=rib, cap0="flat")
    for k in range(6):   # roots
        a = k / 6 * TAU + 0.4
        d = V((math.cos(a), math.sin(a), 0))
        trunk.tube([d * 0.25 + V((0, 0, 0.6)), d * 0.7 + V((0, 0, 0.28)), d * 1.15 + V((0, 0, 0.06)), d * 1.6 + V((0, 0, -0.08))],
                   [0.22, 0.16, 0.1, 0.03], "Skin", n=12, per=4, twist=0.8, prof=lambda u, v: 1.0 + 0.12 * math.cos(u * TAU * 4))
    for k in range(5):   # finger branches
        a = k / 5 * TAU + 0.15
        d = V((math.cos(a), math.sin(a), 0))
        trunk.tube([V((0, 0, 2.45)) + d * 0.12, d * 0.75 + V((0, 0, 2.85)), d * 1.15 + V((0, 0, 3.45)), d * 0.95 + V((0, 0, 4.0)),
                    d * 0.45 + V((0, 0, 4.22))], [0.2, 0.15, 0.11, 0.07, 0.02], "Skin", n=12, per=4, twist=1.0,
                   prof=lambda u, v: 1.0 + 0.12 * math.cos(u * TAU * 4))
    rnd = random.Random(4)
    for k in range(7):   # dark veins wound round the trunk
        a0 = rnd.uniform(0, TAU)
        pts = []
        for j in range(7):
            f = j / 6
            r = 0.6 - 0.32 * f
            a = a0 + f * 2.2
            pts.append(V((math.cos(a) * r * 1.02, math.sin(a) * r * 1.02, 0.1 + f * 2.4)))
        trunk.tube(pts, [0.04, 0.035, 0.03, 0.025, 0.02, 0.015, 0.01], "Vein", n=5, per=3, lod=False)
    pulse = K.Part("Pulse", pivot=(0, 0, 3.3), uv=1.0, tris=2400)
    pods = [(V((0, 0, 3.35)), 0.42)]
    for k in range(7):
        a = k / 7 * TAU + rnd.uniform(-0.2, 0.2)
        pods.append((V((math.cos(a) * 0.46, math.sin(a) * 0.46, 3.35 + rnd.uniform(-0.3, 0.35))), rnd.uniform(0.18, 0.27)))
    for c, r in pods:
        pulse.ellipsoid(c, (r, r, r * 1.12), "Glow", seg=16, rings=10, rot=(rnd.uniform(-0.3, 0.3), rnd.uniform(-0.3, 0.3), 0),
                        k=lambda u, v: 1.0 + 0.06 * math.cos(u * TAU * 6) * math.sin(v * math.pi))
        for j in range(5):   # a fleshy calyx cupping the pod
            a = j / 5 * TAU + r * 10
            d = V((math.cos(a), math.sin(a), 0.0))
            pulse.petal(c + d * r * 0.45 - V((0, 0, r * 0.85)), d + V((0, 0, 0.9)), "Skin", length=r * 0.65, width=r * 0.6, cup=r * 0.12,
                        curl=r * 0.2, thick=0.025, nu=4, nv=3)
    K.finish(tex=1024, ground=True)


# ================================================================== void jelly
def void_jelly():
    """Floating giant jellyfish (species scale 6), origin = bell centre: a see-through lobed bell with
    lappets, glowing radial canals, spots and rim, frilled oral arms and long tendrils."""
    K.begin("creature_void_jelly", seed=47)
    K.mat("Skin", K.gel(base=0.95, veins=0.35, vein_scale=3.0, specks=0.25), rough=0.1, alpha=0.6, cavity=0.2)
    K.mat("SkinArm", K.gel(base=0.85, veins=0.45, vein_scale=8.0, specks=0.35), rough=0.25)
    K.mat("Glow", K.glow_veins(0.85, 0.35, 7.0), glow=True)
    body = K.Part("Body", tris=7400)
    n = 40
    prof = [(0.0, -0.08), (0.45, -0.14), (0.85, -0.28), (1.15, -0.42), (1.3, -0.52), (1.42, -0.44), (1.45, -0.22), (1.36, 0.08),
            (1.14, 0.38), (0.78, 0.62), (0.38, 0.74), (0.0, 0.78)]
    body.lathe(prof, "Skin", n=n, per=2, k=lambda u, v: 1.0 + (0.07 * math.cos(8 * u * TAU) if 0.25 <= v <= 0.55 else 0.0) +
               (0.03 * abs(math.sin(32 * u * math.pi)) if v < 0.4 else 0.0))
    body.lathe([(1.36, -0.55), (1.49, -0.52), (1.5, -0.42), (1.41, -0.45)], "Glow", n=n, per=1, cap=False,
               k=lambda u, v: 1.0 + 0.07 * math.cos(8 * u * TAU))
    for k in range(24):   # glowing radial canals inside the bell
        a = k / 24 * TAU
        pts = [(0.15 * math.cos(a), 0.15 * math.sin(a), 0.6), (0.7 * math.cos(a), 0.7 * math.sin(a), 0.48),
               (1.15 * math.cos(a), 1.15 * math.sin(a), 0.12), (1.3 * math.cos(a), 1.3 * math.sin(a), -0.36)]
        body.tube(pts, 0.02, "Glow", n=4, per=3)
    for k in range(8):
        a = k / 8 * TAU + TAU / 16
        nrm = V((math.cos(a) * 0.55, math.sin(a) * 0.55, 0.83)).normalized()
        body.ellipsoid((math.cos(a) * 0.95, math.sin(a) * 0.95, 0.52), (0.13, 0.13, 0.045), "Glow", seg=10, rings=6, rot=K.aim(nrm))
    for k in range(4):   # gonads
        a = k / 4 * TAU + 0.4
        pts = [(0.45 * math.cos(a + d), 0.45 * math.sin(a + d), 0.15) for d in (-0.5, -0.2, 0.1, 0.4)]
        body.tube(pts, [0.06, 0.1, 0.1, 0.06], "Glow", n=8, per=3)
    rnd = random.Random(47)
    for k in range(20):   # tendrils
        a = k / 20 * TAU + 0.15
        d, t = V((math.cos(a), math.sin(a), 0)), V((-math.sin(a), math.cos(a), 0))
        L = 1.8 + 0.3 * math.sin(k * 1.7)
        tc = [d * 1.3 + V((0, 0, -0.48))]
        for s in range(1, 6):
            f = s / 5
            tc.append(d * (1.3 - 0.3 * f) + t * 0.15 * math.sin(f * 5 + k) + V((0, 0, -0.48 - L * f)))
        body.tube(tc, [0.035, 0.03, 0.022, 0.016, 0.01, 0.0], "SkinArm", n=5, per=3, prof=lambda u, v: 1.0 + 0.3 * max(0, math.sin(v * 60)) ** 4)
    for k in range(4):   # frilled oral arms

        def arm(u, v, a=k / 4 * TAU + 0.4):
            ang = a + u * 1.6
            r = 0.16 + 0.05 * math.sin(u * 8)
            c = V((r * math.cos(ang), r * math.sin(ang), -0.1 - 1.45 * u))
            out = V((math.cos(ang), math.sin(ang), 0.0))
            return c + out * (v * 2 - 1) * 0.24 * (1 - 0.5 * u) + V((0, 0, 0.06 * math.sin((v * 2 - 1) * 8 + u * 18)))
        body.sheet(arm, "SkinArm", nu=20, nv=5, thick=0.03)
    K.finish(tex=1024, ground=False)


# ================================================================== sentinel
def sentinel():
    """Ancient stone guardian, carved rather than built of blocks: a chipped plinth with glowing glyph
    inlays, a robed and armoured figure — pleated skirt, a broad chest, layered pauldrons, a cape
    falling behind — whose gauntleted hands rest on a planted sword with a glowing fuller, and a
    crested helm (Head, pivot at the neck) with a glowing eye slit. Weathered: cracks, chips, lichen."""
    K.begin("creature_sentinel", seed=53)
    K.mat("Skin", K.stone(color=(0.92, 0.9, 0.86), cracks=0.6, lichen=0.35, grain=0.6, scale=1.0), rough=0.85, bump=1.4)
    K.mat("Groove", K.stone(color=(0.14, 0.13, 0.15), cracks=0.2, grain=0.4), rough=0.9)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 8.0), glow=True)
    body = K.Part("Body", tris=5000)
    B = body.block
    B((0, 0, 0.3), (1.6, 1.5, 0.6), "Skin", bevel=0.06, chip=0.03, seed=1)
    B((0, 0, 0.68), (1.36, 1.26, 0.16), "Skin", bevel=0.04, chip=0.02, seed=2)
    for z in (0.12, 0.5):
        B((0, -0.752, z), (1.36, 0.02, 0.035), "Groove", bevel=0.0)
    for x in (-0.68, 0.68):
        B((x, -0.752, 0.31), (0.035, 0.02, 0.4), "Groove", bevel=0.0)
    for k, (w, h) in enumerate(((0.06, 0.14), (0.14, 0.05), (0.06, 0.06), (0.14, 0.05), (0.06, 0.14))):
        B((-0.4 + k * 0.2, -0.756, 0.31), (w, 0.02, h), "Glow", bevel=0.004, segments=1)
    # pleated skirt over the hips
    body.lathe([(0.0, 0.76), (0.5, 0.76), (0.47, 0.9), (0.4, 1.1), (0.34, 1.28), (0.0, 1.3)], "Skin", n=40, per=2,
               M=K.xform((0, 0.02, 0), scale=(1.0, 0.8, 1.0)), k=lambda u, v: 1.0 + 0.06 * abs(math.sin(u * TAU * 9)) * (1 - v))
    # torso: belly, broad chest, shoulders — carved as one mass, a little worn
    body.blob([K.ellip((0, 0.0, 1.38), 0.3, (1.15, 0.85, 0.9)), K.ellip((0, 0.0, 1.8), 0.4, (1.25, 0.75, 0.85)),
               K.ellip((0, 0.03, 2.08), 0.3, (1.6, 0.85, 0.5))], "Skin", res=0.035, tris=900, wobble=0.012, wobble_scale=5.0)
    for k in range(3):   # armour bands across the belly
        z = 1.3 + k * 0.11
        body.lathe([(0.0, z - 0.03), (0.37 - k * 0.01, z - 0.03), (0.39 - k * 0.01, z), (0.37 - k * 0.01, z + 0.03), (0.0, z + 0.03)], "Skin",
                   n=24, per=1, M=K.xform((0, 0.0, 0), scale=(1.0, 0.72, 1.0)))
    body.tube([(-0.3, -0.27, 2.05), (0, -0.33, 1.98), (0.3, -0.27, 2.05)], 0.03, "Groove", n=5, per=3)   # collar line
    body.lathe([(0.0, -0.02), (0.1, -0.02), (0.11, 0.0), (0.1, 0.02), (0.0, 0.025)], "Glow", n=16, per=1,
               M=K.xform((0, -0.3, 1.82), K.aim((0, -1, 0.15))))   # chest emblem

    def cape(u, v):
        x = (v * 2 - 1) * (0.5 + 0.18 * u)
        return (x, 0.28 + 0.1 * u + 0.05 * math.sin(v * TAU * 3) * u, 2.1 - 1.32 * u)
    body.sheet(cape, "Skin", nu=10, nv=14, thick=0.06)
    grip = V((0, -0.5, 1.36))
    for s in (-1, 1):   # layered pauldrons, arms, gauntlets on the grip
        sh = V((s * 0.6, 0.02, 2.08))
        for j in range(3):
            body.lathe([(0.0, 0.0), (0.26 - j * 0.03, 0.0), (0.25 - j * 0.03, 0.06), (0.18 - j * 0.03, 0.14), (0.0, 0.17)], "Skin", n=20, per=2,
                       M=K.xform(sh + V((s * 0.03 * j, 0, 0.06 - j * 0.07)), (0, s * 0.5, 0), (1.0, 1.1, 0.9)))
        el = V((s * 0.66, -0.2, 1.6))
        wr = V((s * 0.17, -0.47, 1.4))
        body.limb([sh + V((0, 0, -0.05)), el, wr], [0.13, 0.11, 0.09], "Skin", style="flesh", n=12, per=3, bulge=0.15)
        body.ellipsoid(el, 0.13, "Skin", seg=14, rings=8)
        body.blob([K.ellip(wr + V((s * 0.01, -0.03, -0.01)), 0.1, (1.0, 1.2, 1.15)), K.ellip(grip + V((s * 0.09, 0.0, 0.03)), 0.09, (1.1, 1.2, 1.2))],
                  "Skin", res=0.02, tris=260)
    body.ellipsoid(grip + V((0, 0, 0.17)), (0.07, 0.07, 0.06), "Skin", seg=12, rings=8)   # pommel
    body.tube([grip + V((0, 0, 0.1)), grip + V((0, 0, -0.12))], 0.045, "Skin", n=10, per=1)
    body.tube([grip + V((-0.3, 0, -0.16)), grip + V((0, 0, -0.14)), grip + V((0.3, 0, -0.16))], [0.035, 0.05, 0.035], "Skin", n=8, per=3)
    blade = body.block((0, -0.5, 0.98), (0.16, 0.05, 0.46), "Skin", bevel=0.015, chip=0.004, seed=32)
    del blade
    B((0, -0.528, 0.98), (0.03, 0.01, 0.34), "Glow", bevel=0.003, segments=1)
    head = K.Part("Head", pivot=(0, 0, 2.28), uv=1.5, tris=1900)
    head.tube([(0, 0, 2.2), (0, 0, 2.42)], 0.12, "Skin", n=12, per=1)
    head.blob([K.ellip((0, -0.02, 2.64), 0.24, (0.95, 1.0, 1.08)), K.ellip((0, -0.16, 2.55), 0.15, (1.1, 0.8, 0.9))], "Skin", res=0.022,
              tris=800, wobble=0.006, wobble_scale=8.0)
    head.tube([(-0.2, -0.2, 2.68), (0, -0.27, 2.7), (0.2, -0.2, 2.68)], [0.045, 0.05, 0.045], "Skin", n=8, per=3)   # brow ridge
    head.tube([(-0.13, -0.235, 2.62), (0, -0.255, 2.62), (0.13, -0.235, 2.62)], 0.022, "Glow", n=6, per=3)   # the eye slit
    head.tube([(0, -0.21, 2.52), (0, -0.24, 2.42)], 0.012, "Groove", n=5, per=1)
    head.sheet(lambda u, v: (0.0, -0.2 + 0.5 * u, 2.86 + 0.18 * math.sin(math.pi * u) * v + 0.05 * u), "Skin", nu=8, nv=3, thick=0.06)   # crest
    for s in (-1, 1):   # cheek guards
        head.sheet(lambda u, v, s=s: (s * (0.2 + 0.02 * v), -0.12 + 0.16 * v, 2.62 - 0.2 * u), "Skin", nu=4, nv=3, thick=0.04)
    K.finish(tex=1024, ground=True)


ALL = (beetle, mantis, drake, manta, jelly, flower, mushroom, cactus, worm, ooze, leviathan, eye_flower, flesh_tree, void_jelly, sentinel)

if __name__ == "__main__":
    wanted = set(sys.argv[1:])
    for fn in ALL:
        if not wanted or fn.__name__ in wanted:
            fn()
    K.summary()
