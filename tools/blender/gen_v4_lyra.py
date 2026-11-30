"""The twelve Lyra creatures (spec v4 §6), rebuilt in v4.2 as detailed organic models (spec v4.2 §6.1).

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v4_lyra.py [name ...]   (no arguments = all)
Then import in Godot once (see gen_creatures.py).

Built with tools/blender/creature_kit.py like gen_creatures.py: smooth metaball / lofted anatomy, a
baked albedo + normal atlas, vertex ambient occlusion and a one-piece far LOD (creature_<name>_lod.glb).
Original designs. Conventions: metres, +Z up, models face Blender -Y (Godot +Z), feet / base at z = 0
(floaters: the waterline at z = 0). "Skin*" materials take the species colour, "Glow*" the glow colour,
other names keep their baked colour. Animated parts keep the v4 names and pivots
(game/scripts/creatures/creature.gd):
  Leg_0..Leg_n  swung about local X (walkers)      Wing_L / Wing_R  flapped about local Z (fliers)
  Head          turned toward the explorer           Pulse            breathes in and out
  creature_lantern_crab   Thalassia shore crab with a glowing lure           Leg_0..Leg_5 (even = left, +X)
  creature_sail_siphon    floating colony: gas float, crimped sail, polyps     (floats at z = 0)
  creature_spire_kelp     kelp towers on a gripping holdfast                   Pulse (the air bladders)
  creature_reef_lancer    armoured, needle-snouted amphibian with gill frills  Leg_0..Leg_3, Head
  creature_crater_urchin  ringed spines with glowing tips, tube feet
  creature_shard_kite     glider with faceted crystal wings                    Wing_L (+X), Wing_R (-X)
  creature_glass_bloom    lens flowers in a nest of impact-glass shards
  creature_stilt_hunter   armoured body on four towering legs (low gravity)    Leg_0..Leg_3, Head
  creature_dusk_lamp      chemosynthetic mushroom cluster                     Pulse (the glowing caps)
  creature_ground_maw     buried, toothed mouth with a crown of feelers        Pulse (the feelers)
  creature_veil_walker    tripod trailing a veil of glowing threads            Leg_0..Leg_2
  creature_sanctum_hound  eyeless hound with a listening-plate head            Leg_0..Leg_3, Head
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


# ================================================================== Thalassia
def lantern_crab():
    """Broad tide-pool crab: a granular carapace with a spiny scalloped rim, stalked eyes, two unequal
    toothed claws (the crusher on the left, +X), mouthparts, a jointed lure whose bulb glows, glowing
    rim pores and six flattened walking legs."""
    K.begin("creature_lantern_crab", seed=101)
    K.mat("Skin", K.chitin(back=0.6, belly=1.0, gloss_bands=0.1, pits=0.8, mottle=0.35, plates=0.25, plate_scale=3.0), rough=0.38, bump=1.3)
    K.mat("Shell", K.chitin(back=0.85, belly=1.0, gloss_bands=0.3, band_scale=14.0, pits=0.4, color=(0.17, 0.21, 0.23)), rough=0.45)
    K.mat("Dark", K.keratin((0.06, 0.05, 0.05), rings=0.15), rough=0.3)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 12.0), glow=True)
    K.mat("Eye", K.compound_eye(color=(0.05, 0.05, 0.06), sheen=(0.35, 0.3, 0.12), facets=260.0), rough=0.06, cavity=0.0)
    body = K.Part("Body", tris=3800)
    prof = [(0.0, 0.3), (0.55, 0.3), (0.82, 0.36), (0.9, 0.44), (0.82, 0.54), (0.6, 0.66), (0.3, 0.75), (0.0, 0.77)]
    cara = body.lathe(prof, "Skin", n=48, per=2, M=K.xform((0, 0.05, 0), scale=(1.0, 0.78, 1.0)),
                      k=lambda u, v: 1.0 + (0.07 * max(0.0, math.cos(u * TAU * 11)) ** 6 if 0.2 < v < 0.55 else 0.0)
                      - (0.08 * math.exp(-((u - 0.75) / 0.03) ** 2) if 0.3 < v else 0.0))
    for p, n in K.surface_points(cara, 70, seed=3, where=lambda p, n: n.z > 0.55):   # granules
        body.ellipsoid(p, (0.025, 0.025, 0.014), "Skin", seg=6, rings=4, rot=K.aim(n), lod=False)
    body.blob([K.ellip((0, 0.05, 0.3), 0.3, (2.4, 1.85, 0.5)), K.ellip((0, 0.42, 0.26), 0.16, (1.6, 0.9, 0.5))], "Shell", res=0.035, tris=350)
    for s in (1, -1):   # mouthparts and eye stalks
        body.sheet(lambda u, v, s=s: (s * (0.04 + 0.1 * v), -0.5 - 0.06 * u, 0.36 - 0.12 * u), "Shell", nu=3, nv=2, thick=0.02, lod=False)
        e0 = V((s * 0.18, -0.46, 0.55))
        body.tube([e0, e0 + V((s * 0.04, -0.07, 0.1)), e0 + V((s * 0.08, -0.12, 0.17))], [0.032, 0.022, 0.03], "Skin", n=7, per=2)
        body.eye(e0 + V((s * 0.1, -0.15, 0.21)), (0.055, 0.065, 0.055), (s * 0.8, -1.0, 0.15), "Eye", seg=12, rings=8)
    for side, sc in ((1, 1.0), (-1, 0.72)):   # claws: merus, carpus, palm with toothed fingers
        sh = V((side * 0.5, -0.45, 0.38))
        el = sh + V((side * 0.3, -0.24, 0.1))
        wr = el + V((side * 0.06, -0.24 * sc, 0.03))
        body.limb([sh, el, wr], [0.085 * sc, 0.08 * sc, 0.075 * sc], "Skin", style="chitin", n=9, per=3, bulge=0.3)
        palm = wr + V((side * 0.04, -0.17 * sc, 0.02))
        body.blob([K.ellip(palm, 0.13 * sc, (1.0, 1.45, 0.85))], "Skin", res=0.02, tris=260)
        tip = palm + V((side * 0.04, -0.33 * sc, 0.0))
        body.tube([palm + V((0, -0.15 * sc, 0.03)), palm + V((side * 0.07, -0.3 * sc, 0.05)), tip], [0.07 * sc, 0.045 * sc, 0.0], "Skin",
                  n=8, per=3, cap1=None)
        body.tube([palm + V((-side * 0.04, -0.14 * sc, -0.04)), palm + V((-side * 0.05, -0.27 * sc, -0.05)), tip + V((-side * 0.05, 0.03, -0.06))],
                  [0.05 * sc, 0.035 * sc, 0.0], "Dark", n=7, per=3, cap1=None)
        for t in range(4):
            q = palm + V((side * 0.02 - side * 0.03 * t / 3, -0.18 * sc - 0.05 * t * sc, -0.0))
            body.horn(q, V((-side * 0.4, 0, -1)), 0.03 * sc, 0.012 * sc, "Dark", n=4, per=1, lod=False)
    lp = [(0, 0.28, 0.66), (0, 0.42, 1.0), (0, 0.3, 1.3), (0, 0.06, 1.42), (0, -0.08, 1.38)]
    body.tube(lp, [0.045, 0.04, 0.032, 0.026, 0.022], "Shell", n=7, per=4, prof=lambda u, v: 1.0 + 0.2 * max(0, math.sin(v * 40)) ** 8)
    bulb = V((0, -0.1, 1.3))
    body.ellipsoid(bulb, (0.1, 0.1, 0.12), "Glow", seg=14, rings=10)
    for k in range(5):   # frills cupping the bulb
        a = k / 5 * TAU
        d = V((math.cos(a), math.sin(a), 0))
        body.petal(bulb + V((0, 0, 0.09)) + d * 0.03, d + V((0, 0, -0.4)), "Shell", length=0.1, width=0.07, cup=0.01, curl=0.03, thick=0.012,
                   nu=4, nv=3, lod=False)
    for k in range(10):   # glowing rim pores
        a = k / 10 * TAU + 0.3
        body.ellipsoid((math.cos(a) * 0.8, 0.05 + math.sin(a) * 0.62, 0.44), (0.03, 0.03, 0.02), "Glow", seg=8, rings=4)
    for i, (y, side) in enumerate([(-0.25, 1), (-0.25, -1), (0.02, 1), (0.02, -1), (0.28, 1), (0.28, -1)]):
        hip = V((side * 0.62, y, 0.34))
        fy = (y - 0.02) * 0.6
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.6, tris=330)
        pts = [hip, hip + V((side * 0.35, fy * 0.5, 0.25)), hip + V((side * 0.7, fy, 0.08)), V((side * 1.05, y + fy * 1.4, 0.0))]
        leg.limb(pts, [0.06, 0.052, 0.035, 0.012], "Shell", style="chitin", n=7, per=3, bulge=0.3)
        for t in (0.3, 0.6):   # bristles
            q = pts[1] + (pts[2] - pts[1]) * t
            leg.horn(q, V((side * 0.3, 0, 1)), 0.05, 0.008, "Dark", n=3, per=1, lod=False)
    K.finish(tex=512, ground=True)


def sail_siphon():
    """Floating colony (waterline at z = 0): a see-through gas float with a crimped crest sail on the
    diagonal, glowing beads along the waterline and a fringe of feeding polyps and knobbed stinging
    tentacles hanging below."""
    K.begin("creature_sail_siphon", seed=103)
    K.mat("Skin", K.gel(base=0.95, veins=0.35, vein_scale=4.0, specks=0.2), rough=0.08, alpha=0.78, cavity=0.2)
    K.mat("SkinSail", K.membrane(base=0.92, veins=0.45, vein_scale=6.0), rough=0.2)
    K.mat("SkinPolyp", K.skin(back=0.85, belly=1.0, mottle=0.2, wrinkle=0.5, pores=0.2), rough=0.3)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 10.0), glow=True)
    body = K.Part("Body", tris=5200)
    body.blob([K.ellip((0, 0, 0.06), 0.3, (2.7, 1.65, 0.75)), K.ellip((0.2, 0.12, 0.12), 0.22, (2.2, 1.2, 0.9), rot=(0, 0, 0.62))],
              "Skin", res=0.03, tris=1400)
    R = Euler((0, 0, 0.62)).to_matrix()

    def sail(u, v):
        x = -0.62 + 1.24 * u
        top = max(0.0, 1.4 * math.sin(math.pi * min(1.0, (u + 0.05) / 1.05)) ** 0.9 * (0.65 + 0.35 * u))
        z = 0.16 + top * v
        crimp = 0.05 * math.sin(u * 30) * v + 0.04 * math.sin(v * 5) * u
        return R @ V((x, crimp, z))
    body.sheet(sail, "SkinSail", nu=30, nv=8, thick=lambda u, v: 0.035 * (1 - 0.7 * v) + 0.006)
    for k in range(6):   # sail ribs
        u = (k + 0.5) / 6
        body.tube([sail(u, t / 4) for t in range(5)], 0.012, "SkinSail", n=5, per=2, lod=False)
    body.tube([sail(u / 12, 1.0) for u in range(13)], 0.016, "Glow", n=5, per=2)   # glowing crest edge
    for k in range(16):   # waterline beads
        a = k / 16 * TAU
        body.ellipsoid((math.cos(a) * 0.78, math.sin(a) * 0.47, 0.0), 0.04, "Glow", seg=8, rings=5)
    rnd = random.Random(7)
    for k in range(10):   # feeding polyps
        a = rnd.uniform(0, TAU)
        r = rnd.uniform(0.1, 0.5)
        p0 = V((math.cos(a) * r, math.sin(a) * r * 0.6, -0.12))
        body.tube([p0, p0 + V((0.03, 0.02, -0.12)), p0 + V((0.0, 0.0, -0.22))], [0.04, 0.05, 0.02], "SkinPolyp", n=7, per=2)
    for k in range(16):   # knobbed stinging tentacles
        a = k / 16 * TAU + rnd.uniform(-0.1, 0.1)
        p0 = V((math.cos(a) * 0.42, math.sin(a) * 0.26, -0.12))
        L = rnd.uniform(0.6, 1.1)
        tp = [p0, p0 + V((math.cos(a) * 0.05, math.sin(a) * 0.05, -L * 0.4)), p0 + V((rnd.uniform(-0.1, 0.1), rnd.uniform(-0.1, 0.1), -L * 0.75)),
              p0 + V((rnd.uniform(-0.1, 0.1), rnd.uniform(-0.1, 0.1), -L))]
        body.tube(tp, [0.022, 0.018, 0.013, 0.008], "SkinPolyp", n=5, per=3, prof=lambda u, v: 1.0 + 0.5 * max(0, math.sin(v * 45)) ** 6)
        body.ellipsoid(tp[-1], 0.025, "Glow", seg=6, rings=4, lod=False)
    K.finish(tex=512, ground=False)


def spire_kelp():
    """Kelp towers in a tide pool: branching haptera gripping a pile of rocks, four tall stipes with
    ruffled ribbon blades, and gas bladders at the blade bases (the Pulse object, which swells)."""
    K.begin("creature_spire_kelp", seed=107)
    K.mat("Skin", K.bark(back=0.85, belly=1.0, fibre=0.4, axis=(1.0, 1.0, 0.15), ridges=0.2, knots=0.0), rough=0.35)
    K.mat("SkinBlade", K.membrane(base=0.92, veins=0.3, vein_scale=3.0), rough=0.3)
    K.mat("Rock", K.stone(color=(0.3, 0.31, 0.33), cracks=0.6, lichen=0.4, lichen_col=(0.3, 0.42, 0.28), grain=0.7, scale=0.7), rough=0.9)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 14.0), glow=True)
    body = K.Part("Body", tris=5600)
    rocks = [K.ellip((math.cos(k / 4 * TAU) * 0.32, math.sin(k / 4 * TAU) * 0.32, 0.06), 0.24, (1.2, 1.0, 0.6), rot=(0, 0, k)) for k in range(4)]
    body.blob(rocks + [K.ellip((0, 0, 0.12), 0.3, (1.0, 1.0, 0.65))], "Rock", res=0.035, tris=700, wobble=0.04, wobble_scale=5.0)
    rnd = random.Random(11)
    for k in range(9):   # haptera: branching roots over the rocks
        a = k / 9 * TAU + rnd.uniform(-0.2, 0.2)
        d = V((math.cos(a), math.sin(a), 0))
        body.tube([V((0, 0, 0.32)), d * 0.25 + V((0, 0, 0.3)), d * 0.48 + V((0, 0, 0.18)), d * 0.62 + V((0, 0, 0.02))],
                  [0.05, 0.04, 0.03, 0.015], "Skin", n=6, per=3)
    pulse = K.Part("Pulse", pivot=(0, 0, 1.6), uv=0.6, tris=1500)
    for k in range(4):
        a = k / 4 * TAU + 0.4
        h = 2.4 + 0.8 * rnd.random()
        base = V((math.cos(a) * 0.12, math.sin(a) * 0.12, 0.3))
        ctrl = [base]
        for s in range(1, 5):
            f = s / 4
            ctrl.append(V((math.cos(a) * (0.12 + 0.35 * f) + 0.12 * math.sin(f * 4 + k), math.sin(a) * (0.12 + 0.35 * f), 0.3 + h * f)))
        pts = K.catmull(ctrl, 3)
        body.tube(ctrl, [0.06, 0.05, 0.04, 0.032, 0.025], "Skin", n=8, per=3)
        for i in range(2, len(pts) - 1, 2):
            d = V((math.cos(a + i * 0.9), math.sin(a + i * 0.9), 0)).normalized()
            p = pts[i]
            L = 0.6 + 0.3 * math.sin(i + k)

            def blade(u, v, p=p, d=d, L=L, i=i):
                w = 0.11 * math.sin(math.pi * min(1.0, 0.08 + u * 0.95)) ** 0.5
                side = d.cross(V((0, 0, 1))).normalized()
                q = p + d * (0.06 + L * u) + V((0, 0, 0.12 * u - 0.45 * u * u))
                ruffle = 0.025 * math.sin(u * 14 + i) * abs(v * 2 - 1) ** 2
                return q + side * (v * 2 - 1) * w + V((0, 0, ruffle + 0.03 * (v * 2 - 1) ** 2))
            body.sheet(blade, "SkinBlade", nu=12, nv=4, thick=0.012)
            pulse.ellipsoid(p + d * 0.05, (0.07, 0.07, 0.1), "Glow", seg=10, rings=7)
    K.finish(tex=512, ground=True)


def reef_lancer():
    """Amphibious ambush predator: a low body armoured with keeled scutes, a finned tail, glowing
    lateral lines, four splayed legs with webbed feet (Leg_0..Leg_3) and a Head with a long toothed
    needle snout, hooded eyes and glowing gill frills."""
    K.begin("creature_reef_lancer", seed=109)
    K.mat("Skin", K.scales(size=0.06, back=0.55, belly=1.0, rim=0.45, mottle=0.3, spots=0.25, spot_scale=4.0), rough=0.4, bump=1.3)
    K.mat("SkinFin", K.membrane(base=0.85, veins=0.5, vein_scale=6.0), rough=0.35)
    K.mat("Dark", K.keratin((0.08, 0.08, 0.09), rings=0.2), rough=0.4)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 14.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.85, 0.75, 0.2), pupil="slit"), rough=0.05, cavity=0.0)
    body = K.Part("Body", tris=2900)
    spine = [(0, -0.55, 0.52), (0, -0.2, 0.56), (0, 0.25, 0.54), (0, 0.7, 0.46), (0, 1.15, 0.36), (0, 1.6, 0.26), (0, 2.0, 0.2)]
    P = K.catmull(spine, 2)
    R = K.resample([0.24, 0.3, 0.3, 0.24, 0.16, 0.08, 0.03], len(P))
    els = [K.ellip((P[i] + P[i + 1]) / 2, (R[i] + R[i + 1]) / 2, (1.2, 1.0, 0.8), k=3.0) for i in range(len(P) - 1)]
    for y in (-0.25, 0.55):   # shoulders and hips
        for s in (1, -1):
            els.append(K.ball((s * 0.2, y, 0.45), 0.13))
    body.blob(els, "Skin", res=0.03, tris=1700)
    for i in range(1, len(P) - 2):   # dorsal row of keeled scutes
        top = P[i] + V((0, 0, R[i] * 0.78))
        body.horn(top, (0, 0.5, 1.0), 0.08 + 0.05 * R[i] / 0.3, 0.035, "Dark", n=5, per=1)
        if i < len(P) - 4:
            for s in (1, -1):
                body.horn(P[i] + V((s * R[i] * 0.85, 0, R[i] * 0.3)), (s, 0.4, 0.6), 0.05, 0.025, "Dark", n=4, per=1, lod=False)
    body.sheet(lambda u, v: (0.0, 1.05 + 0.95 * u, 0.3 + (0.04 if u < 0.5 else 0.0) + 0.28 * math.sin(math.pi * u ** 0.8) * (v * 2 - 1) * 0.9),
               "SkinFin", nu=10, nv=5, thick=0.02)
    for i in range(2, 9):   # glowing lateral lines
        for s in (1, -1):
            body.ellipsoid(P[i] + V((s * R[i] * 1.12, 0, 0.02)), (0.02, 0.04, 0.02), "Glow", seg=6, rings=4)
    head = K.Part("Head", pivot=(0, -0.55, 0.52), uv=1.5, tris=1800)
    head.blob([K.ellip((0, -0.78, 0.55), 0.2, (1.0, 1.35, 0.8)), K.ellip((0, -0.95, 0.5), 0.12, (1.0, 1.4, 0.7))] +
              K.chain([(0, -1.0, 0.52), (0, -1.35, 0.5), (0, -1.75, 0.45)], [0.09, 0.055, 0.02], k=3.5), "Skin", res=0.018, tris=1000)
    head.tube([(0, -0.98, 0.45), (0, -1.4, 0.43), (0, -1.72, 0.42)], [0.06, 0.035, 0.0], "Skin", n=8, per=3, cap1=None)   # lower jaw
    for s in (1, -1):
        head.eye((s * 0.13, -0.84, 0.64), 0.05, (s * 0.8, -0.5, 0.35), "Eye", seg=12, rings=8)
        head.tube([(s * 0.08, -0.74, 0.66), (s * 0.16, -0.86, 0.69), (s * 0.12, -0.96, 0.64)], 0.022, "Skin", n=6, per=2)   # brow hood
        head.ellipsoid((s * 0.025, -1.72, 0.47), (0.01, 0.015, 0.008), "Dark", seg=6, rings=4, lod=False)
        for k in range(8):   # needle teeth
            y = -1.05 - k * 0.08
            head.horn((s * (0.06 - k * 0.005), y, 0.46), (s * 0.3, -0.2, -1.0), 0.04, 0.007, "Dark", n=3, per=1, lod=False)
        for j in range(3):   # gill frills
            base = V((s * 0.16, -0.62 + j * 0.06, 0.56 - j * 0.03))
            head.tube([base, base + V((s * 0.12, 0.06, 0.05)), base + V((s * 0.22, 0.14, 0.02))], [0.025, 0.018, 0.006], "Glow", n=5, per=2)
            for f in range(3):
                q = base + V((s * (0.06 + f * 0.05), 0.03 + f * 0.04, 0.03))
                head.horn(q, V((s * 0.3, 0.6, 0.5)), 0.06, 0.008, "Glow", n=3, per=1, lod=False)
    for i, (y, side) in enumerate([(-0.25, 1), (-0.25, -1), (0.55, 1), (0.55, -1)]):
        hip = V((side * 0.2, y, 0.42))
        fy = -0.12 if y < 0 else 0.12
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=480)
        knee = V((side * 0.48, y + fy, 0.4))
        foot = V((side * 0.6, y + fy * 2.0, 0.03))
        leg.limb([hip, knee, foot], [0.085, 0.06, 0.04], "Skin", style="flesh", n=9, per=3, bulge=0.35)
        toes = []
        for t in (-1, 0, 1):
            tip = foot + V((side * 0.12 + side * 0.02 * t, fy * 0.3 + t * 0.12 - 0.06, -0.02))
            leg.tube([foot, tip], [0.022, 0.012], "Skin", n=5, per=1)
            leg.horn(tip, tip - foot, 0.04, 0.008, "Dark", n=3, per=1, lod=False)
            toes.append(tip)
        leg.sheet(lambda u, v, a=toes[0], b=toes[2], f=foot: f + ((a + (b - a) * v) - f) * u + V((0, 0, 0.004)), "SkinFin", nu=3, nv=4,
                  thick=0.01)
    K.finish(tex=512, ground=True)


# ================================================================== Meteora
def crater_urchin():
    """A ball-shaped test with five ambulacral grooves and tubercles, bristling with long ringed spines
    whose tips glow; tube feet underneath and a five-toothed glowing mouth."""
    K.begin("creature_crater_urchin", seed=111)
    K.mat("Skin", K.chitin(back=0.6, belly=1.0, gloss_bands=0.0, pits=0.9, mottle=0.35, plates=0.35, plate_scale=9.0), rough=0.5, bump=1.3)
    K.mat("Dark", K.keratin((0.15, 0.11, 0.1), rings=0.35, ring_scale=60.0), rough=0.35)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 30.0), glow=True)
    body = K.Part("Body", tris=6400)
    c = V((0, 0, 0.55))
    test = body.blob([K.ellip(c, 0.48, (1.0, 1.0, 0.86))], "Skin", res=0.022, tris=None)
    K.groove(test, [[c + V((0, 0, -0.5)), c + V((0, 0, 0.5))]], count=5, amp=0.025, mode="ribs")
    K.decimate(test, 1100)
    rnd = random.Random(5)
    n = 56
    for k in range(n):   # Fibonacci sphere directions
        y = 1 - 2 * (k + 0.5) / n
        r = math.sqrt(1 - y * y)
        a = k * math.pi * (3 - math.sqrt(5))
        d = V((math.cos(a) * r, math.sin(a) * r, y))
        if d.z < -0.6:
            continue
        L = rnd.uniform(0.35, 0.62) * (0.7 if d.z < -0.2 else 1.0)
        base = c + V((d.x * 0.47, d.y * 0.47, d.z * 0.41))
        body.ellipsoid(base, (0.035, 0.035, 0.02), "Skin", seg=6, rings=4, rot=K.aim(d), lod=False)
        tip = base + d * L
        body.tube([base, base + d * L * 0.5, tip], [0.028, 0.018, 0.004], "Dark", n=5, per=2, cap1=None,
                  prof=lambda u, v: 1.0 + 0.18 * max(0, math.sin(v * 50)) ** 4)
        body.tube([base + d * L * 0.78, tip + d * 0.02], [0.011, 0.0], "Glow", n=5, per=1, cap1=None)
    for k in range(5):   # the toothed mouth
        a = k / 5 * TAU
        body.horn(c + V((math.cos(a) * 0.06, math.sin(a) * 0.06, -0.44)), (-math.cos(a) * 0.3, -math.sin(a) * 0.3, -1), 0.07, 0.02, "Glow", n=5)
    for k in range(14):   # tube feet with suckers
        a = k / 14 * TAU + 0.2
        p0 = c + V((math.cos(a) * 0.3, math.sin(a) * 0.3, -0.33))
        foot = V((p0.x * 1.35, p0.y * 1.35, 0.01))
        body.tube([p0, p0 + V((math.cos(a) * 0.08, math.sin(a) * 0.08, -0.15)), foot], [0.03, 0.022, 0.018], "Skin", n=5, per=2)
        body.ellipsoid(foot, (0.03, 0.03, 0.012), "Skin", seg=8, rings=4, lod=False)
    K.finish(tex=512, ground=True)


def shard_kite():
    """Low-gravity glider: a slim segmented body with a beaked head and glowing eyes, a long streamer
    tail with vanes, and two great wings of faceted crystal panels between glowing struts (Wing_L at
    +X, Wing_R at -X, pivots at the shoulders)."""
    K.begin("creature_shard_kite", seed=113)
    K.mat("Skin", K.chitin(back=0.65, belly=1.0, gloss_bands=0.3, band_scale=20.0, pits=0.3, mottle=0.25), rough=0.35)
    K.mat("SkinCrystal", K.membrane(base=0.95, veins=0.25, vein_scale=2.5), rough=0.06, alpha=0.82, cavity=0.0)
    K.mat("Dark", K.keratin((0.07, 0.06, 0.09), rings=0.2), rough=0.3)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 16.0), glow=True)
    body = K.Part("Body", tris=2300)
    sp = [(0, -0.55, 0.0), (0, -0.25, 0.03), (0, 0.15, 0.02), (0, 0.5, -0.02), (0, 0.8, -0.04)]
    body.tube(sp, [0.05, 0.11, 0.12, 0.07, 0.03], "Skin", n=16, per=6, up=(0, 0, 1), sx=0.8, sy=1.0,
              prof=lambda u, v: 1.0 - 0.08 * abs(math.sin(v * math.pi * 6)) ** 2)
    body.blob([K.ellip((0, -0.62, 0.03), 0.075, (0.95, 1.3, 0.85)), K.capsule((0, -0.68, 0.02), (0, -0.84, -0.01), 0.025)], "Skin",
              res=0.01, tris=420)
    for s in (1, -1):   # antennae and three pairs of tucked legs
        a0 = V((s * 0.03, -0.7, 0.07))
        body.tube([a0, a0 + V((s * 0.06, -0.1, 0.08)), a0 + V((s * 0.16, -0.12, 0.16))], [0.008, 0.006, 0.003], "Dark", n=4, per=3, lod=False)
        for j, y in enumerate((-0.32, -0.12, 0.08)):
            hip = V((s * 0.06, y, -0.07))
            body.limb([hip, hip + V((s * 0.08, -0.04, -0.06)), hip + V((s * 0.06, 0.08, -0.12)), hip + V((s * 0.03, 0.16, -0.12))],
                      [0.014, 0.012, 0.009, 0.004], "Dark", style="chitin", n=5, per=2, lod=False)
    body.horn((0, -0.8, 0.0), (0, -1, -0.2), 0.1, 0.022, "Dark", n=5)
    for s in (1, -1):
        body.ellipsoid((s * 0.055, -0.67, 0.055), 0.024, "Glow", seg=8, rings=5)
    tail = [(0, 0.8, -0.04), (0.05, 1.3, -0.02), (-0.06, 1.8, 0.02), (0.04, 2.3, 0.0)]
    body.tube(tail, [0.03, 0.02, 0.012, 0.004], "Dark", n=5, per=4)
    TP = K.catmull(tail, 4)
    for k in range(3):   # streamer vanes
        p = TP[4 + k * 3]
        body.sheet(lambda u, v, p=p: p + V(((v * 2 - 1) * 0.1 * (1 - u), 0.25 * u, 0.0)), "SkinCrystal", nu=2, nv=2, thick=0.01, smooth=False)
    wl = K.Part("Wing_L", pivot=(0.08, -0.15, 0.04), uv=1.0, tris=900)
    sh = V((0.08, -0.15, 0.04))
    tip = V((1.6, 0.05, 0.12))
    front = V((0.75, -0.42, 0.1))
    back = V((0.7, 0.55, 0.0))
    mid = V((0.95, 0.05, 0.12))
    rnd = random.Random(113)
    for a, b, cc in ((sh, front, mid), (front, tip, mid), (tip, back, mid), (back, sh, mid)):   # faceted panels
        bump = [rnd.uniform(-0.025, 0.025) for _ in range(12)]
        wl.sheet(lambda u, v, a=a, b=b, cc=cc, bump=bump: a + (b - a) * u + (cc - (a + (b - a) * u)) * v
                 + V((0, 0, bump[int(u * 3.999) * 3 + min(2, int(v * 2.999))] * math.sin(math.pi * u) * math.sin(math.pi * v))),
                 "SkinCrystal", nu=4, nv=3, thick=0.022, smooth=False)
        for t in (0.33, 0.66):   # glowing facet seams
            wl.tube([a + (cc - a) * t, b + (cc - b) * t], 0.005, "Glow", n=4, per=1, lod=False)
    for p in (front, tip, back, mid):   # glowing struts
        wl.tube([sh, p], [0.022, 0.008], "Glow", n=5, per=1)
    wl.tube([front, tip, back], 0.011, "Skin", n=5, per=3)
    wr = K.Part("Wing_R", pivot=(-0.08, -0.15, 0.04), uv=1.0, tris=900)
    wl.build()
    wr.add(K.mirror_x([wl.obj]))
    K.finish(tex=512, ground=False)


def glass_bloom():
    """Lens-flowers growing from a nest of impact-glass shards: jointed stems with small leaves, each
    head a glowing lens in a glass rim and a ring of thin petals."""
    K.begin("creature_glass_bloom", seed=117)
    K.mat("Skin", K.petals(base=0.65, tip=1.0, veins=0.35, count=30.0, radius=0.6), rough=0.35)
    K.mat("Glass", K.flat((0.62, 0.68, 0.74), 0.15), rough=0.04, cavity=0.0)
    K.mat("Stem", K.bark(back=0.9, belly=0.95, fibre=0.5, axis=(1.0, 1.0, 0.2), ridges=0.3, knots=0.0, color=(0.36, 0.32, 0.26)), rough=0.7)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 30.0), glow=True)
    body = K.Part("Body", tris=4400)
    rnd = random.Random(3)
    for k in range(12):   # glass shards: irregular faceted prisms
        a = k / 12 * TAU + rnd.uniform(-0.2, 0.2)
        h = rnd.uniform(0.2, 0.6)
        base = V((math.cos(a) * rnd.uniform(0.25, 0.42), math.sin(a) * rnd.uniform(0.25, 0.42), -0.02))
        d = V((math.cos(a) * 0.35 + rnd.uniform(-0.1, 0.1), math.sin(a) * 0.35, 1.0)).normalized()
        body.tube([base, base + d * h * 0.6, base + d * h], [0.08, 0.06, 0.0], "Glass", n=4 + k % 2, per=1, cap1=None, cap0="flat",
                  twist=rnd.uniform(0, 1), smooth=False)
    for k, (a, h, s) in enumerate(((0.3, 1.25, 1.0), (2.4, 0.95, 0.8), (4.3, 1.1, 0.9), (1.4, 0.7, 0.65))):
        d = V((math.cos(a), math.sin(a), 0))
        base = d * 0.12
        top = d * 0.3 + V((0, 0, h))
        ctrl = [base, base + d * 0.06 + V((0, 0, h * 0.5)), top]
        pts = K.catmull(ctrl, 3)
        body.tube(ctrl, [0.04, 0.03, 0.025], "Stem", n=7, per=3, prof=lambda u, v: 1.0 + 0.25 * math.exp(-((v - 0.5) / 0.03) ** 2))
        body.petal(pts[3], d + V((0, 0, 0.8)), "Stem", length=0.18 * s, width=0.08 * s, cup=0.02, curl=-0.03, thick=0.012, nu=4, nv=3, lod=False)
        nrm = (top - pts[-3]).normalized()
        R = K.aim(nrm)
        for j in range(8):   # petals
            pa = j / 8 * TAU
            pd = R @ V((math.cos(pa), math.sin(pa), 0.45)).normalized()
            body.petal(top + pd * 0.04, pd, "Skin", length=0.3 * s, width=0.12 * s, cup=0.02 * s, curl=0.04 * s, up=nrm, thick=0.012, nu=5, nv=3)
        body.ellipsoid(top + nrm * 0.05, (0.1 * s, 0.1 * s, 0.05 * s), "Glow", seg=14, rings=7, rot=R)
        body.lathe([(0.1 * s, 0.0), (0.115 * s, 0.01), (0.11 * s, 0.03), (0.095 * s, 0.02)], "Glass", n=14, per=1, M=K.xform(top + nrm * 0.03, R),
                   cap=False)
    K.finish(tex=512, ground=True)


def stilt_hunter():
    """An armoured body (plated cephalothorax, segmented abdomen) carried high on four very long,
    many-jointed legs (Leg_0..Leg_3) — possible only in low gravity — with a Head of hooked mandibles,
    palps and a band of glowing eyes."""
    K.begin("creature_stilt_hunter", seed=119)
    K.mat("Skin", K.chitin(back=0.58, belly=1.0, gloss_bands=0.25, band_scale=10.0, pits=0.5, mottle=0.3, plates=0.3, plate_scale=6.0),
          rough=0.38, bump=1.2)
    K.mat("Dark", K.keratin((0.08, 0.06, 0.07), rings=0.2), rough=0.35)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 20.0), glow=True)
    body = K.Part("Body", tris=1800)
    bc = V((0, 0.05, 1.85))
    body.blob([K.ellip(bc, 0.27, (1.1, 1.5, 0.85)), K.ellip(bc + V((0, 0.44, -0.08)), 0.22, (1.0, 1.45, 0.9))], "Skin", res=0.025, tris=900)
    for k in range(5):   # abdominal tergites
        y = 0.28 + k * 0.09
        body.tube([bc + V((-0.2 + k * 0.01, y, 0.0)), bc + V((0, y, 0.12 - k * 0.012)), bc + V((0.2 - k * 0.01, y, 0.0))], 0.018, "Dark", n=4,
                  per=3, lod=False)
    for s in (1, -1):   # leg sockets
        for y in (-0.1, 0.35):
            body.ellipsoid(bc + V((s * 0.22, y - 0.05, -0.08)), 0.07, "Dark", seg=8, rings=5)
    head = K.Part("Head", pivot=bc + V((0, -0.38, 0.02)), uv=1.6, tris=1100)
    neck = bc + V((0, -0.38, 0.02))
    head.blob([K.ellip(neck + V((0, -0.13, 0.0)), 0.14, (1.15, 1.1, 0.9))], "Skin", res=0.015, tris=380)
    for k in range(5):   # the glowing eye band
        a = -0.9 + k * 0.45
        head.ellipsoid(neck + V((math.sin(a) * 0.15, -0.14 - math.cos(a) * 0.145, 0.06)), 0.028, "Glow", seg=8, rings=5)
    for s in (1, -1):
        m0 = neck + V((s * 0.07, -0.25, -0.05))
        head.tube([m0, m0 + V((s * 0.06, -0.12, -0.04)), m0 + V((-s * 0.03, -0.2, -0.1))], [0.03, 0.02, 0.0], "Dark", n=6, per=3, cap1=None)
        p0 = neck + V((s * 0.1, -0.2, -0.06))
        head.limb([p0, p0 + V((s * 0.08, -0.1, -0.05)), p0 + V((s * 0.06, -0.2, -0.12))], [0.014, 0.012, 0.009], "Skin", style="chitin", n=5,
                  per=2, lod=False)
    for i, (y, side) in enumerate([(-0.15, 1), (-0.15, -1), (0.3, 1), (0.3, -1)]):
        hip = bc + V((side * 0.22, y, -0.08))
        fy = -0.35 if y < 0 else 0.35
        knee = V((side * 0.95, hip.y + fy * 0.6, 2.55))
        foot = V((side * 1.15, hip.y + fy * 1.3, 0.0))
        joints = [hip, hip + (knee - hip) * 0.55 + V((0, 0, 0.1)), knee, knee + (foot - knee) * 0.45, knee + (foot - knee) * 0.85, foot]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.6, tris=520)
        leg.limb(joints, [0.05, 0.042, 0.036, 0.03, 0.022, 0.01], "Skin", style="chitin", n=6, per=2, bulge=0.15, joint_mat="Dark")
        leg.horn(knee, V((side * 0.3, 0, 1)), 0.12, 0.02, "Dark", n=4, per=1)
        leg.horn(foot + V((0, 0, 0.02)), V((side * 0.6, fy, -0.3)), 0.06, 0.01, "Dark", n=3, per=1, lod=False)
    K.finish(tex=512, ground=True)


# ================================================================== Nyx
def dusk_lamp():
    """A cluster of chemosynthetic mushrooms over a methane seep: fibrous stalks with bulbous bases and
    torn ring skirts, gills under the caps, caps that glow (the Pulse object breathes their light) and
    a lumpy bed of dark microbial mat."""
    K.begin("creature_dusk_lamp", seed=121)
    K.mat("Skin", K.bark(back=0.9, belly=1.0, fibre=0.6, axis=(1.0, 1.0, 0.12), ridges=0.2, knots=0.0), rough=0.6)
    K.mat("Mat", K.stone(color=(0.13, 0.08, 0.16), cracks=0.3, grain=0.8, scale=0.5), rough=0.95)
    K.mat("Glow", K.glow_veins(0.85, 0.35, 18.0), glow=True)
    body = K.Part("Body", tris=3400)
    rnd = random.Random(9)
    mat_els = [K.ellip((0, 0, 0.0), 0.3, (2.5, 2.5, 0.25))]
    for k in range(7):
        a = rnd.uniform(0, TAU)
        r = rnd.uniform(0.2, 0.65)
        mat_els.append(K.ball((math.cos(a) * r, math.sin(a) * r, 0.04), rnd.uniform(0.06, 0.12)))
    body.blob(mat_els, "Mat", res=0.03, tris=500, wobble=0.015, wobble_scale=8.0)
    caps = []
    for k, (a, r, h, s) in enumerate(((0.0, 0.0, 2.1, 1.0), (1.2, 0.35, 1.45, 0.75), (2.6, 0.4, 1.05, 0.6), (3.9, 0.32, 1.7, 0.8),
                                      (5.1, 0.45, 0.75, 0.5), (0.6, 0.55, 0.55, 0.4))):
        base = V((math.cos(a) * r, math.sin(a) * r, 0.04))
        top = base + V((rnd.uniform(-0.12, 0.12), rnd.uniform(-0.12, 0.12), h))
        ctrl = [base, base + V((0, 0, 0.08)), base + (top - base) * 0.5 + V((0.06 * math.sin(k), 0.0, 0.0)), top]
        body.tube(ctrl, [0.12 * s + 0.02, 0.09 * s + 0.02, 0.05 * s + 0.015, 0.045 * s + 0.01], "Skin", n=10, per=3, cap0="flat", cap1=None,
                  prof=lambda u, v: 1.0 + 0.05 * math.sin(u * TAU * 6 + v * 3))
        body.lathe([(0.06 * s, -0.12 * s), (0.34 * s, -0.08 * s), (0.36 * s, -0.04 * s), (0.0, -0.05 * s)], "Skin", n=14, per=1, M=K.xform(top))
        for g in range(12):   # gills
            ga = g / 12 * TAU
            d = V((math.cos(ga), math.sin(ga), 0.0))
            body.sheet(lambda u, v, d=d, top=top, s=s: top + d * (s * (0.07 + 0.27 * u)) + V((0, 0, -0.06 * s - 0.05 * s * v * math.sin(math.pi * u))),
                       "Skin", nu=2, nv=1, thick=0.01, lod=False)
        rz = top.z - 0.35 * s
        body.lathe([(0.05 * s + 0.01, rz), (0.13 * s, rz - 0.06 * s), (0.12 * s, rz - 0.08 * s), (0.05 * s + 0.01, rz - 0.02)], "Skin", n=12,
                   per=1, M=K.xform((top.x, top.y, 0)), cap=False, k=lambda u, v: 1.0 + 0.15 * max(0, math.sin(u * TAU * 5)) ** 3, lod=False)
        caps.append((top, s))
    pulse = K.Part("Pulse", pivot=sum((t for t, _ in caps), V()) / len(caps), uv=0.9, tris=1600)
    for top, s in caps:
        pulse.lathe([(0.0, -0.05 * s), (0.36 * s, -0.04 * s), (0.38 * s, 0.0), (0.3 * s, 0.09 * s), (0.16 * s, 0.17 * s), (0.0, 0.2 * s)], "Glow",
                    n=18, per=2, M=K.xform(top), k=lambda u, v: 1.0 + 0.03 * math.sin(u * TAU * 7))
    K.finish(tex=512, ground=True)


def ground_maw():
    """A disc of a body half sunk in the ground: a thick, folded lip ring with warts and glowing
    pores, a wet dark throat with rings of curved teeth, and a crown of ringed feelers with glowing
    tips (the Pulse object) that opens and closes."""
    K.begin("creature_ground_maw", seed=123)
    K.mat("Skin", K.skin(back=0.7, belly=1.0, mottle=0.35, mottle_scale=3.0, wrinkle=0.9, pores=0.6, spots=0.2, spot_scale=6.0), rough=0.4,
          bump=1.4)
    K.mat("Dark", K.gel(base=0.12, veins=0.5, vein_scale=6.0, specks=0.2), rough=0.1)
    K.mat("Tooth", K.keratin((0.86, 0.82, 0.72), rings=0.15), rough=0.35)
    K.mat("Glow", K.glow_veins(0.85, 0.35, 14.0), glow=True)
    body = K.Part("Body", tris=4600)
    rim = body.lathe([(0.0, 0.0), (1.15, 0.0), (1.22, 0.08), (1.1, 0.22), (0.78, 0.32), (0.55, 0.34), (0.42, 0.26), (0.36, 0.1)], "Skin",
                     n=48, per=3, k=lambda u, v: 1.0 + (0.05 * math.sin(5 * u * TAU) + 0.03 * math.sin(13 * u * TAU) if v > 0.2 else 0.0))
    for p, n in K.surface_points(rim, 40, seed=2, where=lambda p, n: n.z > 0.5 and V((p.x, p.y, 0)).length > 0.6):
        body.ellipsoid(p, (0.04, 0.04, 0.02), "Skin", seg=6, rings=4, rot=K.aim(n), lod=False)
    body.lathe([(0.36, 0.1), (0.3, 0.02), (0.18, -0.08), (0.0, -0.12)], "Dark", n=32, per=2, cap=False)   # the throat
    for ring, (r, z, cnt) in enumerate(((0.4, 0.22, 14), (0.32, 0.12, 11), (0.24, 0.03, 9))):
        for k in range(cnt):
            a = k / cnt * TAU + ring * 0.2
            base = V((math.cos(a) * r, math.sin(a) * r, z))
            body.horn(base, (-math.cos(a) * 0.6, -math.sin(a) * 0.6, 0.6), 0.1 - ring * 0.015, 0.025, "Tooth", bend=(0, 0, -0.02), n=5, per=2,
                      lod=ring == 0)
    for k in range(18):   # glowing pores
        a = k / 18 * TAU
        body.ellipsoid((math.cos(a) * 0.9, math.sin(a) * 0.9, 0.23), (0.04, 0.04, 0.015), "Glow", seg=8, rings=4)
    pulse = K.Part("Pulse", pivot=(0, 0, 0.3), uv=0.8, tris=2400)
    for k in range(10):
        a = k / 10 * TAU + 0.15
        d = V((math.cos(a), math.sin(a), 0))
        base = d * 0.58 + V((0, 0, 0.3))
        pts = [base, base + d * 0.15 + V((0, 0, 0.35)), base + d * 0.35 + V((0, 0, 0.6)), base + d * 0.6 + V((0, 0, 0.62)), base + d * 0.72 + V((0, 0, 0.52))]
        pulse.tube(pts, [0.07, 0.055, 0.04, 0.025, 0.012], "Skin", n=8, per=3, prof=lambda u, v: 1.0 + 0.12 * max(0, math.sin(v * 38)) ** 4)
        pulse.ellipsoid(pts[-1], 0.03, "Glow", seg=8, rings=5)
        for j in range(4):   # suckers along the inner side
            q = K.catmull(pts, 3)[3 + j * 2]
            pulse.ellipsoid(q - d * 0.03 + V((0, 0, -0.02)), 0.014, "Glow", seg=6, rings=4, lod=False)
    K.finish(tex=512, ground=True)


def veil_walker():
    """A tripod: a see-through pear-shaped sac with glowing organs inside hangs between three long,
    spurred legs (Leg_0..Leg_2) and trails a veil of threads strung with glowing beads, which sift
    microbes from the gas the ground breathes out."""
    K.begin("creature_veil_walker", seed=127)
    K.mat("Skin", K.gel(base=0.92, veins=0.45, vein_scale=5.0, specks=0.2), rough=0.15, alpha=0.8, cavity=0.2)
    K.mat("SkinThread", K.skin(back=0.9, belly=1.0, mottle=0.2, wrinkle=0.2, pores=0.1), rough=0.4)
    K.mat("Dark", K.chitin(back=0.8, belly=1.0, gloss_bands=0.3, band_scale=18.0, pits=0.4, color=(0.08, 0.07, 0.1)), rough=0.35)
    K.mat("Glow", K.glow_veins(0.85, 0.35, 12.0), glow=True)
    body = K.Part("Body", tris=4200)
    body.lathe([(0.0, 1.9), (0.22, 1.95), (0.36, 2.2), (0.36, 2.55), (0.22, 2.78), (0.0, 2.84)], "Skin", n=28, per=3,
               k=lambda u, v: 1.0 + 0.04 * math.sin(u * TAU * 6) * math.sin(v * math.pi))
    body.blob([K.ellip((0, 0, 2.3), 0.16, (1.0, 1.0, 1.3)), K.ball((0.05, 0.04, 2.55), 0.08)], "Glow", res=0.02, tris=300)   # organs
    body.blob([K.ellip((0, 0, 2.86), 0.12, (1.0, 1.0, 0.6))], "Dark", res=0.02, tris=150)
    for k in range(6):   # sensory spikes on the crown
        a = k / 6 * TAU
        body.horn((math.cos(a) * 0.08, math.sin(a) * 0.08, 2.88), (math.cos(a) * 0.5, math.sin(a) * 0.5, 1), 0.12, 0.018, "Dark", n=4, per=1)
    rnd = random.Random(13)
    for k in range(20):   # the veil
        a = k / 20 * TAU + rnd.uniform(-0.08, 0.08)
        p0 = V((math.cos(a) * 0.3, math.sin(a) * 0.3, 2.02))
        L = rnd.uniform(0.9, 1.5)
        pts = [p0, p0 + V((math.cos(a) * 0.06, math.sin(a) * 0.06, -L * 0.5)), p0 + V((rnd.uniform(-0.06, 0.06), rnd.uniform(-0.06, 0.06), -L))]
        body.tube(pts, [0.012, 0.009, 0.005], "SkinThread", n=4, per=3)
        for j in (2, 4, 6):
            body.ellipsoid(K.catmull(pts, 3)[j], 0.02, "Glow", seg=6, rings=4, lod=False)
    for k in range(8):   # glowing belt
        a = k / 8 * TAU
        body.ellipsoid((math.cos(a) * 0.36, math.sin(a) * 0.36, 2.35), (0.04, 0.04, 0.05), "Glow", seg=8, rings=5)
    for i in range(3):
        a = i / 3 * TAU - math.pi / 2   # one leg forward (-Y)
        d = V((math.cos(a), math.sin(a), 0))
        hip = V((d.x * 0.3, d.y * 0.3, 2.45))
        knee = d * 1.0 + V((0, 0, 3.0))
        foot = d * 1.5 + V((0, 0, 0.0))
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.6, tris=560)
        leg.limb([hip, hip + (knee - hip) * 0.5 + V((0, 0, 0.1)), knee, knee + (foot - knee) * 0.5, foot], [0.05, 0.045, 0.04, 0.03, 0.01], "Dark",
                 style="chitin", n=7, per=2, bulge=0.2, joint_mat="Dark")
        leg.horn(knee, d + V((0, 0, 1.4)), 0.22, 0.025, "Dark", n=5)
        leg.ellipsoid(knee + (foot - knee) * 0.5, 0.05, "Glow", seg=8, rings=5)
        leg.ellipsoid(foot, (0.07, 0.07, 0.03), "Dark", seg=10, rings=5)
    K.finish(tex=512, ground=True)


def sanctum_hound():
    """Eyeless hound of the sanctum: a lean, deep-chested body with shoulder blades, haunches and a
    ridge of spine scutes, a whip tail with a glowing tip, digitigrade legs with clawed paws
    (Leg_0..Leg_3) and a Head whose skull carries one broad, dished listening plate with glowing
    grooves above long toothed jaws."""
    K.begin("creature_sanctum_hound", seed=131)
    K.mat("Skin", K.skin(back=0.55, belly=1.0, mottle=0.35, mottle_scale=3.0, wrinkle=0.55, pores=0.45, spots=0.22, spot_scale=9.0),
          rough=0.5, bump=1.2)
    K.mat("Dark", K.keratin((0.07, 0.05, 0.08), rings=0.2), rough=0.35)
    K.mat("Tooth", K.keratin((0.9, 0.88, 0.8), rings=0.1), rough=0.35)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 12.0), glow=True)
    body = K.Part("Body", tris=2600)
    els = K.chain([(0, -0.62, 0.9), (0, -0.4, 0.92), (0, -0.15, 0.9), (0, 0.15, 0.86), (0, 0.45, 0.86), (0, 0.66, 0.84)],
                  [0.13, 0.17, 0.15, 0.11, 0.15, 0.13], k=2.2)
    els += [K.ellip((0, -0.38, 0.74), 0.15, (0.8, 1.4, 1.0), k=2.2)]   # deep chest keel
    for s in (1, -1):   # shoulder blades and haunch muscles
        els += [K.ellip((s * 0.12, -0.44, 0.86), 0.1, (0.7, 1.3, 1.2), k=2.5), K.ellip((s * 0.13, 0.52, 0.8), 0.12, (0.75, 1.3, 1.3), k=2.5)]
    els += K.chain([(0, 0.7, 0.86), (0, 1.0, 0.92), (0.06, 1.35, 0.85), (0.0, 1.7, 0.62)], [0.07, 0.05, 0.03, 0.015], k=3.0)
    body.blob(els, "Skin", res=0.02, tris=1700, wobble=0.004, wobble_scale=6.0)
    for k in range(9):   # spine scutes
        y = -0.55 + k * 0.15
        z = 1.04 - 0.05 * abs(k - 2) / 3 - (0.05 if k > 5 else 0.0)
        body.ellipsoid((0, y, z), (0.035, 0.07, 0.025), "Dark", seg=8, rings=5, rot=(0.25, 0, 0))
    body.ellipsoid((0.0, 1.66, 0.64), 0.04, "Glow", seg=8, rings=5)
    head = K.Part("Head", pivot=(0, -0.62, 0.86), uv=1.6, tris=1700)
    neck = V((0, -0.62, 0.88))
    hc = V((0, -0.94, 1.03))
    head.blob(K.chain([neck, V((0, -0.78, 0.96)), V((0, -0.9, 1.0))], [0.11, 0.09, 0.09], k=2.5) +
              [K.ellip(hc, 0.1, (1.0, 1.3, 0.9), k=2.5)] +
              K.chain([hc + V((0, -0.08, -0.03)), hc + V((0, -0.22, -0.08)), hc + V((0, -0.34, -0.12))], [0.075, 0.055, 0.04], k=3.0) +
              [K.ellip(hc + V((0, -0.18, -0.15)), 0.045, (0.95, 2.6, 0.6), k=3.0)], "Skin", res=0.014, tris=800)
    pd = V((0, -1.0, 0.85)).normalized()   # the listening plate faces forward and up
    pc = hc + V((0, 0.03, 0.1))
    head.lathe([(0.0, 0.0), (0.18, 0.02), (0.23, 0.06), (0.24, 0.09), (0.2, 0.08), (0.1, 0.035), (0.0, 0.025)], "Skin", n=32, per=2,
               M=K.xform(pc, K.aim(pd), (1.0, 0.78, 1.0)))
    for k in range(4):   # glowing concentric grooves in the dish
        r = 0.06 + k * 0.04
        ring = [pc + K.aim(pd) @ V((math.cos(a) * r, math.sin(a) * r * 0.78, 0.035 + 0.06 * (r / 0.22) ** 2)) for a in [j / 20 * TAU for j in range(21)]]
        head.tube(ring, 0.008, "Glow", n=4, per=1)
    for s in (1, -1):
        for k in range(6):   # teeth along both jaws
            p = hc + V((s * 0.035, -0.12 - k * 0.04, -0.12 - k * 0.006))
            head.horn(p, (0, -0.2, -1), 0.04, 0.009, "Tooth", n=4, per=1, lod=False)
        head.ellipsoid(hc + V((s * 0.022, -0.36, -0.1)), (0.008, 0.018, 0.006), "Dark", seg=6, rings=4, lod=False)   # nostrils
    for i, (y, side) in enumerate([(-0.4, 1), (-0.4, -1), (0.55, 1), (0.55, -1)]):
        hip = V((side * 0.16, y, 0.72))
        back = y > 0
        if back:   # digitigrade hind leg: thigh, shin back, metatarsus down
            joints = [hip, V((side * 0.19, y - 0.12, 0.45)), V((side * 0.2, y + 0.12, 0.22)), V((side * 0.2, y + 0.04, 0.03))]
        else:
            joints = [hip, V((side * 0.2, y + 0.04, 0.42)), V((side * 0.2, y - 0.02, 0.15)), V((side * 0.2, y - 0.05, 0.03))]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=440)
        leg.limb(joints, [0.085, 0.055, 0.04, 0.035], "Skin", style="flesh", n=9, per=3, bulge=0.4)
        paw = joints[-1] + V((0, -0.04, 0.0))
        leg.ellipsoid(paw, (0.05, 0.07, 0.035), "Skin", seg=10, rings=6)
        for dx in (-0.03, 0.0, 0.03):
            leg.horn(paw + V((dx, -0.05, 0.0)), (0, -1, -0.5), 0.06, 0.012, "Dark", n=4, per=1, lod=False)
    K.finish(tex=512, ground=True)


ALL = (lantern_crab, sail_siphon, spire_kelp, reef_lancer, crater_urchin, shard_kite, glass_bloom, stilt_hunter,
       dusk_lamp, ground_maw, veil_walker, sanctum_hound)

if __name__ == "__main__":
    wanted = set(sys.argv[1:])
    for fn in ALL:
        if not wanted or fn.__name__ in wanted:
            fn()
    K.summary()
