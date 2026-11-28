"""v4 characters (spec v4 §3): realistic market citizens, the six protagonists and four NPCs.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v4_characters.py [group ...]
Groups: citizens heroes portraits   (no arguments = all groups)

  citizens   game/assets/models/citizens/citizen_<type>.glb   7 types, ~3,500 triangles each
  heroes     game/assets/models/characters/<id>.glb           6 protagonists + 4 NPCs (npc_<id>)
  portraits  game/assets/portraits/<id>.png                   512x512 bust renders (Cycles, transparent)

Conventions (tools/blender/charkit.py): metres, +Z up, the figure faces Blender -Y (Godot +Z),
feet at z = 0, left = +X. Parts are separate objects with their origin at the joint the game
rotates: Body (pelvis), Head (neck), Thigh_L/R (hip), Shin_L/R (knee), UpperArm_L/R (shoulder),
Forearm_L/R (elbow), Tail (tail root). Material names: Skin* tinted skin / fur, Cloth / ClothB
tinted clothing, Hair* tinted hair, Glow emissive; every other name keeps its colour.
All designs are original.
"""
import math
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import common as C  # noqa: E402
import gen_v3_assets as V  # noqa: E402
import charkit as K  # noqa: E402
from charkit import Q, Fig, HeadSpec, fbox, ell, flat  # noqa: E402

PORTRAITS = C.ROOT / "game" / "assets" / "portraits"
REPORT = []
CITIZEN_BUDGET = 3500


def mat(name, col, rough=0.7, metal=0.0):
    return C.material(name, col, rough=rough, metal=metal)


def finish(group, name, budget=None):
    objs = sorted((o for o in bpy.context.scene.objects if o.type == "MESH"), key=lambda o: o.name)
    tris = C.tri_count()
    over = "" if budget is None or tris <= budget else f"   !!! OVER BUDGET {budget}"
    print(f"[{group}] {name}: tris={tris}{'' if budget is None else f'/{budget}'}{over}")
    REPORT.append((group, name, tris, budget, [o.name for o in objs]))
    return C.export(group, name)


# ================================================================== shared outfit pieces
def neck(b, F, skin, r=0.036):
    H = F.H
    K.limb(b, [Vector((0, 0.01 * H, F.neck_base - 0.03 * H)), Vector((0, 0.014 * H, F.chin + 0.05 * F.hh))],
           [r * H, r * H * 0.92], skin, n=10)


def trousers_top(b, F, cloth, top=0.6):
    """Hips and seat under the jacket (the trouser waist)."""
    secs = F.torso(inflate=0.002, top=F.H * top)
    V.loft_z(b, secs, cloth, n=Q.n(14, 8), p=2.4)


def jacket(b, F, cloth, hem=0.5, inflate=0.008, dark=None, open_front=None, collar=True, collar_mat=None):
    """Torso of a jacket from the hem up to the neck base, a hem band and a stand-up collar.
    open_front: material of the undershirt seen in a V at the front."""
    H = F.H
    secs = F.torso(inflate=inflate, bottom=H * 0.515)
    s0 = secs[0]
    secs = [(s0[0], s0[1], H * hem, s0[3] * 1.02, s0[4] * 1.02)] + secs
    V.loft_z(b, secs, cloth, n=Q.n(16, 10), p=2.4)
    K.ring_band(b, H * hem - 0.004 * H, H * hem + 0.016 * H, secs[0][3] + 0.003, secs[0][4] + 0.003, dark or cloth,
                cy=secs[0][1], n=16)
    if collar:
        cm = collar_mat or dark or cloth
        V.loft_z(b, [(0, 0.012 * H, F.neck_base - 0.014 * H, 0.056 * H, 0.044 * H),
                     (0, 0.014 * H, F.neck_base + 0.006 * H, 0.046 * H, 0.04 * H),
                     (0, 0.016 * H, F.neck_base + 0.02 * H, 0.05 * H, 0.043 * H)], cm, n=Q.n(14, 8), p=2.2,
                 cap0=False, cap1=False)
    if open_front is not None:
        f = K.torso_front(F.torso(inflate=inflate), F.neck_base - 0.035 * H)
        V.poly(b, [f + Vector((-0.03 * H, -0.004, 0.03 * H)), f + Vector((0.03 * H, -0.004, 0.03 * H)),
                   f + Vector((0, -0.004, -0.045 * H))], open_front, facing=(0, -1, 0))
    return secs


def belt(b, F, leather, buckle, z=0.575, inflate=0.012):
    H = F.H
    secs = F.torso(inflate=inflate)
    p = K.torso_point(secs, H * z, -math.pi / 2)
    w = [s for s in secs if s[2] <= H * z][-1]
    K.ring_band(b, H * z - 0.012 * H, H * z + 0.012 * H, w[3] + 0.002, w[4] + 0.002, leather, cy=w[1], n=16)
    fbox(b, p + Vector((0, -0.006, 0)), (0.034 * H, 0.008, 0.028 * H), buckle, bev=0.002)
    return p


def pocket(b, F, z, x, cloth, flap, secs=None, w=0.05, h=0.055):
    H = F.H
    secs = secs or F.torso(inflate=0.008)
    p = K.torso_front(secs, z * H, x * H)
    fbox(b, p + Vector((0, -0.003, 0)), (w * H, 0.008, h * H), cloth)
    fbox(b, p + Vector((0, -0.006, h * H * 0.42)), (w * H * 1.06, 0.01, h * H * 0.3), flap)
    return p


def legs(parts, F, cloth, shoe_mats, style="boot", girth=1.0, shoe_scale=1.0):
    for s, nm in ((1, "L"), (-1, "R")):
        K.thigh(parts["Thigh_" + nm], F, s, cloth, girth=girth)
        K.shin(parts["Shin_" + nm], F, s, cloth, girth=girth)
        K.shoe(parts["Shin_" + nm], F, s, shoe_mats, style=style, scale=shoe_scale)


def arms(parts, F, sleeve, skin, cuff=None, girth=1.0, fingers=4, paw=False, hand_mats=None, cuff_at=0.86,
         fore=None):
    for s, nm in ((1, "L"), (-1, "R")):
        K.upper_arm(parts["UpperArm_" + nm], F, s, sleeve, girth=girth)
        K.forearm(parts["Forearm_" + nm], F, s, fore or sleeve, girth=girth, stop=cuff_at + 0.04)
        if cuff is not None:
            K.cuff(parts["Forearm_" + nm], F, s, cuff, at=cuff_at, r=0.022 * girth)
        hm = hand_mats or {"skin": skin}
        K.hand(parts["Forearm_" + nm], F, s, F.side(F.wr, s), hm, fingers=fingers, paw=paw)


# ================================================================== citizens
def colonist():
    """Colony worker: zipped field jacket over an undersuit, utility belt, life-support pack, boots."""
    C.reset()
    F = Fig(H=1.74, heads=6.7)
    M = K.mats_std((0.86, 0.66, 0.52))
    cloth = mat("Cloth", (0.2, 0.42, 0.55), 0.75)
    dark = mat("ClothDark", (0.12, 0.25, 0.33), 0.75)
    pants = mat("ClothB", (0.24, 0.25, 0.28), 0.8)
    under = mat("Undersuit", (0.1, 0.1, 0.12), 0.7)
    leather = mat("Leather", (0.3, 0.2, 0.12), 0.6)
    metal = mat("Metal", (0.6, 0.62, 0.66), 0.35, 0.7)
    packc = mat("Pack", (0.28, 0.3, 0.33), 0.5, 0.4)
    boot = mat("Boot", (0.2, 0.15, 0.11), 0.6)
    sole = mat("Sole", (0.07, 0.07, 0.07), 0.9)
    P = K.new_parts()
    b = P["Body"]
    neck(b, F, M["skin"])
    trousers_top(b, F, pants)
    secs = jacket(b, F, cloth, hem=0.505, dark=dark, open_front=under)
    zf = K.torso_front(F.torso(inflate=0.008), F.H * 0.66)
    fbox(b, zf + Vector((0, -0.004, 0.06 * F.H)), (0.006 * F.H, 0.006, 0.24 * F.H), metal)        # zip
    belt(b, F, leather, metal)
    for x in (-0.05, 0.05):
        pocket(b, F, 0.705, x, cloth, dark)
    gp = K.torso_front(F.torso(inflate=0.012), F.H * 0.735, 0.05 * F.H)
    fbox(b, gp + Vector((0, -0.004, 0)), (0.026 * F.H, 0.006, 0.01 * F.H), M["glow"])              # badge light
    for x in (-0.075, 0.075):                                                                     # belt pouches
        p = K.torso_point(F.torso(inflate=0.02), F.H * 0.565, -math.pi / 2 + math.copysign(0.75, x))
        fbox(b, p + Vector((0, -0.004, 0)), (0.04 * F.H, 0.03 * F.H, 0.045 * F.H), leather)
    # slim life-support pack on the back
    bp = K.torso_point(F.torso(inflate=0.01), F.H * 0.71, math.pi / 2)
    fbox(b, bp + Vector((0, 0.026 * F.H, 0)), (0.14 * F.H, 0.05 * F.H, 0.17 * F.H), packc, bev=0.008)
    fbox(b, bp + Vector((0, 0.061 * F.H, 0.02 * F.H)), (0.1 * F.H, 0.006, 0.012 * F.H), M["glow"])
    K.human_head(P["Head"], F, HeadSpec(hair="crop"), M)
    legs(P, F, pants, {"upper": boot, "sole": sole, "cuff": dark})
    arms(P, F, cloth, M["skin"], cuff=dark)
    K.build_parts(P, F)
    finish("citizens", "citizen_colonist", CITIZEN_BUDGET)


def coat_skirt(b, F, cloth, hem_z, hem_w, hem_d, top=0.56, inflate=0.012, cy=0.006):
    """Flared coat skirt from the waist down to hem_z (the legs swing inside it)."""
    H = F.H
    w = [x for x in F.torso(inflate=inflate) if x[2] <= H * top][-1]
    secs = [(0, cy * H, hem_z, hem_w * H, hem_d * H),
            (0, cy * H, (hem_z + w[2]) * 0.5, (hem_w * H + w[3]) * 0.5, (hem_d * H + w[4]) * 0.5),
            (0, w[1], w[2], w[3], w[4])]
    V.loft_z(b, secs, cloth, n=Q.n(16, 10), p=2.3, cap0=False, cap1=False)
    return secs


def coat_opening(b, F, mat_, top, bottom, x=0.0, inflate=0.016, hem=None):
    """A vertical front edge of a coat: a thin dark strip on the front from top down to bottom."""
    H = F.H
    pts = []
    for z in (top, (top + bottom) * 0.5, bottom):
        if hem and z < H * 0.53:
            t = (H * 0.53 - z) / (H * 0.53 - hem[0])
            pts.append(Vector((x, (0.006 - hem[2]) * H * t - (1 - t) * abs(K.torso_front(F.torso(inflate=inflate), H * 0.53).y) - 0.004, z)))
        else:
            pts.append(K.torso_front(F.torso(inflate=inflate), z, x) + Vector((0, -0.003, 0)))
    with flat(b):
        for p0, p1 in zip(pts, pts[1:]):
            V.beam(b, p0, p1, 0.008 * H, 0.004, mat_, up=(0, -1, 0))


def trader():
    """Caravan trader: long flared travel coat, shawl, head wrap, big pack with bedroll and lantern."""
    C.reset()
    F = Fig(H=1.7, heads=6.6, shoulders=0.96)
    M = K.mats_std((0.78, 0.56, 0.4), hair_col=(0.08, 0.06, 0.05))
    M["wrap"] = mat("ClothB", (0.78, 0.6, 0.3), 0.85)
    cloth = mat("Cloth", (0.45, 0.16, 0.18), 0.8)
    trim = mat("Trim", (0.82, 0.62, 0.25), 0.5, 0.5)
    shawl = M["wrap"]
    trous = mat("Trousers", (0.26, 0.2, 0.15), 0.85)
    leather = mat("Leather", (0.33, 0.21, 0.12), 0.6)
    roll = mat("Bedroll", (0.36, 0.42, 0.3), 0.9)
    sole = mat("Sole", (0.1, 0.08, 0.07), 0.9)
    P = K.new_parts()
    b = P["Body"]
    H = F.H
    neck(b, F, M["skin"])
    trousers_top(b, F, trous)
    jacket(b, F, cloth, hem=0.53, dark=trim, collar=False)
    coat_skirt(b, F, cloth, H * 0.33, 0.13, 0.125)
    coat_opening(b, F, trim, H * 0.78, H * 0.335, hem=(H * 0.33, 0.13, 0.125))
    K.ring_band(b, H * 0.33 - 0.002, H * 0.33 + 0.012 * H, 0.131 * H, 0.126 * H, trim, cy=0.006 * H, n=16)
    belt(b, F, leather, trim, z=0.585, inflate=0.016)
    # shawl over the shoulders: a draped band and a hanging end
    V.loft_z(b, [(0, 0.006 * H, H * 0.765, 0.112 * H, 0.074 * H), (0, 0.01 * H, H * 0.805, 0.1 * H, 0.062 * H),
                 (0, 0.014 * H, F.neck_base + 0.012 * H, 0.056 * H, 0.046 * H)], shawl, n=Q.n(16, 10), p=2.2, cap0=False, cap1=False)
    f = K.torso_front(F.torso(inflate=0.02), H * 0.7, 0.04 * H)
    V.tube(b, [f + Vector((0, -0.005, 0.08 * H)), f + Vector((0.004, -0.012, -0.02 * H)), f + Vector((0.012, -0.01, -0.12 * H))],
           [0.024 * H, 0.03 * H, 0.026 * H], shawl, n=Q.n(6, 4), sx=0.35, up=(0, -1, 0))
    # pack: a tall bag, bedroll on top, side pouches, a hanging lantern
    bp = K.torso_point(F.torso(inflate=0.01), H * 0.68, math.pi / 2)
    fbox(b, bp + Vector((0, 0.07 * H, 0)), (0.22 * H, 0.13 * H, 0.27 * H), leather)
    V.tube(b, [bp + Vector((-0.15 * H, 0.08 * H, 0.17 * H)), bp + Vector((0.15 * H, 0.08 * H, 0.17 * H))], [0.055 * H, 0.055 * H],
           roll, n=Q.n(10, 6))
    for x in (-1, 1):
        fbox(b, bp + Vector((x * 0.125 * H, 0.06 * H, -0.06 * H)), (0.04 * H, 0.09 * H, 0.11 * H), roll)
        V.tube(b, [K.torso_point(F.torso(inflate=0.02), H * 0.79, -math.pi / 2 + x * 0.6),
                   K.torso_point(F.torso(inflate=0.02), H * 0.66, -math.pi / 2 + x * 0.55)], [0.014 * H, 0.014 * H], leather, n=4,
               sx=0.3, up=(0, -1, 0))
    lc = bp + Vector((0.13 * H, 0.15 * H, -0.12 * H))
    V.tube(b, [lc + Vector((0, 0, 0.08 * H)), lc + Vector((0, 0, 0.03 * H))], [0.003 * H, 0.003 * H], trim, n=3)
    ell(b, lc, (0.03 * H, 0.03 * H, 0.038 * H), M["glow"], seg=6, rings=4)
    hs = HeadSpec(hair="wrap", jaw=0.7, nose=1.12, brow=1.2)
    K.human_head(P["Head"], F, hs, M)
    legs(P, F, trous, {"upper": leather, "sole": sole}, style="shoe")
    arms(P, F, cloth, M["skin"], cuff=trim, cuff_at=0.82)
    K.build_parts(P, F)
    finish("citizens", "citizen_trader", CITIZEN_BUDGET)


def alien():
    """Tall slender visitor: long tunic with glowing trim, sash, three-fingered hands, dark almond eyes."""
    C.reset()
    F = Fig(H=1.92, heads=6.5, shoulders=0.86, hips=0.92, girth=0.84, skull_top=1.0)
    M = K.mats_std((0.55, 0.86, 0.62))
    cloth = mat("Cloth", (0.3, 0.3, 0.48), 0.7)
    sash = mat("ClothB", (0.62, 0.5, 0.86), 0.7)
    trous = mat("Leggings", (0.16, 0.16, 0.22), 0.7)
    sole = mat("Sole", (0.12, 0.12, 0.16), 0.8)
    P = K.new_parts()
    b = P["Body"]
    H = F.H
    neck(b, F, M["skin"], r=0.03)
    trousers_top(b, F, trous)
    jacket(b, F, cloth, hem=0.53, dark=cloth, collar=True, collar_mat=sash)
    coat_skirt(b, F, cloth, H * 0.36, 0.12, 0.115)
    K.ring_band(b, H * 0.36 - 0.002, H * 0.36 + 0.008 * H, 0.121 * H, 0.116 * H, M["glow"], cy=0.006 * H, n=16)
    # sash across the chest
    a = K.torso_point(F.torso(inflate=0.014), H * 0.79, -math.pi / 2 + 0.75)
    b2 = K.torso_point(F.torso(inflate=0.016), H * 0.58, -math.pi / 2 - 0.9)
    V.tube(b, [a, a * 0.5 + b2 * 0.5 + Vector((0, -0.01, 0)), b2], [0.018 * H, 0.02 * H, 0.018 * H], sash, n=Q.n(6, 4), sx=0.4,
           up=(0, -1, 0))
    belt(b, F, sash, M["glow"], z=0.58, inflate=0.014)
    gp = K.torso_front(F.torso(inflate=0.014), H * 0.73)
    ell(b, gp + Vector((0, -0.004, 0)), (0.02 * H, 0.008 * H, 0.02 * H), M["glow"], seg=6, rings=4)
    K.alien_head(P["Head"], F, M)
    legs(P, F, trous, {"upper": trous, "sole": sole}, style="shoe", girth=0.86)
    arms(P, F, cloth, M["skin"], cuff=M["glow"], fingers=3, girth=0.84, cuff_at=0.8)
    K.build_parts(P, F)
    finish("citizens", "citizen_alien", CITIZEN_BUDGET)


def porter():
    """Burly cargo porter: hi-vis vest with reflective bands, gloves, knee pads, ear defenders and a
    cargo frame with a strapped crate."""
    C.reset()
    F = Fig(H=1.82, heads=6.6, shoulders=1.16, hips=1.06, girth=1.14)
    M = K.mats_std((0.72, 0.5, 0.36), hair_col=(0.1, 0.08, 0.06))
    vest = mat("Cloth", (0.98, 0.55, 0.1), 0.7)
    shirt = mat("ClothB", (0.24, 0.27, 0.3), 0.85)
    refl = mat("Reflect", (0.82, 0.84, 0.86), 0.25, 0.6)
    glove = mat("Glove", (0.16, 0.15, 0.14), 0.8)
    pad = mat("Pad", (0.1, 0.1, 0.11), 0.6)
    metal = mat("Metal", (0.5, 0.52, 0.56), 0.4, 0.6)
    crate = mat("Crate", (0.55, 0.42, 0.26), 0.85)
    strap = mat("Leather", (0.14, 0.12, 0.1), 0.7)
    boot = mat("Boot", (0.25, 0.2, 0.14), 0.6)
    sole = mat("Sole", (0.06, 0.06, 0.06), 0.9)
    P = K.new_parts()
    b = P["Body"]
    H = F.H
    neck(b, F, M["skin"], r=0.04)
    trousers_top(b, F, shirt)
    jacket(b, F, vest, hem=0.52, inflate=0.012, dark=shirt, collar=True, collar_mat=shirt)
    for z in (0.62, 0.7):
        w = [x for x in F.torso(inflate=0.015) if x[2] <= H * z][-1]
        K.ring_band(b, H * z - 0.008 * H, H * z + 0.008 * H, w[3], w[4], refl, cy=w[1], n=12)
    belt(b, F, strap, metal, z=0.565, inflate=0.02)
    # cargo frame and crate on the back
    bp = K.torso_point(F.torso(inflate=0.02), H * 0.66, math.pi / 2)
    for x in (-1, 1):
        K.fbeam(b, bp + Vector((x * 0.09 * H, 0.02 * H, -0.16 * H)), bp + Vector((x * 0.09 * H, 0.02 * H, 0.2 * H)), 0.014 * H,
                0.014 * H, metal)
        V.tube(b, [K.torso_point(F.torso(inflate=0.022), H * 0.805, -math.pi / 2 + x * 0.55),
                   K.torso_point(F.torso(inflate=0.022), H * 0.72, -math.pi / 2 + x * 0.52),
                   K.torso_point(F.torso(inflate=0.022), H * 0.62, -math.pi / 2 + x * 0.5)], [0.016 * H] * 3, strap, n=4,
               sx=0.3, up=(0, -1, 0))
    K.fbeam(b, bp + Vector((-0.11 * H, 0.06 * H, -0.16 * H)), bp + Vector((0.11 * H, 0.06 * H, -0.16 * H)), 0.014 * H, 0.08 * H, metal)
    fbox(b, bp + Vector((0, 0.1 * H, 0.02 * H)), (0.24 * H, 0.15 * H, 0.32 * H), crate)
    fbox(b, bp + Vector((0, 0.1 * H, 0.02 * H)), (0.246 * H, 0.156 * H, 0.02 * H), strap)
    fbox(b, bp + Vector((0, 0.18 * H, 0.08 * H)), (0.05 * H, 0.004 * H, 0.03 * H), M["glow"])
    hd = K.human_head(P["Head"], F, HeadSpec(hair="buzz", jaw=0.78, chin=1.3, nose=1.1, brow=1.3, ears=False), M)
    hh = F.hh
    hd["ear_l"] = hd["surf"](-4, 0.46)
    hd["ear_r"] = hd["surf"](-176, 0.46)
    for s in (-1, 1):   # ear defenders (over the ears) on a band over the head
        ec = hd["ear_" + ("l" if s > 0 else "r")]
        ell(P["Head"], ec + Vector((s * 0.02 * hh, 0, 0)), (0.07 * hh, 0.15 * hh, 0.18 * hh), metal, seg=6, rings=4)
        ell(P["Head"], ec + Vector((s * 0.08 * hh, -0.06 * hh, 0.05 * hh)), 0.03 * hh, M["glow"], seg=4, rings=3)
    top = hd["c"] + Vector((0, 0, hd["R"].z + 0.012 * hh))
    V.tube(P["Head"], V.smooth([hd["ear_l"] + Vector((0.03 * hh, 0, 0.12 * hh)), top,
                                hd["ear_r"] + Vector((-0.03 * hh, 0, 0.12 * hh))], 2), 0.015 * hh, metal, n=4)
    legs(P, F, shirt, {"upper": boot, "sole": sole, "cuff": boot}, girth=1.1, shoe_scale=1.05)
    for s, nm in ((1, "L"), (-1, "R")):
        k = F.side(F.knee, s)
        ell(P["Shin_" + nm], k + Vector((0, -0.028 * H, 0.0)), (0.03 * H, 0.016 * H, 0.04 * H), pad, seg=5, rings=3)
    arms(P, F, shirt, glove, cuff=glove, girth=1.12, hand_mats={"skin": glove}, cuff_at=0.8)
    K.build_parts(P, F)
    finish("citizens", "citizen_porter", CITIZEN_BUDGET)


def _animal_mats(fur_col, pale_col=(0.95, 0.93, 0.9), dark_col=(0.07, 0.06, 0.06), iris=(0.55, 0.36, 0.12), nose=None,
                 ear_in=(0.2, 0.15, 0.14)):
    M = K.mats_std(fur_col, iris_col=iris)
    M["pale"] = mat("Pale", pale_col, 0.9)
    M["dark"] = mat("Shadow", dark_col, 0.7)
    M["nose"] = mat("Nose", nose or (0.06, 0.05, 0.05), 0.35)
    M["ear"] = C.material("SkinEar", fur_col, rough=0.85)
    M["ear_in"] = mat("EarInner", ear_in, 0.8)
    M["pad"] = mat("PawPad", (0.12, 0.09, 0.09), 0.5)
    return M


def raccoon():
    """Raccoon-folk engineer: stocky, masked face, round ears, work vest and tool belt, goggles,
    dark hands and bare paws, a ringed bushy tail."""
    C.reset()
    F = Fig(H=1.52, heads=6.3, shoulders=1.02, hips=1.12, girth=1.12, skull_top=1.0)
    M = _animal_mats((0.55, 0.55, 0.58), iris=(0.3, 0.2, 0.1))
    M["mask"] = mat("Mask", (0.07, 0.07, 0.08), 0.8)
    dark = M["mask"]
    vest = mat("Cloth", (0.32, 0.38, 0.22), 0.8)
    pants = mat("ClothB", (0.36, 0.3, 0.22), 0.85)
    leather = mat("Leather", (0.32, 0.2, 0.12), 0.7)
    metal = mat("Metal", (0.55, 0.57, 0.6), 0.35, 0.7)
    P = K.new_parts(tail=True)
    b = P["Body"]
    H = F.H
    fur = M["skin"]
    neck(b, F, fur, r=0.044)
    V.loft_z(b, F.torso(inflate=0.0, top=H * 0.83, bottom=H * 0.74), fur, n=Q.n(14, 8), p=2.3)
    K.fluff(b, K.torso_front(F.torso(), H * 0.785) + Vector((0, 0.022 * H, 0)), Vector((0.05 * H, 0.03 * H, 0.04 * H)), M["pale"],
            seg=7, rings=4)
    secs = F.torso(inflate=0.014, bottom=H * 0.54, top=H * 0.77)
    V.loft_z(b, secs[:-1], vest, n=Q.n(14, 8), p=2.4, cap0=True)
    trousers_top(b, F, pants, top=0.58)
    belt(b, F, leather, metal, z=0.555, inflate=0.016)
    for a in (-0.9, 0.6, 1.2):
        p = K.torso_point(F.torso(inflate=0.03), H * 0.535, -math.pi / 2 + a)
        fbox(b, p, (0.035 * H, 0.03 * H, 0.04 * H), leather)
    w0 = K.torso_point(F.torso(inflate=0.03), H * 0.53, -math.pi / 2 + 1.5)
    V.tube(b, [w0, w0 + Vector((0.004, -0.004, -0.08 * H))], [0.006 * H, 0.005 * H], metal, n=4)
    hd = K.animal_head(P["Head"], F, K.MuzzleSpec(kind="raccoon", muzzle=0.42, ears="round", mask=True), M)
    gz = hd["c"] + Vector((0, -hd["R"].y * 0.7, hd["R"].z * 0.55))   # goggles pushed up on the forehead
    for s in (-1, 1):
        ell(P["Head"], gz + Vector((s * 0.07 * F.hh, -0.02 * F.hh, 0)), (0.06 * F.hh, 0.03 * F.hh, 0.05 * F.hh), M["glow"],
            seg=5, rings=3)
    K.ring_band(P["Head"], gz.z - 0.02 * F.hh, gz.z + 0.025 * F.hh, hd["R"].x * 1.02, hd["R"].y * 0.98, leather,
                cy=hd["c"].y, n=12)
    for s, nm in ((1, "L"), (-1, "R")):
        K.thigh(P["Thigh_" + nm], F, s, pants, girth=1.1)
        K.shin(P["Shin_" + nm], F, s, pants, girth=1.05, stop=F.ank.z + 0.14 * H)
        K.shin(P["Shin_" + nm], F, s, fur, girth=0.92, n=8, kneecap=False, stop=F.ank.z + 0.012 * H)
        K.shoe(P["Shin_" + nm], F, s, {"upper": dark, "pad": M["pad"]}, style="paw")
    arms(P, F, fur, dark, girth=1.06, paw=True, hand_mats={"skin": dark, "pad": M["pad"]}, cuff_at=0.86)
    for s, nm in ((1, "L"), (-1, "R")):
        K.cuff(P["UpperArm_" + nm], F, s, vest, at=0.02, r=0.036, w=0.04)
    root = Vector((0, 0.06 * H, H * 0.5))
    K.bushy_tail(P["Tail"], [root, root + Vector((0, 0.14 * H, -0.08 * H)), root + Vector((0, 0.3 * H, -0.06 * H)),
                             root + Vector((0, 0.4 * H, 0.06 * H)), root + Vector((0, 0.42 * H, 0.18 * H))],
                 [0.04 * H, 0.075 * H, 0.08 * H, 0.07 * H, 0.03 * H], [fur, dark], n=9, tufts=0.1)
    K.build_parts(P, F, tail_root=root)
    finish("citizens", "citizen_raccoon", CITIZEN_BUDGET)


def fox():
    """Fox-folk merchant: long coat with a brooch and scarf, white chest ruff and cheeks, tall dark-tipped
    ears, dark paws in boots, a big brush with a white tip."""
    C.reset()
    F = Fig(H=1.72, heads=6.5, shoulders=0.94, hips=0.96, girth=0.94, skull_top=1.0)
    M = _animal_mats((0.92, 0.48, 0.18), iris=(0.85, 0.55, 0.1))
    M["tip"] = mat("EarTip", (0.08, 0.06, 0.05), 0.8)
    coat = mat("Cloth", (0.16, 0.34, 0.4), 0.75)
    scarf = mat("ClothB", (0.95, 0.7, 0.22), 0.8)
    boot = mat("Boot", (0.18, 0.12, 0.09), 0.6)
    sole = mat("Sole", (0.07, 0.06, 0.05), 0.9)
    dark = mat("PawDark", (0.1, 0.07, 0.06), 0.8)
    P = K.new_parts(tail=True)
    b = P["Body"]
    H = F.H
    fur = M["skin"]
    neck(b, F, fur, r=0.036)
    trousers_top(b, F, coat)
    jacket(b, F, coat, hem=0.53, collar=False)
    coat_skirt(b, F, coat, H * 0.34, 0.125, 0.12)
    coat_opening(b, F, mat("ClothDark", (0.1, 0.22, 0.27), 0.75), H * 0.72, H * 0.345, hem=(H * 0.34, 0.125, 0.12))
    K.fluff(b, K.torso_front(F.torso(inflate=0.01), H * 0.77) + Vector((0, 0.008 * H, 0)), Vector((0.042 * H, 0.025 * H, 0.06 * H)),
            M["pale"], seg=7, rings=4)
    V.loft_z(b, [(0, 0.008 * H, F.neck_base - 0.02 * H, 0.06 * H, 0.05 * H), (0, 0.012 * H, F.neck_base + 0.01 * H, 0.055 * H, 0.047 * H)],
             scarf, n=Q.n(14, 8), p=2.2, cap0=False, cap1=False)
    f = K.torso_front(F.torso(inflate=0.02), H * 0.76, 0.03 * H)
    V.tube(b, [f + Vector((0, -0.004, 0.02 * H)), f + Vector((0.01, -0.01, -0.06 * H)), f + Vector((0.02, -0.006, -0.14 * H))],
           [0.02 * H, 0.024 * H, 0.02 * H], scarf, n=Q.n(6, 4), sx=0.35, up=(0, -1, 0))
    ell(b, K.torso_front(F.torso(inflate=0.02), H * 0.71, -0.035 * H) + Vector((0, -0.006, 0)), 0.014 * H, M["glow"], seg=6, rings=4)
    belt(b, F, mat("Leather", (0.3, 0.2, 0.12), 0.6), scarf, z=0.58, inflate=0.016)
    K.animal_head(P["Head"], F, K.MuzzleSpec(kind="fox", muzzle=0.62, ears="tall", ear_len=0.62), M)
    legs(P, F, coat, {"upper": boot, "sole": sole, "cuff": coat}, girth=0.92)
    arms(P, F, coat, dark, cuff=M["pale"], girth=0.94, paw=True, hand_mats={"skin": dark, "pad": M["pad"]}, cuff_at=0.84)
    root = Vector((0, 0.08 * H, H * 0.5))
    K.bushy_tail(P["Tail"], [root, root + Vector((0, 0.14 * H, -0.1 * H)), root + Vector((0, 0.32 * H, -0.16 * H)),
                             root + Vector((0, 0.46 * H, -0.12 * H)), root + Vector((0, 0.54 * H, -0.04 * H))],
                 [0.035 * H, 0.08 * H, 0.105 * H, 0.08 * H, 0.0], [fur, fur, fur, fur, M["pale"]], n=10, tufts=0.1)
    K.build_parts(P, F, tail_root=root)
    finish("citizens", "citizen_fox", CITIZEN_BUDGET)


def rabbit():
    """Rabbit-folk courier: short jacket, leggings, crossbody bag and headset light, very long ears
    with pink insides, long bare hind feet, a cotton tail."""
    C.reset()
    F = Fig(H=1.6, heads=6.4, shoulders=0.92, hips=1.0, girth=0.92, skull_top=1.0, fem=0.4)
    M = _animal_mats((0.88, 0.8, 0.7), iris=(0.3, 0.16, 0.12), nose=(0.92, 0.55, 0.6), ear_in=(0.95, 0.62, 0.66))
    jacket_m = mat("Cloth", (0.26, 0.55, 0.9), 0.7)
    legg = mat("ClothB", (0.2, 0.22, 0.3), 0.8)
    bag = mat("Bag", (0.95, 0.5, 0.15), 0.7)
    P = K.new_parts(tail=True)
    b = P["Body"]
    H = F.H
    hh = F.hh
    fur = M["skin"]
    neck(b, F, fur, r=0.034)
    trousers_top(b, F, legg)
    jacket(b, F, jacket_m, hem=0.54, collar=True)
    K.fluff(b, K.torso_front(F.torso(inflate=0.01), H * 0.805) + Vector((0, 0.02 * H, 0)), Vector((0.04 * H, 0.022 * H, 0.03 * H)),
            M["pale"], seg=7, rings=4)
    a = K.torso_point(F.torso(inflate=0.018), H * 0.8, -math.pi / 2 - 0.7)
    b2 = K.torso_point(F.torso(inflate=0.02), H * 0.56, -math.pi / 2 + 1.1)
    V.tube(b, [a, a * 0.5 + b2 * 0.5 + Vector((0, -0.012, 0)), b2], [0.012 * H, 0.013 * H, 0.012 * H], bag, n=4, sx=0.4, up=(0, -1, 0))
    fbox(b, b2 + Vector((0.03 * H, 0.02 * H, -0.03 * H)), (0.06 * H, 0.17 * H, 0.12 * H), bag, bev=0.008)
    hd = K.animal_head(P["Head"], F, K.MuzzleSpec(kind="rabbit", muzzle=0.22, ears="long", ear_len=1.45, width=1.04), M)
    ec = hd["c"] + Vector((0.31 * hh, 0.02 * hh, -0.05 * hh))   # headset: ear cup, boom, light
    ell(P["Head"], ec, (0.03 * hh, 0.08 * hh, 0.1 * hh), jacket_m, seg=6, rings=4)
    V.tube(P["Head"], [ec + Vector((0, -0.05 * hh, -0.04 * hh)), hd["c"] + Vector((0.18 * hh, -0.4 * hh, -0.22 * hh))],
           [0.01 * hh, 0.008 * hh], jacket_m, n=3)
    ell(P["Head"], hd["c"] + Vector((0.17 * hh, -0.41 * hh, -0.22 * hh)), 0.03 * hh, M["glow"], seg=4, rings=3)
    for s, nm in ((1, "L"), (-1, "R")):
        K.thigh(P["Thigh_" + nm], F, s, legg, girth=1.0)
        K.shin(P["Shin_" + nm], F, s, legg, girth=0.95, stop=F.ank.z + 0.1 * H)
        K.shin(P["Shin_" + nm], F, s, fur, girth=0.85, n=8, kneecap=False, stop=F.ank.z + 0.012 * H)
        K.shoe(P["Shin_" + nm], F, s, {"upper": fur, "pad": M["pad"]}, style="paw", scale=1.18)
    arms(P, F, jacket_m, fur, cuff=jacket_m, girth=0.9, paw=True, hand_mats={"skin": fur, "pad": M["pad"]}, cuff_at=0.84)
    root = Vector((0, 0.075 * H, H * 0.49))
    K.fluff(P["Tail"], root + Vector((0, 0.04 * H, 0.0)), Vector((0.05 * H, 0.05 * H, 0.05 * H)), M["pale"], seg=8, rings=6, tufts=0.3)
    K.build_parts(P, F, tail_root=root)
    finish("citizens", "citizen_rabbit", CITIZEN_BUDGET)


GROUPS = {
    "citizens": (colonist, trader, alien, porter, raccoon, fox, rabbit),
}

if __name__ == "__main__":
    wanted = sys.argv[1:] or list(GROUPS)
    for g in wanted:
        if g not in GROUPS:
            sys.exit(f"unknown group {g!r}; choose from {', '.join(GROUPS)}")
    for g in wanted:
        for fn in GROUPS[g]:
            fn()
    print("\nsummary")
    for group, name, tris, budget, objs in REPORT:
        print(f"  {group:9s} {name:26s} tris={tris:6d}{'' if budget is None else f' / {budget}'}  {objs}")
