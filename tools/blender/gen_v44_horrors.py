"""The v4.4 animal-form cosmic horrors (spec v4.4 §2): five archetypes that read as an animal at first
glance and turn out to be wrong in shape.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v44_horrors.py [name ...]   (no arguments = all)
Then import in Godot once (tools/godot.sh --headless --path game --import).

Built with tools/blender/creature_kit.py like gen_v42_species.py (smooth metaball / lofted anatomy with
muscle and joint masses, a baked albedo + normal atlas, vertex ambient occlusion, a one-piece far LOD
creature_<name>_lod.glb), within the v4.2 budgets (2.5-8k triangles near, <= 1.5k far, 512² atlas).
Original designs; no blood or wounds: the wrongness is in the shape (eyes where antlers end, a face
that opens down the middle, one joint too many, a body that is an empty cage of light, a bird with
ears and no eyes). Conventions: metres, +Z up, models face Blender -Y (Godot +Z), left = +X, walkers
stand on z = 0. "Skin*" materials take the species colour, "Glow*" the glow colour, other names keep
their baked colour. Animated parts (game/scripts/creatures/creature.gd, horror_creature.gd):
  creature_eye_antler   deer whose antler tines end in eyes (GlowEye: they blink)   Head (skull, turns), Leg_0..Leg_3
  creature_split_hound  hound whose face opens down the middle on an inner face    Head, Face_L / Face_R (hinged halves), Leg_0..Leg_3
  creature_stilt_hare   hare with one joint too many in every leg, forward eyes    Head, Leg_0..Leg_3
  creature_hollow_stag  stag whose chest is an empty rib cage with a light inside  Head, Pulse (the light), Leg_0..Leg_3
  creature_echo_bird    tall eyeless ground bird with ear funnels and sole feet    Head (skull, tilts), Leg_0 (+X) / Leg_1 (-X)
"""
import math
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402,F401
import bmesh  # noqa: E402
from mathutils import Vector  # noqa: E402

import creature_kit as K  # noqa: E402

TAU = math.tau
V = Vector


def stare_eye(iris=(1.0, 0.95, 0.75), sclera=(0.55, 0.52, 0.48), pupil=0.3, iris_r=0.62):
    """Eye ball (attribute 'eloc', +Z = gaze) made to read from a distance: a pale sclera, a wide
    bright iris and a large round black pupil — a stare, not a bead."""
    def r(g):
        x, y, z = g.xyz(g.attr("eloc"))
        rad = g.math("SQRT", g.add(g.mul(x, x), g.mul(y, y)))
        front = g.maprange(z, 0.1, 0.4, 0.0, 1.0)
        fib = g.noise(g.vmul(g.attr("eloc"), (14.0, 14.0, 1.0)), 6.0, 4.0, 0.6)
        iris_c = g.cmul(g.rgb(iris), g.grey(g.maprange(fib, 0.3, 0.7, 0.6, 1.1)))
        iris_c = g.mix(g.maprange(rad, iris_r - 0.12, iris_r, 0.0, 1.0), iris_c, g.rgb((0.05, 0.04, 0.03)))   # dark limbal ring
        c = g.mix(g.mul(front, g.maprange(rad, iris_r, iris_r + 0.06, 1.0, 0.0)), g.rgb(sclera), iris_c)
        c = g.mix(g.mul(front, g.maprange(rad, pupil, pupil + 0.04, 1.0, 0.0)), c, g.rgb((0.006, 0.006, 0.008)))
        h = g.mul(g.maprange(rad, iris_r - 0.05, iris_r + 0.08, 0.0, 1.0), -0.3)
        return c, h
    return r


def _half(o, side, cap_mat, gap=0.003):
    """Keep the x * side >= 0 half of a mesh piece, close the cut with a flat cap of cap_mat and move
    the half `gap` m out (the two halves of a split face meet with a hairline gap)."""
    me = o.data
    if cap_mat not in [m.name for m in me.materials]:
        me.materials.append(K._mat(cap_mat))
    cap_i = [m.name for m in me.materials].index(cap_mat)
    bm = bmesh.new()
    bm.from_mesh(me)
    res = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0, 0, 0), plane_no=(1, 0, 0),
                                 clear_inner=side > 0, clear_outer=side < 0)
    cut = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
    fill = bmesh.ops.triangle_fill(bm, use_beauty=True, use_dissolve=False, edges=cut)
    for f in fill["geom"]:
        if isinstance(f, bmesh.types.BMFace):
            f.material_index = cap_i
            f.smooth = False
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    for v in bm.verts:
        v.co.x += side * gap
    bm.to_mesh(me)
    bm.free()
    me.update()
    return o


def _deer_leg(part, hip, side, y, front, h, radii, hoof_mat="Dark", extra=False):
    """A slender ungulate leg from hip to hoof (h: hip height). front: elbow back, knee forward; hind:
    stifle forward, hock back. extra: one more joint (the stilt hare's zigzag)."""
    x = side * abs(hip[0])
    if front:
        joints = [V(hip), V((x * 1.05, y + 0.02, h * 0.55)), V((x * 1.05, y + 0.02 - 0.0, h * 0.17)), V((x * 1.05, y - 0.02, 0.035))]
    else:
        joints = [V(hip), V((x * 1.05, y - 0.11, h * 0.62)), V((x * 1.08, y + 0.11, h * 0.38)), V((x * 1.08, y + 0.05, 0.035))]
    part.limb(joints, radii, "Skin", style="flesh", n=10, per=3, bulge=0.38)
    f = joints[-1]
    for dx in (-0.022, 0.022):   # cloven hoof
        part.ellipsoid(f + V((dx, -0.03, -0.012)), (0.024, 0.045, 0.03), hoof_mat, seg=8, rings=5)
    return joints


# ================================================================== eye_antler
def eye_antler():
    """A slender deer (withers 1.3 m) gone thin enough to show its ribs, with a long neck that ends in
    a separately turning skull (Head: it can twist round much further than a neck allows), dark
    deer eyes, large ears — and branching antlers whose every tine ends in a lidded, glowing eye
    (GlowEye) looking out in its own direction. Four long legs with cloven hooves (Leg_0..Leg_3)."""
    K.begin("creature_eye_antler", seed=4401)
    K.mat("Skin", K.skin(back=0.5, belly=1.0, mottle=0.3, mottle_scale=2.4, wrinkle=0.45, pores=0.35, spots=0.3, spot_scale=11.0),
          rough=0.62, bump=1.1)
    K.mat("Antler", K.bark(back=0.85, belly=0.95, fibre=0.55, axis=(1.0, 1.0, 0.35), ridges=0.55, ridge_scale=22.0, knots=0.25,
                           color=(0.46, 0.4, 0.34)), rough=0.75, bump=1.4)
    K.mat("SkinVelvet", K.skin(back=0.7, belly=0.9, mottle=0.25, mottle_scale=8.0, wrinkle=0.7, pores=0.6), rough=0.7, bump=1.0)
    K.mat("Dark", K.keratin((0.07, 0.06, 0.06), rings=0.2), rough=0.4)
    K.mat("Eye", K.eyeball(iris=(0.16, 0.1, 0.07), pupil="round"), rough=0.04, cavity=0.0)
    K.mat("GlowEye", stare_eye(), rough=0.05, cavity=0.0)
    body = K.Part("Body", tris=2600)
    els = K.chain([(0, -0.46, 1.2), (0, -0.22, 1.22), (0, 0.06, 1.16), (0, 0.34, 1.14), (0, 0.56, 1.14)], [0.23, 0.26, 0.2, 0.22, 0.21], k=2.2)
    els += [K.ellip((0, -0.3, 1.08), 0.2, (0.85, 1.35, 1.0), k=2.4),          # chest keel
            K.ellip((0, -0.4, 1.38), 0.12, (0.75, 1.3, 0.7), k=2.6)]          # withers
    for s in (1, -1):
        els += [K.ellip((s * 0.14, -0.4, 1.18), 0.12, (0.7, 1.25, 1.3), k=2.6),   # shoulders
                K.ellip((s * 0.15, 0.46, 1.12), 0.14, (0.75, 1.3, 1.3), k=2.6)]   # haunches
    els += K.chain([(0, 0.62, 1.2), (0, 0.72, 1.14), (0, 0.76, 1.04)], [0.05, 0.04, 0.02], k=3.0)   # tail
    # the neck rises from the withers to the skull base; the skull itself is the Head
    els += K.chain([(0, -0.5, 1.28), (0, -0.66, 1.52), (0, -0.78, 1.76), (0, -0.84, 1.9)], [0.15, 0.11, 0.085, 0.078], k=2.4)
    trunk = body.blob(els, "Skin", res=0.018, tris=None, wobble=0.004, wobble_scale=5.0)
    # too thin: the ribs show through the flank
    K.groove(trunk, [[(0, -0.36, 1.13), (0, 0.18, 1.13)]], mode="rings", period=0.075, amp=0.009,
             falloff=lambda t: math.sin(math.pi * t) ** 0.6)
    K.decimate(trunk, 2000)
    head = K.Part("Head", pivot=(0, -0.84, 1.9), uv=1.7, tris=2900)
    hc = V((0, -0.9, 1.96))
    head.blob([K.ellip(hc, 0.1, (0.82, 1.1, 0.86), k=2.6), K.ball(hc + V((0, 0.06, -0.04)), 0.075, k=2.8)] +
              K.chain([hc + V((0, -0.07, -0.02)), hc + V((0, -0.19, -0.07)), hc + V((0, -0.28, -0.11))], [0.072, 0.055, 0.042], k=3.0) +
              [K.ellip(hc + V((0, -0.29, -0.11)), 0.04, (1.1, 0.8, 0.8), k=3.0)], "Skin", res=0.012, tris=900)
    for s in (1, -1):
        head.eye(hc + V((s * 0.072, -0.07, 0.03)), 0.028, (s * 0.95, -0.35, 0.12), "Eye", seg=12, rings=8)
        head.ellipsoid(hc + V((s * 0.02, -0.33, -0.1)), (0.01, 0.012, 0.008), "Dark", seg=6, rings=4, lod=False)   # nostrils
        head.petal(hc + V((s * 0.07, 0.05, 0.06)), (s * 0.85, 0.35, 0.45), "Skin", length=0.17, width=0.09, cup=0.025, curl=0.02, nu=5, nv=3)
        # antlers: a main beam up, back and out, three tines off it and the beam's own end; every tip an eye
        b0 = hc + V((s * 0.05, 0.02, 0.08))
        beam = [b0, b0 + V((s * 0.07, 0.05, 0.16)), b0 + V((s * 0.17, 0.1, 0.34)), b0 + V((s * 0.26, 0.05, 0.53)), b0 + V((s * 0.3, -0.04, 0.68))]
        head.tube(beam, [0.032, 0.026, 0.021, 0.017, 0.014], "Antler", n=9, per=3, cap1=None)
        P = K.catmull(beam, 3)
        tines = [(2, (s * 0.1, -0.9, 0.35), 0.16), (6, (s * 0.35, -0.55, 0.7), 0.15), (9, (-s * 0.15, -0.45, 0.85), 0.13),
                 (len(P) - 1, (s * 0.25, -0.35, 0.9), 0.04)]
        for i, d, ln in tines:
            root = P[i]
            dd = V(d).normalized()
            tip = root + dd * ln + V((0, 0, 0.02))
            if ln > 0.05:
                head.tube([root, root.lerp(tip, 0.5) + V((0, 0, 0.015)), tip], [0.015, 0.012, 0.011], "Antler", n=7, per=2, cap1=None)
            gaze = (tip - root).normalized() if ln > 0.05 else V((s * 0.3, -0.6, 0.4)).normalized()
            head.lathe([(0.0, -0.016), (0.036, 0.0), (0.064, 0.04), (0.07, 0.074), (0.058, 0.09)], "SkinVelvet", n=14, per=1,
                       M=K.xform(tip, K.aim(gaze)))   # the velvet cup the eye sits in, its rim a lid
            head.eye(tip + gaze * 0.058, 0.058, gaze, "GlowEye", seg=16, rings=10)
    for i, (y, side) in enumerate([(-0.4, 1), (-0.4, -1), (0.47, 1), (0.47, -1)]):
        hip = (side * 0.15, y, 1.12)
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=480)
        _deer_leg(leg, hip, side, y, y < 0, 1.12, [0.095, 0.05, 0.034, 0.032])
    K.finish(tex=512, ground=True)


# ================================================================== split_hound
def split_hound():
    """A lean, high-shouldered hound with a ridge of vertebrae and a whip tail (Body), four
    digitigrade legs with clawed paws (Leg_0..Leg_3) and a Head (pivot at the neck base). Its face is
    two hinged halves, Face_L (+X) and Face_R (-X), split down the middle from brow to chin with
    one ordinary dog eye each; they swing open sideways on an inner face: a pale glowing mask with a
    ring of small eyes round a soft round mouth of ridges."""
    K.begin("creature_split_hound", seed=4403)
    K.mat("Skin", K.skin(back=0.5, belly=1.0, mottle=0.35, mottle_scale=3.2, wrinkle=0.6, pores=0.45, spots=0.12, spot_scale=8.0),
          rough=0.55, bump=1.2)
    K.mat("SkinInner", K.membrane(base=0.95, veins=0.55, vein_scale=26.0), rough=0.3, cavity=0.35)
    K.mat("Dark", K.keratin((0.06, 0.05, 0.06), rings=0.2), rough=0.35)
    K.mat("Eye", K.eyeball(iris=(0.55, 0.32, 0.12), pupil="round"), rough=0.04, cavity=0.0)
    K.mat("GlowFace", K.glow_veins(0.9, 0.3, 9.0), glow=True)
    K.mat("GlowEye", K.eyeball(iris=(1.0, 1.0, 0.85), pupil="round", sclera=(0.3, 0.3, 0.3)), rough=0.05, cavity=0.0)
    body = K.Part("Body", tris=2500)
    els = K.chain([(0, -0.6, 0.94), (0, -0.4, 0.98), (0, -0.14, 0.92), (0, 0.16, 0.86), (0, 0.44, 0.86), (0, 0.64, 0.84)],
                  [0.13, 0.16, 0.13, 0.1, 0.14, 0.12], k=2.2)
    els += [K.ellip((0, -0.36, 0.78), 0.15, (0.78, 1.4, 1.0), k=2.2)]   # deep chest
    for s in (1, -1):   # shoulder blades jut above the spine (too high), haunches
        els += [K.ellip((s * 0.1, -0.44, 1.02), 0.1, (0.6, 1.2, 1.3), rot=(0.3, s * 0.2, 0), k=2.6),
                K.ellip((s * 0.12, 0.5, 0.82), 0.12, (0.75, 1.3, 1.3), k=2.5)]
    els += K.chain([(0, 0.68, 0.86), (0, 0.98, 0.9), (0.05, 1.3, 0.8), (0.02, 1.62, 0.56)], [0.06, 0.04, 0.025, 0.012], k=3.0)
    trunk = body.blob(els, "Skin", res=0.02, tris=1900, wobble=0.004, wobble_scale=6.0)
    K.groove(trunk, [[(0, -0.3, 0.86), (0, 0.12, 0.84)]], mode="rings", period=0.06, amp=0.008, falloff=lambda t: math.sin(math.pi * t))
    for k in range(11):   # vertebrae knuckles along the back
        y = -0.52 + k * 0.11
        z = 1.07 - 0.12 * max(0.0, (y + 0.3)) / 0.9 - (0.04 if k > 7 else 0.0)
        body.ellipsoid((0, y, z), (0.026, 0.04, 0.022), "Skin", seg=8, rings=5)
    head = K.Part("Head", pivot=(0, -0.62, 0.92), uv=1.7, tris=1500)
    neck = V((0, -0.62, 0.94))
    hc = V((0, -0.92, 1.04))
    head.blob(K.chain([neck, V((0, -0.76, 1.0)), V((0, -0.86, 1.03))], [0.11, 0.095, 0.09], k=2.5) +
              [K.ball(hc + V((0, 0.05, 0.01)), 0.095, k=2.6)], "Skin", res=0.014, tris=700)
    for s in (1, -1):   # ears laid back
        head.petal(hc + V((s * 0.06, 0.06, 0.07)), (s * 0.45, 0.85, 0.35), "Skin", length=0.14, width=0.07, cup=0.02, curl=-0.02, nu=5, nv=3)
    # the inner face (hidden inside the closed outer face): a glowing mask, a ring of six eyes, a mouth
    ic = hc + V((0, -0.12, -0.02))
    head.blob([K.ellip(ic, 0.075, (0.9, 0.75, 1.0), k=2.8), K.ellip(ic + V((0, -0.05, -0.05)), 0.05, (0.8, 0.7, 0.8), k=3.0)],
              "GlowFace", res=0.01, tris=360)
    for k in range(6):
        a = k / 6 * TAU + math.pi / 6
        p = ic + V((math.cos(a) * 0.045, -0.06, math.sin(a) * 0.05 + 0.01))
        head.eye(p, 0.012, (math.cos(a) * 0.4, -1.0, math.sin(a) * 0.4), "GlowEye", seg=8, rings=6)
    mc = ic + V((0, -0.07, -0.03))
    head.lathe([(0.0, -0.012), (0.02, -0.01), (0.026, 0.0), (0.018, 0.006), (0.008, 0.002), (0.0, -0.004)], "SkinInner", n=16, per=1,
               M=K.xform(mc, K.aim((0, -1, -0.3))), k=lambda u, v: 1.0 + 0.18 * math.cos(u * TAU * 8))   # the soft ridged mouth
    # the outer face: brow, cheeks and muzzle as one dog's face, split down the middle into two halves
    outer = [K.ellip(hc + V((0, -0.05, 0.02)), 0.095, (0.88, 1.0, 0.92), k=2.6)]
    outer += K.chain([hc + V((0, -0.1, -0.02)), hc + V((0, -0.24, -0.07)), hc + V((0, -0.36, -0.11))], [0.08, 0.06, 0.045], k=3.0)
    outer += [K.ellip(hc + V((0, -0.2, -0.13)), 0.045, (0.95, 2.4, 0.6), k=3.0)]   # lower jaw line
    for s in (1, -1):
        outer += [K.ellip(hc + V((s * 0.05, -0.08, -0.04)), 0.042, (0.8, 1.2, 0.9), k=3.0)]   # cheek muscle
    for s, nm in ((1, "Face_L"), (-1, "Face_R")):
        face = K.Part(nm, pivot=hc + V((s * 0.1, 0.02, 0.0)), uv=1.6, tris=700)
        half = K.blob(outer, "Skin", res=0.012, tris=None)
        _half(half, s, "SkinInner")
        K.decimate(half, 560)
        face.add(half)
        face.eye(hc + V((s * 0.068, -0.12, 0.04)), 0.026, (s * 0.7, -0.75, 0.15), "Eye", seg=12, rings=8)
        face.ellipsoid(hc + V((s * 0.02, -0.4, -0.1)), (0.012, 0.014, 0.01), "Dark", seg=6, rings=4, lod=False)   # nostril
        face.tube([hc + V((s * 0.004, -0.06, 0.1)), hc + V((s * 0.004, -0.2, 0.02)), hc + V((s * 0.004, -0.37, -0.07)), hc + V((s * 0.004, -0.3, -0.16))],
                  0.004, "GlowFace", n=4, per=3)   # the seam's light leaking through
        for k in range(4):   # small front teeth at the lip: closed, ordinary
            head_y = -0.3 - k * 0.025
            face.horn(hc + V((s * (0.014 + 0.008 * k), head_y, -0.15)), (0, -0.1, -1), 0.025, 0.006, "Dark", n=4, per=1, lod=False)
    for i, (y, side) in enumerate([(-0.4, 1), (-0.4, -1), (0.52, 1), (0.52, -1)]):
        hip = V((side * 0.13, y, 0.76))
        if y > 0:   # digitigrade hind leg
            joints = [hip, V((side * 0.16, y - 0.12, 0.48)), V((side * 0.17, y + 0.13, 0.24)), V((side * 0.17, y + 0.05, 0.03))]
        else:
            joints = [hip, V((side * 0.17, y + 0.05, 0.44)), V((side * 0.17, y - 0.02, 0.16)), V((side * 0.17, y - 0.05, 0.03))]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=440)
        leg.limb(joints, [0.062, 0.038, 0.028, 0.026], "Skin", style="flesh", n=9, per=3, bulge=0.36)
        paw = joints[-1] + V((0, -0.035, 0.0))
        leg.ellipsoid(paw, (0.045, 0.065, 0.032), "Skin", seg=10, rings=6)
        for dx in (-0.025, 0.0, 0.025):
            leg.horn(paw + V((dx, -0.05, 0.0)), (0, -1, -0.6), 0.05, 0.01, "Dark", n=4, per=1, lod=False)
    K.finish(tex=512, ground=True)


# ================================================================== stilt_hare
def stilt_hare():
    """A hare raised on stilts: a hunched hare's body and powder-puff tail at hip height (0.85 m), four
    long legs that each fold one time too many (a zigzag of four segments, Leg_0..Leg_3), long ears
    with a kink part-way up, and a Head whose large eyes face forward like a hunter's, with the
    eyeshine of a night animal (a glowing ring)."""
    K.begin("creature_stilt_hare", seed=4405)
    K.mat("Skin", K.skin(back=0.55, belly=1.0, mottle=0.4, mottle_scale=3.5, wrinkle=0.25, pores=0.2, spots=0.0,
                         stripes=0.18, stripe_scale=26.0, stripe_axis=(0.3, 1.0, 0.2)), rough=0.8, bump=0.8)
    K.mat("SkinEar", K.membrane(base=0.92, veins=0.5, vein_scale=7.0), rough=0.55)
    K.mat("Dark", K.keratin((0.05, 0.045, 0.05), rings=0.2), rough=0.35)
    K.mat("Eye", K.eyeball(iris=(0.08, 0.06, 0.05), pupil="round"), rough=0.03, cavity=0.0)
    K.mat("Glow", K.glow_veins(0.9, 0.25, 14.0), glow=True)
    body = K.Part("Body", tris=2000)
    els = K.chain([(0, -0.22, 0.84), (0, -0.06, 0.91), (0, 0.1, 0.92), (0, 0.25, 0.85)], [0.1, 0.125, 0.145, 0.14], k=2.2)
    els += [K.ellip((0, 0.19, 0.83), 0.15, (0.95, 1.15, 0.95), k=2.4),    # the heavy rump
            K.ellip((0, -0.16, 0.8), 0.1, (0.9, 1.1, 1.1), k=2.6)]     # chest
    for s in (1, -1):
        els += [K.ellip((s * 0.1, 0.16, 0.84), 0.11, (0.8, 1.2, 1.2), k=2.6), K.ellip((s * 0.08, -0.15, 0.85), 0.07, (0.8, 1.2, 1.2), k=2.6)]
    els += K.chain([(0, -0.2, 0.9), (0, -0.28, 0.98)], [0.08, 0.07], k=2.6)   # neck
    trunk = body.blob(els, "Skin", res=0.016, tris=1600, wobble=0.005, wobble_scale=8.0)
    del trunk
    body.ellipsoid((0, 0.36, 0.86), (0.07, 0.06, 0.07), "Skin", seg=12, rings=8)   # tail puff
    for k in range(7):   # faint glowing marks down the spine
        body.ellipsoid((0, -0.12 + k * 0.06, 1.05 - 0.04 * abs(k - 3) / 3 - (0.03 if k > 4 else 0)), (0.012, 0.02, 0.008), "Glow", seg=6, rings=4)
    head = K.Part("Head", pivot=(0, -0.28, 0.98), uv=1.8, tris=1500)
    hc = V((0, -0.38, 1.04))
    head.blob([K.ellip(hc, 0.072, (0.85, 1.3, 0.9), k=2.6), K.ellip(hc + V((0, -0.1, -0.03)), 0.048, (0.85, 1.0, 0.78), k=3.0)],
              "Skin", res=0.009, tris=700)
    head.ellipsoid(hc + V((0, -0.148, -0.025)), (0.012, 0.009, 0.009), "Dark", seg=8, rings=5)   # nose
    for s in (1, -1):
        # large eyes set forward like a hunter's, ringed with eyeshine
        c = hc + V((s * 0.05, -0.05, 0.03))
        gaze = V((s * 0.5, -1.0, 0.08))
        head.eye(c, 0.019, gaze, "Eye", seg=14, rings=9)
        ring = [c + K.aim(gaze) @ V((math.cos(a) * 0.0195, math.sin(a) * 0.0195, 0.008)) for a in [j / 14 * TAU for j in range(15)]]
        head.tube(ring, 0.0022, "Glow", n=4, per=1)
        # long ears with a kink part-way up, like a second joint
        root = hc + V((s * 0.03, 0.04, 0.06))
        d1 = V((s * 0.12, 0.12, 1.0)).normalized()
        kink = root + d1 * 0.17
        head.petal(root, d1, "SkinEar", length=0.18, width=0.085, cup=0.03, curl=0.01, up=(s * 0.3, -1.0, 0.0), thick=0.012, nu=7, nv=4)
        head.petal(kink, (s * 0.55, 0.65, 0.5), "SkinEar", length=0.21, width=0.08, cup=0.03, curl=0.02, up=(s * 0.3, -1.0, 0.3), thick=0.011, nu=7, nv=4)
        head.ellipsoid(kink, 0.02, "Skin", seg=8, rings=5)   # the knuckle at the kink
    for i, (y, side) in enumerate([(-0.15, 1), (-0.15, -1), (0.18, 1), (0.18, -1)]):
        hip = V((side * 0.1, y, 0.8))
        x = side * 0.12
        if y > 0:   # hind: forward, back, forward, back — one fold too many — then the long hare foot
            joints = [hip, V((x, y - 0.12, 0.64)), V((x, y + 0.1, 0.44)), V((x, y - 0.08, 0.25)), V((x, y + 0.06, 0.05)), V((x, y - 0.12, 0.025))]
            radii = [0.075, 0.045, 0.034, 0.03, 0.026, 0.02]
        else:
            joints = [hip, V((x, y + 0.08, 0.6)), V((x, y - 0.08, 0.42)), V((x, y + 0.06, 0.24)), V((x, y - 0.05, 0.06)), V((x, y - 0.1, 0.025))]
            radii = [0.055, 0.035, 0.028, 0.025, 0.022, 0.018]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=420)
        leg.limb(joints, radii, "Skin", style="flesh", n=9, per=3, bulge=0.45)
        for j in joints[1:-2]:   # the joints stand out like knuckles
            leg.ellipsoid(j, radii[1] * 0.95, "Skin", seg=8, rings=5)
        for dx in (-0.012, 0.012):
            leg.horn(joints[-1] + V((dx, -0.02, 0.0)), (0, -1, -0.4), 0.03, 0.007, "Dark", n=4, per=1, lod=False)
    K.finish(tex=512, ground=True)


# ================================================================== hollow_stag
def hollow_stag():
    """A tall stag (withers 1.45 m) whose hide covers only its shoulders, haunches, neck and head: in
    between, its chest is an empty cage of pale ribs from spine to breastbone, and a light hangs in
    the middle of it (Pulse: a glowing core with motes round it, breathing). Heavy bone antlers,
    sunken eye hollows with pinpoint glints, four long legs (Leg_0..Leg_3)."""
    K.begin("creature_hollow_stag", seed=4407)
    K.mat("Skin", K.skin(back=0.5, belly=0.95, mottle=0.35, mottle_scale=2.0, wrinkle=0.5, pores=0.4), rough=0.7, bump=1.1)
    K.mat("Bone", K.stone(color=(0.6, 0.56, 0.48), cracks=0.3, lichen=0.15, lichen_col=(0.36, 0.4, 0.34), grain=0.4, scale=2.5),
          rough=0.6, bump=1.2)
    K.mat("Dark", K.keratin((0.06, 0.05, 0.05), rings=0.2), rough=0.4)
    K.mat("Glow", K.glow_veins(0.9, 0.25, 12.0), glow=True)
    K.mat("GlowCore", K.glow_veins(0.8, 0.45, 5.0), glow=True)
    body = K.Part("Body", tris=3000)
    fore = [K.ellip((0, -0.48, 1.32), 0.24, (0.85, 0.9, 1.0), k=2.4), K.ellip((0, -0.5, 1.5), 0.13, (0.75, 1.2, 0.7), k=2.6)]
    hind = [K.ellip((0, 0.5, 1.28), 0.24, (0.9, 0.95, 1.0), k=2.4)]
    for s in (1, -1):
        fore += [K.ellip((s * 0.16, -0.48, 1.26), 0.13, (0.7, 1.15, 1.35), k=2.6)]
        hind += [K.ellip((s * 0.17, 0.5, 1.2), 0.15, (0.75, 1.25, 1.35), k=2.6)]
    fore += K.chain([(0, -0.56, 1.42), (0, -0.74, 1.66), (0, -0.88, 1.9), (0, -0.95, 2.02)], [0.14, 0.095, 0.075, 0.07], k=2.4)   # neck
    hind += K.chain([(0, 0.7, 1.36), (0, 0.8, 1.3), (0, 0.84, 1.2)], [0.055, 0.045, 0.02], k=3.0)   # tail
    body.blob(fore, "Skin", res=0.024, tris=1100, wobble=0.004)
    body.blob(hind, "Skin", res=0.024, tris=850, wobble=0.004)
    # the spine across the gap and the rib cage below it
    spine = [(0, -0.36, 1.5), (0, -0.12, 1.52), (0, 0.12, 1.5), (0, 0.36, 1.46)]
    body.tube(spine, [0.05, 0.045, 0.045, 0.05], "Bone", n=10, per=3)
    for k in range(7):
        y = -0.3 + k * 0.1
        z = 1.5 - 0.02 * abs(k - 2)
        body.ellipsoid((0, y, z + 0.04), (0.02, 0.03, 0.035), "Bone", seg=8, rings=5)   # vertebra spines
        depth = 0.52 - 0.05 * abs(k - 2.5)
        for s in (1, -1):
            w = 0.27 - 0.012 * abs(k - 2.5)
            rib = [(s * 0.03, y, z), (s * w * 0.85, y + 0.01, z - 0.06), (s * w, y + 0.03, z - depth * 0.45), (s * w * 0.8, y + 0.04, z - depth * 0.85),
                   (s * 0.03, y + 0.03, z - depth)]
            body.tube(rib, [0.022, 0.02, 0.018, 0.016, 0.014], "Bone", n=7, per=3)
    body.tube([(0, -0.34, 0.97), (0, -0.1, 0.96), (0, 0.16, 0.98), (0, 0.32, 1.0)], [0.03, 0.026, 0.024, 0.02], "Bone", n=8, per=3)   # breastbone
    light = K.Part("Pulse", pivot=(0, 0.0, 1.22), uv=1.0, tris=700)
    light.ellipsoid((0, 0.0, 1.22), (0.15, 0.16, 0.15), "GlowCore", seg=18, rings=12)
    for k in range(9):   # motes drifting round the core
        a = k / 9 * TAU
        r = 0.18 + 0.05 * math.sin(k * 1.7)
        light.ellipsoid((math.cos(a) * r * 0.8, math.sin(a) * r, 1.22 + 0.09 * math.sin(k * 2.3)), 0.018, "Glow", seg=6, rings=4)
    head = K.Part("Head", pivot=(0, -0.95, 2.02), uv=1.6, tris=2300)
    hc = V((0, -1.02, 2.08))
    head.blob([K.ellip(hc, 0.11, (0.85, 1.1, 0.85), k=2.6)] +
              K.chain([hc + V((0, -0.08, -0.03)), hc + V((0, -0.22, -0.09)), hc + V((0, -0.34, -0.13))], [0.078, 0.058, 0.046], k=3.0) +
              [K.ellip(hc + V((s * 0.065, -0.05, 0.03)), 0.04, (0.9, 1.1, 0.9), k=3.0, neg=True) for s in (1, -1)],   # sunken eye hollows
              "Skin", res=0.012, tris=900)
    for s in (1, -1):
        head.ellipsoid(hc + V((s * 0.058, -0.055, 0.03)), 0.022, "Dark", seg=10, rings=6)    # the hollow's dark
        head.ellipsoid(hc + V((s * 0.062, -0.07, 0.032)), 0.006, "Glow", seg=6, rings=4)    # a pinpoint glint
        head.ellipsoid(hc + V((s * 0.02, -0.38, -0.12)), (0.01, 0.012, 0.008), "Dark", seg=6, rings=4, lod=False)
        head.petal(hc + V((s * 0.075, 0.05, 0.05)), (s * 0.9, 0.3, 0.3), "Skin", length=0.15, width=0.08, cup=0.02, curl=0.02, nu=5, nv=3)
        b0 = hc + V((s * 0.05, 0.03, 0.08))   # heavy bone antlers: a beam with five tines, no eyes
        beam = [b0, b0 + V((s * 0.1, 0.08, 0.2)), b0 + V((s * 0.26, 0.16, 0.38)), b0 + V((s * 0.36, 0.1, 0.62)), b0 + V((s * 0.38, -0.02, 0.82))]
        head.tube(beam, [0.04, 0.034, 0.028, 0.022, 0.012], "Bone", n=9, per=3, cap1="point")
        P = K.catmull(beam, 3)
        for i, d, ln in [(2, (s * 0.1, -1.0, 0.4), 0.2), (5, (s * 0.2, -0.8, 0.6), 0.22), (8, (s * 0.45, -0.4, 0.8), 0.2),
                         (10, (-s * 0.2, -0.3, 0.9), 0.18), (11, (s * 0.5, 0.3, 0.8), 0.14)]:
            head.horn(P[i], d, ln, 0.018, "Bone", n=7, per=2, bend=(0, 0, 0.03))
    for i, (y, side) in enumerate([(-0.48, 1), (-0.48, -1), (0.52, 1), (0.52, -1)]):
        hip = (side * 0.17, y, 1.22)
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=480)
        _deer_leg(leg, hip, side, y, y < 0, 1.22, [0.11, 0.058, 0.04, 0.036])
    K.finish(tex=512, ground=True)


# ================================================================== echo_bird
def echo_bird():
    """A tall flightless ground bird (2.1 m): a drooping cloak of long plumes over the body, stub
    wings, a fan of long tail quills with pale glowing tips, two long legs (Leg_0 +X, Leg_1 -X) that
    end not in toes but in broad flat soles, and a long S-neck to a Head (pivot at the skull base)
    with a thin down-curved bill, no eyes at all, and two large ear funnels."""
    K.begin("creature_echo_bird", seed=4409)
    K.mat("Skin", K.skin(back=0.6, belly=1.0, mottle=0.3, mottle_scale=4.0, wrinkle=0.5, pores=0.5), rough=0.6, bump=1.0)
    K.mat("SkinPlume", K.membrane(base=0.85, veins=0.35, vein_scale=30.0), rough=0.75)
    K.mat("SkinEar", K.membrane(base=0.95, veins=0.6, vein_scale=12.0), rough=0.45, cavity=0.5)
    K.mat("Dark", K.keratin((0.06, 0.055, 0.05), rings=0.3), rough=0.45)
    K.mat("Beak", K.keratin((0.32, 0.29, 0.25), rings=0.35, ring_scale=60.0), rough=0.35)
    K.mat("Glow", K.glow_veins(0.9, 0.3, 16.0), glow=True)
    body = K.Part("Body", tris=3400)
    els = [K.ellip((0, 0.0, 1.2), 0.3, (0.8, 1.25, 0.85), k=2.2), K.ellip((0, -0.22, 1.28), 0.2, (0.8, 1.0, 0.95), k=2.4),
           K.ellip((0, 0.26, 1.16), 0.2, (0.75, 1.1, 0.8), k=2.4)]
    for s in (1, -1):
        els += [K.ellip((s * 0.14, 0.02, 1.0), 0.12, (0.7, 1.0, 1.3), k=2.6)]   # thigh muscle
    els += K.chain([(0, -0.3, 1.38), (0, -0.46, 1.62), (0, -0.42, 1.86), (0, -0.52, 2.02)], [0.085, 0.052, 0.044, 0.04], k=2.6)   # S-neck
    trunk = body.blob(els, "Skin", res=0.022, tris=1500, wobble=0.004)
    del trunk
    for k in range(48):   # the drooping cloak of plumes, three rows
        a = (k % 16) / 15.0 * math.pi * 1.5 - math.pi * 0.75
        row = k // 16
        y0 = -0.26 + row * 0.2 + 0.03 * math.sin(k * 1.3)
        base = V((math.sin(a) * 0.22 * (1.0 - 0.1 * row), y0, 1.4 - 0.03 * row + 0.06 * math.cos(a)))
        d = V((math.sin(a) * 0.55, 0.3 + 0.2 * row, -0.9))
        body.petal(base, d, "SkinPlume", length=0.46 - 0.06 * row, width=0.11, cup=0.02, curl=0.06, up=(math.sin(a), 0.2, 0.4), thick=0.008, nu=5, nv=2)
    for s in (1, -1):   # stub wings
        body.petal(V((s * 0.22, -0.12, 1.3)), (s * 0.6, 0.6, -0.5), "SkinPlume", length=0.28, width=0.12, cup=0.03, curl=0.04, thick=0.01, nu=5, nv=3)
    for k in range(7):   # the tail fan: long quills with glowing tips
        a = (k - 3) * 0.2
        root = V((0, 0.4, 1.22))
        d = V((math.sin(a) * 0.5, 0.75, 0.55 - 0.1 * abs(k - 3)))
        tip = root + d.normalized() * (0.85 - 0.06 * abs(k - 3))
        body.tube([root, root.lerp(tip, 0.5) + V((0, 0.03, 0.06)), tip], [0.012, 0.009, 0.005], "Dark", n=5, per=3)
        body.sheet(lambda u, v, root=root, tip=tip, a=a: root.lerp(tip, 0.15 + 0.8 * u) + V((math.cos(a), -math.sin(a) * 0.3, 0.0)) * (v - 0.5) * 0.09 * math.sin(math.pi * u) ** 0.5,
                   "SkinPlume", nu=7, nv=2, thick=0.006)
        body.ellipsoid(tip, 0.022, "Glow", seg=7, rings=5)
    head = K.Part("Head", pivot=(0, -0.52, 2.02), uv=1.8, tris=1500)
    hc = V((0, -0.58, 2.08))
    head.blob([K.ellip(hc, 0.075, (0.85, 1.25, 0.9), k=2.6), K.ellip(hc + V((0, -0.06, -0.01)), 0.05, (0.9, 1.0, 0.85), k=3.0)],
              "Skin", res=0.01, tris=600)
    head.tube([hc + V((0, -0.09, -0.01)), hc + V((0, -0.24, -0.04)), hc + V((0, -0.38, -0.1)), hc + V((0, -0.46, -0.17))],
              [0.022, 0.014, 0.008, 0.002], "Beak", n=10, per=3, sx=0.8, cap1="point")
    for s in (1, -1):   # ear funnels where eyes should be
        c = hc + V((s * 0.045, 0.03, 0.05))
        d = V((s * 0.75, 0.45, 0.55))
        head.lathe([(0.012, -0.004), (0.022, 0.03), (0.034, 0.07), (0.052, 0.11), (0.06, 0.125), (0.046, 0.12), (0.028, 0.08), (0.014, 0.034), (0.006, 0.0)],
                   "SkinEar", n=18, per=2, M=K.xform(c, K.aim(d)), k=lambda u, v: 1.0 + 0.12 * math.cos(u * TAU) * v)
        head.ellipsoid(c + d.normalized() * 0.012, 0.012, "Dark", seg=8, rings=5)   # the ear's dark opening
    for i, side in enumerate((1, -1)):
        hip = V((side * 0.15, 0.02, 1.02))
        x = side * 0.17
        joints = [hip, V((x, -0.12, 0.66)), V((x, 0.08, 0.34)), V((x, -0.02, 0.05))]   # thigh, shin, the bird's backward "knee"
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.8, tris=520)
        leg.limb(joints, [0.08, 0.042, 0.03, 0.028], "Skin", style="flesh", n=10, per=3, bulge=0.4)
        for j in joints[1:3]:
            leg.ellipsoid(j, 0.036, "Skin", seg=8, rings=5)
        # a broad flat sole instead of toes, ridged underneath like a boot's tread
        sole = joints[-1] + V((0, -0.06, -0.02))
        leg.block(sole + V((0, 0, 0.012)), (0.11, 0.24, 0.035), "Dark", bevel=0.015, segments=2)
        for k in range(5):
            leg.block(sole + V((0, -0.09 + k * 0.045, -0.01)), (0.1, 0.015, 0.012), "Dark", bevel=0.004, segments=1)
    K.finish(tex=512, ground=True)


ALL = (eye_antler, split_hound, stilt_hare, hollow_stag, echo_bird)

if __name__ == "__main__":
    wanted = set(sys.argv[1:])
    for fn in ALL:
        if not wanted or fn.__name__ in wanted:
            fn()
    K.summary()
