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
  creature_eye_antler   starved deer; antlers sprout wet glowing eyeballs (GlowEye: they blink)   Head (skull, turns), Leg_0..Leg_3
  creature_split_hound  gaunt hound whose whole face splits on a wet inner face with six sockets  Head, Face_L / Face_R (hinged at the brow), Leg_0..Leg_3
  creature_stilt_hare   starved hare: spurred extra joints, wide-set eyes, translucent ears       Head, Leg_0..Leg_3
  creature_hollow_stag  stag whose chest is an empty rib cage with a light inside              Head, Pulse (the light), Leg_0..Leg_3
  creature_echo_bird    featherless digitigrade bird whose head is a listening dish of mouths    Head (dish, tilts), Leg_0 (+X) / Leg_1 (-X)
H2 (visual polish): taut veined hide with sinew (gaunt_hide), rib ridges on the flanks (flank_ribs), spine
ridges, wet flesh and wet eyes (low roughness, wet_flesh / wet_eye). Hide colours come from the species
("hide", horror_creature.gd); the species colour is the glow.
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


# ================================================================== H2: shared anatomy and surfaces
def gaunt_hide(back=0.55, belly=0.95, mottle=0.35, veins=0.45, vein_scale=7.0, wrinkle=0.8, sinew=0.35, sinew_scale=34.0):
    """Taut, thin hide over a starved body (H2): countershading and mottling, a network of raised veins
    (two scales of Voronoi edges), deep fine wrinkles, and sinew striations running along the limbs
    (vertical bands, strongest where the surface is steep). Light grey: the hide colour multiplies it."""
    def r(g):
        p = g.pos()
        tone = K._belly(g, back, belly)
        mot = g.noise(p, 3.0, 4.0, 0.6)
        tone = g.mul(tone, g.maprange(mot, 0.3, 0.7, 1.0 - mottle, 1.0))
        e = g.voronoi(g.warp(p, 0.15, 2.5), vein_scale, "DISTANCE_TO_EDGE", 1.0)
        vein = g.maprange(e, 0.0, 0.022, 1.0, 0.0)
        e2 = g.voronoi(g.warp(p, 0.1, 4.0), vein_scale * 2.7, "DISTANCE_TO_EDGE", 1.0)
        vein = g.math("MAXIMUM", vein, g.mul(g.maprange(e2, 0.0, 0.014, 1.0, 0.0), 0.55))
        tone = g.mul(tone, g.maprange(vein, 0.0, 1.0, 1.0, 1.0 - veins))
        wr = g.noise(g.vmul(p, (1.0, 1.0, 2.8)), 28.0, 6.0, 0.66, 0.3)
        x, y, z = g.xyz(g.warp(p, 0.02, 9.0))
        band = g.math("SINE", g.mul(g.add(x, g.mul(y, 0.7)), sinew_scale))
        steep = g.maprange(g.math("ABSOLUTE", g.xyz(g.normal())[2]), 0.2, 0.7, 1.0, 0.0)
        sin_h = g.mul(g.mul(band, steep), sinew)
        tone = g.mul(tone, g.maprange(sin_h, -0.4, 0.4, 0.93, 1.0))
        h = g.add(g.add(g.mul(wr, wrinkle), g.mul(vein, 0.9)), g.add(g.mul(mot, 0.35), sin_h))
        return g.grey(tone), h
    return r


def wet_flesh(color=(0.72, 0.6, 0.6), veins=0.55, vein_scale=16.0):
    """Pale, wet inner flesh (H2: the inside of a split face, a listening dish): a fine dark vein web
    and soft folds. Exported with a low roughness so it catches a wet highlight."""
    def r(g):
        p = g.pos()
        e = g.voronoi(g.warp(p, 0.12, 3.0), vein_scale, "DISTANCE_TO_EDGE", 1.0)
        vein = g.maprange(e, 0.0, 0.03, 1.0, 0.0)
        fold = g.noise(p, 9.0, 4.0, 0.6, 0.4)
        tone = g.mul(g.maprange(fold, 0.3, 0.7, 0.78, 1.0), g.maprange(vein, 0.0, 1.0, 1.0, 1.0 - veins))
        return g.cmul(g.grey(tone), g.rgb(color)), g.add(g.mul(fold, 0.6), g.mul(vein, -0.5))
    return r


def flank_ribs(o, y0, y1, period, amp, zc, zr, side=0.45):
    """Rib ridges where the flank is thin (H2): vertices whose normal points sideways (|n.x| > side)
    between y0 and y1 and within zr of height zc rise along the normal in sharp ridges every
    `period` metres (cos² ridges, shallow valleys), fading at the ends."""
    me = o.data
    loc = o.location
    for v in me.vertices:
        p = v.co + loc
        n = v.normal
        if abs(n.x) < side or p.y < y0 or p.y > y1 or abs(p.z - zc) > zr:
            continue
        t = (p.y - y0) / (y1 - y0)
        fade = math.sin(math.pi * t) ** 0.6 * (1.0 - (abs(p.z - zc) / zr) ** 2) * min(1.0, (abs(n.x) - side) / 0.3)
        c = math.cos((p.y - y0) / period * TAU)
        ridge = max(0.0, c) ** 3 - 0.25
        v.co += n * amp * ridge * fade
    me.update()
    return o


def wet_eye(part, c, r, gaze, iris_mat="GlowEye", ball_mat="EyeWet", seg=10, rings=7, lod=True):
    """A glossy eyeball (ball_mat: wet sclera, baked) with an emissive iris cap (iris_mat: the iris
    glows, the pupil is black) sitting on its front, looking along gaze."""
    g = V(gaze).normalized()
    part.eye(c, r, g, ball_mat, seg=seg, rings=rings, lod=lod)
    part.eye(c + g * r * 0.72, (r * 0.62, r * 0.62, r * 0.32), g, iris_mat, seg=seg, rings=max(4, rings - 3), lod=lod)


def spine_ridge(part, trunk, y0, y1, count, size):
    """Vertebrae standing out along the top of the back (H2): bumps set on the trunk's surface, found
    by casting down from above at each step from y0 to y1."""
    for k in range(count):
        y = y0 + (y1 - y0) * k / max(1, count - 1)
        hit = K.on_surface(trunk, (0.0, y, 4.0), (0, 0, -1))
        if hit is not None:
            part.ellipsoid(hit[0] - V((0, 0, size[2] * 0.35)), size, "Skin", seg=6, rings=4)


def bone_spur(part, base, direction, length, r, material="Bone"):
    """A sharp bony spur jutting from a joint (H2: the hare's wrong knees)."""
    part.horn(base, direction, length, r, material, n=6, per=2, bend=(0, 0, 0))


# ================================================================== eye_antler (H2)
def eye_antler():
    """A starved deer (withers 1.35 m): spine ridge, shoulder blades and hip bones under taut, veined ash
    hide, rib ridges down both flanks, a tucked belly, a long thin neck to a separately turning skull
    (Head: it twists round much further than a neck allows) with a long gaunt face, sunken cheeks and
    wet black eyes — and branching antlers that sprout glossy eyeballs of many sizes (wet sclera, a
    glowing iris, a black pupil; GlowEye: they blink), all looking forward along the face. Four long
    thin legs with knobbed joints and cloven hooves (Leg_0..Leg_3)."""
    K.begin("creature_eye_antler", seed=4401)
    K.mat("Skin", gaunt_hide(back=0.5, belly=0.92, mottle=0.3, veins=0.4, vein_scale=6.0, wrinkle=0.75, sinew=0.4), rough=0.66, bump=1.5)
    K.mat("Antler", K.bark(back=0.85, belly=0.95, fibre=0.6, axis=(1.0, 1.0, 0.35), ridges=0.6, ridge_scale=24.0, knots=0.3,
                           color=(0.34, 0.31, 0.29)), rough=0.78, bump=1.5)
    K.mat("Dark", K.keratin((0.05, 0.045, 0.045), rings=0.2), rough=0.4)
    K.mat("EyeWet", K.eyeball(iris=(0.03, 0.025, 0.025), pupil="round", sclera=(0.74, 0.7, 0.64), ring=0.1), rough=0.02, cavity=0.0)
    K.mat("Eye", K.eyeball(iris=(0.02, 0.02, 0.02), pupil="round"), rough=0.02, cavity=0.0)
    K.mat("GlowEye", stare_eye(iris=(1.0, 0.92, 0.7), sclera=(0.05, 0.04, 0.04), pupil=0.36, iris_r=0.9), rough=0.03, cavity=0.0)
    body = K.Part("Body", tris=2300)
    els = K.chain([(0, -0.46, 1.22), (0, -0.24, 1.24), (0, 0.04, 1.18), (0, 0.32, 1.18), (0, 0.56, 1.2)], [0.2, 0.22, 0.14, 0.16, 0.15], k=2.2)
    els += [K.ellip((0, -0.3, 1.1), 0.19, (0.72, 1.3, 1.05), k=2.4),          # narrow deep chest
            K.ellip((0, -0.4, 1.41), 0.1, (0.6, 1.3, 0.7), k=2.8)]            # withers
    for s in (1, -1):
        els += [K.ellip((s * 0.12, -0.42, 1.3), 0.09, (0.45, 1.2, 1.25), rot=(0.25, s * 0.25, 0), k=3.2),   # shoulder blades
                K.ellip((s * 0.085, 0.5, 1.1), 0.1, (0.45, 1.2, 1.35), k=2.9),     # wasted haunches
                K.ball((s * 0.14, 0.4, 1.35), 0.05, k=4.5),                       # hip bones
                K.ball((s * 0.085, 0.67, 1.27), 0.048, k=4.5),                    # pin bones at the back of the pelvis
                K.ellip((s * 0.14, 0.52, 1.18), 0.06, (0.6, 1.4, 1.0), k=3.0, neg=True)]   # the flank sunk in behind the hip
    els += K.chain([(0, 0.62, 1.24), (0, 0.72, 1.18), (0, 0.76, 1.08)], [0.04, 0.03, 0.015], k=3.0)   # tail
    els += K.chain([(0, -0.5, 1.3), (0, -0.66, 1.56), (0, -0.8, 1.82), (0, -0.88, 2.0)], [0.12, 0.08, 0.065, 0.06], k=2.6)   # long neck
    trunk = body.blob(els, "Skin", res=0.016, tris=None, wobble=0.003, wobble_scale=6.0)
    flank_ribs(trunk, -0.38, 0.24, 0.068, 0.024, 1.15, 0.2)
    K.decimate(trunk, 1550)
    spine_ridge(body, trunk, -0.44, 0.6, 12, (0.02, 0.028, 0.02))
    head = K.Part("Head", pivot=(0, -0.88, 2.0), uv=1.8)
    hc = V((0, -0.94, 2.06))
    head.blob([K.ellip(hc, 0.085, (0.8, 1.15, 0.82), k=2.6)] +
              K.chain([hc + V((0, -0.07, -0.02)), hc + V((0, -0.21, -0.07)), hc + V((0, -0.36, -0.12))], [0.06, 0.042, 0.03], k=3.0) +
              [K.ellip(hc + V((s * 0.05, -0.15, -0.05)), 0.03, (0.8, 1.6, 0.9), k=3.0, neg=True) for s in (1, -1)],   # sunken cheeks
              "Skin", res=0.01, tris=650)
    for s in (1, -1):
        head.eye(hc + V((s * 0.058, -0.06, 0.02)), 0.026, (s * 0.85, -0.5, 0.1), "Eye", seg=10, rings=7)
        head.ellipsoid(hc + V((s * 0.012, -0.375, -0.11)), (0.008, 0.01, 0.006), "Dark", seg=6, rings=4, lod=False)
        head.petal(hc + V((s * 0.06, 0.05, 0.05)), (s * 0.95, 0.4, 0.15), "Skin", length=0.16, width=0.06, cup=0.02, curl=-0.03, nu=4, nv=3)
        # antlers: a main beam and seven tines, eyeballs of many sizes sprouting from tips and beam
        b0 = hc + V((s * 0.045, 0.02, 0.07))
        beam = [b0, b0 + V((s * 0.08, 0.06, 0.17)), b0 + V((s * 0.19, 0.1, 0.35)), b0 + V((s * 0.3, 0.04, 0.53)), b0 + V((s * 0.36, -0.06, 0.7))]
        head.tube(beam, [0.03, 0.024, 0.019, 0.015, 0.012], "Antler", n=7, per=3, cap1="point")
        P = K.catmull(beam, 3)
        tines = [(1, (s * 0.15, -1.0, 0.25), 0.15, 0.042), (3, (s * 0.5, -0.8, 0.5), 0.17, 0.05), (5, (s * 0.1, -0.7, 0.8), 0.16, 0.036),
                 (6, (s * 0.8, -0.3, 0.6), 0.13, 0.055), (8, (-s * 0.2, -0.6, 0.8), 0.14, 0.04), (9, (s * 0.6, -0.5, 0.7), 0.12, 0.065),
                 (11, (s * 0.2, -0.5, 1.0), 0.09, 0.045)]
        for i, d, ln, er in tines:
            root = P[i]
            dd = V(d).normalized()
            tip = root + dd * ln
            mid = root.lerp(tip, 0.5) + V((0, -0.01, 0.015))
            head.tube([root, mid, tip], [0.013, 0.01, 0.008], "Antler", n=4, per=2, cap1=None)
            gaze = (V((s * 0.25, -1.0, 0.12)) + dd * 0.35).normalized()   # forward along the face, a little out
            wet_eye(head, tip + gaze * er * 0.5, er, gaze, seg=8, rings=5)
        for i, er in ((4, 0.028), (7, 0.024)):   # small eyes budding straight from the beam
            gaze = V((s * 0.4, -1.0, 0.15)).normalized()
            wet_eye(head, P[i] + gaze * 0.02, er, gaze, seg=7, rings=5)
    for i, (y, side) in enumerate([(-0.4, 1), (-0.4, -1), (0.48, 1), (0.48, -1)]):
        hip = (side * 0.13, y, 1.14)
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=340)
        joints = _deer_leg(leg, hip, side, y, y < 0, 1.14, [0.07, 0.034, 0.024, 0.023])
        for j in joints[1:3]:   # knobbed joints
            leg.ellipsoid(j, 0.032, "Skin", seg=8, rings=5)
    K.finish(tex=512, ground=True)


# ================================================================== split_hound (H2)
def split_hound():
    """A lean, long-limbed hound under taut skin: rib ridges, a knuckled spine, shoulder blades and hip
    bones (Body), four digitigrade legs (Leg_0..Leg_3) and a Head (pivot at the neck base) whose whole
    face — brow, eyes, muzzle and jaw — is two halves, Face_L (+X) and Face_R (-X), split down a
    vertical seam and hinged at the top of the brow: they part like jaws. Their cut faces are wet pale
    flesh lined with small teeth; behind them the Inner face pushes forward through the gap: a wet pale
    mask with six deep dark eye sockets (each with a pinpoint of light), a glowing rim and a round
    ridged mouth."""
    K.begin("creature_split_hound", seed=4403)
    K.mat("Skin", gaunt_hide(back=0.5, belly=0.95, mottle=0.35, veins=0.45, vein_scale=8.0, wrinkle=0.8, sinew=0.45), rough=0.55, bump=1.5)
    K.mat("WetInner", wet_flesh((0.7, 0.58, 0.6), veins=0.6, vein_scale=22.0), rough=0.12, cavity=0.4)
    K.mat("Wet", wet_flesh((0.8, 0.74, 0.7), veins=0.45, vein_scale=12.0), rough=0.1, cavity=0.5)
    K.mat("Tooth", K.keratin((0.82, 0.78, 0.7), rings=0.15), rough=0.25)
    K.mat("Dark", K.keratin((0.02, 0.018, 0.02), rings=0.1), rough=0.3, cavity=0.0)
    K.mat("Eye", K.eyeball(iris=(0.5, 0.3, 0.12), pupil="round"), rough=0.03, cavity=0.0)
    K.mat("GlowFace", K.glow_veins(0.9, 0.3, 14.0), glow=True, rough=0.15)
    body = K.Part("Body", tris=2300)
    els = K.chain([(0, -0.6, 0.94), (0, -0.4, 0.98), (0, -0.14, 0.9), (0, 0.16, 0.84), (0, 0.44, 0.85), (0, 0.64, 0.84)],
                  [0.12, 0.15, 0.115, 0.085, 0.13, 0.11], k=2.2)
    els += [K.ellip((0, -0.34, 0.8), 0.14, (0.7, 1.4, 1.0), k=2.2)]   # deep narrow chest
    for s in (1, -1):
        els += [K.ellip((s * 0.09, -0.44, 1.03), 0.085, (0.45, 1.2, 1.3), rot=(0.3, s * 0.25, 0), k=3.0),   # shoulder blades, too high
                K.ellip((s * 0.11, 0.5, 0.82), 0.11, (0.72, 1.3, 1.3), k=2.5),
                K.ball((s * 0.1, 0.4, 0.95), 0.045, k=4.0)]                     # hip bones
    els += K.chain([(0, 0.68, 0.86), (0, 0.98, 0.9), (0.05, 1.3, 0.8), (0.02, 1.62, 0.56)], [0.05, 0.034, 0.022, 0.01], k=3.0)
    trunk = body.blob(els, "Skin", res=0.016, tris=None, wobble=0.003, wobble_scale=6.0)
    flank_ribs(trunk, -0.42, 0.14, 0.058, 0.02, 0.86, 0.16)
    K.decimate(trunk, 1550)
    spine_ridge(body, trunk, -0.56, 0.66, 13, (0.022, 0.032, 0.022))
    head = K.Part("Head", pivot=(0, -0.62, 0.92), uv=1.7)
    neck = V((0, -0.62, 0.94))
    hc = V((0, -0.9, 1.04))
    head.blob(K.chain([neck, V((0, -0.76, 1.0)), V((0, -0.84, 1.03))], [0.1, 0.085, 0.08], k=2.5) +
              [K.ellip(hc + V((0, 0.05, 0.02)), 0.085, (0.9, 0.95, 0.95), k=2.6)], "Skin", res=0.013, tris=440)
    for s in (1, -1):   # ears laid flat back
        head.petal(hc + V((s * 0.05, 0.06, 0.07)), (s * 0.4, 0.9, 0.25), "Skin", length=0.13, width=0.06, cup=0.02, curl=-0.02, nu=4, nv=3)
    # the inner face (Inner: it pushes forward through the opened seam): a large wet mask filling the
    # front of the skull, six deep sockets, a glowing rim
    ic = hc + V((0, -0.06, -0.01))
    inner = K.Part("Inner", pivot=ic, uv=1.7)
    mask_els = [K.ellip(ic, 0.085, (0.85, 0.6, 1.1), k=2.6), K.ellip(ic + V((0, -0.04, -0.07)), 0.05, (0.8, 0.7, 0.8), k=3.0)]
    sockets = []
    for k, (sx, sz) in enumerate([(-0.04, 0.035), (0.0, 0.05), (0.04, 0.035), (-0.048, -0.005), (0.048, -0.005), (0.0, 0.01)]):
        sp = ic + V((sx, -0.048, sz))
        sockets.append(sp)
        mask_els.append(K.ball(sp + V((0, -0.012, 0)), 0.019 - 0.003 * (k >= 3), k=3.2, neg=True))
    inner.blob(mask_els, "Wet", res=0.007, tris=520)
    for k, sp in enumerate(sockets):
        inner.ellipsoid(sp + V((0, 0.006, 0)), 0.016 - 0.002 * (k >= 3), "Dark", seg=8, rings=5)          # the socket's dark
        inner.ellipsoid(sp + V((0, -0.006, 0)), 0.0045, "GlowFace", seg=6, rings=4)                       # a pinpoint far inside
    rim = [ic + V((math.cos(a) * 0.07, -0.045 + 0.02 * math.cos(a) ** 2, math.sin(a) * 0.094 - 0.02)) for a in [j / 22 * TAU for j in range(23)]]
    inner.tube(rim, 0.0065, "GlowFace", n=5, per=1)
    mc = ic + V((0, -0.075, -0.075))
    inner.lathe([(0.0, -0.014), (0.022, -0.01), (0.028, 0.0), (0.019, 0.007), (0.009, 0.002), (0.0, -0.006)], "Wet", n=16, per=1,
               M=K.xform(mc, K.aim((0, -1, -0.4))), k=lambda u, v: 1.0 + 0.2 * math.cos(u * TAU * 8))   # the soft ridged mouth
    inner.ellipsoid(mc + V((0, -0.004, 0)), (0.012, 0.006, 0.012), "Dark", seg=8, rings=5)
    # the outer face: brow, eyes, muzzle, jaw — one dog's face, split down the middle, hinged at the brow
    outer = [K.ellip(hc + V((0, -0.05, 0.03)), 0.092, (0.9, 0.85, 0.95), k=2.6)]
    outer += K.chain([hc + V((0, -0.1, -0.02)), hc + V((0, -0.2, -0.055)), hc + V((0, -0.28, -0.09))], [0.075, 0.056, 0.044], k=3.0)
    outer += [K.ellip(hc + V((0, -0.17, -0.11)), 0.042, (0.88, 2.0, 0.6), k=3.0)]   # lower jaw line
    for s in (1, -1):
        outer += [K.ellip(hc + V((s * 0.05, -0.07, -0.04)), 0.04, (0.8, 1.2, 0.9), k=3.0),   # cheek
                  K.ellip(hc + V((s * 0.045, -0.06, 0.07)), 0.03, (0.9, 1.2, 0.7), k=3.0)]   # brow ridge
    for s, nm in ((1, "Face_L"), (-1, "Face_R")):
        face = K.Part(nm, pivot=hc + V((s * 0.035, 0.02, 0.11)), uv=1.6)
        half = K.blob(outer, "Skin", res=0.011, tris=None)
        _half(half, s, "WetInner")
        K.decimate(half, 460)
        face.add(half)
        face.eye(hc + V((s * 0.062, -0.11, 0.045)), 0.024, (s * 0.65, -0.75, 0.15), "Eye", seg=10, rings=7)
        face.ellipsoid(hc + V((s * 0.018, -0.32, -0.08)), (0.01, 0.012, 0.008), "Dark", seg=6, rings=4, lod=False)   # nostril
        seam = [hc + V((s * 0.004, -0.06, 0.12)), hc + V((s * 0.004, -0.19, 0.04)), hc + V((s * 0.004, -0.31, -0.05)), hc + V((s * 0.004, -0.24, -0.14))]
        face.tube(seam, 0.0035, "GlowFace", n=4, per=3)   # light leaking through the seam
        Q = K.catmull(seam, 3)
        for k in range(1, len(Q) - 1):   # small teeth along the cut edge: the halves part like jaws
            face.horn(Q[k] + V((s * 0.006, 0.0, 0.0)), (-s * 1.0, -0.15, -0.1), 0.022, 0.0045, "Tooth", n=4, per=1, lod=False)
    for i, (y, side) in enumerate([(-0.4, 1), (-0.4, -1), (0.52, 1), (0.52, -1)]):
        hip = V((side * 0.12, y, 0.76))
        if y > 0:   # digitigrade hind leg
            joints = [hip, V((side * 0.15, y - 0.12, 0.48)), V((side * 0.16, y + 0.14, 0.24)), V((side * 0.16, y + 0.05, 0.03))]
        else:
            joints = [hip, V((side * 0.16, y + 0.05, 0.44)), V((side * 0.16, y - 0.02, 0.16)), V((side * 0.16, y - 0.05, 0.03))]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=360)
        leg.limb(joints, [0.055, 0.032, 0.024, 0.022], "Skin", style="flesh", n=9, per=3, bulge=0.4)
        for j in joints[1:3]:
            leg.ellipsoid(j, 0.027, "Skin", seg=7, rings=5)
        paw = joints[-1] + V((0, -0.03, 0.0))
        leg.ellipsoid(paw, (0.038, 0.06, 0.028), "Skin", seg=9, rings=5)
        for dx in (-0.022, 0.0, 0.022):
            leg.horn(paw + V((dx, -0.05, 0.0)), (0, -1, -0.6), 0.05, 0.009, "Dark", n=4, per=1, lod=False)
    K.finish(tex=512, ground=True)


# ================================================================== stilt_hare (H2)
def stilt_hare():
    """A hare raised on stilts and starved: a hunched body with a spine ridge and rib ridges, a tuft of a
    tail, four very thin legs that each fold one time too many with sharp bone spurs at the wrong joints
    (Leg_0..Leg_3), and a Head with a long, narrow, gaunt face and no snout — a thin slit for a mouth —
    two wet black eyes set far too wide on the sides of the skull with a row of small eyes behind each,
    a thin eyeshine ring (Glow), and over-long, thin, kinked ears of translucent veined membrane."""
    K.begin("creature_stilt_hare", seed=4405)
    K.mat("Skin", gaunt_hide(back=0.55, belly=1.0, mottle=0.4, veins=0.35, vein_scale=9.0, wrinkle=0.6, sinew=0.45, sinew_scale=48.0),
          rough=0.78, bump=1.3)
    K.mat("SkinEar", K.membrane(base=0.95, veins=0.75, vein_scale=9.0), rough=0.4, alpha=0.72, cavity=0.2)
    K.mat("Bone", K.keratin((0.8, 0.77, 0.7), rings=0.2), rough=0.35)
    K.mat("Dark", K.keratin((0.03, 0.028, 0.03), rings=0.2), rough=0.35)
    K.mat("Eye", K.eyeball(iris=(0.02, 0.02, 0.02), pupil="round"), rough=0.02, cavity=0.0)
    K.mat("Glow", K.glow_veins(0.9, 0.25, 14.0), glow=True)
    body = K.Part("Body", tris=1700)
    els = K.chain([(0, -0.22, 0.86), (0, -0.07, 0.93), (0, 0.09, 0.93), (0, 0.24, 0.86)], [0.085, 0.11, 0.125, 0.125], k=2.2)
    els += [K.ellip((0, 0.18, 0.84), 0.13, (0.92, 1.12, 0.95), k=2.4), K.ellip((0, -0.16, 0.81), 0.08, (0.85, 1.1, 1.1), k=2.6)]
    for s in (1, -1):
        els += [K.ellip((s * 0.085, 0.17, 0.86), 0.09, (0.75, 1.2, 1.2), k=2.6), K.ball((s * 0.08, 0.2, 0.98), 0.03, k=4.0)]   # haunch, hip bone
    els += K.chain([(0, -0.2, 0.92), (0, -0.28, 1.0)], [0.06, 0.05], k=2.6)   # thin neck
    trunk = body.blob(els, "Skin", res=0.013, tris=None, wobble=0.003, wobble_scale=8.0)
    flank_ribs(trunk, -0.18, 0.1, 0.04, 0.012, 0.9, 0.09)
    K.decimate(trunk, 1300)
    body.ellipsoid((0, 0.34, 0.88), (0.04, 0.035, 0.04), "Skin", seg=9, rings=6)   # a thin tuft of a tail
    spine_ridge(body, trunk, -0.2, 0.26, 9, (0.012, 0.018, 0.012))
    head = K.Part("Head", pivot=(0, -0.28, 1.0), uv=1.9)
    hc = V((0, -0.38, 1.05))
    head.blob([K.ellip(hc, 0.06, (0.95, 1.2, 0.9), k=2.6)] +
              K.chain([hc + V((0, -0.06, -0.01)), hc + V((0, -0.16, -0.04)), hc + V((0, -0.24, -0.075))], [0.042, 0.03, 0.02], k=3.0) +
              [K.ellip(hc + V((s * 0.035, -0.12, -0.03)), 0.022, (0.8, 1.8, 0.9), k=3.2, neg=True) for s in (1, -1)],   # hollow cheeks
              "Skin", res=0.008, tris=650)
    head.tube([hc + V((0, -0.235, -0.05)), hc + V((0, -0.25, -0.085)), hc + V((0, -0.24, -0.11))], 0.004, "Dark", n=4, per=2)   # the slit of a mouth
    for s in (1, -1):
        c = hc + V((s * 0.064, -0.0, 0.02))   # far too wide: on the very sides of the skull, bulging
        gaze = V((s * 1.0, -0.2, 0.05))
        head.blob([K.ball(c - V((s * 0.012, 0, 0)), 0.026, k=3.0)], "Skin", res=0.006, tris=90)
        head.eye(c, 0.021, gaze, "Eye", seg=12, rings=8)
        ring = [c + K.aim(gaze) @ V((math.cos(a) * 0.0205, math.sin(a) * 0.0205, 0.009)) for a in [j / 12 * TAU for j in range(13)]]
        head.tube(ring, 0.0018, "Glow", n=4, per=1)
        for k in range(3):   # a row of small eyes behind it
            ck = hc + V((s * (0.05 - 0.004 * k), 0.035 + k * 0.022, 0.045 - 0.006 * k))
            head.eye(ck, 0.007 - 0.001 * k, (s * 0.9, 0.0, 0.4), "Eye", seg=7, rings=5)
        # over-long thin ears with a kink a third of the way up, translucent and veined
        root = hc + V((s * 0.025, 0.04, 0.05))
        d1 = V((s * 0.1, 0.2, 1.0)).normalized()
        kink = root + d1 * 0.2
        head.petal(root, d1, "SkinEar", length=0.21, width=0.052, cup=0.018, curl=0.0, up=(s * 0.3, -1.0, 0.0), thick=0.008, nu=7, nv=3)
        head.petal(kink, (s * 0.45, 0.85, 0.45), "SkinEar", length=0.32, width=0.05, cup=0.016, curl=0.04, up=(s * 0.3, -1.0, 0.3), thick=0.007, nu=8, nv=3)
        head.ellipsoid(kink, 0.012, "Skin", seg=7, rings=5)
    for i, (y, side) in enumerate([(-0.15, 1), (-0.15, -1), (0.18, 1), (0.18, -1)]):
        hip = V((side * 0.09, y, 0.8))
        x = side * 0.11
        if y > 0:   # hind: forward, back, forward, back — one fold too many — then the long foot
            joints = [hip, V((x, y - 0.13, 0.64)), V((x, y + 0.1, 0.45)), V((x, y - 0.1, 0.26)), V((x, y + 0.06, 0.05)), V((x, y - 0.12, 0.02))]
            radii = [0.058, 0.028, 0.019, 0.017, 0.015, 0.012]
        else:
            joints = [hip, V((x, y + 0.08, 0.6)), V((x, y - 0.09, 0.42)), V((x, y + 0.07, 0.24)), V((x, y - 0.05, 0.06)), V((x, y - 0.1, 0.02))]
            radii = [0.042, 0.022, 0.016, 0.015, 0.013, 0.011]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=440)
        leg.limb(joints, radii, "Skin", style="flesh", n=8, per=3, bulge=0.5)
        for k in range(1, 4):   # the joints: sharp bone spurs jutting the wrong way
            a, j, b = joints[k - 1], joints[k], joints[k + 1]
            out = ((j - a).normalized() + (j - b).normalized()).normalized()
            leg.ellipsoid(j, radii[k] * 1.25, "Skin", seg=7, rings=4)
            bone_spur(leg, j + out * radii[k] * 0.6, out + V((side * 0.25, 0, 0)), 0.045 + 0.012 * (k == 2), 0.008)
        for dx in (-0.01, 0.01):
            leg.horn(joints[-1] + V((dx, -0.02, 0.0)), (0, -1, -0.4), 0.03, 0.006, "Dark", n=4, per=1, lod=False)
    K.finish(tex=512, ground=True)


def hollow_stag():
    """A tall stag (withers 1.45 m) whose hide covers only its shoulders, haunches, neck and head: in
    between, its chest is an empty cage of pale ribs from spine to breastbone, and a light hangs in
    the middle of it (Pulse: a glowing core with motes round it, breathing). Heavy bone antlers,
    sunken eye hollows with pinpoint glints, four long legs (Leg_0..Leg_3)."""
    K.begin("creature_hollow_stag", seed=4407)
    K.mat("Skin", gaunt_hide(back=0.5, belly=0.95, mottle=0.35, veins=0.35, vein_scale=6.0, wrinkle=0.7, sinew=0.35), rough=0.7, bump=1.4)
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
            body.tube(rib, [0.022, 0.02, 0.018, 0.016, 0.014], "Bone", n=7, per=3, lod=False)   # far away: the light shows through
    body.tube([(0, -0.34, 0.97), (0, -0.1, 0.96), (0, 0.16, 0.98), (0, 0.32, 1.0)], [0.03, 0.026, 0.024, 0.02], "Bone", n=8, per=3, lod=False)   # breastbone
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


# ================================================================== echo_bird (H2)
def echo_bird():
    """A tall, featherless ground bird (2.2 m) of pale bare skin: a keeled breast and rib ridges, sparse
    dark quills standing out of the skin, bony stub wings, a tail of bare quills with glowing tips, two
    too-thin digitigrade legs (Leg_0 +X, Leg_1 -X) standing on the tips of three long toes with flat
    pads, and a long neck of visible joints with a hard kink in it to a Head (pivot at the skull base)
    that is no face at all: a wide, deep listening dish of wet flesh with a dark hole at its centre
    (a faint light far inside) and a ring of eight small lipped mouths round its inner wall."""
    K.begin("creature_echo_bird", seed=4409)
    K.mat("Skin", gaunt_hide(back=0.6, belly=1.0, mottle=0.3, veins=0.4, vein_scale=7.0, wrinkle=0.9, sinew=0.4), rough=0.6, bump=1.5)
    K.mat("Wet", wet_flesh((0.78, 0.66, 0.64), veins=0.6, vein_scale=20.0), rough=0.1, cavity=0.55)
    K.mat("Dark", K.keratin((0.04, 0.038, 0.036), rings=0.3), rough=0.4, cavity=0.0)
    K.mat("Glow", K.glow_veins(0.9, 0.3, 16.0), glow=True)
    body = K.Part("Body", tris=2600)
    els = [K.ellip((0, 0.0, 1.22), 0.27, (0.75, 1.2, 0.8), k=2.2), K.ellip((0, -0.2, 1.24), 0.17, (0.7, 1.0, 1.05), k=2.4),
           K.ellip((0, -0.22, 1.08), 0.08, (0.35, 1.6, 0.9), k=3.0),          # the keel of the breastbone
           K.ellip((0, 0.24, 1.2), 0.17, (0.7, 1.1, 0.75), k=2.4)]
    for s in (1, -1):
        els += [K.ellip((s * 0.12, 0.04, 1.02), 0.09, (0.6, 0.95, 1.3), k=2.6), K.ball((s * 0.1, 0.18, 1.36), 0.035, k=4.0)]   # thigh, hip bone
    # the neck: a column of joints with a hard kink part-way up
    neck = [V((0, -0.3, 1.36)), V((0, -0.42, 1.56)), V((0, -0.38, 1.74)), V((0, -0.5, 1.84)), V((0, -0.6, 2.02)), V((0, -0.6, 2.14))]
    els += K.chain(neck, [0.075, 0.042, 0.036, 0.036, 0.034, 0.032], k=2.8)
    trunk = body.blob(els, "Skin", res=0.016, tris=None, wobble=0.003)
    flank_ribs(trunk, -0.16, 0.16, 0.05, 0.016, 1.2, 0.14)
    K.decimate(trunk, 1500)
    P = K.catmull(neck, 3)
    for k in range(2, len(P) - 1):   # the neck's joints stand out
        body.ellipsoid(P[k], 0.045 if k in (6, 9) else 0.04, "Skin", seg=8, rings=5)
    for k in range(26):   # sparse dark quills standing out of the bare skin
        a = k * 2.39996
        h = (k % 9) / 8.0
        p = V((math.sin(a) * 0.2, -0.22 + 0.48 * ((k * 0.618) % 1.0), 1.12 + 0.24 * h))
        hit = K.on_surface(trunk, p + V((math.sin(a) * 0.4, 0, 0.3)), V((-math.sin(a), 0, -0.6)))
        if hit is None:
            continue
        q, n = hit
        body.horn(q, n + V((0, 0.5, -0.2)), 0.1 + 0.08 * ((k * 0.37) % 1.0), 0.004, "Dark", n=4, per=1)
    for s in (1, -1):   # bony stub wings: three bare finger bones
        root = V((s * 0.2, -0.12, 1.3))
        for f in range(3):
            body.tube([root, root + V((s * 0.1, 0.06 + f * 0.04, -0.04)), root + V((s * 0.16, 0.14 + f * 0.06, -0.14 - f * 0.03))],
                      [0.014, 0.009, 0.004], "Skin", n=5, per=2)
    for k in range(7):   # the tail: bare quills with glowing tips
        a = (k - 3) * 0.2
        root = V((0, 0.36, 1.24))
        d = V((math.sin(a) * 0.5, 0.75, 0.5 - 0.1 * abs(k - 3)))
        tip = root + d.normalized() * (0.8 - 0.06 * abs(k - 3))
        body.tube([root, root.lerp(tip, 0.5) + V((0, 0.03, 0.05)), tip], [0.01, 0.006, 0.003], "Dark", n=4, per=3)
        body.ellipsoid(tip, 0.018, "Glow", seg=7, rings=5)
    head = K.Part("Head", pivot=(0, -0.6, 2.14), uv=1.9)
    hc = V((0, -0.64, 2.2))
    head.blob([K.ellip(hc + V((0, 0.03, 0)), 0.06, (0.8, 0.9, 0.85), k=2.6)], "Skin", res=0.009, tris=260)
    # the listening dish: wet flesh inside, bare skin outside, facing forward
    dish = K.xform(hc + V((0, -0.05, 0.0)), K.aim((0, -1, 0.08)), (1.35, 1.35, 1.2))
    head.lathe([(0.04, 0.0), (0.09, 0.03), (0.135, 0.07), (0.15, 0.1), (0.155, 0.11)], "Skin", n=26, per=2, M=dish, cap=False)
    head.lathe([(0.153, 0.108), (0.14, 0.104), (0.11, 0.075), (0.065, 0.04), (0.03, 0.022), (0.0, 0.018)], "Wet", n=26, per=2, M=dish,
               k=lambda u, v: 1.0 + 0.06 * math.cos(u * TAU * 8) * v)
    head.lathe([(0.03, 0.022), (0.022, 0.0), (0.0, -0.02)], "Dark", n=14, per=1, M=dish)          # the hole at the centre
    head.ellipsoid(hc + V((0, -0.06, 0.0)), 0.01, "Glow", seg=7, rings=5)                         # a faint light far inside
    for k in range(8):   # a ring of eight small lipped mouths on the dish's inner wall
        a = k / 8 * TAU + math.pi / 8
        rr = 0.098
        loc = dish @ V((math.cos(a) * rr, math.sin(a) * rr, 0.064))
        nrm = (dish.to_3x3() @ V((-math.cos(a) * 0.35, -math.sin(a) * 0.35, 1.0))).normalized()
        head.lathe([(0.0, -0.004), (0.006, -0.002), (0.013, 0.004), (0.011, 0.008), (0.005, 0.004), (0.0, -0.002)], "Wet", n=10, per=1,
                   M=K.xform(loc, K.aim(nrm)))
        head.ellipsoid(loc + nrm * 0.002, 0.0045, "Dark", seg=6, rings=4)
    for i, side in enumerate((1, -1)):
        hip = V((side * 0.13, 0.04, 1.02))
        x = side * 0.15
        # too thin and digitigrade: thigh, a long shin, the long backward-bent tarsus, standing on its toes
        joints = [hip, V((x, -0.1, 0.72)), V((x, 0.12, 0.38)), V((x, -0.02, 0.07))]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.8, tris=520)
        leg.limb(joints, [0.06, 0.024, 0.017, 0.016], "Skin", style="flesh", n=8, per=3, bulge=0.45)
        for j in joints[1:3]:
            leg.ellipsoid(j, 0.026, "Skin", seg=7, rings=5)
        f = joints[-1]
        for t in (-1, 0, 1):   # three long thin toes, the bird on their tips, each ending in a flat pad
            tip = f + V((side * 0.0 + t * 0.07, -0.2 + abs(t) * 0.05, -0.055))
            leg.tube([f, f.lerp(tip, 0.5) + V((0, 0, 0.012)), tip], [0.011, 0.008, 0.006], "Skin", n=5, per=2)
            leg.ellipsoid(tip + V((0, -0.01, -0.006)), (0.022, 0.03, 0.006), "Dark", seg=7, rings=4)
        leg.horn(f + V((0, 0.02, -0.03)), (0, 1, -0.6), 0.06, 0.006, "Dark", n=4, per=1, lod=False)   # a hind spur
    K.finish(tex=512, ground=True)


ALL = (eye_antler, split_hound, stilt_hare, hollow_stag, echo_bird)

if __name__ == "__main__":
    wanted = set(sys.argv[1:])
    for fn in ALL:
        if not wanted or fn.__name__ in wanted:
            fn()
    K.summary()
