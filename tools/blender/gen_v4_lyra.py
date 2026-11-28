"""Generate the twelve Lyra creatures (docs/superpowers/specs/2026-11-28-exolens-v4-design.md §6).

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v4_lyra.py [name ...]   (no arguments = all)

Original designs in the v3 style (gen_v3_assets.py: one-object mesh builder, faceted low-poly,
"Skin" tinted by the game, "Glow" the emissive accent, other materials keep their colour).
Conventions: metres, +Z up, models face Blender -Y (Godot +Z), feet/base at z=0 (floaters: the
waterline at z=0). Animated parts are separate objects with their pivot as the object origin and
are driven by game/scripts/creatures/creature.gd:
  Leg_0..Leg_n  swung about local X (walkers)      Wing_L / Wing_R  flapped about local Z (fliers)
  Head          turned toward the explorer           Pulse            breathes in and out
  creature_lantern_crab   Thalassia shore crab with a glowing lure       Leg_0..Leg_5
  creature_sail_siphon    floating colony with a translucent sail          (floats at z=0)
  creature_spire_kelp     towers of bladder-strung kelp in a tide pool     Pulse (the bladders)
  creature_reef_lancer    amphibious needle-snouted cave guardian          Leg_0..Leg_3, Head
  creature_crater_urchin  spined sphere that rolls about the crater rims
  creature_shard_kite     glider with huge crystal-membrane wings          Wing_L, Wing_R
  creature_glass_bloom    lens-petalled flowers in impact glass
  creature_stilt_hunter   tiny body on four towering legs (low gravity)    Leg_0..Leg_3, Head
  creature_dusk_lamp      chemosynthetic glowing mushroom cluster          Pulse (the caps)
  creature_ground_maw     buried disc with a ring of breathing feelers     Pulse (the feelers)
  creature_veil_walker    tripod trailing a veil of glowing threads        Leg_0..Leg_2
  creature_sanctum_hound  eyeless hound with a listening-plate head        Leg_0..Leg_3, Head
"""
import math
import random
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402,F401  (bpy first: it provides bmesh)
from mathutils import Euler, Vector  # noqa: E402

import common as C  # noqa: E402
import gen_v3_assets as V  # noqa: E402  (shared mesh builder and primitives)
from gen_v3_assets import MB, cyl, finish, glow, ico, interp, lathe, mat, prism, skin, smooth, sphere, tube, xform  # noqa: E402

TAU = math.tau
BUDGET = 3000   # game/tests/test_assets.gd: every creature archetype


def _leg(name, hip, ctrl, radii, material, n=5, extra=None):
    """One walking leg as its own object, pivot at the hip; ctrl are control points from the hip."""
    lb = MB()
    pts = smooth([hip] + [Vector(c) for c in ctrl], 2)
    tube(lb, pts, interp(radii, len(pts)), material, n=n)
    if extra:
        extra(lb, pts)
    lb.build(name, origin=hip)


# ================================================================== Thalassia
def lantern_crab():
    """Broad, flat tide-pool crab: ridged carapace, eye stalks, two unequal claws and a stalked lure
    whose bulb glows. Six legs (Leg_0..Leg_5, even = left +X) splay out to the sides."""
    C.reset()
    sk = skin((0.55, 0.72, 0.7), 0.55)
    gl = glow((1.0, 0.78, 0.35), 3.5)
    sh = mat("Shell", (0.16, 0.2, 0.22), 0.6)
    dk = mat("Dark", (0.05, 0.05, 0.07), 0.3)
    b = MB()
    # carapace: a wide flattened dome with a scalloped rim and a raised spine ridge
    prof = [(0.0, 0.3), (0.55, 0.3), (0.82, 0.38), (0.86, 0.46), (0.74, 0.58), (0.45, 0.68), (0.0, 0.72)]
    lathe(b, prof, sk, n=16, M=xform((0, 0.05, 0), scale=(1.0, 0.78, 1.0)),
          k=lambda j, i: 1.0 + (0.06 * math.cos(6 * j / 16 * TAU) if 1 <= i <= 3 else 0.0))
    lathe(b, [(0.0, 0.18), (0.62, 0.2), (0.7, 0.3), (0.0, 0.3)], sh, n=12, M=xform((0, 0.05, 0), scale=(1.0, 0.75, 1.0)))
    for k in range(5):   # dorsal ridge knobs
        y = -0.3 + k * 0.15
        ico(b, (0, y, 0.7 - abs(y) * 0.12), 0.06, sk, sub=1, scale=(1.2, 1.0, 0.7))
    for side in (-1, 1):   # eye stalks
        e0 = Vector((side * 0.18, -0.48, 0.55))
        cyl(b, e0, e0 + Vector((side * 0.04, -0.06, 0.2)), 0.035, 0.028, sh, n=5)
        sphere(b, e0 + Vector((side * 0.05, -0.08, 0.24)), 0.055, dk, seg=8, rings=5)
    # claws: the left one big (a crusher), the right one slender
    for side, s in ((1, 1.0), (-1, 0.7)):
        sh0 = Vector((side * 0.5, -0.45, 0.38))
        el = sh0 + Vector((side * 0.28, -0.25, 0.08))
        tube(b, [sh0, el], [0.09 * s, 0.08 * s], sk, n=6)
        palm = el + Vector((side * 0.05, -0.28 * s, 0.02))
        tube(b, [el, palm], [0.1 * s, 0.13 * s], sk, n=7)
        tube(b, [palm, palm + Vector((side * 0.06, -0.3 * s, 0.05)), palm + Vector((side * 0.02, -0.42 * s, 0.0))],
             [0.08 * s, 0.05 * s, 0.0], sk, n=6)
        tube(b, [palm + Vector((-side * 0.05, 0.0, -0.04)), palm + Vector((-side * 0.07, -0.28 * s, -0.06))], [0.05 * s, 0.0], sh, n=5)
    # the lure: a whip-like stalk from the back of the carapace, bending forward, glowing bulb
    lp = smooth([(0, 0.3, 0.66), (0, 0.42, 1.05), (0, 0.22, 1.35), (0, -0.08, 1.42)], 3)
    tube(b, lp, interp([0.05, 0.04, 0.03, 0.022], len(lp)), sh, n=5)
    sphere(b, lp[-1] + Vector((0, -0.04, -0.06)), 0.11, gl, seg=10, rings=7)
    for k in range(6):   # glowing pores along the rim
        a = k / 6 * TAU + 0.5
        ico(b, (math.cos(a) * 0.8, 0.05 + math.sin(a) * 0.6, 0.42), 0.03, gl, sub=1)
    b.build("Body")
    for i, (y, side) in enumerate([(-0.25, 1), (-0.25, -1), (0.02, 1), (0.02, -1), (0.28, 1), (0.28, -1)]):
        hip = Vector((side * 0.62, y, 0.34))
        fy = (y - 0.02) * 0.6
        _leg("Leg_%d" % i, hip, [hip + Vector((side * 0.35, fy * 0.5, 0.25)), hip + Vector((side * 0.7, fy, 0.08)),
                                Vector((side * 1.05, y + fy * 1.4, 0.0))], [0.06, 0.05, 0.035, 0.0], sh)
    finish("creatures", "creature_lantern_crab", BUDGET)


def sail_siphon():
    """Floating colony (waterline at z = 0): an oval float with glowing beads, a tall translucent
    sail set on the diagonal, and short stinging tassels hanging below the surface."""
    C.reset()
    sk = skin((0.55, 0.78, 0.95), 0.35)
    gl = glow((0.55, 0.9, 1.0), 3.0)
    sail = mat("Sail", (0.82, 0.92, 1.0), 0.15)
    b = MB()
    lathe(b, [(0.0, -0.12), (0.55, -0.1), (0.82, 0.0), (0.78, 0.12), (0.5, 0.2), (0.0, 0.22)], sk, n=18,
          M=xform((0, 0, 0), scale=(1.0, 0.62, 1.0)), k=lambda j, i: 1.0 + (0.05 * math.cos(9 * j / 18 * TAU) if i in (2, 3) else 0.0))
    for k in range(12):   # bead ring
        a = k / 12 * TAU
        ico(b, (math.cos(a) * 0.74, math.sin(a) * 0.46, 0.08), 0.045, gl, sub=1)
    # the sail: a curved, thickened fin along the diagonal with a glowing leading edge
    R = Euler((0, 0, 0.62)).to_matrix().to_4x4()
    pts2 = [(-0.62, 0.0), (-0.45, 0.6), (-0.1, 1.15), (0.25, 1.4), (0.5, 1.0), (0.62, 0.0)]
    prism(b, [(x, z) for x, z in pts2], -0.02, 0.02, sail, M=R @ xform((0, 0, 0.18), rot=(math.pi / 2, 0, 0)))
    edge = [R @ Vector((x, 0.0, z + 0.18)) for x, z in pts2[:4]]
    tube(b, smooth(edge, 2), 0.022, gl, n=4)
    for k in range(4):   # sail ribs
        t = (k + 1) / 5
        x0 = -0.62 + t * 1.24
        top = max(0.0, 1.4 - abs(x0 - 0.25) * 1.6)
        tube(b, [R @ Vector((x0, 0.0, 0.18)), R @ Vector((x0 * 0.92, 0.0, 0.18 + top))], 0.012, sk, n=4)
    # tassels under the float
    rnd = random.Random(7)
    for k in range(14):
        a = k / 14 * TAU + rnd.uniform(-0.1, 0.1)
        p0 = Vector((math.cos(a) * 0.45, math.sin(a) * 0.28, -0.1))
        L = rnd.uniform(0.5, 1.0)
        tp = [p0, p0 + Vector((math.cos(a) * 0.05, math.sin(a) * 0.05, -L * 0.5)), p0 + Vector((rnd.uniform(-0.08, 0.08), rnd.uniform(-0.08, 0.08), -L))]
        tube(b, smooth(tp, 2), interp([0.03, 0.02, 0.0], 5), sk, n=4)
        sphere(b, tp[-1], 0.025, gl, seg=6, rings=4)
    b.build("Body")
    finish("creatures", "creature_sail_siphon", BUDGET)


def spire_kelp():
    """Kelp towers in a tide pool: a rocky holdfast, four tall stipes strung with air bladders
    (the Pulse object, which swells and shrinks) and ribbon blades swaying off them."""
    C.reset()
    sk = skin((0.45, 0.8, 0.5), 0.6)
    gl = glow((0.75, 1.0, 0.6), 1.8)
    rock = mat("Rock", (0.28, 0.3, 0.32), 0.9)
    b = MB()
    for k in range(4):
        a = k / 4 * TAU
        ico(b, (math.cos(a) * 0.32, math.sin(a) * 0.32, 0.06), 0.24, rock, sub=1, scale=(1.2, 1.0, 0.55), rot=(0, 0, a))
    ico(b, (0, 0, 0.1), 0.3, rock, sub=1, scale=(1.0, 1.0, 0.6))
    rnd = random.Random(11)
    stipes = []
    for k in range(4):
        a = k / 4 * TAU + 0.4
        h = 2.4 + 0.8 * rnd.random()
        base = Vector((math.cos(a) * 0.15, math.sin(a) * 0.15, 0.15))
        ctrl = [base]
        for s in range(1, 5):
            f = s / 4
            ctrl.append(Vector((math.cos(a) * (0.15 + 0.35 * f) + 0.12 * math.sin(f * 4 + k), math.sin(a) * (0.15 + 0.35 * f),
                                0.15 + h * f)))
        pts = smooth(ctrl, 3)
        tube(b, pts, interp([0.06, 0.05, 0.04, 0.03, 0.02], len(pts)), sk, n=5)
        stipes.append(pts)
        for i in range(2, len(pts) - 1, 2):   # ribbon blades
            d = Vector((math.cos(a + i), math.sin(a + i), 0)).normalized()
            p = pts[i]
            blade = smooth([p, p + d * 0.25 + Vector((0, 0, 0.12)), p + d * 0.55 + Vector((0, 0, 0.05)), p + d * 0.75 + Vector((0, 0, -0.12))], 2)
            tube(b, blade, interp([0.01, 0.1, 0.08, 0.0], len(blade)), sk, n=4, up=(0, 0, 1), sx=0.15, sy=1.0)
    b.build("Body")
    p = MB()
    centre = Vector((0, 0, 1.6))
    for pts in stipes:
        for i in range(3, len(pts), 3):
            sphere(p, pts[i] + Vector((0.05, 0.0, 0.0)), (0.09, 0.09, 0.13), gl, seg=8, rings=5)
    p.build("Pulse", origin=centre)
    finish("creatures", "creature_spire_kelp", BUDGET)


def reef_lancer():
    """Amphibious ambush predator: a low, armoured body on four splayed legs (Leg_0..Leg_3), a
    tapering finned tail and a Head with a needle snout, nostrils on top and glowing side lines."""
    C.reset()
    sk = skin((0.45, 0.72, 0.82), 0.5)
    gl = glow((0.5, 0.95, 1.0), 3.0)
    dk = mat("Dark", (0.05, 0.05, 0.07), 0.3)
    bel = mat("Belly", (0.82, 0.86, 0.8), 0.6)
    b = MB()
    ctrl = [(0, -0.55, 0.52), (0, -0.2, 0.56), (0, 0.25, 0.54), (0, 0.7, 0.46), (0, 1.15, 0.36), (0, 1.6, 0.26), (0, 2.0, 0.2)]
    sp = smooth(ctrl, 2)
    rr = interp([0.26, 0.3, 0.3, 0.24, 0.16, 0.08, 0.02], len(sp))
    tube(b, sp, rr, sk, n=9, up=(0, 0, 1), sx=0.8, sy=1.0, prof=lambda j, i: 0.86 if j in (0, 1, 8) else 1.0)
    tube(b, [p + Vector((0, 0, -r * 0.55)) for p, r in zip(sp[:8], rr[:8])], [r * 0.6 for r in rr[:8]], bel, n=6, up=(0, 0, 1), sx=0.5, sy=1.0)
    for i in range(1, len(sp) - 1):   # dorsal crest plates, tail fin
        top = sp[i] + Vector((0, 0, rr[i] * 0.78))
        hgt = 0.12 if i < 7 else 0.22 * (1 - (i - 7) / 6)
        prism(b, [(-0.06, 0.0), (0.06, 0.0), (0.0, hgt)], -0.02, 0.02, dk, M=xform(top, rot=(math.pi / 2, 0, 0)))
    for i in range(2, 9, 2):   # glowing lateral lines
        for side in (-1, 1):
            ico(b, sp[i] + Vector((side * rr[i] * 0.84, 0, 0.02)), 0.035, gl, sub=1, scale=(0.6, 1.4, 0.6))
    b.build("Body")
    h = MB()
    neck = Vector((0, -0.55, 0.52))
    sphere(h, (0, -0.78, 0.55), (0.2, 0.28, 0.16), sk, seg=10, rings=6)
    tube(h, smooth([(0, -0.95, 0.54), (0, -1.35, 0.5), (0, -1.75, 0.44)], 2), interp([0.1, 0.06, 0.0], 5), sk, n=6, up=(0, 0, 1), sx=0.7, sy=1.0)
    tube(h, [Vector((0, -0.95, 0.47)), Vector((0, -1.45, 0.43))], [0.06, 0.0], bel, n=5)
    for side in (-1, 1):
        sphere(h, (side * 0.14, -0.86, 0.62), 0.045, dk, seg=8, rings=5)
        sphere(h, (side * 0.15, -0.87, 0.63), 0.02, gl, seg=6, rings=4)
        cyl(h, Vector((side * 0.04, -1.0, 0.6)), Vector((side * 0.04, -1.0, 0.64)), 0.02, 0.02, dk, n=5)
    h.build("Head", origin=neck)
    for i, (y, side) in enumerate([(-0.25, 1), (-0.25, -1), (0.55, 1), (0.55, -1)]):
        hip = Vector((side * 0.2, y, 0.42))
        fy = -0.12 if y < 0 else 0.12
        _leg("Leg_%d" % i, hip, [hip + Vector((side * 0.3, fy, 0.05)), Vector((side * 0.55, y + fy * 1.5, 0.18)), Vector((side * 0.6, y + fy * 2.2, 0.0))],
             [0.08, 0.07, 0.05, 0.03], sk,
             extra=lambda lb, pts: [tube(lb, [pts[-1], pts[-1] + Vector((math.copysign(0.05, pts[-1].x) * k, -0.12, 0.0))], [0.02, 0.0], dk, n=4) for k in (-1, 0, 1)])
    finish("creatures", "creature_reef_lancer", BUDGET)


# ================================================================== Meteora
def crater_urchin():
    """A ball of a body bristling with spines whose tips glow; it rolls by pushing with the spines
    on the low-gravity crater rims. Short tube feet underneath."""
    C.reset()
    sk = skin((0.72, 0.52, 0.42), 0.55)
    gl = glow((1.0, 0.55, 0.25), 3.5)
    dk = mat("Dark", (0.12, 0.09, 0.08), 0.6)
    b = MB()
    c = Vector((0, 0, 0.55))
    ico(b, c, 0.48, sk, sub=2)
    rnd = random.Random(5)
    n = 46
    for k in range(n):   # Fibonacci sphere directions
        y = 1 - 2 * (k + 0.5) / n
        r = math.sqrt(1 - y * y)
        a = k * math.pi * (3 - math.sqrt(5))
        d = Vector((math.cos(a) * r, math.sin(a) * r, y))
        if d.z < -0.55:
            continue
        L = rnd.uniform(0.35, 0.6)
        base = c + d * 0.44
        cyl(b, base, base + d * L, 0.045, 0.0, dk, n=4, caps=False)
        sphere(b, base + d * L * 0.88, 0.022, gl, seg=5, rings=3)
    for k in range(8):   # glowing mouth ring under the body
        a = k / 8 * TAU
        ico(b, c + Vector((math.cos(a) * 0.18, math.sin(a) * 0.18, -0.45)), 0.04, gl, sub=1)
    for k in range(10):
        a = k / 10 * TAU + 0.2
        p0 = c + Vector((math.cos(a) * 0.3, math.sin(a) * 0.3, -0.32))
        tube(b, [p0, p0 + Vector((math.cos(a) * 0.08, math.sin(a) * 0.08, -0.2)), Vector((p0.x * 1.3, p0.y * 1.3, 0.0))],
             [0.04, 0.03, 0.02], sk, n=4)
    b.build("Body")
    finish("creatures", "creature_crater_urchin", BUDGET)


def shard_kite():
    """Low-gravity glider: a slim body, a long streamer tail and two great diamond wings of
    crystal membrane between glowing struts (Wing_L / Wing_R, pivots at the shoulders)."""
    C.reset()
    sk = skin((0.78, 0.74, 0.95), 0.4)
    gl = glow((0.8, 0.7, 1.0), 3.0)
    mem = mat("Membrane", (0.86, 0.84, 1.0), 0.12)
    dk = mat("Dark", (0.06, 0.05, 0.08), 0.3)
    b = MB()
    sp = smooth([(0, -0.55, 0.0), (0, -0.25, 0.03), (0, 0.15, 0.02), (0, 0.5, -0.02), (0, 0.8, -0.04)], 2)
    tube(b, sp, interp([0.04, 0.11, 0.12, 0.07, 0.03], len(sp)), sk, n=7, up=(0, 0, 1), sx=0.8, sy=1.0)
    sphere(b, (0, -0.62, 0.02), (0.07, 0.11, 0.06), sk, seg=8, rings=5)
    for side in (-1, 1):
        sphere(b, (side * 0.05, -0.68, 0.05), 0.025, gl, seg=6, rings=4)
    tail = smooth([(0, 0.8, -0.04), (0.05, 1.3, -0.02), (-0.06, 1.8, 0.02), (0.04, 2.3, 0.0)], 3)
    tube(b, tail, interp([0.03, 0.02, 0.012, 0.0], len(tail)), dk, n=4)
    for k in range(3):   # streamer vanes
        p = tail[3 + k * 2]
        prism(b, [(-0.1, 0.0), (0.1, 0.0), (0.0, 0.22)], -0.008, 0.008, mem, M=xform(p, rot=(0, 0, 0)))
    b.build("Body")
    for side, name in ((1, "Wing_L"), (-1, "Wing_R")):
        w = MB()
        sh = Vector((side * 0.08, -0.15, 0.04))
        tip = Vector((side * 1.6, 0.05, 0.12))
        front = Vector((side * 0.75, -0.42, 0.1))
        back = Vector((side * 0.7, 0.55, 0.0))
        quad = [sh, front, tip, back]
        loc = [(p.x - sh.x, p.y - sh.y) for p in quad]
        prism(w, loc, sh.z - 0.008, sh.z + 0.008, mem, M=xform((sh.x, sh.y, 0)))
        for p in (front, tip, back):   # glowing struts
            tube(w, [sh, p], [0.022, 0.008], gl, n=4)
        tube(w, [front, tip, back], 0.01, sk, n=4)
        w.build(name, origin=sh)
    finish("creatures", "creature_shard_kite", BUDGET)


def glass_bloom():
    """Lens-petalled flowers growing from a nest of impact-glass shards; each head is a glowing
    lens in a ring of thin glassy petals."""
    C.reset()
    sk = skin((0.9, 0.82, 0.55), 0.5)
    gl = glow((1.0, 0.85, 0.45), 3.0)
    glass = mat("Glass", (0.75, 0.78, 0.82), 0.08, 0.2)
    stem = mat("Stem", (0.38, 0.34, 0.28), 0.8)
    b = MB()
    rnd = random.Random(3)
    for k in range(9):   # glass shards
        a = k / 9 * TAU + rnd.uniform(-0.2, 0.2)
        h = rnd.uniform(0.25, 0.6)
        base = Vector((math.cos(a) * 0.35, math.sin(a) * 0.35, 0.0))
        d = Vector((math.cos(a) * 0.3, math.sin(a) * 0.3, 1.0)).normalized()
        cyl(b, base, base + d * h, 0.08, 0.0, glass, n=4, caps=True)
    for k, (a, h, s) in enumerate(((0.3, 1.25, 1.0), (2.4, 0.95, 0.8), (4.3, 1.1, 0.9), (1.4, 0.7, 0.65))):
        d = Vector((math.cos(a), math.sin(a), 0))
        base = d * 0.12
        top = d * 0.3 + Vector((0, 0, h))
        pts = smooth([base, base + d * 0.06 + Vector((0, 0, h * 0.5)), top], 3)
        tube(b, pts, interp([0.04, 0.03, 0.025], len(pts)), stem, n=5)
        nrm = (top - pts[-3]).normalized()
        R = nrm.to_track_quat("Z", "Y").to_matrix()
        for j in range(7):   # petals
            pa = j / 7 * TAU
            pd = R @ Vector((math.cos(pa), math.sin(pa), 0.35)).normalized()
            tube(b, [top, top + pd * 0.18 * s, top + pd * 0.3 * s + nrm * 0.06], [0.015, 0.06 * s, 0.0], sk, n=4,
                 up=nrm, sx=0.25, sy=1.0)
        sphere(b, top + nrm * 0.05, (0.1 * s, 0.1 * s, 0.05 * s), gl, seg=10, rings=5, rot=R)
    b.build("Body")
    finish("creatures", "creature_glass_bloom", BUDGET)


def stilt_hunter():
    """A small armoured body carried high on four very long, thin legs (Leg_0..Leg_3) — possible
    only in low gravity — with a Head of hooked mandibles and a band of glowing eyes."""
    C.reset()
    sk = skin((0.78, 0.5, 0.48), 0.5)
    gl = glow((1.0, 0.45, 0.35), 3.5)
    dk = mat("Dark", (0.08, 0.06, 0.07), 0.4)
    b = MB()
    body = Vector((0, 0.05, 1.85))
    sphere(b, body, (0.3, 0.42, 0.24), sk, seg=10, rings=7)
    sphere(b, body + Vector((0, 0.42, -0.08)), (0.22, 0.32, 0.2), sk, seg=10, rings=6)
    for k in range(4):   # armour bands
        y = -0.2 + k * 0.16
        tube(b, [body + Vector((-0.27, y, 0.08)), body + Vector((0, y, 0.25)), body + Vector((0.27, y, 0.08))], 0.025, dk, n=4)
    b.build("Body")
    h = MB()
    neck = body + Vector((0, -0.38, 0.02))
    sphere(h, neck + Vector((0, -0.14, 0.0)), (0.17, 0.18, 0.14), sk, seg=10, rings=6)
    for k in range(5):   # eye band
        a = -0.9 + k * 0.45
        sphere(h, neck + Vector((math.sin(a) * 0.16, -0.14 - math.cos(a) * 0.15, 0.06)), 0.03, gl, seg=6, rings=4)
    for side in (-1, 1):   # hooked mandibles
        m0 = neck + Vector((side * 0.07, -0.28, -0.05))
        tube(h, smooth([m0, m0 + Vector((side * 0.06, -0.12, -0.04)), m0 + Vector((-side * 0.03, -0.2, -0.1))], 2),
             interp([0.03, 0.02, 0.0], 5), dk, n=4)
    h.build("Head", origin=neck)
    for i, (y, side) in enumerate([(-0.15, 1), (-0.15, -1), (0.3, 1), (0.3, -1)]):
        hip = body + Vector((side * 0.22, y, -0.08))
        fy = -0.35 if y < 0 else 0.35
        knee = Vector((side * 0.95, hip.y + fy * 0.6, 2.55))
        foot = Vector((side * 1.15, hip.y + fy * 1.3, 0.0))
        _leg("Leg_%d" % i, hip, [hip + (knee - hip) * 0.5 + Vector((0, 0, 0.12)), knee, knee + (foot - knee) * 0.5, foot],
             [0.05, 0.04, 0.035, 0.025, 0.012], sk,
             extra=lambda lb, pts: sphere(lb, pts[4], 0.045, dk, seg=6, rings=4))
    finish("creatures", "creature_stilt_hunter", BUDGET)


# ================================================================== Nyx
def dusk_lamp():
    """A cluster of chemosynthetic mushrooms over a methane seep: pale gilled stalks, glowing
    caps (the Pulse object breathes their light) and a bed of dark microbial mat."""
    C.reset()
    sk = skin((0.72, 0.6, 0.85), 0.55)
    gl = glow((0.78, 0.55, 1.0), 3.2)
    matc = mat("Mat", (0.12, 0.07, 0.15), 0.9)
    b = MB()
    lathe(b, [(0.0, 0.0), (0.75, 0.0), (0.6, 0.06), (0.0, 0.08)], matc, n=14)
    caps = []
    rnd = random.Random(9)
    for k, (a, r, h, s) in enumerate(((0.0, 0.0, 2.1, 1.0), (1.2, 0.35, 1.45, 0.75), (2.6, 0.4, 1.05, 0.6), (3.9, 0.32, 1.7, 0.8),
                                      (5.1, 0.45, 0.75, 0.5), (0.6, 0.55, 0.55, 0.4))):
        base = Vector((math.cos(a) * r, math.sin(a) * r, 0.04))
        top = base + Vector((rnd.uniform(-0.12, 0.12), rnd.uniform(-0.12, 0.12), h))
        pts = smooth([base, base + (top - base) * 0.5 + Vector((0.06 * math.sin(k), 0.0, 0.0)), top], 3)
        tube(b, pts, interp([0.08 * s + 0.02, 0.05 * s + 0.015, 0.045 * s + 0.01], len(pts)), sk, n=6)
        lathe(b, [(0.05 * s, -0.12 * s), (0.34 * s, -0.08 * s), (0.36 * s, -0.04 * s), (0.0, -0.05 * s)], sk, n=12, M=xform(top))   # gills
        caps.append((top, s))
    b.build("Body")
    p = MB()
    centre = sum((t for t, _ in caps), Vector()) / len(caps)
    for top, s in caps:
        lathe(p, [(0.0, -0.05 * s), (0.36 * s, -0.04 * s), (0.3 * s, 0.08 * s), (0.16 * s, 0.17 * s), (0.0, 0.2 * s)], gl, n=12, M=xform(top))
    p.build("Pulse", origin=centre)
    finish("creatures", "creature_dusk_lamp", BUDGET)


def ground_maw():
    """A disc of a body half sunk in the ground: a leathery rim with glowing pores, a dark central
    mouth with rings of teeth, and a crown of feelers (the Pulse object) that opens and closes."""
    C.reset()
    sk = skin((0.8, 0.55, 0.68), 0.55)
    gl = glow((1.0, 0.5, 0.8), 3.0)
    dk = mat("Dark", (0.06, 0.02, 0.05), 0.3)
    tooth = mat("Tooth", (0.85, 0.82, 0.74), 0.5)
    b = MB()
    lathe(b, [(0.0, 0.0), (1.15, 0.0), (1.2, 0.08), (1.05, 0.2), (0.62, 0.3), (0.42, 0.26), (0.0, 0.12)], sk, n=20,
          k=lambda j, i: 1.0 + (0.05 * math.sin(5 * j / 20 * TAU) if i in (2, 3) else 0.0))
    lathe(b, [(0.0, 0.1), (0.4, 0.27), (0.3, 0.2), (0.0, 0.05)], dk, n=16)
    for ring, (r, z, n) in enumerate(((0.36, 0.25, 12), (0.24, 0.18, 9))):
        for k in range(n):
            a = k / n * TAU + ring * 0.2
            base = Vector((math.cos(a) * r, math.sin(a) * r, z))
            cyl(b, base, base + Vector((-math.cos(a) * 0.08, -math.sin(a) * 0.08, 0.1)), 0.03, 0.0, tooth, n=4, caps=False)
    for k in range(16):   # glowing pores
        a = k / 16 * TAU
        ico(b, (math.cos(a) * 0.86, math.sin(a) * 0.86, 0.23), 0.035, gl, sub=1)
    b.build("Body")
    p = MB()
    for k in range(10):
        a = k / 10 * TAU + 0.15
        d = Vector((math.cos(a), math.sin(a), 0))
        base = d * 0.55 + Vector((0, 0, 0.28))
        pts = smooth([base, base + d * 0.15 + Vector((0, 0, 0.35)), base + d * 0.35 + Vector((0, 0, 0.6)), base + d * 0.6 + Vector((0, 0, 0.62))], 2)
        tube(p, pts, interp([0.06, 0.05, 0.035, 0.0], len(pts)), sk, n=5)
        sphere(p, pts[-2], 0.03, gl, seg=6, rings=4)
    p.build("Pulse", origin=(0, 0, 0.3))
    finish("creatures", "creature_ground_maw", BUDGET)


def veil_walker():
    """A tripod: a pear-shaped sac hangs between three long, jointed legs (Leg_0..Leg_2) and trails a
    veil of glowing threads that sift microbes from the gas the ground breathes out."""
    C.reset()
    sk = skin((0.55, 0.85, 0.8), 0.5)
    gl = glow((0.5, 1.0, 0.9), 3.0)
    dk = mat("Dark", (0.06, 0.05, 0.08), 0.4)
    b = MB()
    top = Vector((0, 0, 2.7))
    lathe(b, [(0.0, 1.9), (0.22, 1.95), (0.36, 2.2), (0.34, 2.55), (0.2, 2.78), (0.0, 2.84)], sk, n=12)
    ico(b, top + Vector((0, 0, 0.12)), 0.12, dk, sub=1)
    rnd = random.Random(13)
    for k in range(18):   # the veil
        a = k / 18 * TAU + rnd.uniform(-0.08, 0.08)
        p0 = Vector((math.cos(a) * 0.3, math.sin(a) * 0.3, 2.05))
        L = rnd.uniform(0.9, 1.5)
        pts = smooth([p0, p0 + Vector((math.cos(a) * 0.06, math.sin(a) * 0.06, -L * 0.5)), p0 + Vector((rnd.uniform(-0.06, 0.06), rnd.uniform(-0.06, 0.06), -L))], 2)
        tube(b, pts, interp([0.012, 0.009, 0.006], len(pts)), sk, n=3)
        for j in (2, 4):
            sphere(b, pts[j], 0.02, gl, seg=5, rings=3)
    for k in range(6):   # glowing belt
        a = k / 6 * TAU
        ico(b, (math.cos(a) * 0.36, math.sin(a) * 0.36, 2.35), 0.04, gl, sub=1)
    b.build("Body")
    for i in range(3):
        a = i / 3 * TAU - math.pi / 2   # one leg forward (-Y)
        d = Vector((math.cos(a), math.sin(a), 0))
        hip = Vector((d.x * 0.3, d.y * 0.3, 2.45))
        knee = d * 1.0 + Vector((0, 0, 3.0))
        foot = d * 1.5 + Vector((0, 0, 0.0))
        _leg("Leg_%d" % i, hip, [hip + (knee - hip) * 0.5 + Vector((0, 0, 0.1)), knee, knee + (foot - knee) * 0.55, foot],
             [0.05, 0.04, 0.035, 0.025, 0.01], dk, extra=lambda lb, pts: sphere(lb, pts[4], 0.06, gl, seg=6, rings=4))
    finish("creatures", "creature_veil_walker", BUDGET)


def sanctum_hound():
    """Eyeless hound of the sanctum: a lean, ridged body on four legs (Leg_0..Leg_3), a whip tail and
    a Head that is one broad listening plate with glowing grooves above long jaws."""
    C.reset()
    sk = skin((0.7, 0.5, 0.82), 0.5)
    gl = glow((0.95, 0.5, 1.0), 3.2)
    dk = mat("Dark", (0.05, 0.03, 0.06), 0.35)
    b = MB()
    sp = smooth([(0, -0.6, 0.82), (0, -0.25, 0.86), (0, 0.15, 0.78), (0, 0.5, 0.8), (0, 0.75, 0.76)], 2)
    rr = interp([0.2, 0.24, 0.17, 0.2, 0.16], len(sp))
    tube(b, sp, rr, sk, n=9, up=(0, 0, 1), sx=1.0, sy=0.8, prof=lambda j, i: 1.0 if j % 3 else 1.08)
    for i in range(1, len(sp) - 1):   # spine ridge
        top = sp[i] + Vector((0, 0, rr[i] * 0.95))
        cyl(b, top, top + Vector((0, 0.06, 0.12)), 0.035, 0.0, dk, n=4)
    tail = smooth([(0, 0.75, 0.78), (0, 1.1, 0.88), (0.08, 1.45, 0.8), (0.0, 1.75, 0.6)], 3)
    tube(b, tail, interp([0.07, 0.05, 0.03, 0.0], len(tail)), sk, n=5)
    sphere(b, tail[-2], 0.04, gl, seg=6, rings=4)
    b.build("Body")
    h = MB()
    neck = Vector((0, -0.62, 0.86))
    tube(h, [neck, neck + Vector((0, -0.22, 0.12))], [0.12, 0.1], sk, n=7)
    hc = neck + Vector((0, -0.32, 0.18))
    sphere(h, hc, (0.24, 0.18, 0.06), sk, seg=12, rings=5, rot=(0.25, 0, 0))   # the listening plate
    for k in range(4):   # glowing grooves
        r = 0.07 + k * 0.045
        pts = [hc + Vector((math.sin(a) * r * 1.3, -math.cos(a) * r * 0.9 + 0.02, 0.05 + math.cos(a) * 0.015)) for a in [-1.2 + j * 0.4 for j in range(7)]]
        tube(h, pts, 0.01, gl, n=3)
    tube(h, smooth([hc + Vector((0, -0.05, -0.06)), hc + Vector((0, -0.25, -0.12)), hc + Vector((0, -0.42, -0.2))], 2),
         interp([0.07, 0.05, 0.02], 5), sk, n=6, up=(0, 0, 1), sx=0.6, sy=1.0)
    tube(h, [hc + Vector((0, -0.06, -0.14)), hc + Vector((0, -0.38, -0.24))], [0.05, 0.015], dk, n=5)
    for side in (-1, 1):
        for k in range(3):
            p = hc + Vector((side * 0.04, -0.18 - k * 0.08, -0.17 - k * 0.025))
            cyl(h, p, p + Vector((0, 0, -0.05)), 0.012, 0.0, mat("Tooth", (0.9, 0.88, 0.8), 0.5), n=3, caps=False)
    h.build("Head", origin=neck)
    for i, (y, side) in enumerate([(-0.4, 1), (-0.4, -1), (0.55, 1), (0.55, -1)]):
        hip = Vector((side * 0.16, y, 0.72))
        back = y > 0
        knee = Vector((side * 0.22, y + (0.12 if back else -0.05), 0.4))
        foot = Vector((side * 0.22, y + (-0.02 if back else 0.04), 0.0))
        _leg("Leg_%d" % i, hip, [knee, knee + (foot - knee) * 0.6 + Vector((0, 0.04 if back else 0.0, 0.0)), foot],
             [0.08, 0.05, 0.04, 0.03], sk,
             extra=lambda lb, pts: [cyl(lb, pts[-1] + Vector((dx, -0.02, 0.0)), pts[-1] + Vector((dx, -0.12, -0.02)), 0.015, 0.0, dk, n=3, caps=False)
                                    for dx in (-0.03, 0.0, 0.03)])
    finish("creatures", "creature_sanctum_hound", BUDGET)


ALL = (lantern_crab, sail_siphon, spire_kelp, reef_lancer, crater_urchin, shard_kite, glass_bloom, stilt_hunter,
       dusk_lamp, ground_maw, veil_walker, sanctum_hound)

if __name__ == "__main__":
    wanted = set(sys.argv[1:])
    for fn in ALL:
        if not wanted or fn.__name__ in wanted:
            fn()
    print("\nsummary")
    for group, name, tris, budget, objs in V.REPORT:
        print(f"  {name:26s} tris={tris:5d} / {budget}  {objs}")
