"""v4 characters (spec v4 §3): realistic market citizens, the six protagonists and four NPCs.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v4_characters.py [group ...]
Groups: citizens heroes portraits   (no arguments = all groups)

  citizens   game/assets/models/citizens/citizen_<type>.glb   7 types, ~6-9k triangles (+ _lod.glb, ~1.5k)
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


# ================================================================== shared by the protagonists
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



# ================================================================== citizens (v4.2 §7)
# Built with the v4.2 kit (charkit.py): round lofted garments with folds and seams, patch pockets,
# rounded bags, jointed fingers, sculpted faces and hair, laced shoes, furry heads and tails.
# Each model is exported twice: citizen_<type>.glb (about 6-9k triangles, vertex colours =
# baked ambient occlusion) and citizen_<type>_lod.glb (the same parts and pivots decimated to
# about 1.5k triangles) for the crowd beyond 25 m and at low quality.
CITIZEN_BUDGET = 9000
LOD_TRIS = 1450
TAU = math.tau


def neck42(b, F, skin, r=0.036):
    H = F.H
    K.tube42(b, [Vector((0, 0.01 * H, F.neck_base - 0.035 * H)), Vector((0, 0.012 * H, (F.neck_base + F.chin) * 0.5)),
                 Vector((0, 0.014 * H, F.chin + 0.06 * F.hh))], [r * H * 1.08, r * H * 0.94, r * H * 0.9], skin, n=14, per=2)


def wrinkles(F, amp=1.0, waist=0.6, drape=True):
    """Cloth folds on a torso garment: soft horizontal wrinkles above the waist, diagonal drape
    folds from the armpits down the front, a little give at the small of the back."""
    H = F.H

    def disp(z, a):
        f = max(0.0, -math.sin(a))            # front
        side = abs(math.cos(a))
        d = 0.0045 * math.sin(a * 6.0 + z * 95.0) * K.gauss((z - H * waist) / H, 0.035)
        if drape:
            d += 0.004 * math.sin(a * 9.0 - z * 55.0) * K.gauss((z - H * 0.7) / H, 0.05) * (0.4 + 0.6 * side) * (0.5 + 0.5 * f)
        d += 0.002 * math.sin(a * 13.0 + z * 31.0)
        return d * amp
    return disp


def garment(b, F, mat, bottom, top=None, inflate=0.009, folds=1.0, waist=0.6, hem_w=1.02, n=24):
    """A torso garment from `bottom` (absolute z) up to the neck base, with folds."""
    H = F.H
    secs = F.torso(inflate=inflate, bottom=H * 0.515, top=top)
    if bottom < H * 0.515 - 1e-6:
        s0 = secs[0]
        secs = [(s0[0], s0[1], bottom, s0[3] * hem_w, s0[4] * hem_w)] + secs
    K.loft42(b, secs, mat, n=n, p=2.15, disp=wrinkles(F, folds, waist) if folds else None, per=2)
    return secs


def hem_band(b, secs, z, mat, h=0.016, out=0.003):
    if Q.lod:
        return
    z = z + h * 0.5
    w = [s for s in secs if s[2] <= z + 1e-6]
    s = w[-1] if w else secs[0]
    K.loft42(b, [(s[0], s[1], z - h * 0.5, s[3] + out, s[4] + out), (s[0], s[1], z + h * 0.5, s[3] + out, s[4] + out)], mat, n=26, p=2.15,
             per=1, cap0=False, cap1=False)


def collar42(b, F, mat, turned=True, h=0.024, w=0.056, d=0.046):
    """A stand collar and, if turned, two turned-down points over the collarbones."""
    H = F.H
    z = F.neck_base
    K.loft42(b, [(0, 0.012 * H, z - 0.016 * H, w * H, d * H), (0, 0.014 * H, z + 0.004 * H, (w - 0.008) * H, (d - 0.004) * H),
                 (0, 0.016 * H, z + h * H * 0.7, (w - 0.005) * H, (d - 0.002) * H)], mat, n=22, p=2.1, per=1, cap0=False, cap1=False)
    if turned and not Q.lod:   # collar points lying flat on the chest
        secs = F.torso(inflate=0.012)
        for s in (-1, 1):
            p0 = K.torso_point(secs, z - 0.004 * H, -math.pi / 2 + s * 0.55) + Vector((0, -0.002, 0.004 * H))
            p1 = K.torso_front(secs, z - 0.02 * H, s * 0.032 * H) + Vector((0, -0.003, 0))
            p2 = K.torso_front(secs, z - 0.042 * H, s * 0.018 * H) + Vector((0, -0.003, 0))
            V.tube(b, [p0, p1, p2], [0.011 * H, 0.012 * H, 0.002 * H], mat, n=5, sx=0.25, sy=1.0, up=(0, -1, 0))


def side_seams(b, F, secs, mat, z0, z1=None):
    H = F.H
    z1 = z1 or H * 0.75
    zs = [z0 + (z1 - z0) * k / 6 for k in range(7)]
    for a in (0.0, math.pi):
        K.seam(b, K.torso_line(secs, zs, a, out=0.0015), mat, r=0.0022 * H)


def front_line(b, F, secs, mat, z0, z1, x=0.0, r=0.0026, out=0.002):
    if Q.lod:
        return
    H = F.H
    pts = [K.torso_front(secs, z0 + (z1 - z0) * k / 6, x) + Vector((0, -out, 0)) for k in range(7)]
    K.seam(b, pts, mat, r=r * H / 1.74)


def belt42(b, F, leather, buckle, z=0.575, inflate=0.012, h=0.024):
    H = F.H
    secs = F.torso(inflate=inflate)
    w = [s for s in secs if s[2] <= H * z][-1]
    K.loft42(b, [(0, w[1], H * z - h * 0.5 * H, w[3] + 0.004, w[4] + 0.004), (0, w[1], H * z + h * 0.5 * H, w[3] + 0.004, w[4] + 0.004)],
             leather, n=26, p=2.15, per=1, cap0=False, cap1=False)
    p = K.torso_point(secs, H * z, -math.pi / 2)
    K.sq(b, p + Vector((0, -0.007, 0)), (0.04 * H, 0.012, 0.032 * H), buckle, e=0.25, seg=10, rings=6)
    return secs


def pouch(b, p, size, mat, rot=(0, 0, 0), flap=None):
    K.sq(b, p, size, mat, rot=rot, e=0.35, seg=8, rings=5)
    if flap is not None and not Q.lod:
        K.sq(b, p + Vector((0, -size[1] * 0.08, size[2] * 0.3)), (size[0] * 1.04, size[1] * 0.95, size[2] * 0.42), flap, rot=rot, e=0.3,
             seg=8, rings=3)


def upper_arm42(b, F, s, mat, girth=1.0, seam_mat=None, folds=1.0):
    """Sleeve over the upper arm: a deltoid cap, the biceps, gathers at the elbow; an armhole seam."""
    H = F.H
    sh = F.side(F.sh, s)
    el = F.side(F.el, s)
    top = sh + Vector((-s * 0.026 * H, 0.0, -0.002 * H))
    mid = sh * 0.5 + el * 0.5 + Vector((s * 0.004 * H, -0.002 * H, 0))
    g = girth

    def disp(t, a):
        d = 0.08 * K.gauss(t - 0.42, 0.16) * max(0.0, -math.sin(a + 0.3))   # biceps in front
        return d + folds * K.fold_ring(t, a, 0.92, amp=0.07, width=0.12)
    K.tube42(b, [top, sh + Vector((0, 0, -0.01 * H)), mid, el + Vector((0, 0, 0.012 * H)), el], [0.026 * H * g, 0.033 * H * g, 0.031 * H * g,
             0.026 * H * g, 0.025 * H * g], mat, n=12, per=2, disp=disp)
    if seam_mat is not None and not Q.lod:   # the armhole seam round the top of the sleeve
        ring = []
        for k in range(9):
            a = k / 8 * TAU
            ring.append(sh + Vector((math.cos(a) * 0.033 * H * g, math.sin(a) * 0.035 * H * g, -0.02 * H)))
        K.seam(b, ring, seam_mat, r=0.002 * H)
    return sh, el


def forearm42(b, F, s, mat, girth=1.0, stop=0.9, folds=1.0, cuff=None, cuff_w=0.016):
    """Sleeve over the forearm: gathers below the elbow, tapering to the cuff."""
    H = F.H
    el = F.side(F.el, s)
    wr = F.side(F.wr, s)
    end = el + (wr - el) * stop
    g = girth

    def disp(t, a):
        return folds * (K.fold_ring(t, a, 0.1, amp=0.06, width=0.13, phase=1.3) + 0.04 * K.gauss(t - 0.85, 0.12) * math.sin(a * 3 + 2.0))
    K.tube42(b, [el + (el - wr).normalized() * 0.02 * H, el, el + (wr - el) * 0.3 + Vector((0, -0.003 * H, 0)), end],
             [0.024 * H * g, 0.027 * H * g, 0.027 * H * g, 0.021 * H * g], mat, n=12, per=2, disp=disp)
    if cuff is not None and not Q.lod:
        d = (wr - el).normalized()
        V.tube(b, [end - d * cuff_w * H, end + d * 0.002 * H], [0.0235 * H * g, 0.0235 * H * g], cuff, n=K.Q.n(12, 6))


def thigh42(b, F, s, mat, girth=1.0, folds=1.0):
    H = F.H
    h = F.side(F.hip, s)
    k = F.side(F.knee, s)
    mid = h * 0.45 + k * 0.55 + Vector((0, -0.008 * H, 0))
    g = girth

    def disp(t, a):
        quad = 0.05 * K.gauss(t - 0.4, 0.2) * max(0.0, -math.sin(a))   # the front of the thigh
        return quad + folds * (K.fold_ring(t, a, 0.95, amp=0.05, width=0.1) + 0.03 * K.gauss(t - 0.05, 0.1) * math.sin(a * 4))
    K.tube42(b, [h + Vector((-s * 0.004 * H, 0, 0.035 * H)), h, mid, k], [0.05 * H * g, 0.054 * H * g, 0.043 * H * g, 0.034 * H * g], mat,
             n=14, per=2, disp=disp)
    return h, k


def shin42(b, F, s, mat, girth=1.0, stop=None, folds=1.0, kneecap=True, n=12):
    """Trouser leg over the shin (knee, calf) with the cloth bunching above the shoe."""
    H = F.H
    k = F.side(F.knee, s)
    a = F.side(F.ank, s)
    stop = a.z + 0.06 * H if stop is None else stop
    t_end = (k.z - stop) / max(1e-6, k.z - a.z)
    end = k + (a - k) * t_end
    calf = k + (a - k) * 0.32 + Vector((0, 0.01 * H, 0))
    g = girth

    def disp(t, ang):
        c = 0.07 * K.gauss(t - 0.32, 0.15) * max(0.0, math.sin(ang))   # the calf at the back
        return c + folds * K.fold_ring(t, ang, 0.9, amp=0.08, width=0.12, phase=0.7)
    K.tube42(b, [k + Vector((0, 0, 0.03 * H)), k, calf, end], [0.031 * H * g, 0.033 * H * g, 0.035 * H * g, 0.027 * H * g], mat,
             n=n, per=2, disp=disp)
    if kneecap:
        ell(b, k + Vector((0, -0.021 * H * g, 0.002 * H)), (0.019 * H, 0.012 * H, 0.021 * H), mat, seg=6, rings=4)
    return k, end


def legs42(P, F, cloth, shoe_mats, style="boot", girth=1.0, shoe_scale=1.0, seam_mat=None):
    for s, nm in ((1, "L"), (-1, "R")):
        thigh42(P["Thigh_" + nm], F, s, cloth, girth=girth)
        shin42(P["Shin_" + nm], F, s, cloth, girth=girth)
        K.shoe42(P["Shin_" + nm], F, s, shoe_mats, style=style, scale=shoe_scale)
        if seam_mat is not None:   # the outer trouser seam
            H = F.H
            h, k = F.side(F.hip, s), F.side(F.knee, s)
            K.seam(P["Thigh_" + nm], [h + Vector((s * 0.05 * H, 0, 0.02 * H)), h.lerp(k, 0.5) + Vector((s * 0.044 * H, 0, 0)),
                                       k + Vector((s * 0.033 * H, 0, 0.004 * H))], seam_mat, r=0.002 * H)


def arms42(P, F, sleeve, skin, cuff=None, girth=1.0, fingers=4, paw=False, hand_mats=None, cuff_at=0.86, fore=None, seam_mat=None,
           length=1.0, curl=0.3):
    for s, nm in ((1, "L"), (-1, "R")):
        upper_arm42(P["UpperArm_" + nm], F, s, sleeve, girth=girth, seam_mat=seam_mat)
        forearm42(P["Forearm_" + nm], F, s, fore or sleeve, girth=girth, stop=cuff_at + 0.04, cuff=cuff)
        K.hand42(P["Forearm_" + nm], F, s, F.side(F.wr, s), hand_mats or {"skin": skin}, fingers=fingers, paw=paw, length=length, curl=curl)


def colonist():
    """Colony worker: a zipped field jacket with chest pockets over an undersuit, a utility belt
    with pouches, a slim life-support pack, cargo trousers and laced boots."""
    C.reset()
    F = Fig(H=1.74, heads=6.7)
    H = F.H
    M = K.mats_std((0.86, 0.66, 0.52))
    cloth = mat("Cloth", (0.2, 0.42, 0.55), 0.75)
    dark = mat("ClothDark", (0.12, 0.25, 0.33), 0.75)
    pants = mat("ClothB", (0.24, 0.25, 0.28), 0.8)
    pdark = mat("ClothBDark", (0.15, 0.16, 0.18), 0.8)
    leather = mat("Leather", (0.3, 0.2, 0.12), 0.6)
    metal = mat("Metal", (0.6, 0.62, 0.66), 0.35, 0.7)
    packc = mat("Pack", (0.28, 0.3, 0.33), 0.5, 0.4)
    boot = mat("Boot", (0.2, 0.15, 0.11), 0.6)
    sole = mat("Sole", (0.07, 0.07, 0.07), 0.9)
    P = K.new_parts()
    b = P["Body"]
    neck42(b, F, M["skin"])
    K.loft42(b, F.torso(inflate=0.003, top=H * 0.6), pants, n=20, p=2.15, per=1)
    secs = garment(b, F, cloth, H * 0.505)
    hem_band(b, secs, H * 0.505, dark)
    collar42(b, F, dark)
    front_line(b, F, secs, metal, H * 0.51, F.neck_base - 0.01 * H, r=0.0032)
    side_seams(b, F, secs, dark, H * 0.52)
    for x in (-1, 1):
        K.patch(b, secs, H * 0.665, H * 0.725, -math.pi / 2 + x * 0.42, 0.2, cloth, rim=dark, flap=dark, button=metal)
    gp = K.torso_point(secs, H * 0.745, -math.pi / 2 + 0.45)
    K.sq(b, gp + Vector((0, -0.006, 0)), (0.024 * H, 0.006, 0.01 * H), M["glow"], e=0.3, seg=8, rings=4)
    bs = belt42(b, F, leather, metal)
    for x in (-1, 1):
        p = K.torso_point(bs, H * 0.565, -math.pi / 2 + x * 0.85)
        pouch(b, p + Vector((0, 0, -0.02 * H)) + Vector((math.cos(-math.pi / 2 + x * 0.85), math.sin(-math.pi / 2 + x * 0.85), 0)) * 0.012,
              (0.045 * H, 0.03 * H, 0.05 * H), leather, rot=(0, 0, x * 0.55), flap=leather)
    bp = K.torso_point(secs, H * 0.71, math.pi / 2)
    K.sq(b, bp + Vector((0, 0.028 * H, 0)), (0.15 * H, 0.055 * H, 0.18 * H), packc, e=0.22, seg=12, rings=6)
    K.sq(b, bp + Vector((0, 0.057 * H, 0.03 * H)), (0.1 * H, 0.008 * H, 0.014 * H), M["glow"], e=0.3, seg=8, rings=4)
    for x in (-1, 1):   # pack straps down the front of the shoulders
        V.tube(b, K.torso_line(secs, [H * 0.8, H * 0.76, H * 0.71, H * 0.665], -math.pi / 2 + x * 0.78, out=0.004), 0.009 * H, packc, n=4,
               sx=0.35, up=(0, -1, 0))
    K.head42(P["Head"], F, HeadSpec(hair="crop"), M)
    legs42(P, F, pants, {"upper": boot, "sole": sole, "cuff": dark, "seam": boot, "lace": sole}, seam_mat=pdark)
    for s, nm in ((1, "L"), (-1, "R")):   # cargo pockets on the thighs
        h, k = F.side(F.hip, s), F.side(F.knee, s)
        pouch(P["Thigh_" + nm], h.lerp(k, 0.5) + Vector((s * 0.045 * H, -0.004 * H, 0)), (0.016 * H, 0.05 * H, 0.06 * H), pants, flap=pdark)
    arms42(P, F, cloth, M["skin"], cuff=dark, seam_mat=dark)
    K.build_parts(P, F)
    finish42("citizen_colonist")


def coat_skirt42(b, F, cloth, hem_z, hem_w, hem_d, top=0.56, inflate=0.012, cy=0.006, flutes=8, amp=0.012, opening=True):
    """A flared coat skirt from the waist to hem_z with flutes deepening toward the hem; the
    front stays open (the legs swing inside)."""
    H = F.H
    w = [x for x in F.torso(inflate=inflate) if x[2] <= H * top][-1]
    secs = [(0, cy * H, hem_z, hem_w * H, hem_d * H),
            (0, cy * H, hem_z + (w[2] - hem_z) * 0.35, hem_w * H * 0.8 + w[3] * 0.2, hem_d * H * 0.8 + w[4] * 0.2),
            (0, cy * H, (hem_z + w[2]) * 0.5 + 0.02 * H, (hem_w * H + w[3]) * 0.5, (hem_d * H + w[4]) * 0.5),
            (0, w[1], w[2], w[3], w[4])]

    def disp(z, a):
        t = max(0.0, min(1.0, (w[2] - z) / max(1e-6, w[2] - hem_z)))
        return amp * t ** 1.4 * math.sin(a * flutes + 0.6) + 0.003 * math.sin(a * 17 + z * 40)
    K.loft42(b, secs, cloth, n=28, p=2.1, disp=disp, per=2, cap0=False, cap1=False)
    return secs


def trader():
    """Caravan trader: a long flared travel coat with gold trim, a shawl, a head wrap and a big
    pack with a bedroll, pouches and a hanging lantern."""
    C.reset()
    F = Fig(H=1.7, heads=6.6, shoulders=0.96)
    H = F.H
    M = K.mats_std((0.78, 0.56, 0.4), hair_col=(0.08, 0.06, 0.05))
    M["wrap"] = mat("ClothB", (0.78, 0.6, 0.3), 0.85)
    cloth = mat("Cloth", (0.45, 0.16, 0.18), 0.8)
    cdark = mat("ClothDark", (0.3, 0.1, 0.12), 0.8)
    trim = mat("Trim", (0.82, 0.62, 0.25), 0.5, 0.5)
    shawl = M["wrap"]
    trous = mat("Trousers", (0.26, 0.2, 0.15), 0.85)
    leather = mat("Leather", (0.33, 0.21, 0.12), 0.6)
    roll = mat("Bedroll", (0.36, 0.42, 0.3), 0.9)
    sole = mat("Sole", (0.1, 0.08, 0.07), 0.9)
    P = K.new_parts()
    b = P["Body"]
    neck42(b, F, M["skin"])
    K.loft42(b, F.torso(inflate=0.003, top=H * 0.6), trous, n=20, p=2.15, per=1)
    secs = garment(b, F, cloth, H * 0.53, inflate=0.011)
    coat_skirt42(b, F, cloth, H * 0.33, 0.13, 0.125)
    hem_band(b, [(0, 0.006 * H, H * 0.33, 0.13 * H, 0.125 * H)], H * 0.335, trim, h=0.014)
    front_line(b, F, secs, trim, H * 0.54, H * 0.78, r=0.004)
    V.tube(b, [Vector((0, -0.125 * H - 0.004, H * 0.335)), Vector((0, -0.118 * H, H * 0.43)), K.torso_front(secs, H * 0.54) + Vector((0, -0.004, 0))],
           0.004 * H, trim, n=4)
    side_seams(b, F, secs, cdark, H * 0.54)
    belt42(b, F, leather, trim, z=0.585, inflate=0.016)
    K.loft42(b, [(0, 0.006 * H, H * 0.75, 0.115 * H, 0.078 * H), (0, 0.008 * H, H * 0.785, 0.112 * H, 0.072 * H),
                 (0, 0.01 * H, H * 0.81, 0.1 * H, 0.064 * H), (0, 0.014 * H, F.neck_base + 0.014 * H, 0.058 * H, 0.048 * H)],
             shawl, n=22, p=2.1, per=2, cap0=False, cap1=False, disp=lambda z, a: 0.004 * math.sin(a * 7 + z * 50))
    f = K.torso_front(secs, H * 0.7, 0.04 * H)
    K.tube42(b, [f + Vector((0, -0.006, 0.09 * H)), f + Vector((0.004, -0.014, -0.02 * H)), f + Vector((0.012, -0.012, -0.13 * H))],
             [0.026 * H, 0.032 * H, 0.026 * H], shawl, n=8, per=2, sx=0.32, up=(0, -1, 0), disp=lambda t, a: 0.15 * math.sin(a * 2 + t * 6))
    bp = K.torso_point(secs, H * 0.68, math.pi / 2)
    K.sq(b, bp + Vector((0, 0.075 * H, 0)), (0.23 * H, 0.14 * H, 0.28 * H), leather, e=0.28, seg=12, rings=7)
    K.sq(b, bp + Vector((0, 0.145 * H, -0.02 * H)), (0.16 * H, 0.012 * H, 0.15 * H), leather, e=0.3, seg=10, rings=6)
    K.tube42(b, [bp + Vector((-0.16 * H, 0.085 * H, 0.18 * H)), bp + Vector((0.16 * H, 0.085 * H, 0.18 * H))], 0.058 * H, roll, n=12, per=1,
             disp=lambda t, a: 0.05 * math.sin(t * 25))
    for x in (-1, 1):
        V.tube(b, [bp + Vector((x * 0.08 * H, 0.03 * H, 0.24 * H)), bp + Vector((x * 0.08 * H, 0.15 * H, 0.18 * H)),
                   bp + Vector((x * 0.08 * H, 0.03 * H, 0.12 * H))], 0.006 * H, leather, n=4, cap0=False, cap1=False)
        K.sq(b, bp + Vector((x * 0.13 * H, 0.06 * H, -0.06 * H)), (0.05 * H, 0.09 * H, 0.11 * H), roll, e=0.35, seg=10, rings=6)
        V.tube(b, V.smooth([K.torso_point(secs, H * 0.79, -math.pi / 2 + x * 0.6) + Vector((0, -0.004, 0)),
                            K.torso_point(secs, H * 0.72, -math.pi / 2 + x * 0.55) + Vector((0, -0.006, 0)),
                            K.torso_point(secs, H * 0.64, -math.pi / 2 + x * 0.6) + Vector((0, -0.004, 0))], 2),
               0.013 * H, leather, n=4, sx=0.3, up=(0, -1, 0), cap0=False, cap1=False)
    lc = bp + Vector((0.14 * H, 0.16 * H, -0.12 * H))
    V.tube(b, [lc + Vector((0, 0, 0.08 * H)), lc + Vector((0, 0, 0.035 * H))], [0.003 * H, 0.003 * H], trim, n=3)
    K.sq(b, lc, (0.05 * H, 0.05 * H, 0.07 * H), M["glow"], e=0.6, seg=8, rings=6)
    K.sq(b, lc + Vector((0, 0, 0.038 * H)), (0.06 * H, 0.06 * H, 0.012 * H), trim, e=0.4, seg=8, rings=4)
    K.head42(P["Head"], F, HeadSpec(hair="wrap", jaw=0.7, nose=1.12, brow=1.2), M)
    legs42(P, F, trous, {"upper": leather, "sole": sole, "seam": sole, "lace": leather}, style="shoe")
    arms42(P, F, cloth, M["skin"], cuff=trim, cuff_at=0.82, seam_mat=cdark)
    K.build_parts(P, F)
    finish42("citizen_trader")


def alien():
    """Tall slender visitor: a long tunic with a glowing hem, a sash, three long fingers and a
    smooth tall cranium with dark almond eyes."""
    C.reset()
    F = Fig(H=1.92, heads=6.5, shoulders=0.86, hips=0.92, girth=0.84, skull_top=1.0)
    H = F.H
    M = K.mats_std((0.55, 0.86, 0.62))
    cloth = mat("Cloth", (0.3, 0.3, 0.48), 0.7)
    cdark = mat("ClothDark", (0.2, 0.2, 0.32), 0.7)
    sash = mat("ClothB", (0.62, 0.5, 0.86), 0.7)
    trous = mat("Leggings", (0.16, 0.16, 0.22), 0.7)
    sole = mat("Sole", (0.12, 0.12, 0.16), 0.8)
    P = K.new_parts()
    b = P["Body"]
    neck42(b, F, M["skin"], r=0.03)
    K.loft42(b, F.torso(inflate=0.003, top=H * 0.6), trous, n=20, p=2.15, per=1)
    secs = garment(b, F, cloth, H * 0.53, folds=0.8)
    coat_skirt42(b, F, cloth, H * 0.36, 0.12, 0.115, flutes=10, amp=0.008)
    hem_band(b, [(0, 0.006 * H, H * 0.36, 0.12 * H, 0.115 * H)], H * 0.362, M["glow"], h=0.008)
    collar42(b, F, sash, turned=False, h=0.04)
    side_seams(b, F, secs, cdark, H * 0.54)
    a = K.torso_point(F.torso(inflate=0.016), H * 0.79, -math.pi / 2 + 0.75)
    b2 = K.torso_point(F.torso(inflate=0.018), H * 0.58, -math.pi / 2 - 0.9)
    K.tube42(b, [a, a * 0.5 + b2 * 0.5 + Vector((0, -0.01, 0)), b2], [0.02 * H, 0.022 * H, 0.02 * H], sash, n=8, per=3, sx=0.35,
             up=(0, -1, 0), disp=lambda t, ang: 0.12 * math.sin(t * 18 + ang))
    belt42(b, F, sash, M["glow"], z=0.58, inflate=0.014)
    gp = K.torso_front(F.torso(inflate=0.014), H * 0.73)
    K.sq(b, gp + Vector((0, -0.006, 0)), (0.04 * H, 0.016 * H, 0.04 * H), M["glow"], e=0.7, seg=10, rings=6)
    k0 = Q.k
    Q.k = k0 * 1.5
    K.alien_head(P["Head"], F, M)
    Q.k = k0
    legs42(P, F, trous, {"upper": trous, "sole": sole, "seam": cdark, "lace": cdark}, style="shoe", girth=0.86)
    arms42(P, F, cloth, M["skin"], cuff=M["glow"], fingers=3, girth=0.84, cuff_at=0.8, seam_mat=cdark, length=1.15, curl=0.22)
    K.build_parts(P, F)
    finish42("citizen_alien")


def porter():
    """Burly cargo porter: a hi-vis vest with reflective bands over a work shirt, gloves, knee
    pads, ear defenders and a cargo frame with a strapped crate."""
    C.reset()
    F = Fig(H=1.82, heads=6.6, shoulders=1.16, hips=1.06, girth=1.14)
    H = F.H
    M = K.mats_std((0.72, 0.5, 0.36), hair_col=(0.1, 0.08, 0.06))
    vest = mat("Cloth", (0.98, 0.55, 0.1), 0.7)
    vdark = mat("ClothDark", (0.6, 0.33, 0.06), 0.7)
    shirt = mat("ClothB", (0.24, 0.27, 0.3), 0.85)
    sdark = mat("ClothBDark", (0.15, 0.17, 0.19), 0.85)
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
    neck42(b, F, M["skin"], r=0.04)
    K.loft42(b, F.torso(inflate=0.004, top=H * 0.6), shirt, n=20, p=2.15, per=1)
    garment(b, F, shirt, H * 0.52, inflate=0.004, folds=0.25)
    collar42(b, F, shirt, turned=True)
    secs = garment(b, F, vest, H * 0.52, top=H * 0.79, inflate=0.018, folds=0.5)
    hem_band(b, secs, H * 0.52, vdark, h=0.014)
    for z in (0.62, 0.7):
        w = [x for x in F.torso(inflate=0.017) if x[2] <= H * z][-1]
        K.loft42(b, [(0, w[1], H * z - 0.008 * H, w[3] + 0.002, w[4] + 0.002), (0, w[1], H * z + 0.008 * H, w[3] + 0.002, w[4] + 0.002)],
                 refl, n=26, p=2.15, per=1, cap0=False, cap1=False)
    front_line(b, F, secs, vdark, H * 0.53, H * 0.77, r=0.003, out=0.004)
    for x in (-1, 1):
        K.patch(b, secs, H * 0.55, H * 0.6, -math.pi / 2 + x * 0.55, 0.22, vest, rim=vdark, out=0.003)
    belt42(b, F, strap, metal, z=0.565, inflate=0.02)
    bp = K.torso_point(F.torso(inflate=0.02), H * 0.66, math.pi / 2)
    for x in (-1, 1):
        K.tube42(b, [bp + Vector((x * 0.09 * H, 0.02 * H, -0.16 * H)), bp + Vector((x * 0.09 * H, 0.02 * H, 0.2 * H))], 0.008 * H, metal,
                 n=8, per=1)
        V.tube(b, V.smooth([K.torso_point(F.torso(inflate=0.022), H * 0.805, -math.pi / 2 + x * 0.55),
                            K.torso_point(F.torso(inflate=0.022), H * 0.72, -math.pi / 2 + x * 0.52),
                            K.torso_point(F.torso(inflate=0.022), H * 0.62, -math.pi / 2 + x * 0.5)], 2), 0.016 * H, strap, n=4,
               sx=0.3, up=(0, -1, 0))
    K.tube42(b, [bp + Vector((-0.11 * H, 0.06 * H, -0.16 * H)), bp + Vector((0.11 * H, 0.06 * H, -0.16 * H))], 0.009 * H, metal, n=8, per=1)
    cc = bp + Vector((0, 0.1 * H, 0.02 * H))
    K.sq(b, cc, (0.24 * H, 0.15 * H, 0.32 * H), crate, e=0.12, seg=12, rings=8)
    for z in (-0.1, 0.1):
        K.sq(b, cc + Vector((0, 0, z * H)), (0.248 * H, 0.158 * H, 0.022 * H), strap, e=0.15, seg=12, rings=3)
    K.sq(b, cc + Vector((0, 0.079 * H, 0.06 * H)), (0.05 * H, 0.006 * H, 0.03 * H), M["glow"], e=0.3, seg=8, rings=4)
    hd = K.head42(P["Head"], F, HeadSpec(hair="buzz", jaw=0.78, chin=1.3, nose=1.1, brow=1.3, ears=False), M)
    hh = F.hh
    for s in (-1, 1):   # ear defenders on a band over the head
        ec = hd["surf"](-90 + s * 90 - s * 4, 0.46)
        K.sq(P["Head"], ec + Vector((s * 0.035 * hh, 0, 0)), (0.11 * hh, 0.26 * hh, 0.32 * hh), metal, e=0.45, seg=10, rings=6)
        K.sq(P["Head"], ec + Vector((s * 0.008 * hh, 0, 0)), (0.06 * hh, 0.28 * hh, 0.34 * hh), pad, e=0.6, seg=10, rings=6)
        ell(P["Head"], ec + Vector((s * 0.09 * hh, -0.07 * hh, 0.06 * hh)), 0.03 * hh, M["glow"], seg=5, rings=3)
        hd["ear_" + ("l" if s > 0 else "r")] = ec
    top = hd["c"] + Vector((0, 0, hd["R"].z + 0.016 * hh))
    K.tube42(P["Head"], [hd["ear_l"] + Vector((0.04 * hh, 0, 0.14 * hh)), top, hd["ear_r"] + Vector((-0.04 * hh, 0, 0.14 * hh))],
             0.018 * hh, metal, n=6, per=3, sx=0.4, up=(0, 1, 0))
    legs42(P, F, shirt, {"upper": boot, "sole": sole, "cuff": boot, "seam": sole, "lace": sole}, girth=1.1, shoe_scale=1.05, seam_mat=sdark)
    for s, nm in ((1, "L"), (-1, "R")):
        k = F.side(F.knee, s)
        K.sq(P["Shin_" + nm], k + Vector((0, -0.03 * H, 0.0)), (0.06 * H, 0.03 * H, 0.08 * H), pad, e=0.4, seg=10, rings=6)
        V.tube(P["Shin_" + nm], [k + Vector((s * 0.034 * H, -0.01 * H, 0.0)), k + Vector((0, 0.035 * H, 0.0)),
                                 k + Vector((-s * 0.034 * H, -0.01 * H, 0.0))], 0.006 * H, strap, n=4, cap0=False, cap1=False)
    arms42(P, F, shirt, glove, cuff=glove, girth=1.12, hand_mats={"skin": glove}, cuff_at=0.8, seam_mat=sdark, curl=0.4)
    K.build_parts(P, F)
    finish42("citizen_porter")


def _animal_mats42(fur_col, **kw):
    M = _animal_mats(fur_col, **kw)
    M["claw"] = mat("Claw", (0.12, 0.1, 0.09), 0.4)
    M["ear_tuft"] = mat("EarFur", (0.95, 0.93, 0.9), 0.9)   # "Ear" in the name: left out of head heights
    return M


def raccoon():
    """Raccoon-folk engineer: stocky, masked furry face, round ears, a work vest with pockets and
    a tool belt, goggles up, dark hands and bare paws, a ringed bushy tail."""
    C.reset()
    F = Fig(H=1.52, heads=6.3, shoulders=1.02, hips=1.12, girth=1.12, skull_top=1.0)
    H = F.H
    M = _animal_mats42((0.55, 0.55, 0.58), iris=(0.3, 0.2, 0.1))
    M["mask"] = mat("Mask", (0.07, 0.07, 0.08), 0.8)
    dark = M["mask"]
    vest = mat("Cloth", (0.32, 0.38, 0.22), 0.8)
    vdark = mat("ClothDark", (0.2, 0.24, 0.14), 0.8)
    pants = mat("ClothB", (0.36, 0.3, 0.22), 0.85)
    pdark = mat("ClothBDark", (0.24, 0.2, 0.14), 0.85)
    leather = mat("Leather", (0.32, 0.2, 0.12), 0.7)
    metal = mat("Metal", (0.55, 0.57, 0.6), 0.35, 0.7)
    P = K.new_parts(tail=True)
    b = P["Body"]
    fur = M["skin"]
    neck42(b, F, fur, r=0.046)
    K.loft42(b, F.torso(inflate=0.0, top=H * 0.83, bottom=H * 0.72), fur, n=24, p=2.2, per=2,
             disp=lambda z, a: 0.006 * max(0.0, math.sin(a * 11 + z * 60)))
    K.fluff(b, K.torso_front(F.torso(), H * 0.785) + Vector((0, 0.02 * H, 0)), Vector((0.055 * H, 0.032 * H, 0.045 * H)), M["pale"], seg=9, rings=5,
            tufts=0.25)
    K.loft42(b, F.torso(inflate=0.003, top=H * 0.6), pants, n=20, p=2.15, per=1)
    secs = garment(b, F, vest, H * 0.54, top=H * 0.77, inflate=0.016, folds=0.7)
    hem_band(b, secs, H * 0.54, vdark, h=0.014)
    for x in (-1, 1):
        K.patch(b, secs, H * 0.6, H * 0.66, -math.pi / 2 + x * 0.5, 0.24, vest, rim=vdark, flap=vdark, button=metal)
        V.tube(b, [K.torso_point(secs, H * 0.765, -math.pi / 2 + x * 0.42) + Vector((0, -0.003, 0)),
                   K.torso_point(secs, H * 0.55, -math.pi / 2 + x * 0.3) + Vector((0, -0.004, 0))], 0.003 * H, vdark, n=4)
    bs = belt42(b, F, leather, metal, z=0.555, inflate=0.018)
    for a in (-0.9, 0.6, 1.2):
        p = K.torso_point(bs, H * 0.535, -math.pi / 2 + a) + Vector((math.cos(-math.pi / 2 + a), math.sin(-math.pi / 2 + a), 0)) * 0.016
        pouch(b, p, (0.038 * H, 0.03 * H, 0.045 * H), leather, rot=(0, 0, a), flap=leather)
    w0 = K.torso_point(bs, H * 0.53, -math.pi / 2 + 1.55) + Vector((0.012, 0, 0))
    K.tube42(b, [w0, w0 + Vector((0.004, -0.004, -0.09 * H))], [0.006 * H, 0.005 * H], metal, n=6, per=1)
    K.sq(b, w0 + Vector((0.004, -0.004, -0.1 * H)), (0.02 * H, 0.012 * H, 0.024 * H), metal, e=0.4, seg=8, rings=4)
    hd = K.animal_head42(P["Head"], F, K.MuzzleSpec(kind="raccoon", muzzle=0.42, ears="round", mask=True), M)
    gz = hd["c"] + Vector((0, -hd["R"].y * 0.66, hd["R"].z * 0.6))
    for s in (-1, 1):
        g = gz + Vector((s * 0.075 * F.hh, -0.02 * F.hh, 0))
        K.tube42(P["Head"], [g + Vector((0, 0.02 * F.hh, 0)), g + Vector((0, -0.04 * F.hh, 0))], 0.062 * F.hh, metal, n=12, per=1)
        ell(P["Head"], g + Vector((0, -0.04 * F.hh, 0)), (0.055 * F.hh, 0.018 * F.hh, 0.055 * F.hh), M["glow"], seg=10, rings=4)
    K.loft42(P["Head"], [(0, hd["c"].y, gz.z - 0.025 * F.hh, hd["R"].x * 1.04, hd["R"].y * 0.99),
                         (0, hd["c"].y, gz.z + 0.025 * F.hh, hd["R"].x * 1.03, hd["R"].y * 0.98)], leather, n=20, p=2.0, per=1,
             cap0=False, cap1=False)
    for s, nm in ((1, "L"), (-1, "R")):
        thigh42(P["Thigh_" + nm], F, s, pants, girth=1.1)
        shin42(P["Shin_" + nm], F, s, pants, girth=1.05, stop=F.ank.z + 0.14 * H)
        k, a = F.side(F.knee, s), F.side(F.ank, s)
        hem = k + (a - k) * ((k.z - F.ank.z - 0.14 * H) / (k.z - a.z))
        V.tube(P["Shin_" + nm], [hem + Vector((0, 0, -0.006 * H)), hem + Vector((0, 0, 0.014 * H))], 0.038 * H * 1.05, pdark, n=12)
        K.tube42(P["Shin_" + nm], [hem + Vector((0, 0, 0.01 * H)), a + Vector((0, 0, 0.012 * H))], [0.026 * H, 0.024 * H], fur, n=10, per=1,
                 disp=lambda t, ang: 0.08 * max(0.0, math.sin(ang * 7 + t * 9)))
        K.shoe42(P["Shin_" + nm], F, s, {"upper": dark, "pad": M["pad"], "claw": M["claw"]}, style="paw")
    arms42(P, F, fur, dark, girth=1.06, paw=True, hand_mats={"skin": dark, "pad": M["pad"]}, cuff_at=0.86)
    for s, nm in ((1, "L"), (-1, "R")):
        K.cuff(P["UpperArm_" + nm], F, s, vest, at=0.02, r=0.038, w=0.045)
    root = Vector((0, 0.06 * H, H * 0.5))
    K.fur_tail(P["Tail"], [root, root + Vector((0, 0.14 * H, -0.08 * H)), root + Vector((0, 0.3 * H, -0.06 * H)),
                           root + Vector((0, 0.4 * H, 0.06 * H)), root + Vector((0, 0.42 * H, 0.18 * H))],
               [0.034 * H, 0.06 * H, 0.064 * H, 0.055 * H, 0.024 * H], [fur, dark], band=lambda t: int(t * 7) % 2, tufts=7)
    K.build_parts(P, F, tail_root=root)
    finish42("citizen_raccoon")


def fox():
    """Fox-folk merchant: a long coat with a brooch and a scarf, a white chest ruff and cheeks, tall
    dark-tipped ears, dark paws, boots and a big brush with a white tip."""
    C.reset()
    F = Fig(H=1.72, heads=6.5, shoulders=0.94, hips=0.96, girth=0.94, skull_top=1.0)
    H = F.H
    M = _animal_mats42((0.92, 0.48, 0.18), iris=(0.85, 0.55, 0.1))
    M["tip"] = mat("EarTip", (0.08, 0.06, 0.05), 0.8)
    coat = mat("Cloth", (0.16, 0.34, 0.4), 0.75)
    cdark = mat("ClothDark", (0.1, 0.22, 0.27), 0.75)
    scarf = mat("ClothB", (0.95, 0.7, 0.22), 0.8)
    boot = mat("Boot", (0.18, 0.12, 0.09), 0.6)
    sole = mat("Sole", (0.07, 0.06, 0.05), 0.9)
    dark = mat("PawDark", (0.1, 0.07, 0.06), 0.8)
    P = K.new_parts(tail=True)
    b = P["Body"]
    fur = M["skin"]
    neck42(b, F, fur, r=0.036)
    K.loft42(b, F.torso(inflate=0.003, top=H * 0.6), coat, n=20, p=2.15, per=1)
    secs = garment(b, F, coat, H * 0.53)
    coat_skirt42(b, F, coat, H * 0.34, 0.125, 0.12)
    front_line(b, F, secs, cdark, H * 0.54, H * 0.72, x=0.006 * H, r=0.0035)
    V.tube(b, [Vector((0.006 * H, -0.12 * H - 0.004, H * 0.345)), Vector((0.006 * H, -0.112 * H, H * 0.44)),
               K.torso_front(secs, H * 0.54, 0.006 * H) + Vector((0, -0.004, 0))], 0.0035 * H, cdark, n=4)
    hem_band(b, [(0, 0.006 * H, H * 0.34, 0.125 * H, 0.12 * H)], H * 0.344, cdark, h=0.012)
    side_seams(b, F, secs, cdark, H * 0.54)
    for x in (-1, 1):
        K.patch(b, F.torso(inflate=0.012), H * 0.47, H * 0.52, -math.pi / 2 + x * 0.62, 0.2, coat, rim=cdark, flap=cdark, out=0.012)
    K.fluff(b, K.torso_front(F.torso(inflate=0.01), H * 0.77) + Vector((0, 0.006 * H, 0)), Vector((0.045 * H, 0.027 * H, 0.065 * H)),
            M["pale"], seg=9, rings=5, tufts=0.3)
    K.loft42(b, [(0, 0.008 * H, F.neck_base - 0.022 * H, 0.062 * H, 0.052 * H), (0, 0.01 * H, F.neck_base - 0.004 * H, 0.06 * H, 0.05 * H),
                 (0, 0.012 * H, F.neck_base + 0.012 * H, 0.056 * H, 0.047 * H)], scarf, n=22, p=2.1, per=1, cap0=False, cap1=False,
             disp=lambda z, a: 0.006 * math.sin(a * 5 + z * 80))
    f = K.torso_front(secs, H * 0.76, 0.03 * H)
    K.tube42(b, [f + Vector((0, -0.006, 0.02 * H)), f + Vector((0.01, -0.012, -0.06 * H)), f + Vector((0.02, -0.008, -0.15 * H))],
             [0.022 * H, 0.026 * H, 0.022 * H], scarf, n=8, per=2, sx=0.32, up=(0, -1, 0), disp=lambda t, a: 0.12 * math.sin(a * 2 + t * 7))
    K.sq(b, K.torso_front(secs, H * 0.71, -0.035 * H) + Vector((0, -0.008, 0)), (0.026 * H, 0.012 * H, 0.03 * H), M["glow"], e=0.6, seg=10,
         rings=6)
    belt42(b, F, mat("Leather", (0.3, 0.2, 0.12), 0.6), scarf, z=0.58, inflate=0.016)
    K.animal_head42(P["Head"], F, K.MuzzleSpec(kind="fox", muzzle=0.62, ears="tall", ear_len=0.62), M)
    legs42(P, F, coat, {"upper": boot, "sole": sole, "cuff": coat, "seam": sole, "lace": sole}, girth=0.92)
    arms42(P, F, coat, dark, cuff=M["pale"], girth=0.94, paw=True, hand_mats={"skin": dark, "pad": M["pad"]}, cuff_at=0.84, seam_mat=cdark)
    root = Vector((0, 0.08 * H, H * 0.5))
    K.fur_tail(P["Tail"], [root, root + Vector((0, 0.14 * H, -0.1 * H)), root + Vector((0, 0.32 * H, -0.16 * H)),
                           root + Vector((0, 0.46 * H, -0.12 * H)), root + Vector((0, 0.54 * H, -0.04 * H))],
               [0.032 * H, 0.07 * H, 0.086 * H, 0.066 * H, 0.0], [fur, M["pale"]], band=lambda t: 1 if t > 0.8 else 0, tufts=8)
    K.build_parts(P, F, tail_root=root)
    finish42("citizen_fox")


def rabbit():
    """Rabbit-folk courier: a short jacket, leggings, a crossbody bag and a headset light, very long
    ears with pink insides, long bare hind feet and a cotton tail."""
    C.reset()
    F = Fig(H=1.6, heads=6.4, shoulders=0.92, hips=1.0, girth=0.92, skull_top=1.0, fem=0.4)
    H = F.H
    hh = F.hh
    M = _animal_mats42((0.88, 0.8, 0.7), iris=(0.3, 0.16, 0.12), nose=(0.92, 0.55, 0.6), ear_in=(0.95, 0.62, 0.66))
    jacket_m = mat("Cloth", (0.26, 0.55, 0.9), 0.7)
    jdark = mat("ClothDark", (0.16, 0.34, 0.56), 0.7)
    legg = mat("ClothB", (0.2, 0.22, 0.3), 0.8)
    ldark = mat("ClothBDark", (0.12, 0.13, 0.18), 0.8)
    bag = mat("Bag", (0.95, 0.5, 0.15), 0.7)
    metal = mat("Metal", (0.6, 0.62, 0.66), 0.35, 0.7)
    P = K.new_parts(tail=True)
    b = P["Body"]
    fur = M["skin"]
    neck42(b, F, fur, r=0.034)
    K.loft42(b, F.torso(inflate=0.003, top=H * 0.6), legg, n=20, p=2.15, per=1)
    secs = garment(b, F, jacket_m, H * 0.54)
    hem_band(b, secs, H * 0.54, jdark, h=0.02)
    collar42(b, F, jdark, turned=False, h=0.035)
    front_line(b, F, secs, metal, H * 0.545, F.neck_base - 0.02 * H, r=0.003)
    side_seams(b, F, secs, jdark, H * 0.55)
    K.patch(b, secs, H * 0.69, H * 0.735, -math.pi / 2 + 0.45, 0.18, jacket_m, rim=jdark, flap=jdark)
    K.fluff(b, K.torso_front(F.torso(inflate=0.01), H * 0.805) + Vector((0, 0.018 * H, 0)), Vector((0.042 * H, 0.024 * H, 0.032 * H)),
            M["pale"], seg=9, rings=5, tufts=0.3)
    a = K.torso_point(F.torso(inflate=0.02), H * 0.8, -math.pi / 2 - 0.7)
    b2 = K.torso_point(F.torso(inflate=0.022), H * 0.56, -math.pi / 2 + 1.1)
    K.tube42(b, [a, a * 0.5 + b2 * 0.5 + Vector((0, -0.012, 0)), b2], 0.013 * H, bag, n=6, per=3, sx=0.35, up=(0, -1, 0))
    bc = b2 + Vector((0.03 * H, 0.02 * H, -0.03 * H))
    K.sq(b, bc, (0.065 * H, 0.17 * H, 0.12 * H), bag, e=0.3, seg=14, rings=8)
    K.sq(b, bc + Vector((0.034 * H, 0, 0.03 * H)), (0.012 * H, 0.172 * H, 0.07 * H), bag, e=0.3, seg=10, rings=6)
    K.sq(b, bc + Vector((0.04 * H, 0, 0.01 * H)), (0.006 * H, 0.03 * H, 0.016 * H), metal, e=0.3, seg=8, rings=4)
    hd = K.animal_head42(P["Head"], F, K.MuzzleSpec(kind="rabbit", muzzle=0.22, ears="long", ear_len=1.45, width=1.04), M)
    ec = hd["c"] + Vector((0.31 * hh, 0.02 * hh, -0.05 * hh))
    K.sq(P["Head"], ec, (0.07 * hh, 0.17 * hh, 0.21 * hh), jacket_m, e=0.5, seg=10, rings=6)
    K.tube42(P["Head"], [ec + Vector((0, -0.06 * hh, -0.04 * hh)), ec + Vector((-0.04 * hh, -0.25 * hh, -0.14 * hh)),
                         hd["c"] + Vector((0.18 * hh, -0.4 * hh, -0.22 * hh))], [0.012 * hh, 0.01 * hh, 0.008 * hh], jacket_m, n=5, per=2)
    ell(P["Head"], hd["c"] + Vector((0.17 * hh, -0.41 * hh, -0.22 * hh)), 0.03 * hh, M["glow"], seg=6, rings=4)
    for s, nm in ((1, "L"), (-1, "R")):
        thigh42(P["Thigh_" + nm], F, s, legg, girth=1.0, folds=0.6)
        shin42(P["Shin_" + nm], F, s, legg, girth=0.95, stop=F.ank.z + 0.1 * H, folds=0.6)
        k, an = F.side(F.knee, s), F.side(F.ank, s)
        hem = k + (an - k) * ((k.z - F.ank.z - 0.1 * H) / (k.z - an.z))
        V.tube(P["Shin_" + nm], [hem + Vector((0, 0, -0.004 * H)), hem + Vector((0, 0, 0.012 * H))], 0.031 * H, ldark, n=12)
        K.tube42(P["Shin_" + nm], [hem + Vector((0, 0, 0.008 * H)), an + Vector((0, 0, 0.012 * H))], [0.026 * H, 0.022 * H], fur, n=10, per=1,
                 disp=lambda t, ang: 0.08 * max(0.0, math.sin(ang * 7 + t * 9)))
        K.shoe42(P["Shin_" + nm], F, s, {"upper": fur, "pad": M["pad"], "claw": M["claw"]}, style="long", scale=1.12)
    arms42(P, F, jacket_m, fur, cuff=jdark, girth=0.9, paw=True, hand_mats={"skin": fur, "pad": M["pad"]}, cuff_at=0.84, seam_mat=jdark)
    root = Vector((0, 0.075 * H, H * 0.49))
    K.fluff(P["Tail"], root + Vector((0, 0.045 * H, 0.0)), Vector((0.055 * H, 0.055 * H, 0.055 * H)), M["pale"], seg=12, rings=8, tufts=0.35)
    K.build_parts(P, F, tail_root=root)
    finish42("citizen_rabbit")


def finish42(name):
    """Shades creases (vertex-colour ambient occlusion) and exports the detailed model; in the LOD
    build (Q.lod, see build_citizens) decimates every part to about LOD_TRIS in all and exports
    <name>_lod.glb (same part names and pivots)."""
    objs = sorted((o for o in bpy.context.scene.objects if o.type == "MESH"), key=lambda o: o.name)
    K.bake_ao(objs, near={"Head": 0.045})
    tris = C.tri_count()
    if Q.lod:
        _finish_lod(name, objs, tris)
        return
    over = "" if tris <= CITIZEN_BUDGET else f"   !!! OVER BUDGET {CITIZEN_BUDGET}"
    print(f"[citizens] {name}: tris={tris}/{CITIZEN_BUDGET}{over}")
    for o in objs:
        o.data.calc_loop_triangles()
        print(f"    {o.name:11s} {len(o.data.loop_triangles):5d}")
    REPORT.append(("citizens", name, tris, CITIZEN_BUDGET, [o.name for o in objs]))
    _export42(name)


def _finish_lod(name, objs, tris):
    ratio = min(1.0, LOD_TRIS / max(1, tris))
    for o in objs:
        m = o.modifiers.new("lod", "DECIMATE")
        m.ratio = ratio
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.ops.object.modifier_apply(modifier="lod")
    lt = C.tri_count()
    print(f"[citizens] {name}_lod: tris={lt}")
    REPORT.append(("citizens", name + "_lod", lt, LOD_TRIS, [o.name for o in objs]))
    _export42(name + "_lod")


CITIZENS = (colonist, trader, alien, porter, raccoon, fox, rabbit)


def build_citizens(only=None):
    """Each citizen twice: the detailed model, then the far one (fewer segments, no small
    details, decimated)."""
    for fn in CITIZENS:
        if only and fn.__name__ != only:
            continue
        fn()
        Q.lod, Q.k = True, 0.6
        try:
            fn()
        finally:
            Q.lod, Q.k = False, 1.0


def _export42(name):
    out = C.MODELS / "citizens"
    out.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(out / f"{name}.glb"), export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_vertex_color="ACTIVE")


# ================================================================== protagonists and NPCs (v4 §3, §9)
HERO_K = 1.7          # detail level of the protagonists (segment counts x 1.7)
HEROES = {}           # id -> (builder, accent colour, portrait yaw in degrees)


def hero(id_, accent, yaw=-18):
    def deco(fn):
        HEROES[id_] = (fn, accent, yaw)
        return fn
    return deco


def glasses(b, F, L, frame, k=1.0):
    """Thin rectangular frames around both eyes and a bridge."""
    hh = F.hh
    w, h = 0.11 * hh * k, 0.075 * hh * k
    for nm in ("eye_l", "eye_r"):
        c = L[nm] + Vector((0, -0.07 * hh, 0.0))
        pts = [c + Vector((-w, 0, -h)), c + Vector((w, 0, -h)), c + Vector((w, 0, h)), c + Vector((-w, 0, h))]
        for p0, p1 in zip(pts, pts[1:] + pts[:1]):
            K.fbeam(b, p0, p1, 0.008 * hh, 0.008 * hh, frame, up=(0, -1, 0))
        side = 1 if nm == "eye_l" else -1
        K.fbeam(b, c + Vector((side * w, 0, h * 0.6)), c + Vector((side * w * 1.6, 0.3 * hh, h * 0.5)), 0.008 * hh, 0.008 * hh, frame)
    K.fbeam(b, L["eye_l"] + Vector((-w, -0.07 * hh, 0.02 * hh)), L["eye_r"] + Vector((w, -0.07 * hh, 0.02 * hh)), 0.008 * hh,
            0.008 * hh, frame)


def goggles(b, F, L, lens, strap, up=0.22):
    """Goggles pushed up on the forehead with a strap round the head."""
    hh = F.hh
    c, R = L["c"], L["R"]
    z = c.z + R.z * up + 0.2 * R.z
    for s in (-1, 1):
        g = L["front_at"](s * 0.35 * R.x, 0.5 + up * 0.5 + 0.2) + Vector((0, -0.03 * hh, 0))
        V.tube(b, [g + Vector((0, 0.02 * hh, 0)), g + Vector((0, -0.05 * hh, 0))], [0.1 * hh, 0.1 * hh], strap, n=Q.n(10, 6))
        ell(b, g + Vector((0, -0.05 * hh, 0)), (0.085 * hh, 0.02 * hh, 0.085 * hh), lens, seg=10, rings=4)
    K.ring_band(b, z - 0.03 * hh, z + 0.03 * hh, R.x * 1.04, R.y * 0.98, strap, cy=c.y, n=16)


def front_panel(b, F, z0, z1, width_fn, mat_, inflate=0.022, rows=8, cols=8):
    """A curved panel lying on the front of the torso (apron, bib) from z0 to z1; width_fn(z) gives
    the half angle as a fraction of a right angle around the front."""
    grid = []
    for i in range(rows + 1):
        z = z0 + (z1 - z0) * i / rows
        half = width_fn(z) * math.pi / 2 * 0.62
        grid.append([K.torso_point(F.torso(inflate=inflate), z, -math.pi / 2 - half + 2 * half * j / cols) for j in range(cols + 1)])
    verts, faces = [], []
    for row in grid:
        verts.extend(row)
    for i in range(rows):
        for j in range(cols):
            a = i * (cols + 1) + j
            faces.append((a, a + 1, a + cols + 2, a + cols + 1))
    b.add(verts, faces, mat_)
    b.add(verts, [tuple(reversed(f)) for f in faces], mat_)   # both sides


def held_slate(b, F, s, mats, tilt=0.4):
    """A data slate in the hand of side s (on the forearm part)."""
    H = F.H
    w = F.side(F.wr, s)
    c = w + Vector((-s * 0.02 * H, -0.04 * H, -0.06 * H))
    fbox(b, c, (0.012 * H, 0.1 * H, 0.14 * H), mats[0], rot=(tilt, 0, 0), bev=0.002)
    fbox(b, c + Vector((-s * 0.007 * H, 0, 0)), (0.002 * H, 0.085 * H, 0.12 * H), mats[1], rot=(tilt, 0, 0))


def human_hero(F, M, spec, outfit, legs_fn=None, arms_fn=None):
    """Common skeleton for human protagonists: neck, head (spec), outfit(P, F, M, L) dresses them."""
    P = K.new_parts()
    neck(P["Body"], F, M["skin"])
    L = K.human_head(P["Head"], F, spec, M)
    outfit(P, F, M, L)
    K.build_parts(P, F)
    return P, L


@hero("researcher", (0.2, 0.83, 0.6), -20)
def researcher():
    """서윤하, biologist: a long pale field coat over a teal field suit, sample satchel and scanner,
    hair in a bun, thin glasses."""
    F = Fig(H=1.66, heads=6.9, fem=1.0, shoulders=0.92, hips=1.02)
    M = K.mats_std((0.93, 0.76, 0.64), hair_col=(0.09, 0.06, 0.05), iris_col=(0.22, 0.13, 0.07), lip=(0.78, 0.45, 0.45))
    coat = mat("Cloth", (0.86, 0.9, 0.88), 0.7)
    suit = mat("ClothB", (0.12, 0.42, 0.4), 0.7)
    leather = mat("Leather", (0.42, 0.28, 0.16), 0.6)
    metal = mat("Metal", (0.7, 0.72, 0.75), 0.3, 0.8)
    boot = mat("Boot", (0.24, 0.2, 0.17), 0.6)
    sole = mat("Sole", (0.08, 0.08, 0.08), 0.9)

    def outfit(P, F, M, L):
        b, H = P["Body"], F.H
        trousers_top(b, F, suit)
        jacket(b, F, coat, hem=0.53, dark=coat, open_front=suit, collar=True, collar_mat=coat)
        coat_skirt(b, F, coat, H * 0.36, 0.12, 0.115)
        coat_opening(b, F, mat("ClothDark", (0.6, 0.66, 0.64), 0.7), H * 0.76, H * 0.365, hem=(H * 0.36, 0.12, 0.115))
        for x in (-0.05, 0.05):
            pocket(b, F, 0.48, x, coat, coat, secs=None, w=0.06, h=0.07)
        a = K.torso_point(F.torso(inflate=0.02), H * 0.8, -math.pi / 2 + 0.7)
        e = K.torso_point(F.torso(inflate=0.022), H * 0.55, -math.pi / 2 - 1.1)
        V.tube(b, [a, a * 0.5 + e * 0.5 + Vector((0, -0.012, 0)), e], [0.012 * H] * 3, leather, n=4, sx=0.35, up=(0, -1, 0))
        fbox(b, e + Vector((-0.03 * H, 0.0, -0.04 * H)), (0.05 * H, 0.15 * H, 0.11 * H), leather, bev=0.006)
        sc = K.torso_point(F.torso(inflate=0.02), H * 0.56, -math.pi / 2 + 1.0)
        fbox(b, sc, (0.03 * H, 0.05 * H, 0.08 * H), metal, bev=0.004)
        fbox(b, sc + Vector((0, -0.026 * H, 0.01 * H)), (0.022 * H, 0.002 * H, 0.04 * H), M["glow"])
        glasses(P["Head"], F, L, metal)
        legs(P, F, suit, {"upper": boot, "sole": sole, "cuff": suit})
        arms(P, F, coat, M["skin"], cuff=suit, cuff_at=0.84)

    human_hero(F, M, HeadSpec(hair="bun", jaw=0.62, chin=0.8, nose=0.85, lips=1.15, brow=0.85, cheek=1.2), outfit)


@hero("commercial", (0.98, 0.75, 0.14), -22)
def commercial():
    """바레크 오, merchant: a burgundy long coat with gold trim and a short shoulder mantle, wide sash,
    trimmed beard and swept hair."""
    F = Fig(H=1.78, heads=6.7, shoulders=1.08, girth=1.12, hips=1.06)
    M = K.mats_std((0.62, 0.42, 0.3), hair_col=(0.08, 0.07, 0.07), iris_col=(0.12, 0.08, 0.05))
    coat = mat("Cloth", (0.42, 0.08, 0.13), 0.75)
    gold = mat("Gold", (0.9, 0.68, 0.25), 0.3, 0.9)
    sash = mat("ClothB", (0.85, 0.62, 0.2), 0.7)
    trous = mat("Trousers", (0.14, 0.12, 0.12), 0.8)
    boot = mat("Boot", (0.16, 0.1, 0.08), 0.5)
    sole = mat("Sole", (0.06, 0.05, 0.05), 0.9)

    def outfit(P, F, M, L):
        b, H = P["Body"], F.H
        trousers_top(b, F, trous)
        jacket(b, F, coat, hem=0.53, dark=gold, collar=True, collar_mat=gold)
        coat_skirt(b, F, coat, H * 0.31, 0.13, 0.125)
        K.ring_band(b, H * 0.31 - 0.002, H * 0.31 + 0.012 * H, 0.131 * H, 0.126 * H, gold, cy=0.006 * H, n=20)
        coat_opening(b, F, gold, H * 0.79, H * 0.315, hem=(H * 0.31, 0.13, 0.125))
        V.loft_z(b, [(0, 0.008 * H, H * 0.72, 0.135 * H, 0.1 * H), (0, 0.01 * H, H * 0.78, 0.125 * H, 0.085 * H),
                     (0, 0.012 * H, H * 0.81, 0.105 * H, 0.068 * H), (0, 0.014 * H, F.neck_base + 0.006 * H, 0.06 * H, 0.05 * H)],
                 coat, n=Q.n(18, 10), p=2.2, cap0=False, cap1=False)
        K.ring_band(b, H * 0.715, H * 0.728, 0.137 * H, 0.102 * H, gold, cy=0.008 * H, n=20)
        belt(b, F, sash, gold, z=0.585, inflate=0.02)
        for y in (0.7, 0.66, 0.62):   # gold toggles down the front
            p = K.torso_front(F.torso(inflate=0.012), H * y, 0.025 * H)
            fbox(b, p + Vector((0, -0.006, 0)), (0.03 * H, 0.008, 0.008 * H), gold)
        legs(P, F, trous, {"upper": boot, "sole": sole, "cuff": gold})
        arms(P, F, coat, M["skin"], cuff=gold, cuff_at=0.84, girth=1.08)
        for s, nm in ((1, "L"), (-1, "R")):   # rings
            w = F.side(F.wr, s)
            ell(P["Forearm_" + nm], w + Vector((-s * 0.012 * H, -0.01 * H, -0.085 * H)), 0.007 * H, gold, seg=6, rings=4)

    human_hero(F, M, HeadSpec(hair="swept", jaw=0.76, chin=1.2, nose=1.15, brow=1.25, beard="full", width=1.05), outfit)


@hero("explorer", (0.22, 0.74, 0.97), -16)
def explorer():
    """미르 안, pioneer: a sand-orange windbreaker with a rolled hood, goggles up, a scarf, cargo trousers,
    a tall pack with a bedroll, and the lost first expedition's compass on a cord."""
    F = Fig(H=1.72, heads=6.8, fem=0.3, shoulders=0.98)
    M = K.mats_std((0.85, 0.66, 0.5), hair_col=(0.05, 0.04, 0.04), iris_col=(0.1, 0.07, 0.05))
    jack = mat("Cloth", (0.82, 0.45, 0.16), 0.75)
    scarf = mat("ClothB", (0.2, 0.42, 0.55), 0.8)
    pants = mat("Trousers", (0.42, 0.38, 0.28), 0.85)
    leather = mat("Leather", (0.35, 0.22, 0.12), 0.6)
    metal = mat("Metal", (0.75, 0.62, 0.35), 0.3, 0.9)
    roll = mat("Bedroll", (0.25, 0.35, 0.3), 0.9)
    boot = mat("Boot", (0.3, 0.22, 0.15), 0.6)
    sole = mat("Sole", (0.07, 0.07, 0.07), 0.9)

    def outfit(P, F, M, L):
        b, H = P["Body"], F.H
        trousers_top(b, F, pants)
        jacket(b, F, jack, hem=0.5, dark=mat("ClothDark", (0.55, 0.28, 0.1), 0.75), collar=False)
        V.tube(b, V.smooth([Vector((-0.07 * H, 0.03 * H, F.neck_base)), Vector((0, 0.07 * H, F.neck_base + 0.004 * H)),
                            Vector((0.07 * H, 0.03 * H, F.neck_base))], 3), 0.03 * H, jack, n=Q.n(8, 6))   # rolled hood
        V.loft_z(b, [(0, 0.004 * H, F.neck_base - 0.03 * H, 0.07 * H, 0.058 * H), (0, 0.01 * H, F.neck_base + 0.012 * H, 0.056 * H, 0.05 * H)],
                 scarf, n=Q.n(14, 8), p=2.2, cap0=False, cap1=False)
        f = K.torso_front(F.torso(inflate=0.024), H * 0.74, -0.03 * H)
        V.tube(b, [f + Vector((0, -0.004, 0.04 * H)), f + Vector((-0.004, -0.012, -0.08 * H))], [0.022 * H, 0.018 * H], scarf, n=6,
               sx=0.4, up=(0, -1, 0))
        cz = K.torso_front(F.torso(inflate=0.02), H * 0.7, 0.02 * H)   # compass on a cord
        V.tube(b, [K.torso_point(F.torso(inflate=0.016), F.neck_base - 0.01 * H, -math.pi / 2 + 0.6), cz], 0.0025 * H, leather, n=3)
        V.tube(b, [cz + Vector((0, 0.002, 0)), cz + Vector((0, -0.01, 0))], [0.018 * H, 0.018 * H], metal, n=10)
        ell(b, cz + Vector((0, -0.011, 0)), (0.014 * H, 0.003 * H, 0.014 * H), M["glow"], seg=8, rings=3)
        belt(b, F, leather, metal, z=0.56, inflate=0.016)
        bp = K.torso_point(F.torso(inflate=0.01), H * 0.68, math.pi / 2)
        fbox(b, bp + Vector((0, 0.07 * H, 0.02 * H)), (0.2 * H, 0.12 * H, 0.3 * H), leather, bev=0.012)
        V.tube(b, [bp + Vector((-0.13 * H, 0.08 * H, -0.15 * H)), bp + Vector((0.13 * H, 0.08 * H, -0.15 * H))], [0.05 * H] * 2, roll, n=10)
        for x in (-1, 1):
            V.tube(b, [K.torso_point(F.torso(inflate=0.024), H * 0.8, -math.pi / 2 + x * 0.6),
                       K.torso_point(F.torso(inflate=0.024), H * 0.62, -math.pi / 2 + x * 0.55)], [0.014 * H] * 2, leather, n=4,
                   sx=0.3, up=(0, -1, 0))
        goggles(P["Head"], F, L, M["glow"], leather)
        legs(P, F, pants, {"upper": boot, "sole": sole, "cuff": leather})
        for s, nm in ((1, "L"), (-1, "R")):   # cargo pockets
            k = F.side(F.knee, s)
            fbox(P["Thigh_" + nm], k + Vector((s * 0.05 * H, -0.005 * H, 0.09 * H)), (0.02 * H, 0.06 * H, 0.07 * H), pants)
        arms(P, F, jack, M["skin"], cuff=mat("ClothDark", (0.55, 0.28, 0.1), 0.75), cuff_at=0.84)

    human_hero(F, M, HeadSpec(hair="swept", jaw=0.68, nose=0.95, brow=1.0), outfit)


@hero("engineer", (0.98, 0.57, 0.24), -20)
def engineer():
    """도하 킴, mechanic of the old Arcadia: coverall top tied round the waist over a work vest, bare
    arms, a heavy tool belt, welding goggles up, gloves and boots."""
    F = Fig(H=1.75, heads=6.7, shoulders=1.06, girth=1.04)
    M = K.mats_std((0.84, 0.64, 0.48), hair_col=(0.07, 0.06, 0.05), iris_col=(0.1, 0.07, 0.05))
    cover = mat("Cloth", (0.3, 0.38, 0.48), 0.8)
    tank = mat("ClothB", (0.8, 0.78, 0.72), 0.85)
    glove = mat("Glove", (0.32, 0.24, 0.16), 0.75)
    leather = mat("Leather", (0.22, 0.15, 0.1), 0.6)
    metal = mat("Metal", (0.62, 0.64, 0.68), 0.3, 0.85)
    oil = mat("Grease", (0.12, 0.12, 0.13), 0.6)
    boot = mat("Boot", (0.18, 0.15, 0.12), 0.6)
    sole = mat("Sole", (0.06, 0.06, 0.06), 0.9)

    def outfit(P, F, M, L):
        b, H = P["Body"], F.H
        trousers_top(b, F, cover, top=0.62)
        secs = F.torso(inflate=0.004, bottom=H * 0.56)
        V.loft_z(b, secs[:-1], tank, n=Q.n(16, 10), p=2.4)
        K.ring_band(b, H * 0.585, H * 0.62, F.torso(inflate=0.022)[4][3], F.torso(inflate=0.022)[4][4], cover, n=18)
        for s in (-1, 1):   # sleeves knotted at the front
            a = K.torso_point(F.torso(inflate=0.024), H * 0.6, math.pi / 2 + s * 1.2)
            k = K.torso_front(F.torso(inflate=0.03), H * 0.59, s * 0.02 * H)
            V.tube(b, V.smooth([a, a * 0.4 + k * 0.6 + Vector((s * 0.04 * H, -0.02 * H, -0.02 * H)), k], 2), [0.022 * H] * 5, cover, n=8)
            V.tube(b, [k, k + Vector((s * 0.02 * H, -0.01 * H, -0.12 * H))], [0.02 * H, 0.016 * H], cover, n=8)
        belt(b, F, leather, metal, z=0.555, inflate=0.026)
        for a, sz in ((-1.1, (0.04, 0.035, 0.06)), (-0.4, (0.035, 0.03, 0.05)), (0.9, (0.045, 0.035, 0.065))):
            p = K.torso_point(F.torso(inflate=0.04), H * 0.535, -math.pi / 2 + a)
            fbox(b, p, tuple(x * H for x in sz), leather)
        w0 = K.torso_point(F.torso(inflate=0.04), H * 0.53, -math.pi / 2 + 1.5)
        V.tube(b, [w0, w0 + Vector((0.004, -0.004, -0.1 * H))], [0.006 * H, 0.005 * H], metal, n=6)
        goggles(P["Head"], F, L, mat("Lens", (0.15, 0.3, 0.25), 0.1, 0.5), leather, up=0.3)
        legs(P, F, cover, {"upper": boot, "sole": sole, "cuff": cover}, girth=1.04)
        for s, nm in ((1, "L"), (-1, "R")):
            K.upper_arm(P["UpperArm_" + nm], F, s, M["skin"], girth=1.06)
            K.forearm(P["Forearm_" + nm], F, s, M["skin"], girth=1.06, stop=0.9)
            K.cuff(P["Forearm_" + nm], F, s, glove, at=0.86, r=0.024, w=0.03)
            K.hand(P["Forearm_" + nm], F, s, F.side(F.wr, s), {"skin": glove}, width=1.08)
            K.cuff(P["UpperArm_" + nm], F, s, tank, at=0.02, r=0.035, w=0.035)

    human_hero(F, M, HeadSpec(hair="crop", jaw=0.74, nose=1.0, brow=1.1), outfit)


@hero("mercenary", (0.96, 0.25, 0.37), -24)
def mercenary():
    """카야 렌, bodyguard: an armoured vest with plates, a shoulder guard on the left, bracers, a stunner
    holster on the thigh, a visor headset and short hair."""
    F = Fig(H=1.76, heads=6.8, fem=0.9, shoulders=1.04, girth=1.0)
    M = K.mats_std((0.74, 0.54, 0.4), hair_col=(0.62, 0.12, 0.1), iris_col=(0.18, 0.28, 0.2), lip=(0.66, 0.38, 0.36))
    suit = mat("ClothB", (0.14, 0.15, 0.18), 0.7)
    armor = mat("Cloth", (0.27, 0.3, 0.34), 0.45, 0.5)
    accent = mat("Accent", (0.85, 0.22, 0.25), 0.4, 0.3)
    leather = mat("Leather", (0.12, 0.1, 0.09), 0.6)
    metal = mat("Metal", (0.55, 0.57, 0.6), 0.3, 0.85)
    boot = mat("Boot", (0.1, 0.1, 0.11), 0.5)
    sole = mat("Sole", (0.05, 0.05, 0.05), 0.9)

    def outfit(P, F, M, L):
        b, H = P["Body"], F.H
        trousers_top(b, F, suit)
        jacket(b, F, suit, hem=0.52, inflate=0.004, collar=True, collar_mat=suit)
        secs = F.torso(inflate=0.02, bottom=H * 0.6)
        with flat(b):
            V.loft_z(b, secs[:-1], armor, n=Q.n(12, 8), p=3.2)
        for z in (0.64, 0.7, 0.76):
            p = K.torso_front(F.torso(inflate=0.026), H * z)
            fbox(b, p + Vector((0, -0.004, 0)), (0.14 * H, 0.012 * H, 0.045 * H), armor, bev=0.004)
        p = K.torso_front(F.torso(inflate=0.03), H * 0.72, 0.05 * H)
        fbox(b, p + Vector((0, -0.008, 0)), (0.02 * H, 0.006 * H, 0.05 * H), accent)
        belt(b, F, leather, metal, z=0.57, inflate=0.024)
        legs(P, F, suit, {"upper": boot, "sole": sole, "cuff": leather})
        k = F.side(F.knee, -1)   # holster on the right thigh
        fbox(P["Thigh_R"], k + Vector((-0.055 * F.H, 0.0, 0.11 * F.H)), (0.025 * F.H, 0.06 * F.H, 0.11 * F.H), leather, bev=0.004)
        fbox(P["Thigh_R"], k + Vector((-0.06 * F.H, 0.0, 0.17 * F.H)), (0.03 * F.H, 0.05 * F.H, 0.03 * F.H), metal, bev=0.003)
        arms(P, F, suit, M["skin"], cuff=armor, cuff_at=0.72)
        for s, nm in ((1, "L"), (-1, "R")):   # bracers
            K.cuff(P["Forearm_" + nm], F, s, armor, at=0.6, r=0.028, w=0.12)
        sh = F.side(F.sh, 1)   # left shoulder guard
        ell(P["UpperArm_L"], sh + Vector((0.01 * F.H, 0, 0.004 * F.H)), (0.05 * F.H, 0.05 * F.H, 0.035 * F.H), armor, seg=10, rings=5)
        ell(P["UpperArm_L"], sh + Vector((0.012 * F.H, 0, -0.02 * F.H)), (0.048 * F.H, 0.048 * F.H, 0.012 * F.H), accent, seg=10, rings=3)
        hh = F.hh   # visor headset: an ear piece and a glowing visor over the right eye
        er = L["c"] + Vector((-L["R"].x * 0.98, 0.02 * hh, -0.02 * hh))
        ell(P["Head"], er, (0.05 * hh, 0.11 * hh, 0.13 * hh), metal, seg=8, rings=5)
        e = L["eye_r"]
        V.tube(P["Head"], [er + Vector((0, -0.06 * hh, 0.08 * hh)), e + Vector((-0.02 * hh, -0.12 * hh, 0.04 * hh))], [0.012 * hh, 0.01 * hh], metal, n=4)
        visor = C.material("GlowVisor", (1.0, 0.32, 0.38), rough=0.2, emit=(1.0, 0.32, 0.38), emit_strength=2.5)
        ell(P["Head"], e + Vector((0.01 * hh, -0.12 * hh, 0.03 * hh)), (0.12 * hh, 0.008 * hh, 0.035 * hh), visor, seg=8, rings=3)

    human_hero(F, M, HeadSpec(hair="swept", jaw=0.66, chin=1.0, nose=0.92, lips=1.0, brow=1.05, cheek=1.3), outfit)


@hero("archaeologist", (0.65, 0.55, 0.98), -18)
def archaeologist():
    """이오 바스, decoder of Architect script: a striped poncho with a geometric hem, a wide-brimmed hat,
    a satchel of rubbings with scroll tubes, a monocle magnifier and a moustache."""
    F = Fig(H=1.74, heads=6.7, shoulders=0.98)
    M = K.mats_std((0.7, 0.5, 0.38), hair_col=(0.56, 0.54, 0.52), iris_col=(0.12, 0.2, 0.25))
    poncho = mat("Cloth", (0.55, 0.38, 0.22), 0.85)
    band = mat("ClothB", (0.3, 0.42, 0.55), 0.85)
    cream = mat("Pattern", (0.88, 0.8, 0.62), 0.85)
    hat = mat("Hat", (0.38, 0.28, 0.18), 0.8)
    leather = mat("Leather", (0.3, 0.2, 0.12), 0.6)
    paper = mat("Paper", (0.9, 0.86, 0.72), 0.9)
    metal = mat("Metal", (0.78, 0.66, 0.38), 0.3, 0.9)
    trous = mat("Trousers", (0.3, 0.27, 0.22), 0.85)
    boot = mat("Boot", (0.26, 0.18, 0.12), 0.6)
    sole = mat("Sole", (0.07, 0.06, 0.05), 0.9)

    def outfit(P, F, M, L):
        b, H = P["Body"], F.H
        trousers_top(b, F, trous)
        jacket(b, F, trous, hem=0.52, inflate=0.004, collar=False)
        # poncho: a wide cone from the neck over the shoulders down to the hips, in bands
        rows = [(0, 0.004 * H, H * 0.5, 0.145 * H, 0.11 * H), (0, 0.006 * H, H * 0.6, 0.14 * H, 0.105 * H),
                (0, 0.008 * H, H * 0.7, 0.135 * H, 0.095 * H), (0, 0.01 * H, H * 0.775, 0.122 * H, 0.084 * H),
                (0, 0.012 * H, F.neck_base, 0.06 * H, 0.05 * H)]
        V.loft_z(b, rows, poncho, n=Q.n(18, 10), p=2.2, cap0=False, cap1=False, band_mats=[band, cream, poncho, poncho])
        for z, m_ in ((0.5, cream), (0.53, band), (0.56, cream)):
            K.ring_band(b, H * z, H * z + 0.012 * H, 0.147 * H, 0.112 * H, m_, cy=0.004 * H, n=18)
        a = K.torso_point(F.torso(inflate=0.06), H * 0.78, -math.pi / 2 - 0.6)
        e = K.torso_point(F.torso(inflate=0.08), H * 0.48, -math.pi / 2 + 1.2)
        V.tube(b, [a, e], [0.012 * H] * 2, leather, n=4, sx=0.35, up=(0, -1, 0))
        fbox(b, e + Vector((0.03 * H, 0.0, -0.03 * H)), (0.06 * H, 0.16 * H, 0.12 * H), leather, bev=0.008)
        for dy in (-0.03, 0.0, 0.03):   # scroll tubes in the satchel
            V.tube(b, [e + Vector((0.03 * H, dy * H, 0.0)), e + Vector((0.03 * H, dy * H, 0.09 * H))], [0.01 * H] * 2, paper, n=8)
        legs(P, F, trous, {"upper": boot, "sole": sole, "cuff": leather})
        arms(P, F, poncho, M["skin"], cuff=band, cuff_at=0.84)
        hh = F.hh   # wide-brimmed hat
        c, R = L["c"], L["R"]
        top = c.z + R.z + 0.03 * hh
        V.lathe(P["Head"], [(0.0, top + 0.16 * hh), (0.3 * hh, top + 0.15 * hh), (0.38 * hh, top + 0.02 * hh),
                            (0.4 * hh, top - 0.1 * hh), (0.72 * hh, top - 0.14 * hh), (0.75 * hh, top - 0.12 * hh),
                            (0.42 * hh, top - 0.06 * hh), (0.0, top - 0.06 * hh)], hat, n=Q.n(18, 10),
                M=V.xform((0, c.y, 0), (0, 0, 0), (1.0, 1.08, 1.0)))
        K.ring_band(P["Head"], top - 0.08 * hh, top - 0.03 * hh, 0.405 * hh, 0.435 * hh, band, cy=c.y, n=16)
        e = L["eye_r"]   # monocle
        V.tube(P["Head"], [e + Vector((0, -0.06 * hh, 0)), e + Vector((0, -0.075 * hh, 0))], [0.09 * hh] * 2, metal, n=12)
        ell(P["Head"], e + Vector((0, -0.068 * hh, 0)), (0.075 * hh, 0.004 * hh, 0.075 * hh), M["glow"], seg=10, rings=3)

    human_hero(F, M, HeadSpec(hair="crop", jaw=0.7, chin=1.1, nose=1.2, brow=1.3, beard="moustache"), outfit)


@hero("npc_victor", (0.96, 0.62, 0.04), -20)
def npc_victor():
    """빅터, veteran mechanic of Nova Terra: big and grey-bearded, a leather apron over a work shirt
    with rolled sleeves, a mechanical brace on the right arm, a cap."""
    F = Fig(H=1.8, heads=6.6, shoulders=1.12, girth=1.24, hips=1.1)
    M = K.mats_std((0.8, 0.6, 0.48), hair_col=(0.68, 0.66, 0.64), iris_col=(0.15, 0.2, 0.28))
    shirt = mat("ClothB", (0.36, 0.42, 0.5), 0.85)
    apron = mat("Cloth", (0.38, 0.24, 0.14), 0.6)
    metal = mat("Metal", (0.55, 0.57, 0.6), 0.3, 0.85)
    trous = mat("Trousers", (0.2, 0.22, 0.25), 0.85)
    boot = mat("Boot", (0.16, 0.12, 0.1), 0.6)
    sole = mat("Sole", (0.06, 0.06, 0.06), 0.9)

    def outfit(P, F, M, L):
        b, H = P["Body"], F.H
        trousers_top(b, F, trous)
        jacket(b, F, shirt, hem=0.52, inflate=0.006, collar=True, collar_mat=shirt)
        f = lambda z, x=0.0: K.torso_front(F.torso(inflate=0.02), H * z, x)   # noqa: E731
        front_panel(b, F, H * 0.36, H * 0.78, lambda z: 1.05 if z < H * 0.6 else 1.05 - (z - H * 0.6) / (H * 0.18) * 0.55, apron)
        top = f(0.78)
        for x in (-1, 1):
            V.tube(b, [top + Vector((x * 0.05 * H, 0, 0)), K.torso_point(F.torso(inflate=0.02), F.neck_base - 0.01 * H, math.pi / 2 + x * 1.4)],
                   [0.008 * H] * 2, apron, n=4)
        fbox(b, f(0.62) + Vector((0, -0.012, 0)), (0.1 * H, 0.008, 0.06 * H), apron)
        V.tube(b, [f(0.64, 0.03 * H) + Vector((0, -0.02, 0.0)), f(0.64, 0.03 * H) + Vector((0.004, -0.02, 0.07 * H))],
               [0.004 * H, 0.004 * H], metal, n=6)   # a screwdriver in the pocket
        belt(b, F, apron, metal, z=0.56, inflate=0.026)
        legs(P, F, trous, {"upper": boot, "sole": sole, "cuff": trous}, girth=1.12, shoe_scale=1.05)
        for s, nm in ((1, "L"), (-1, "R")):
            K.upper_arm(P["UpperArm_" + nm], F, s, shirt, girth=1.14)
            K.forearm(P["Forearm_" + nm], F, s, M["skin"], girth=1.14, stop=0.92)
            K.cuff(P["Forearm_" + nm], F, s, shirt, at=0.08, r=0.03, w=0.05)
            K.hand(P["Forearm_" + nm], F, s, F.side(F.wr, s), {"skin": M["skin"]}, width=1.1)
        el, wr = F.side(F.el, -1), F.side(F.wr, -1)   # mechanical brace on the right forearm
        for t in (0.35, 0.75):
            K.cuff(P["Forearm_R"], F, -1, metal, at=t, r=0.031, w=0.03)
        K.fbeam(P["Forearm_R"], el + (wr - el) * 0.3 + Vector((0.034 * F.H, 0, 0)), el + (wr - el) * 0.8 + Vector((0.03 * F.H, 0, 0)),
              0.01 * F.H, 0.012 * F.H, metal)
        ell(P["Forearm_R"], el + (wr - el) * 0.55 + Vector((0.04 * F.H, 0, 0)), 0.008 * F.H, M["glow"], seg=6, rings=4)
        hh = F.hh   # flat cap
        c, R = L["c"], L["R"]
        top = c.z + R.z + 0.02 * hh
        V.lathe(P["Head"], [(0.0, top + 0.1 * hh), (0.33 * hh, top + 0.08 * hh), (0.4 * hh, top - 0.04 * hh), (0.0, top - 0.06 * hh)],
                M["hair"] if False else mat("Hat", (0.25, 0.27, 0.3), 0.85), n=Q.n(16, 10), M=V.xform((0, c.y + 0.02 * hh, 0), (0, 0, 0), (1.0, 1.1, 1.0)))
        ell(P["Head"], Vector((0, c.y - R.y * 0.95, top - 0.05 * hh)), (0.28 * hh, 0.16 * hh, 0.025 * hh), mat("Hat", (0.25, 0.27, 0.3), 0.85),
            seg=12, rings=3)

    human_hero(F, M, HeadSpec(hair="crop", hair_mat="hair", jaw=0.8, chin=1.2, nose=1.25, brow=1.4, beard="full", width=1.08), outfit)


@hero("npc_hana", (0.98, 0.57, 0.24), -24)
def npc_hana():
    """하나, fox-folk spice merchant of the Nova Terra market: a teal long coat, an amber scarf, a
    brooch and spice pouches on her belt."""
    F = Fig(H=1.7, heads=6.5, shoulders=0.92, hips=0.98, girth=0.94, skull_top=1.0, fem=0.6)
    M = _animal_mats((0.9, 0.46, 0.16), iris=(0.88, 0.58, 0.12))
    M["tip"] = mat("EarTip", (0.08, 0.06, 0.05), 0.8)
    coat = mat("Cloth", (0.15, 0.36, 0.42), 0.75)
    scarf = mat("ClothB", (0.96, 0.7, 0.22), 0.8)
    boot = mat("Boot", (0.18, 0.12, 0.09), 0.6)
    sole = mat("Sole", (0.07, 0.06, 0.05), 0.9)
    dark = mat("PawDark", (0.1, 0.07, 0.06), 0.8)
    spice = [mat("Spice1", (0.85, 0.35, 0.12), 0.8), mat("Spice2", (0.75, 0.62, 0.15), 0.8), mat("Spice3", (0.42, 0.55, 0.2), 0.8)]
    P = K.new_parts(tail=True)
    b, H = P["Body"], F.H
    fur = M["skin"]
    neck(b, F, fur, r=0.034)
    trousers_top(b, F, coat)
    jacket(b, F, coat, hem=0.53, collar=False)
    coat_skirt(b, F, coat, H * 0.33, 0.13, 0.12)
    coat_opening(b, F, mat("ClothDark", (0.08, 0.2, 0.24), 0.75), H * 0.72, H * 0.335, hem=(H * 0.33, 0.13, 0.12))
    K.fluff(b, K.torso_front(F.torso(inflate=0.01), H * 0.77) + Vector((0, 0.008 * H, 0)), Vector((0.042 * H, 0.025 * H, 0.06 * H)), M["pale"],
            seg=8, rings=5)
    V.loft_z(b, [(0, 0.008 * H, F.neck_base - 0.022 * H, 0.062 * H, 0.052 * H), (0, 0.012 * H, F.neck_base + 0.012 * H, 0.056 * H, 0.048 * H)],
             scarf, n=Q.n(14, 8), p=2.2, cap0=False, cap1=False)
    f = K.torso_front(F.torso(inflate=0.02), H * 0.76, 0.03 * H)
    V.tube(b, [f + Vector((0, -0.004, 0.02 * H)), f + Vector((0.01, -0.01, -0.06 * H)), f + Vector((0.02, -0.006, -0.16 * H))],
           [0.02 * H, 0.024 * H, 0.02 * H], scarf, n=6, sx=0.35, up=(0, -1, 0))
    ell(b, K.torso_front(F.torso(inflate=0.02), H * 0.71, -0.035 * H) + Vector((0, -0.006, 0)), 0.016 * H, M["glow"], seg=8, rings=5)
    belt(b, F, mat("Leather", (0.3, 0.2, 0.12), 0.6), scarf, z=0.58, inflate=0.016)
    for i, a in enumerate((-1.0, -0.4, 0.5, 1.1)):   # spice pouches
        p = K.torso_point(F.torso(inflate=0.032), H * 0.555, -math.pi / 2 + a)
        ell(b, p, (0.025 * H, 0.02 * H, 0.032 * H), spice[i % 3], seg=8, rings=5)
        V.tube(b, [p + Vector((0, 0, 0.028 * H)), p + Vector((0, 0, 0.042 * H))], [0.01 * H, 0.014 * H], scarf, n=6)
    K.animal_head(P["Head"], F, K.MuzzleSpec(kind="fox", muzzle=0.6, ears="tall", ear_len=0.62), M)
    legs(P, F, coat, {"upper": boot, "sole": sole, "cuff": coat}, girth=0.92)
    arms(P, F, coat, dark, cuff=M["pale"], girth=0.94, paw=True, hand_mats={"skin": dark, "pad": M["pad"]}, cuff_at=0.84)
    root = Vector((0, 0.08 * H, H * 0.5))
    K.bushy_tail(P["Tail"], [root, root + Vector((0, 0.14 * H, -0.1 * H)), root + Vector((0.04 * H, 0.32 * H, -0.16 * H)),
                             root + Vector((0.1 * H, 0.44 * H, -0.12 * H)), root + Vector((0.16 * H, 0.5 * H, -0.04 * H))],
                 [0.035 * H, 0.08 * H, 0.105 * H, 0.08 * H, 0.0], [fur, fur, fur, fur, M["pale"]], n=12, tufts=0.1)
    K.build_parts(P, F, tail_root=root)


@hero("npc_archivist", (0.13, 0.83, 0.93), -14)
def npc_archivist():
    """아키비스트, an archive construct left by the Architects: a floating body of dark stone and
    crystal, a hexagonal mask with glowing base-6 glyph eyes, floating hands, glyph rings."""
    F = Fig(H=2.05, heads=6.4, shoulders=1.1, skull_top=1.0)
    stone = mat("Stone", (0.2, 0.22, 0.26), 0.6, 0.2)
    pale = mat("Mask", (0.78, 0.8, 0.82), 0.35, 0.3)
    cry = mat("Crystal", (0.4, 0.75, 0.9), 0.15, 0.3)
    gl = V.glow((0.25, 0.9, 1.0), 4.0)
    H, hh = F.H, F.hh
    P = {n: K.MB() for n in ("Body", "Head", "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R")}
    b = P["Body"]
    # torso: hexagonal plates, a glowing core, a crystal spire instead of legs, floating glyph rings
    rows = [(0, 0, H * 0.32, 0.0, 0.0), (0, 0, H * 0.4, 0.04 * H, 0.04 * H), (0, 0, H * 0.52, 0.08 * H, 0.07 * H),
            (0, 0, H * 0.66, 0.11 * H, 0.08 * H), (0, 0, H * 0.78, 0.13 * H, 0.08 * H), (0, 0, F.neck_base, 0.06 * H, 0.05 * H)]
    with flat(b):
        V.loft_z(b, rows, stone, n=6, p=2.0)
        V.cyl(b, (0, 0, H * 0.33), (0, 0, H * 0.12), 0.035 * H, 0.0, cry, n=6)
    ell(b, Vector((0, -0.07 * H, H * 0.68)), (0.04 * H, 0.02 * H, 0.04 * H), gl, seg=10, rings=6)
    for z, r in ((0.6, 0.17), (0.45, 0.13), (0.3, 0.09)):
        V.lathe(b, [(r * H, z * H - 0.006 * H), (r * H + 0.01 * H, z * H), (r * H, z * H + 0.006 * H), (r * H - 0.01 * H, z * H)], gl,
                n=24, loop=True, cap=False, M=V.xform((0, 0, 0), (0.25 * (z - 0.45) * 4, 0, 0)))
    for i in range(6):   # glyph plates around the shoulders
        a = i / 6 * math.tau
        p = Vector((math.cos(a) * 0.12 * H, math.sin(a) * 0.07 * H, H * 0.8))
        fbox(b, p, (0.03 * H, 0.03 * H, 0.012 * H), stone, rot=(0, 0, a))
    V.tube(b, [Vector((0, 0.01 * H, F.neck_base - 0.02 * H)), Vector((0, 0.012 * H, F.chin + 0.05 * hh))], [0.03 * H] * 2, stone, n=6)
    # head: a hexagonal mask with glyph eyes, a crest of crystal
    hd = P["Head"]
    c = Vector((0, 0.0, F.chin + hh * 0.5))
    with flat(hd):
        V.loft_z(hd, [(0, 0, F.chin, 0.0, 0.0), (0, 0, F.chin + 0.12 * hh, 0.22 * hh, 0.2 * hh), (0, 0, F.chin + 0.55 * hh, 0.36 * hh, 0.32 * hh),
                      (0, 0, F.chin + 0.9 * hh, 0.3 * hh, 0.3 * hh), (0, 0, F.chin + hh, 0.0, 0.0)], pale, n=6, p=2.0)
        V.cyl(hd, c + Vector((0, 0.05 * hh, 0.4 * hh)), c + Vector((0, 0.15 * hh, 0.95 * hh)), 0.06 * hh, 0.0, cry, n=5)
    for s in (-1, 1):
        e = Vector((s * 0.14 * hh, -0.3 * hh, F.chin + 0.58 * hh))
        for k in range(3):   # base-6 glyph: three bars
            fbox(hd, e + Vector((0, -0.01 * hh, (k - 1) * 0.05 * hh)), ((0.1 - 0.02 * k) * hh, 0.01 * hh, 0.02 * hh), gl)
    fbox(hd, Vector((0, -0.31 * hh, F.chin + 0.3 * hh)), (0.16 * hh, 0.01 * hh, 0.015 * hh), gl)
    for s, nm in ((1, "L"), (-1, "R")):   # floating segmented arms
        sh, el, wr = F.side(F.sh, s), F.side(F.el, s), F.side(F.wr, s)
        with flat(P["UpperArm_" + nm]):
            V.cyl(P["UpperArm_" + nm], sh + (el - sh) * 0.12, sh + (el - sh) * 0.85, 0.03 * H, 0.024 * H, stone, n=6)
        ell(P["UpperArm_" + nm], sh, 0.035 * H, cry, seg=8, rings=5)
        fa = P["Forearm_" + nm]
        with flat(fa):
            V.cyl(fa, el + (wr - el) * 0.1, wr, 0.024 * H, 0.02 * H, stone, n=6)
        ell(fa, el, 0.02 * H, gl, seg=8, rings=5)
        for k in range(3):   # three long fingers
            p0 = wr + Vector((0, (k - 1) * 0.018 * H, -0.01 * H))
            V.tube(fa, [p0, p0 + Vector((-s * 0.008 * H, -0.004 * H, -0.06 * H)), p0 + Vector((-s * 0.02 * H, -0.006 * H, -0.1 * H))],
                   [0.008 * H, 0.007 * H, 0.004 * H], stone, n=5)
    origins = {"Body": F.pelvis, "Head": F.neck_c, "UpperArm_L": F.side(F.sh, 1), "UpperArm_R": F.side(F.sh, -1),
               "Forearm_L": F.side(F.el, 1), "Forearm_R": F.side(F.el, -1)}
    for n, mb in P.items():
        mb.build(n, origin=origins[n])


@hero("npc_lyra_analyst", (0.51, 0.55, 0.97), -20)
def npc_lyra_analyst():
    """라이라, signal analyst of the Lyra survey: a tidy navy observatory uniform with silver piping, a
    signal-analysis visor and headset with a small antenna, a data slate, a ponytail."""
    F = Fig(H=1.7, heads=6.9, fem=1.0, shoulders=0.92)
    M = K.mats_std((0.9, 0.72, 0.6), hair_col=(0.18, 0.12, 0.3), iris_col=(0.3, 0.2, 0.45), lip=(0.75, 0.42, 0.45))
    uni = mat("Cloth", (0.1, 0.13, 0.26), 0.6)
    silver = mat("Silver", (0.78, 0.8, 0.85), 0.25, 0.9)
    skirt = mat("ClothB", (0.14, 0.17, 0.3), 0.65)
    metal = mat("Metal", (0.6, 0.62, 0.68), 0.3, 0.85)
    boot = mat("Boot", (0.08, 0.08, 0.1), 0.4)
    sole = mat("Sole", (0.05, 0.05, 0.05), 0.9)
    screen = V.glow((0.55, 0.6, 1.0), 3.0)

    def outfit(P, F, M, L):
        b, H = P["Body"], F.H
        trousers_top(b, F, skirt)
        jacket(b, F, uni, hem=0.5, dark=silver, collar=True, collar_mat=silver)
        coat_opening(b, F, silver, H * 0.79, H * 0.52, x=0.02 * H)
        for x in (-1, 1):   # epaulettes
            sp = K.torso_point(F.torso(inflate=0.012), H * 0.8, -math.pi / 2 + x * 1.35)
            fbox(b, sp + Vector((0, 0, 0.006 * H)), (0.05 * H, 0.03 * H, 0.008 * H), silver)
        p = K.torso_front(F.torso(inflate=0.014), H * 0.73, -0.045 * H)
        fbox(b, p + Vector((0, -0.004, 0)), (0.03 * H, 0.004 * H, 0.012 * H), M["glow"])
        belt(b, F, silver, metal, z=0.565, inflate=0.014)
        legs(P, F, skirt, {"upper": boot, "sole": sole, "cuff": silver}, girth=0.95)
        arms(P, F, uni, M["skin"], cuff=silver, cuff_at=0.84)
        held_slate(P["Forearm_L"], F, 1, (metal, screen))
        hh = F.hh   # visor over the eyes and a headset with an antenna
        c, R = L["c"], L["R"]
        e = (L["eye_l"] + L["eye_r"]) * 0.5
        visor = C.material("GlowVisor", (0.55, 0.5, 1.0), rough=0.2, emit=(0.55, 0.5, 1.0), emit_strength=2.0)
        V.tube(P["Head"], V.smooth([L["front_at"](0.4 * R.x, 0.58) + Vector((0.0, -0.035 * hh, 0)),
                                    L["front_at"](0.0, 0.6) + Vector((0, -0.11 * hh, 0)),
                                    L["front_at"](-0.4 * R.x, 0.58) + Vector((0.0, -0.035 * hh, 0))], 3),
               [0.03 * hh] * 7, visor, n=6, sx=0.25, up=(0, -1, 0))
        for s in (-1, 1):
            ep = c + Vector((s * R.x * 0.98, 0.02 * hh, -0.02 * hh))
            ell(P["Head"], ep, (0.05 * hh, 0.1 * hh, 0.12 * hh), metal, seg=8, rings=5)
        ep = c + Vector((R.x * 0.98, 0.02 * hh, 0.05 * hh))
        V.tube(P["Head"], [ep, ep + Vector((0.03 * hh, 0.05 * hh, 0.45 * hh))], [0.012 * hh, 0.006 * hh], metal, n=4)
        ell(P["Head"], ep + Vector((0.03 * hh, 0.05 * hh, 0.47 * hh)), 0.025 * hh, M["glow"], seg=6, rings=4)

    human_hero(F, M, HeadSpec(hair="pony", jaw=0.6, chin=0.85, nose=0.85, lips=1.1, brow=0.8, cheek=1.2), outfit)


def build_heroes():
    for id_, (fn, accent, yaw) in HEROES.items():
        C.reset()
        Q.k = HERO_K
        try:
            fn()
        finally:
            Q.k = 1.0
        finish("characters", id_)


# ================================================================== portraits (Cycles)
def portrait(id_):
    """512x512 bust: head and shoulders turned a little to the side, warm key, cool fill and a rim
    light in the character's accent colour, transparent background."""
    fn, accent, yaw = HEROES[id_]
    C.reset()
    Q.k = HERO_K
    try:
        fn()
    finally:
        Q.k = 1.0
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    head = bpy.data.objects.get("Head")
    for o in objs:
        o.rotation_euler.z += math.radians(yaw)
        o.location.rotate(__import__("mathutils").Euler((0, 0, math.radians(yaw))))
        if o.name == "Head":
            m = o.modifiers.new("sub", "SUBSURF")
            m.levels = 1
            m.render_levels = 1
    bpy.context.view_layer.update()
    hb = [head.matrix_world @ Vector(cn) for cn in head.bound_box]
    top = max(p.z for p in hb)
    bot = min(p.z for p in hb)
    hh = top - bot
    target = Vector((0, 0, bot + hh * 0.3))
    bpy.ops.object.camera_add(location=(0, -hh * 5.8, target.z + hh * 0.4))
    cam = C.active()
    cam.data.lens = 85
    cam.data.sensor_width = 36
    cam.rotation_mode = "QUATERNION"
    cam.rotation_quaternion = (target - cam.location).to_track_quat("-Z", "Y")
    cam.data.clip_start = 0.05
    bpy.context.scene.camera = cam
    k = (hh / 0.25) ** 2
    for loc, energy, col, size in [((hh * 4, -hh * 6, target.z + hh * 3), 70 * k, (1.0, 0.94, 0.86), 2.0),
                                   ((-hh * 6, -hh * 4, target.z + hh), 22 * k, (0.7, 0.8, 1.0), 3.0),
                                   ((hh * 2.0, hh * 5, target.z + hh * 2.5), 110 * k, accent, 1.5),
                                   ((-hh * 3, hh * 5, target.z + hh * 1.5), 70 * k, accent, 1.5)]:
        bpy.ops.object.light_add(type="AREA", location=loc)
        lt = C.active()
        lt.data.energy = energy
        lt.data.color = col
        lt.data.size = size * hh
        lt.rotation_mode = "QUATERNION"
        lt.rotation_quaternion = (target - lt.location).to_track_quat("-Z", "Y")
    w = bpy.data.worlds.new("W")
    bpy.context.scene.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.06, 0.07, 0.1, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.35
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 64
    sc.cycles.use_denoising = True
    sc.render.resolution_x = 512
    sc.render.resolution_y = 512
    sc.render.film_transparent = True
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.view_settings.view_transform = "AgX"
    PORTRAITS.mkdir(parents=True, exist_ok=True)
    sc.render.filepath = str(PORTRAITS / f"{id_}.png")
    bpy.ops.render.render(write_still=True)
    print("portrait", id_)


def build_portraits():
    only = [a for a in sys.argv[2:]] if len(sys.argv) > 2 and sys.argv[1] == "portraits" else []
    for id_ in HEROES:
        if not only or id_ in only:
            portrait(id_)


GROUPS = {
    "citizens": (build_citizens,),
    "heroes": (build_heroes,),
    "portraits": (build_portraits,),
}

if __name__ == "__main__":
    wanted = sys.argv[1:2] if sys.argv[1:2] == ["portraits"] else (sys.argv[1:] or list(GROUPS))
    one = {fn.__name__: (lambda n=fn.__name__: build_citizens(n)) for fn in CITIZENS}   # one type: citizen:<type>
    for g in wanted:
        if g not in GROUPS and not (g.startswith("citizen:") and g[8:] in one):
            sys.exit(f"unknown group {g!r}; choose from {', '.join(GROUPS)} or citizen:<{'|'.join(one)}>")
    for g in wanted:
        for fn in (GROUPS[g] if g in GROUPS else (one[g[8:]],)):
            fn()
    print("\nsummary")
    for group, name, tris, budget, objs in REPORT:
        print(f"  {group:9s} {name:26s} tris={tris:6d}{'' if budget is None else f' / {budget}'}  {objs}")
