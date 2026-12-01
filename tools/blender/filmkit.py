"""Film-look kit for the v4.2 city characters (spec v4.2 §7c: "도시 캐릭터들을 실사영화풍으로").

Works on top of the v4.2 citizen kit (charkit.py) and the outfit builders of gen_v4_characters.py.
gen_v42_film_characters.py swaps these functions in and builds every citizen three times:
    film  citizen_<t>_film.glb  one skinned mesh (Rig: bones named like the crowd's parts + extra
                                bones for breathing, eyes, lids, feet, coat, tail, ears, hair),
                                the body surfaces and the hair / fur / lash cards; <= 20k triangles
    mid   citizen_<t>.glb       the film parts (no cards) decimated to <= 5k triangles, same UVs:
                                drawn by the crowd's MultiMesh between the skinned set and 25 m
    far   citizen_<t>_lod.glb   a light build (fewer segments, no small details) <= 1.5k
and bakes one texture set per kind (game/assets/textures/citizens/<t>_albedo|normal|orm.png).

Pipeline per kind (deterministic, fixed seeds):
  1. build the parts with the 7.5-head anatomical figure, sculpted head, eyes, lids, hair cap
  2. UV atlas of all parts together (head and hands get more texels)
  3. high-res copy: Catmull-Clark subdivision + procedural displacement (face creases, lips,
     knuckles, the landmarks of clavicle / deltoid / elbow / knee / wrist / ankle under cloth)
  4. Cycles bakes: tangent normals high -> low, ambient occlusion, and a G-buffer (object
     position, normal, UV tangent, material id) of the game mesh
  5. numpy synthesis per texel from the G-buffer: skin (pores, mottling, redness of cheeks,
     nose, ears and lips, freckles and moles), cloth (weave, slubs, fading, worn seams and
     edges, hem dirt, stitching along the recorded seams), leather (grain, creases, scuffs),
     metal (brushing, scratches), rubber, hair and fur (strand flow), eyes (sclera veins, iris
     fibres, limbal ring, pupil) -> albedo (detail x material colour; tinted classes stay near
     white so the crowd palettes still colour them), ORM (baked AO, roughness, metallic) and
     the detail normals blended over the baked ones
Conventions as charkit.py: metres, +Z up, the figure faces -Y, left = +X.
"""
import math
import random

import bpy
import numpy as np
from mathutils import Matrix, Vector

import charkit as K
import common as C
import gen_v3_assets as V
from charkit import Q, ell, gauss, shell, smoothstep

TAU = math.tau
_ANIMAL_HEAD42 = K.animal_head42   # the originals (the driver patches charkit)
_FLUFF = K.fluff
_FUR_TAIL = K.fur_tail
TEX = C.ROOT / "game" / "assets" / "textures" / "citizens"


# ================================================================== state
class Film:
    """What is being built: mode film | mid | far, the kind, and records the bake needs."""
    mode = "film"
    kind = ""
    animal = False
    seams = []        # stitched polylines (absolute rest coordinates)
    hems = []         # (z, cx, cy, hw, hd) hem bands: topstitching round them
    land = {}         # landmarks: eye_l/r, nose, mouth, ear_l/r, chin, head_c, hands ...
    cards = {}        # part name -> MB with the cards of that part (film mode only)
    fur_flow = None   # callable(P (N, 3) game frame) -> fur directions (animal kinds, T10b: the head's coat)
    marks = None      # callable(P) -> (weight (N,), colour (N, 3) linear): the coat's markings (T10b)
    hires = {}        # part -> (verts, quads): a high-res source for the bake instead of a subdivided copy (T10b)
    eye_slit = 0.0    # a slit pupil (the fox), 0 round
    eyes = []         # (centre, forward, radius, iris colour) per eye
    tags = {}         # vertex tags by material name: "SkinLid" ...
    res = 1024

    @staticmethod
    def reset(kind, mode, animal=False):
        Film.mode, Film.kind, Film.animal = mode, kind, animal
        Film.seams, Film.hems, Film.land, Film.cards, Film.eyes = [], [], {}, {}, []
        Film.fur_flow, Film.marks, Film.hires, Film.eye_slit = None, None, {}, 0.0


def film():
    return Film.mode == "film"


def card_mb(part):
    if part not in Film.cards:
        Film.cards[part] = K.MB()
    return Film.cards[part]


# ================================================================== figure
HEADS = {"alien": 8.0, "raccoon": 6.9, "fox": 7.1, "rabbit": 7.0}


class FilmFig(K.Fig):
    """The v4 figure with anatomical head size: 7.5 heads for people (spec §7c), a little less
    for the animal-folk (bigger skulls), 8 for the tall visitors. The other landmarks already
    follow adult anatomy (acromion 0.81 H, elbow 0.63 H, wrist 0.49 H, hip 0.52 H, knee 0.29 H)."""

    def __init__(self, H=1.74, heads=6.7, **kw):
        import filmfaces as FF
        if Film.kind in FF.PK_KINDS:   # T10b: a real head from the portrait kit, the same size for everyone
            heads = H / FF.HEAD_HH
        else:
            heads = HEADS.get(Film.kind, 7.5)
        super().__init__(H=H, heads=heads, **kw)

    def torso(self, inflate=0.0, top=None, bottom=None):
        """T10c: narrower above the chest; the sections know the figure (filmcloth: the shoulders)."""
        import filmcloth as FC
        return FC.torso(self, inflate, top, bottom)


# ================================================================== human head
def _spline(pts):
    """Catmull-Rom through (x, y) pairs (x increasing); clamped outside."""
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]

    def f(x):
        if x <= xs[0]:
            return ys[0]
        if x >= xs[-1]:
            return ys[-1]
        i = max(0, min(len(xs) - 2, next(k for k in range(len(xs) - 1) if xs[k + 1] >= x)))
        t = (x - xs[i]) / (xs[i + 1] - xs[i])
        y0, y1, y2, y3 = ys[max(i - 1, 0)], ys[i], ys[i + 1], ys[min(i + 2, len(ys) - 1)]
        t2, t3 = t * t, t * t * t
        return 0.5 * (2 * y1 + (-y0 + y2) * t + (2 * y0 - 5 * y1 + 4 * y2 - y3) * t2 + (-y0 + 3 * y1 - 3 * y2 + y3) * t3)
    return f


# the face of an adult in head heights (hh): depth (y, negative = forward of the head centre) of the
# face plane along the midline from the chin (v = 0) to the crown (v = 1), and how fast it curves back
# sideways (y += k * x^2); the features (sockets, brow, nose, lips, chin) are added on top
_BASE_MID = _spline([(0.0, -0.25), (0.05, -0.33), (0.12, -0.322), (0.2, -0.355), (0.27, -0.362), (0.4, -0.37), (0.5, -0.378),
                     (0.575, -0.405), (0.66, -0.4), (0.78, -0.372), (0.88, -0.3), (0.96, -0.15), (1.0, -0.05)])
_CURVE = _spline([(0.0, 3.4), (0.06, 3.0), (0.2, 2.9), (0.35, 1.8), (0.5, 1.4), (0.62, 1.7), (0.8, 2.4), (0.95, 3.0)])


def face_depth(S):
    """y(x, v) of the face surface in hh (x lateral, v height fraction chin -> crown) for spec S, and
    the landmarks it implies. Anatomy: eye sockets under a brow ridge, a straight nasal dorsum to a
    rounded tip with alae, the subnasale, philtrum with its ridges, upper and lower lip with the
    stomion between, the commissures set back, the mentolabial sulcus and the chin boss; nasolabial
    folds and cheek fullness beside them."""
    eh = S.eye_h
    nz = S.nose
    lp = S.lips
    ch = S.chin
    br = S.brow
    v_n, v_t, v_s = eh + 0.035, 0.305, 0.272          # nasion, nose tip, subnasale
    tip = 0.1 * nz

    def nose(x, v):
        if v > v_n + 0.03 or v < v_s - 0.02:
            return 0.0
        if v >= v_t:
            t = (v_n - v) / (v_n - v_t)
            h = tip * (0.25 * t + 0.75 * t ** 1.35) if t > 0 else 0.0
            h += 0.012 * nz * gauss((v - v_t - 0.012) / 0.03, 1.0)
            w = 0.021 + 0.019 * smoothstep(0.0, 1.0, t)
        else:
            t = smoothstep(v_s - 0.006, v_t, v)
            h = tip * (0.2 + 0.8 * t) * t ** 0.6
            w = 0.04
        w *= nz ** 0.5
        ax = abs(x) / w
        if ax >= 1.6:
            return 0.0
        prof = math.cos(min(1.0, ax / 1.6) * math.pi / 2) ** 2
        return h * prof

    def depth(x, v):
        ax = abs(x)
        y = _BASE_MID(v) + _CURVE(v) * x * x
        # eye sockets and the brow ridge over them
        for s in (-1, 1):
            dx = (x - s * 0.135) / 0.085
            dv = (v - eh + 0.005) / 0.06
            y += 0.05 * math.exp(-(dx * dx + dv * dv))
        y -= 0.02 * br * gauss((v - (eh + 0.085)) / 0.032, 1.0) * gauss((ax - 0.08) / 0.17, 1.0)
        y -= 0.006 * gauss((v - (eh + 0.05)) / 0.03, 1.0) * gauss(ax / 0.04, 1.0)      # glabella
        # cheekbones forward, the hollow under them
        y -= 0.026 * S.cheek * gauss((v - 0.42) / 0.06, 1.0) * gauss((ax - 0.2) / 0.07, 1.0)
        y += 0.006 * gauss((v - 0.28) / 0.05, 1.0) * gauss((ax - 0.21) / 0.06, 1.0)
        # nose, alae
        y -= nose(x, v)
        for s in (-1, 1):
            y -= 0.02 * nz * math.exp(-((x - s * 0.048 * nz) / 0.026) ** 2 - ((v - 0.29) / 0.024) ** 2)
        # nasolabial folds: a crease from the alae to the mouth corners, fuller cheek outside it
        for s in (-1, 1):
            a = (s * 0.075, 0.29)
            b = (s * 0.115, 0.17)
            abx, abv = b[0] - a[0], b[1] - a[1]
            t = max(0.0, min(1.0, ((x - a[0]) * abx + (v - a[1]) * abv) / (abx * abx + abv * abv)))
            px, pv = x - (a[0] + abx * t), v - (a[1] + abv * t)
            d = math.hypot(px, pv)
            outside = 1.0 if px * s > 0 else 0.0
            y += 0.0015 * math.exp(-(d / 0.012) ** 2)
            y -= 0.003 * math.exp(-((d - 0.03) / 0.025) ** 2) * outside
        # mouth: philtrum, upper and lower lip, stomion, commissures; the dental arch under them
        mw = 0.105
        lipw = math.cos(min(1.0, ax / mw) * math.pi / 2) ** 1.1 if ax < mw else 0.0
        y -= 0.028 * gauss((v - 0.2) / 0.09, 1.0) * gauss(ax / 0.17, 1.0)
        y += 0.005 * gauss((v - 0.252) / 0.016, 1.0) * gauss(x / 0.012, 1.0)
        y -= 0.003 * gauss((v - 0.252) / 0.016, 1.0) * gauss((ax - 0.022) / 0.008, 1.0)
        y -= 0.016 * lp * math.exp(-((v - 0.221) / 0.016) ** 2) * lipw
        y -= 0.02 * lp * math.exp(-((v - 0.172) / 0.019) ** 2) * lipw
        y += 0.008 * gauss((v - 0.196) / 0.006, 1.0) * lipw
        y += 0.012 * gauss((v - 0.196) / 0.02, 1.0) * gauss((ax - 0.11) / 0.02, 1.0)
        # chin: the sulcus under the lip, the boss
        y += 0.011 * gauss((v - 0.125) / 0.022, 1.0) * gauss(ax / 0.12, 1.0)
        y -= 0.03 * ch * gauss((v - 0.055) / 0.045, 1.0) * gauss(ax / 0.11, 1.0)
        return y

    land = {"nose": (0.0, v_t), "mouth": (0.0, 0.196), "chin": (0.0, 0.055), "cheek_l": (0.15, 0.36), "cheek_r": (-0.15, 0.36),
            "forehead": (0.0, 0.75), "nostril_l": (0.023 * nz, 0.279), "nostril_r": (-0.023 * nz, 0.279),
            "corner_l": (0.108, 0.196), "corner_r": (-0.108, 0.196)}
    return depth, land


def film_shape(S, R, hh=None):
    """Skull (charkit.head42's shape: brow, jaw angle, occiput, temples) with the face of face_depth
    blended over its front: one continuous surface from the chin to the crown."""
    jl = getattr(S, "jawline", 1.0)
    jaw = max(S.jaw, 0.82)    # the v4 heads had a narrow cartoon jaw
    depth, _ = face_depth(S)
    H2 = 2 * R.z / 0.94 if hh is None else hh     # head height (chin to crown with hair) ~ skull / 0.94

    def skull(p):
        h = (p.z + R.z) / (2 * R.z)
        front = max(0.0, -p.y / R.y)
        ax = abs(p.x) / R.x
        k = jaw + (1 - jaw) * smoothstep(0.02, 0.5, h)
        x, y = p.x * k, p.y
        if p.y < 0:
            y *= 0.86 + 0.1 * smoothstep(0.62, 0.98, h)
        else:
            y *= 1.0 + 0.13 * gauss(h - 0.64, 0.18)
            y *= 1.0 - 0.42 * (1.0 - smoothstep(0.08, 0.52, h))
        cb = gauss(h - 0.45, 0.075) * gauss(ax - 0.75, 0.2)
        x *= 1.0 + 0.06 * cb * S.cheek
        x *= 1.0 - 0.05 * gauss(h - 0.66, 0.08) * (1 - front)
        jw = gauss(h - 0.17, 0.07) * smoothstep(0.5, 0.85, ax) * (1 - front * 0.6)
        x *= 1.0 + 0.06 * jw * jl
        z = p.z
        if h < 0.12 and p.y > -0.2 * R.y:
            z += (0.12 - h) * 0.5 * R.z * (1 - front)
        return Vector((x, y, z))

    def shape(p):
        q = skull(p)
        h = (p.z + R.z) / (2 * R.z)
        xh = q.x / H2
        w = (1.0 - smoothstep(0.22, 0.33, abs(xh))) * (1.0 - smoothstep(0.86, 0.97, h)) * smoothstep(-0.05, 0.25, -p.y / R.y)
        if w <= 0.0:
            return q
        yf = depth(xh, h) * H2
        return Vector((q.x, q.y + (yf - q.y) * w, q.z))
    shape.depth = depth
    shape.H2 = H2
    return shape


def _face_rows(lod):
    if lod:
        return [0.0, 0.03, 0.07, 0.11, 0.15, 0.19, 0.23, 0.27, 0.31, 0.36, 0.42, 0.48, 0.54, 0.6, 0.67, 0.75, 0.83, 0.9, 0.96, 1.0]
    rows = [0.0, 0.012, 0.028]
    v = 0.044
    while v < 0.7:
        rows.append(round(v, 4))
        v += 0.0115 if 0.13 < v < 0.34 else 0.0165
    rows += [0.73, 0.77, 0.81, 0.85, 0.89, 0.93, 0.965, 1.0]
    return rows


def _face_cols(lod):
    """Azimuths (rad), dense over the face (front = -pi/2)."""
    front, back = (12, 10) if lod else (34, 16)
    span = math.radians(70)
    cols = []
    for i in range(front):   # denser toward the middle of the face
        u = -1.0 + 2.0 * i / front
        cols.append(-math.pi / 2 + span * math.copysign(abs(u) ** 1.35, u))
    rest = TAU - 2 * span
    cols += [-math.pi / 2 + span + rest * i / back for i in range(back)]
    return cols


def film_head(mb, F, S, M):
    """A human head as one continuous surface (spec §7c): the skull with the face of face_depth over
    its front (cheekbones, brow ridge and eye sockets, a nose with alae, philtrum, lips with the
    stomion, commissures, chin; the jaw angle from the skull), on a grid that is dense over the
    face; the lips are SkinLip faces of it. Eyeballs whose iris, pupil and limbal ring are painted
    by the bake (far build: small iris and pupil shapes) with a cornea bulge, an upper lid (SkinLid,
    the bone that blinks) and a lower lid shaped round the eyeball to an almond opening, lash and
    brow cards, ears, the hair cap and cards. Returns landmarks like charkit.head42."""
    hh = F.hh
    skull_h = F.skull_top - F.chin
    R = Vector((0.335 * hh * S.width, 0.43 * hh * S.depth, skull_h / 2))
    c = Vector((0, 0.006 * F.H, F.chin + R.z))
    shape = film_shape(S, R, hh)
    depth, fland = face_depth(S)
    rows, cols = _face_rows(Q.lod), _face_cols(Q.lod)
    lip = M.get("lip", M["skin"])

    def at(a, v):
        ph = math.acos(max(-1.0, min(1.0, 1 - 2 * v)))
        p = Vector((math.cos(a) * math.sin(ph) * R.x, math.sin(a) * math.sin(ph) * R.y, -math.cos(ph) * R.z))
        return c + shape(p)
    verts, faces, fm = [], [], []
    idx = {}
    for i, v in enumerate(rows):
        if i == 0 or i == len(rows) - 1:
            idx[(i, 0)] = len(verts)
            verts.append(at(-math.pi / 2, v))
            continue
        for j, a in enumerate(cols):
            idx[(i, j)] = len(verts)
            verts.append(at(a, v))
    n = len(cols)

    def is_lip(i, j):
        pts = [verts[idx[(i, j % n)]], verts[idx[(i + 1, (j + 1) % n)]]]
        x = (pts[0].x + pts[1].x) * 0.5 / hh
        y = (pts[0].y + pts[1].y) * 0.5 - c.y
        v = ((pts[0].z + pts[1].z) * 0.5 - (c.z - R.z)) / (2 * R.z)
        if y > 0:
            return False
        up = 0.232 - 0.03 * (abs(x) / 0.105) ** 2 - 0.006 * math.exp(-(x / 0.02) ** 2)
        lo = 0.156 + 0.035 * (abs(x) / 0.105) ** 2
        return abs(x) < 0.09 and lo < v < up
    for i in range(len(rows) - 1):
        for j in range(n):
            if i == 0:
                faces.append((idx[(0, 0)], idx[(1, (j + 1) % n)], idx[(1, j)]))
                fm.append(M["skin"])
            elif i == len(rows) - 2:
                faces.append((idx[(i, j)], idx[(i, (j + 1) % n)], idx[(i + 1, 0)]))
                fm.append(M["skin"])
            else:
                faces.append((idx[(i, j)], idx[(i, (j + 1) % n)], idx[(i + 1, (j + 1) % n)], idx[(i + 1, j)]))
                fm.append(lip if is_lip(i, j) else M["skin"])   # the core of the lips; the bake paints their outline
    Film.land["face_rng"] = (len(mb.v), len(verts))
    mb.add(verts, faces, fm)

    def surf(az_deg, h, push=0.0):
        q = at(math.radians(az_deg), h)
        return q + (q - c).normalized() * push

    def front_at(x, h):
        best, bd = None, 1e9
        for i in range(90):
            q = surf(-90 + math.copysign(i, x if x != 0 else 1), h)
            if abs(q.x - x) < bd:
                best, bd = q, abs(q.x - x)
        return best

    def face_pt(xh, v, push=0.0):
        return Vector((xh * hh, c.y + depth(xh, v) * hh - push, c.z - R.z + 2 * R.z * v))
    L = {"front_at": front_at}
    er = 0.056 * hh
    lash = M.get("dark")
    lid_m = M.get("lid", M["skin"])
    for s, nm in ((1, "l"), (-1, "r")):
        ex = s * 0.135
        # the cornea a little behind the face plane (without the socket); the eyeball behind it
        base = _BASE_MID(S.eye_h) + _CURVE(S.eye_h) * ex * ex
        fwd = Vector((s * 0.05, -1.0, 0.0)).normalized()
        apex = Vector((ex * hh, c.y + (base + 0.013) * hh, c.z - R.z + 2 * R.z * S.eye_h))
        ctr = apex - fwd * er
        start = len(mb.v)
        ell(mb, ctr, (er, er, er), M["white"], seg=16 if not Q.lod else 9, rings=12 if not Q.lod else 6)
        for k in range(start, len(mb.v)):   # cornea bulge
            d = (mb.v[k] - ctr).normalized()
            t = d.dot(fwd)
            if t > 0.84:
                mb.v[k] = mb.v[k] + d * er * 0.08 * smoothstep(0.84, 0.98, t)
        if Q.lod:
            ell(mb, ctr + fwd * er * 0.9, (er * 0.48, er * 0.16, er * 0.48), M["iris"], seg=8, rings=3)
            ell(mb, ctr + fwd * er * 1.0, (er * 0.2, er * 0.07, er * 0.2), M["pupil"], seg=6, rings=3)
        Film.eyes.append((ctr.copy(), fwd, er, tuple(M["iris"].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value)[:3]))
        side = Vector((s, 0, 0))
        up = Vector((0, 0, 1))

        def on_eye(al, el, r):
            al, el = math.radians(al), math.radians(el)
            return ctr + (fwd * math.cos(el) * math.cos(al) + side * math.cos(el) * math.sin(al) + up * math.sin(el)) * r

        def margin(al, upper):
            t = max(-1.0, min(1.0, (al - (3.0 if upper else -4.0)) / (70.0 if al > 0 else 62.0)))
            peak = 21.0 * S.lid if upper else -13.0
            return peak * math.cos(t * math.pi / 2) ** 0.7 + (-2.0 if upper else 1.0) * abs(t)
        # lids: a skin band from the margin over the eyeball into the socket (upper blinks)
        na, ne = (14, 5) if not Q.lod else (8, 3)
        for upper in (True, False):
            lv, lf = [], []
            for a_i in range(na + 1):
                al = -74 + 150 * a_i / na
                m0 = margin(al, upper)
                end = 78.0 if upper else -70.0
                for e_i in range(ne + 1):
                    t = e_i / ne
                    el = m0 + (end - m0) * t
                    r = er * (1.045 + 0.04 * t + (0.012 if e_i == 0 else 0.0))
                    lv.append(on_eye(al, el, r))
            for a_i in range(na):
                for e_i in range(ne):
                    q0 = a_i * (ne + 1) + e_i
                    q1 = q0 + ne + 1
                    quad = (q0, q1, q1 + 1, q0 + 1)
                    lf.append(quad if (upper == (s > 0)) else tuple(reversed(quad)))
            mb.add(lv, lf, lid_m if upper else M["skin"])
        lid_pts = [on_eye(al, margin(al, True), er * 1.06) for al in (-56, -28, 2, 32, 64)]
        if not Q.lod:
            V.tube(mb, lid_pts, [er * 0.04, er * 0.07, er * 0.08, er * 0.06, er * 0.03], lid_m if film() else lash, n=4, cap0=False, cap1=False)
        if film():
            lash_card(lid_pts, fwd, s, er, M)
        bp = [face_pt(s * xx, S.eye_h + 0.095 - 0.12 * (xx - 0.13) ** 2, 0.001) for xx in (0.05, 0.13, 0.215)]
        bw = S.brow * (0.7 if film() else 1.0)
        V.tube(mb, V.smooth(bp, 2), [0.22 * er * bw, 0.3 * er * bw, 0.28 * er * bw, 0.2 * er * bw, 0.07 * er * bw], M["brow"], n=5, sx=0.36,
               up=(0, -1, 0))
        if film():
            brow_cards(bp, s, er, S, M)
        L["eye_" + nm] = ctr
    for k, (xx, vv) in fland.items():
        L[k] = face_pt(xx, vv)
    if S.ears:
        for s in (-1, 1):
            ec = surf(-90 + s * 90 - s * 4, 0.44, 0.0) + Vector((s * 0.004 * hh, 0.03 * hh, 0))
            out = Vector((s, 0.18, 0)).normalized()
            kk = 0.78
            ell(mb, ec + out * 0.008 * hh, (0.024 * hh * kk, 0.062 * hh * kk, 0.1 * hh * kk), M.get("lip", M["dark"]), seg=8, rings=5,
                rot=(0.22, 0, -s * 0.18))
            rim = []
            for k in range(9):
                a = -0.5 * math.pi + k / 8 * 1.45 * math.pi
                rim.append(ec + out * 0.026 * hh + Vector((0, math.cos(a) * 0.066 * hh * kk + 0.01 * hh, (math.sin(a) * 0.115 + 0.01) * hh * kk)))
            V.tube(mb, rim, V.interp([0.014 * hh, 0.022 * hh, 0.022 * hh, 0.017 * hh, 0.005 * hh], len(rim)), M["skin"], n=5)
            ell(mb, ec + out * 0.016 * hh + Vector((0, 0.012 * hh, -0.105 * hh * kk)), (0.019 * hh, 0.026 * hh, 0.033 * hh), M["skin"], seg=7, rings=5)
            L["ear_" + ("l" if s > 0 else "r")] = ec
    L.update({"c": c, "R": R, "surf": surf, "shape": shape})
    Film.land.update({k: v.copy() for k, v in L.items() if isinstance(v, Vector)})
    Film.land["head_R"] = R.copy()
    Film.land["face"] = (c.copy(), R.copy(), hh, shape)
    film_hair(mb, F, S, M, c, R, shape)
    if S.beard:
        K.beard(mb, F, S, M, surf)
        if film():
            beard_cards(F, S, M, surf)
    return L


# ================================================================== cards
def card(mb, pts, widths, nrm, uv, mat, lift=0.0):
    """A strand card: a ribbon through pts (root -> tip) lying across the surface normal nrm
    (one vector or one per point), widths per point; uv = (u0, u1, v0, v1) in the strand atlas
    (v runs root -> tip). The card normals are the surface normals (lit like the scalp)."""
    pts = [Vector(p) for p in pts]
    m = len(pts)
    ns = [Vector(n).normalized() for n in nrm] if isinstance(nrm, (list, tuple)) and len(nrm) == m and not isinstance(nrm[0], float) else [Vector(nrm).normalized()] * m
    verts, faces = [], []
    for i in range(m):
        t = (pts[min(i + 1, m - 1)] - pts[max(i - 1, 0)]).normalized()
        side = t.cross(ns[i]).normalized()
        p = pts[i] + ns[i] * lift
        w = widths[i] * 0.5
        verts += [p - side * w, p + side * w]
    for i in range(m - 1):
        a = 2 * i
        faces.append((a, a + 1, a + 3, a + 2))
    base = len(mb.v)
    mb.add(verts, faces, mat)
    if not hasattr(mb, "uv"):
        mb.uv, mb.nrm = {}, {}
    u0, u1, v0, v1 = uv
    for i in range(m):
        v = v0 + (v1 - v0) * i / (m - 1)
        mb.uv[base + 2 * i] = (u0, v)
        mb.uv[base + 2 * i + 1] = (u1, v)
        mb.nrm[base + 2 * i] = ns[i]
        mb.nrm[base + 2 * i + 1] = ns[i]


# strand atlas (strands.png, shared by every kind): hair u 0-0.5, fur 0.5-0.75, lashes 0.75-1 v 0-0.5,
# brows 0.75-1 v 0.5-1. Each region has columns of different clumps.
def hair_uv(rnd):
    c = rnd.randrange(4)
    return (c * 0.125 + 0.004, c * 0.125 + 0.121, 0.02, 0.98)


def fur_uv(rnd):
    c = rnd.randrange(2)
    r = rnd.randrange(2)
    return (0.5 + c * 0.125 + 0.004, 0.5 + c * 0.125 + 0.121, r * 0.5 + 0.02, r * 0.5 + 0.48)


LASH_UV = (0.752, 0.998, 0.02, 0.48)
BROW_UV = (0.752, 0.998, 0.52, 0.98)


def card_mats(M):
    if "hair_card" not in M:
        M["hair_card"] = C.material("HairCard", (0.5, 0.5, 0.5), rough=0.45)
        M["fur_card"] = C.material("FurCard", (0.5, 0.5, 0.5), rough=0.8)
        M["lash_card"] = C.material("LashCard", (0.04, 0.03, 0.03), rough=0.6)
        M["brow_card"] = C.material("BrowCard", (0.5, 0.5, 0.5), rough=0.6)
    return M


def lash_card(lid_pts, fwd, s, er, M):
    card_mats(M)
    up = Vector((0, -0.35, 1.0)).normalized()
    pts = [p + fwd * er * 0.02 for p in lid_pts]
    # the card stands out of the lid edge, curling up: its plane holds the lid line and fwd+up
    nrm = [(p - lid_pts[2]).cross(fwd + up).normalized() if (p - lid_pts[2]).length > 1e-6 else Vector((0, 0, 1)) for p in pts]
    nrm = [n if n.z >= 0 else -n for n in nrm]
    nrm[2] = (nrm[1] + nrm[3]).normalized()
    mb = card_mb("Head")
    seg = [lid_pts[i] for i in range(5)]
    # build as a strip across the lid: root along the lid, tips out and up
    verts, faces = [], []
    base = len(mb.v)
    for i, p in enumerate(seg):
        k = 1.0 - 0.45 * abs(i - 2) / 2
        verts += [p, p + (fwd * 0.55 + up * 0.8).normalized() * er * 0.3 * k]
    for i in range(4):
        a = 2 * i
        faces.append((a, a + 2, a + 3, a + 1) if s > 0 else (a, a + 1, a + 3, a + 2))
    mb.add(verts, faces, M["lash_card"])
    if not hasattr(mb, "uv"):
        mb.uv, mb.nrm = {}, {}
    u0, u1, v0, v1 = LASH_UV
    for i in range(5):
        u = u0 + (u1 - u0) * i / 4
        mb.uv[base + 2 * i] = (u, v0)
        mb.uv[base + 2 * i + 1] = (u, v1)
        mb.nrm[base + 2 * i] = (fwd * 0.3 + up).normalized()
        mb.nrm[base + 2 * i + 1] = (fwd * 0.3 + up).normalized()


def brow_cards(bp, s, er, S, M):
    card_mats(M)
    mb = card_mb("Head")
    pts = V.smooth([Vector(p) for p in bp], 3)
    n = (pts[len(pts) // 2] - Film.land.get("c", Vector((0, 0, pts[0].z)))).normalized() if "c" in Film.land else Vector((0, -1, 0.3)).normalized()
    nrm = Vector((0, -1, 0.35)).normalized()
    for k, (off, w) in enumerate(((0.0, 0.5), (0.12, 0.38), (-0.1, 0.34))):
        q = [p + Vector((0, -0.0015 - 0.0008 * k, er * off)) for p in pts]
        card(mb, q, V.interp([w * er, w * er * 1.15, w * er, w * er * 0.4], len(q)), nrm, BROW_UV, M["brow_card"])


def beard_cards(F, S, M, surf):
    card_mats(M)
    mb = card_mb("Head")
    rnd = random.Random(17)
    hh = F.hh
    for i in range(90):   # a full beard of strands over the stubble shell, a moustache over the lip
        az = -90 + rnd.uniform(-80, 80)
        front = abs(az + 90) < 30
        h0 = rnd.uniform(0.04, 0.24) if abs(az + 90) < 55 else rnd.uniform(0.14, 0.38)
        if front and 0.15 < h0 < 0.23:   # keep the mouth open
            h0 = 0.25 if rnd.random() < 0.5 else 0.12
        p0 = surf(az, h0, 0.006 * hh)
        p1 = surf(az + rnd.uniform(-5, 5), max(-0.02, h0 - rnd.uniform(0.07, 0.13)), 0.026 * hh)
        nrm = (p0 - Film.land["c"]).normalized()
        card(mb, [p0, p0.lerp(p1, 0.5) + nrm * 0.008 * hh, p1], [0.05 * hh, 0.05 * hh, 0.025 * hh], nrm, hair_uv(rnd), M["hair_card"])


HAIR_STYLES = ("crop", "swept", "bun", "pony", "buzz")


def film_hair(mb, F, S, M, c, R, shape):
    """T10c: the short styles (crop, swept, bun, pony, buzz) as a thin cap lying flush on the scalp at a
    broken hairline (a widow's peak, the temples, an uneven edge) with clumps of alpha cards over it,
    short ones rooted above the edge and reaching over it (the line the eye reads); the head wrap as
    bands of cloth wound round at crossing tilts with a knot. Other styles: as T10b."""
    style = S.hair
    if style in (None, "none"):
        return
    if style == "wrap":
        return film_wrap(mb, F, S, M, c, R, shape)
    if style not in HAIR_STYLES:
        return _film_hair_t10b(mb, F, S, M, c, R, shape)
    import random as _r
    rnd = _r.Random(31)
    hm = M[S.hair_mat] if S.hair_mat in M else M["hair"]
    hh = F.hh
    thick = {"buzz": 0.012, "crop": 0.03, "bun": 0.026, "pony": 0.026, "swept": 0.04}[style] * hh
    front_h = {"swept": 0.8, "buzz": 0.84}.get(style, 0.8)
    seg = 60 if film() else Q.n(40, 24)
    jag = [rnd.uniform(-1.0, 1.0) for _ in range(seg + 1)]

    def edge_h(a):
        f = max(0.0, -math.sin(a))
        b = max(0.0, math.sin(a))
        h = 0.62 * (1 - f - b) + front_h * f + (0.3 if style != "buzz" else 0.4) * b
        da = abs((a + math.pi * 1.5) % TAU - math.pi)   # angle from the front's middle
        h += 0.028 * gauss(da - 0.62, 0.2) * f          # the hair recedes a little above the temples
        h -= 0.012 * gauss(da, 0.14) * f                # a soft widow's peak
        u = (a % TAU) / TAU * seg
        i = int(u)
        t = u - i
        h += 0.014 * (jag[i] * (1 - t) + jag[(i + 1) % seg] * t) + 0.006 * math.sin(a * 17.0 + 1.3)
        return h

    def edge(a):
        return math.acos(max(-1.0, min(1.0, 1 - 2 * edge_h(a))))

    def scalp(az, h, lift):
        v = math.acos(max(-1.0, min(1.0, 1 - 2 * h)))
        p = Vector((math.cos(az) * math.sin(v) * R.x, math.sin(az) * math.sin(v) * R.y, -math.cos(v) * R.z))
        q = shape(p)
        return c + q + q.normalized() * lift

    def hshape(p):
        q = shape(p)
        h = (p.z + R.z) / (2 * R.z)
        az = math.atan2(p.y / R.y, p.x / R.x)
        t = smoothstep(edge_h(az), edge_h(az) + 0.09, h)   # flush with the scalp at the edge
        lift = thick * 0.5 * (0.35 + 0.65 * smoothstep(0.55, 0.9, h)) * t + 0.0004
        return q + q.normalized() * lift

    shell(mb, c, R, hm, seg, 5 if film() else 3, shape=hshape, bottom_fn=edge, a0=0.0, cap0=False)
    if style == "bun":
        bc = c + Vector((0, R.y * 0.78, R.z * 0.6))
        ell(mb, bc, (0.15 * hh, 0.14 * hh, 0.14 * hh), hm, seg=10, rings=7)
    if style == "pony":
        p0 = c + Vector((0, R.y * 0.92, R.z * 0.35))
        V.tube(mb, V.smooth([p0, p0 + Vector((0, 0.1 * hh, -0.22 * hh)), p0 + Vector((0, 0.07 * hh, -0.62 * hh)),
                             p0 + Vector((0, 0.02 * hh, -0.85 * hh))], 2),
               [0.06 * hh, 0.085 * hh, 0.09 * hh, 0.08 * hh, 0.06 * hh, 0.04 * hh, 0.0], hm, n=Q.n(7, 5))
        Film.land["pony"] = p0
    if not film():
        return
    card_mats(M)
    cm = card_mb("Head")
    k = getattr(Film, "hair_k", 1.0)
    L = {"buzz": 0.012, "crop": 0.05, "swept": 0.075, "bun": 0.07, "pony": 0.07}[style]
    part = -0.35 if style in ("swept", "crop") else 0.0
    # clumps over the cap: from the crown outward and down, the front swept from the part
    for i in range(int({"buzz": 120, "crop": 140}.get(style, 130) * k)):
        az = rnd.uniform(-math.pi, math.pi)
        eh = edge_h(az)
        h0 = eh + 0.05 + (0.99 - eh - 0.05) * math.sqrt(rnd.random())
        f = max(0.0, -math.sin(az))
        Lh = L / (2 * R.z) * rnd.uniform(0.7, 1.25) * 2.0
        h1 = max(eh + 0.012, h0 - Lh)
        pts, nrm = [], []
        for t in (0.0, 0.5, 1.0):
            a = az + (part * 0.25 * (1 - t) if f > 0.3 else 0.0) + (0.2 * t if style == "swept" and f > 0.3 else 0.0)
            h = h0 + (h1 - h0) * t
            lift = thick * (0.55 - 0.3 * t) * (0.9 if style != "buzz" else 0.5) + 0.0015
            pts.append(scalp(a, h, lift))
            nrm.append((pts[-1] - c).normalized())
        w = (0.4 if style == "buzz" else 1.0) * 0.045 * hh * rnd.uniform(0.75, 1.25)
        card(cm, pts, [w * 0.8, w, w * 0.45], nrm, hair_uv(rnd), M["hair_card"])
    # the hairline: short clumps rooted above the cap's edge whose tips reach over it onto the skin
    nl = int((100 if style == "buzz" else 84) * k)
    for i in range(nl):
        az = -math.pi + (i + rnd.uniform(0.0, 1.0)) / nl * TAU
        eh = edge_h(az)
        h0 = eh + rnd.uniform(0.02, 0.05)
        h1 = eh - rnd.uniform(0.012, 0.035) * (0.8 if style == "buzz" else 1.0)
        pts = [scalp(az, h0, thick * 0.3 + 0.001), scalp(az + rnd.uniform(-0.03, 0.03), (h0 + h1) * 0.5, thick * 0.12 + 0.0009),
               scalp(az + rnd.uniform(-0.05, 0.05), h1, 0.0007)]
        nrm = [(q - c).normalized() for q in pts]
        w = (0.6 if style == "buzz" else 1.0) * 0.032 * hh * rnd.uniform(0.7, 1.2)
        card(cm, pts, [w, w * 0.8, w * 0.3], nrm, hair_uv(rnd), M["hair_card"])
    if style == "pony" and "pony" in Film.land:
        p0 = Film.land["pony"]
        for j in range(10):
            a = j / 10 * TAU
            d = Vector((math.cos(a), 0.3, math.sin(a) * 0.4)).normalized()
            pts = [p0 + d * 0.05 * hh, p0 + Vector((0, 0.1 * hh, -0.22 * hh)) + d * 0.07 * hh,
                   p0 + Vector((0, 0.07 * hh, -0.62 * hh)) + d * 0.06 * hh, p0 + Vector((0, 0.02 * hh, -0.9 * hh)) + d * 0.02 * hh]
            card(cm, pts, [0.07 * hh, 0.1 * hh, 0.08 * hh, 0.03 * hh], [d] * 4, hair_uv(rnd), M["hair_card"])


def _ribbon(mb, pts, nrms, w, th, mat, closed=True):
    """A flat band of cloth through pts lying on the surface (normals nrms): width w, thickness th."""
    m = len(pts)
    rings = []
    for i in range(m):
        t = (pts[(i + 1) % m] - pts[(i - 1) % m]) if closed else (pts[min(i + 1, m - 1)] - pts[max(i - 1, 0)])
        n = nrms[i]
        side = t.cross(n).normalized()
        p = pts[i]
        # a flat ellipse across the band (smooth normals: broad faces lit evenly, rounded edges)
        rings.append([p + side * (math.cos(a) * w * 0.5) + n * (math.sin(a) * th * 0.5) for a in (k / 8 * TAU for k in range(8))])
    if closed:
        rings.append(rings[0])
    return V.rings_mesh(mb, rings, mat, cap0=not closed, cap1=not closed)


def film_wrap(mb, F, S, M, c, R, shape):
    """A head wrap: a cloth cap under bands wound round the head at alternating tilts (they cross over
    the forehead and the back), each lying on the ones under it, and a knot at the back with its ends."""
    import random as _r
    rnd = _r.Random(17)
    hm = M["wrap"]
    col = hm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value[:3]
    band = C.material("ClothBWrap", col, rough=0.85)
    knot = C.material("ClothBWrapKnot", col, rough=0.85)
    hh = F.hh
    thick = 0.06 * hh

    def scalp(az, h, lift):
        v = math.acos(max(-1.0, min(1.0, 1 - 2 * h)))
        p = Vector((math.cos(az) * math.sin(v) * R.x, math.sin(az) * math.sin(v) * R.y, -math.cos(v) * R.z))
        q = shape(p)
        return c + q + q.normalized() * lift

    def edge_h(a):   # the wrap comes down to the brows in front, over the tops of the ears, low at the nape
        f = max(0.0, -math.sin(a))
        b = max(0.0, math.sin(a))
        return 0.58 * (1 - f - b) + 0.66 * f + 0.4 * b

    def edge(a):
        return math.acos(max(-1.0, min(1.0, 1 - 2 * edge_h(a))))

    def hshape(p):
        q = shape(p)
        return q + q.normalized() * (thick * 0.45 + 0.0015)
    shell(mb, c, R, hm, Q.n(18, 10), Q.n(5, 3), shape=hshape, bottom_fn=edge, a0=0.0, cap0=False)
    nb = 3 if Q.lod else 4
    m = Q.n(26, 12)
    th = 0.012 * hh
    for k in range(nb):   # each band lies on the cap and the bands under it (a layer of cloth thicker)
        h0 = 0.68 + 0.06 * k
        amp = 0.1 - 0.006 * k
        ph = (k % 2) * math.pi + 0.35 * k
        lift = thick * 0.45 + 0.0015 + th * (0.75 + 1.15 * k)   # clear of the cap and the band under it (crossing bands cut into each other: streaks in the bake)
        pts, nrms = [], []
        for i in range(m):
            az = -math.pi / 2 + i / m * TAU
            h = min(0.95, max(edge_h(az) + 0.035, h0 + amp * math.sin(az - ph) + 0.01 * math.sin(az * 5 + k)))   # on the cap
            pts.append(scalp(az, h, lift))
            nrms.append((pts[-1] - c).normalized())
        _ribbon(mb, pts, nrms, 0.16 * hh * (1.0 - 0.05 * k), th, band)
    kc = scalp(math.pi / 2 + 0.25, 0.66, thick * 1.25)
    out = (kc - c).normalized()
    ell(mb, kc, (0.09 * hh, 0.07 * hh, 0.085 * hh), knot, seg=8, rings=5)
    ell(mb, kc + out * 0.03 * hh + Vector((0.03 * hh, 0, 0.02 * hh)), (0.06 * hh, 0.05 * hh, 0.055 * hh), knot, seg=7, rings=4)
    for s in (-1, 1):   # the ends hanging from the knot
        pts = [kc + Vector((s * 0.03 * hh, 0.02 * hh, -0.03 * hh)), kc + Vector((s * 0.07 * hh, 0.07 * hh, -0.2 * hh)),
               kc + Vector((s * 0.09 * hh, 0.08 * hh, -0.3 * hh)), kc + Vector((s * 0.1 * hh, 0.07 * hh, -0.38 * hh + s * 0.04 * hh))]
        pts = V.smooth(pts, 2)
        nrms = [Vector((s * 0.4, 1.0, 0.0)).normalized()] * len(pts)
        _ribbon(mb, pts, nrms, 0.11 * hh, 0.012 * hh, knot, closed=False)


def _film_hair_t10b(mb, F, S, M, c, R, shape):
    """The hair cap of charkit.hair42 (crop, swept, bun, pony, curly, buzz, wrap); film mode lays
    hair cards over it from the crown and the part line down to the hairline instead of the
    sculpted locks; mid / far keep the cap and the bun or ponytail."""
    style = S.hair
    if style in (None, "none"):
        return
    lod = Q.lod
    Q.lod = True   # charkit.hair42 without the locks (they become cards)
    try:
        K.hair42(mb, F, S, M, c, R, shape)
    finally:
        Q.lod = lod
    hh = F.hh
    if style == "pony":   # hair42 built the tail; its root drives the Hair bone
        Film.land["pony"] = c + Vector((0, R.y * 0.92, R.z * 0.35))
    if not film() or style in ("buzz", "wrap"):
        return
    card_mats(M)
    cm = card_mb("Head")
    rnd = random.Random(31)
    thick = {"crop": 0.03, "bun": 0.026, "pony": 0.026, "curly": 0.06, "swept": 0.04}.get(style, 0.03) * hh
    front_h = {"swept": 0.8, "curly": 0.78}.get(style, 0.8)

    def scalp(az, h, lift):
        v = math.acos(max(-1.0, min(1.0, 1 - 2 * h)))
        p = Vector((math.cos(az) * math.sin(v) * R.x, math.sin(az) * math.sin(v) * R.y, -math.cos(v) * R.z))
        q = shape(p)
        return c + q + q.normalized() * lift
    n_cards = int({"crop": 70, "swept": 70, "bun": 56, "pony": 56, "curly": 80}.get(style, 60) * getattr(Film, "hair_k", 1.0))
    part = -0.35 if style in ("swept", "crop") else 0.0
    for i in range(n_cards):
        layer = i % 2
        az = -math.pi / 2 + (i // 2 + rnd.uniform(-0.45, 0.45)) / (n_cards // 2) * TAU
        f = max(0.0, -math.sin(az))
        b = max(0.0, math.sin(az))
        h_end = 0.62 * (1 - f - b) + front_h * f + 0.34 * b + rnd.uniform(-0.03, 0.02)
        h0 = 0.99 if layer == 0 else rnd.uniform(0.86, 0.94)
        pts, nrm = [], []
        for k in range(5):
            t = k / 4
            h = h0 + (h_end - h0) * t
            a = az + (part if f > 0.3 else 0.0) * 0.2 * (1 - t) + (0.25 if style == "swept" and f > 0.3 else 0.0) * t + rnd.uniform(-0.04, 0.04)
            lift = thick * (0.75 + 0.35 * layer) * (1.0 - 0.45 * t) + 0.002
            pts.append(scalp(a, h, lift))
            nrm.append((pts[-1] - c).normalized())
        w = thick * rnd.uniform(1.6, 2.3)
        card(cm, pts, [w * 0.7, w, w, w * 0.85, w * 0.5], nrm, hair_uv(rnd), M["hair_card"])
    if style == "pony" and "pony" in Film.land:
        p0 = Film.land["pony"]
        for j in range(10):
            a = j / 10 * TAU
            d = Vector((math.cos(a), 0.3, math.sin(a) * 0.4)).normalized()
            pts = [p0 + d * 0.05 * hh, p0 + Vector((0, 0.1 * hh, -0.22 * hh)) + d * 0.07 * hh,
                   p0 + Vector((0, 0.07 * hh, -0.62 * hh)) + d * 0.06 * hh, p0 + Vector((0, 0.02 * hh, -0.9 * hh)) + d * 0.02 * hh]
            card(cm, pts, [0.07 * hh, 0.1 * hh, 0.08 * hh, 0.03 * hh], [d] * 4, hair_uv(rnd), M["hair_card"])


# ================================================================== fur
def fur_card_mat(M, src):
    """The card material for fur growing on material `src`: the tinted fur, or a fixed colour (pale
    ruffs, dark rings and masks keep theirs)."""
    card_mats(M)
    if src is None or src is M["skin"] or src.name.split(".")[0] in ("Skin", "SkinEar"):
        return M["fur_card"]
    key = "furfix_" + src.name
    if key not in M:
        col = src.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value[:3]
        M[key] = C.material("FurCardFix" + src.name.split(".")[0], col, rough=0.8)
    return M[key]


def fur_cards(part, pts_normals, count, length, width, flow, M, seed=0, lift=0.003, uv_fn=None, mat=None, rise=0.35):
    """Fur cards on a surface: pts_normals = [(point, normal)] candidates; each card starts at a
    point and runs `length` along the flow direction projected on the surface. mat: the surface's
    material (or a callable of the point) the fur takes its colour from."""
    if not film() or not pts_normals:
        return
    card_mats(M)
    mb = card_mb(part)
    rnd = random.Random(seed)
    picks = [pts_normals[rnd.randrange(len(pts_normals))] for _ in range(count)]
    for p, n in picks:
        p, n = Vector(p), Vector(n).normalized()
        d = Vector(flow(p) if callable(flow) else flow)
        d = (d - n * d.dot(n))
        if d.length < 1e-5:
            d = n.orthogonal()
        d = (d.normalized() + n * rise).normalized()
        L = length * rnd.uniform(0.7, 1.25)
        q = [p + n * lift, p + d * L * 0.5 + n * (lift + L * 0.08), p + d * L + n * (lift + L * 0.05)]
        src = mat(p) if callable(mat) else mat
        card(mb, q, [width, width * 0.9, width * 0.35], n, (uv_fn or fur_uv)(rnd), fur_card_mat(M, src))


def surface_samples(mb, rng, centre, keep=None):
    """(point, outward normal) of vertices in a range of an MB (normals from the centre)."""
    out = []
    for i in rng:
        p = mb.v[i]
        if keep is None or keep(p):
            out.append((p.copy(), (p - Vector(centre)).normalized()))
    return out


def film_animal_head(mb, F, S, M):
    """charkit.animal_head42 with wet eyes and nose (texture looks), fur cards on the crown, the
    cheeks and the chin ruff, and records the head landmarks."""
    start = len(mb.v)
    out = _ANIMAL_HEAD42(mb, F, S, M)
    c, R = out["c"], out["R"]
    hh = F.hh
    Film.land.update({"c": c.copy(), "head_R": R.copy(), "nose": out["nose"].copy(),
                      "eye_l": out["eye_l"].copy(), "eye_r": out["eye_r"].copy()})
    for s, nm in ((1, "l"), (-1, "r")):
        Film.eyes.append((out["eye_" + nm].copy(), Vector((s * 0.25, -1, 0)).normalized(), 0.068 * hh,
                          tuple(M["iris"].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value)[:3]))
    # skull vertices (the fur shell is built first)
    n_skull = Q.n(20, 8) * (Q.n(14, 6) - 1) + 2
    crown = surface_samples(mb, range(start, start + n_skull), c, keep=lambda p: p.z > c.z - 0.05 * hh and p.y > c.y - R.y * 0.5)
    cheeks = surface_samples(mb, range(start, start + n_skull), c, keep=lambda p: p.z < c.z and abs(p.x) > R.x * 0.55)
    back = Vector((0, 1, -0.6))
    fur_cards("Head", crown, 40, 0.08 * hh, 0.06 * hh, lambda p: (p - c) * 0.3 + back, M, seed=5)
    fur_cards("Head", cheeks, 14, 0.09 * hh, 0.06 * hh, lambda p: Vector((math.copysign(1, p.x), 0.6, -0.7)), M, seed=6)
    return out


# ================================================================== neck
def film_neck(b, F, skin, r=0.036):
    """Neck with the sternocleidomastoid ridges from behind the ears to the notch between the
    collarbones, the windpipe and (less with a female figure) an Adam's apple. Slimmer than the v4
    neck (the 7.5-head figure) and running up inside the head behind the jaw, so the jaw and the
    neck meet without a step."""
    H = F.H
    r = r * (0.88 if not Film.animal else 1.0)
    z0, z1 = F.neck_base - 0.035 * H, F.chin + 0.3 * F.hh
    zc = F.chin + 0.04 * F.hh
    cy0, cy1 = 0.01 * H, 0.02 * H
    secs = []
    for i in range(7):
        t = i / 6
        z = z0 + (z1 - z0) * t
        w = r * H * (1.16 - 0.24 * smoothstep(0.0, 0.5, t) - 0.18 * smoothstep(0.6, 1.0, t))
        secs.append((0.0, cy0 + (cy1 - cy0) * t, z, w, w * (0.92 - 0.1 * smoothstep(0.6, 1.0, t))))
    male = 1.0 - F.fem

    def disp(z, a):
        t = min(1.0, (z - z0) / max(1e-6, zc - z0))
        d = 0.0
        for s in (-1, 1):
            at = -math.pi / 2 + s * (0.22 + 0.9 * t)
            d += 0.005 * math.exp(-((math.atan2(math.sin(a - at), math.cos(a - at))) / 0.28) ** 2) * math.sin(math.pi * min(1, t * 1.1 + 0.05))
        d += 0.004 * male * math.exp(-((a + math.pi / 2) / 0.25) ** 2) * gauss(t - 0.55, 0.15)   # Adam's apple
        d -= 0.0025 * math.exp(-((a + math.pi / 2) / 0.2) ** 2) * gauss(t - 0.12, 0.12)          # the notch
        return d * (1.0 - smoothstep(zc, zc + 0.05 * F.hh, z))
    K.loft42(b, secs, skin, n=22, p=2.05, disp=disp, per=2, cap1=False)


# ================================================================== recorders (patched into charkit)
def record_seam(fn):
    def seam(mb, pts, mat, r=0.0035, n=4):
        Film.seams.append([Vector(p) for p in pts])
        return fn(mb, pts, mat, r=r, n=n)
    return seam


def record_hem(fn):
    def hem(b, secs, z, mat, h=0.016, out=0.003):
        w = [s for s in secs if s[2] <= z + h * 0.5 + 1e-6]
        s = w[-1] if w else secs[0]
        Film.hems.append((z, s[0], s[1], s[3] + out, s[4] + out, h))
        return fn(b, secs, z, mat, h=h, out=out)
    return hem


# ================================================================== rig
EXTRA_PARENT = {"Chest": "Body", "Eye_L": "Head", "Eye_R": "Head", "Lid_L": "Head", "Lid_R": "Head", "Ear_L": "Head", "Ear_R": "Head",
                "Hair": "Head", "Foot_L": "Shin_L", "Foot_R": "Shin_R", "Coat": "Body", "Tail_1": "Tail", "Tail_2": "Tail_1"}
PART_PARENT = {"Body": None, "Head": "Body", "UpperArm_L": "Body", "UpperArm_R": "Body", "Forearm_L": "UpperArm_L", "Forearm_R": "UpperArm_R",
               "Thigh_L": None, "Thigh_R": None, "Shin_L": "Thigh_L", "Shin_R": "Thigh_R", "Tail": "Body"}


def joints(F, tail_root=None, tail_pts=None):
    """Bone head positions (rest, absolute): the part pivots (as charkit.build_parts) and extras."""
    j = {"Body": F.pelvis.copy(), "Head": F.neck_c.copy(),
         "Thigh_L": F.side(F.hip, 1), "Thigh_R": F.side(F.hip, -1), "Shin_L": F.side(F.knee, 1), "Shin_R": F.side(F.knee, -1),
         "UpperArm_L": F.side(F.sh, 1), "UpperArm_R": F.side(F.sh, -1), "Forearm_L": F.side(F.el, 1), "Forearm_R": F.side(F.el, -1)}
    j["Chest"] = Vector((0, 0.01 * F.H, F.H * 0.72))
    j["Foot_L"], j["Foot_R"] = F.side(F.ank, 1), F.side(F.ank, -1)
    j["Coat"] = Vector((0, 0, F.H * 0.5))
    for s, nm in ((1, "L"), (-1, "R")):
        e = [x for x in Film.eyes if (x[0].x > 0) == (s > 0)]
        if e:
            j["Eye_" + nm] = e[0][0].copy()
            j["Lid_" + nm] = e[0][0].copy()
    if Film.animal and "ear_base_l" in Film.land:   # T10b: the sculpted heads' ear roots
        j["Ear_L"] = Film.land["ear_base_l"].copy()
        j["Ear_R"] = Film.land["ear_base_r"].copy()
    elif Film.animal and "c" in Film.land:
        c, R = Film.land["c"], Film.land["head_R"]
        j["Ear_L"] = c + Vector((0.2 * F.hh, 0.02 * F.hh, R.z * 0.85))
        j["Ear_R"] = c + Vector((-0.2 * F.hh, 0.02 * F.hh, R.z * 0.85))
    if "pony" in Film.land:
        j["Hair"] = Film.land["pony"].copy()
    if tail_root is not None:
        j["Tail"] = Vector(tail_root)
        if tail_pts:
            tp = V.smooth([Vector(p) for p in tail_pts], 2)
            j["Tail_1"] = tp[int(len(tp) * 0.38)].copy()
            j["Tail_2"] = tp[int(len(tp) * 0.7)].copy()
            Film.land["tail_pts"] = tp
    return j


def _seg_t(p, a, b):
    ab = b - a
    return max(0.0, min(1.0, (p - a).dot(ab) / max(ab.length_squared, 1e-9)))


def _dist_seg(p, a, b):
    t = _seg_t(p, a, b)
    return (p - (a + (b - a) * t)).length


def weights(part, p, mat, J, F):
    """Bone weights {bone: w} of a vertex at rest position p (absolute) in `part` with material
    name `mat`: rigid in the middle of a part, blended across each joint (no seams when a knee
    or an elbow bends), plus the extra bones (breathing chest, eyes, lids, feet, coat, tail)."""
    H = F.H
    w = {part: 1.0}

    down = Vector((0, 0, -1))
    if part in ("Thigh_L", "Thigh_R"):
        s = 1 if part.endswith("L") else -1
        hip = J[part]
        d = (p - hip).dot(down)
        t = smoothstep(-0.05 * H, 0.06 * H, d + abs(p.x - hip.x) * 0.3)
        w = {part: t, "Body": 1.0 - t}
        knee = J["Shin_" + part[-1]]
        dk = (p - knee).dot(down)
        if dk > -0.035 * H:
            tk = smoothstep(-0.035 * H, 0.03 * H, dk)
            w = {part: 1.0 - tk * 0.5 * (1 if dk < 0.03 * H else 1), "Shin_" + part[-1]: tk * 0.5}
    elif part in ("Shin_L", "Shin_R"):
        knee = J[part]
        dk = (p - knee).dot(down)
        tk = smoothstep(-0.03 * H, 0.035 * H, dk)
        w = {part: 0.5 + 0.5 * tk, "Thigh_" + part[-1]: 0.5 - 0.5 * tk}
        ank = J["Foot_" + part[-1]]
        if p.z < ank.z + 0.025 * H and mat not in ("Cloth", "ClothB", "Trousers", "Leggings", "ClothDark", "ClothBDark"):
            tf = smoothstep(ank.z + 0.025 * H, ank.z - 0.005 * H, p.z)
            w = {part: 1.0 - tf, "Foot_" + part[-1]: tf}
    elif part in ("UpperArm_L", "UpperArm_R"):
        sh = J[part]
        el = J["Forearm_" + part[-1]]
        ax = (el - sh).normalized()
        d = (p - sh).dot(ax)
        t = smoothstep(-0.02 * H, 0.05 * H, d)
        w = {part: t, "Body": 1.0 - t}
        de = (p - el).dot(ax)
        if de > -0.03 * H:
            te = smoothstep(-0.03 * H, 0.03 * H, de)
            w = {part: 1.0 - te * 0.5, "Forearm_" + part[-1]: te * 0.5}
    elif part in ("Forearm_L", "Forearm_R"):
        el = J[part]
        sh = J["UpperArm_" + part[-1]]
        ax = (el - sh).normalized()
        de = (p - el).dot(ax)
        te = smoothstep(-0.03 * H, 0.03 * H, de)
        w = {part: 0.5 + 0.5 * te, "UpperArm_" + part[-1]: 0.5 - 0.5 * te}
    elif part == "Head":
        nk = J["Head"]
        d = p.z - nk.z
        t = smoothstep(-0.03 * H, 0.012 * H, d)
        w = {"Head": t, "Body": 1.0 - t}
        if mat in ("EyeWhite", "Iris", "Pupil"):
            side = "L" if p.x > 0 else "R"
            if "Eye_" + side in J:
                w = {"Eye_" + side: 1.0}
        elif mat in ("SkinLid", "LashCard"):
            side = "L" if p.x > 0 else "R"
            if "Lid_" + side in J:
                w = {"Lid_" + side: 1.0}
        elif Film.animal and "Ear_L" in J and (mat.startswith("SkinEar") or mat.startswith("Ear")) and p.z > J["Ear_L"].z - 0.02 * H:
            side = "L" if p.x > 0 else "R"
            t = smoothstep(J["Ear_L"].z - 0.02 * H, J["Ear_L"].z + 0.03 * H, p.z)
            w = {"Ear_" + side: t, "Head": 1.0 - t}
        elif "Hair" in J and mat in ("Hair", "HairCard") and p.y > J["Hair"].y - 0.01 * H and p.z < J["Hair"].z + 0.01 * H:
            t = smoothstep(J["Hair"].z + 0.01 * H, J["Hair"].z - 0.06 * H, p.z)
            w = {"Hair": t, "Head": 1.0 - t}
    elif part == "Tail":
        tp = Film.land.get("tail_pts")
        if tp and "Tail_1" in J:
            best, bs = 1e9, 0.0
            acc, total = 0.0, sum((tp[i + 1] - tp[i]).length for i in range(len(tp) - 1))
            for i in range(len(tp) - 1):
                dd = _dist_seg(p, tp[i], tp[i + 1])
                if dd < best:
                    best, bs = dd, (acc + _seg_t(p, tp[i], tp[i + 1]) * (tp[i + 1] - tp[i]).length) / total
                acc += (tp[i + 1] - tp[i]).length
            if bs < 0.38:
                f = bs / 0.38
                w = {"Tail": 1 - f, "Tail_1": f}
            elif bs < 0.7:
                f = (bs - 0.38) / 0.32
                w = {"Tail_1": 1 - f, "Tail_2": f}
            else:
                w = {"Tail_2": 1.0}
            if bs < 0.06:
                t = bs / 0.06
                w = {"Tail": t * w.get("Tail", 0.0) + (1 - t) * 0.5, "Body": (1 - t) * 0.5, "Tail_1": t * w.get("Tail_1", 0.0)}
    elif part == "Body":
        # chest breathing
        cz = J["Chest"].z
        tc = gauss((p.z - cz) / H, 0.06) * smoothstep(0.62 * H, 0.66 * H, p.z) * (1.0 - smoothstep(0.79 * H, 0.82 * H, p.z))
        if tc > 0.02:
            w = {"Body": 1.0 - tc * 0.85, "Chest": tc * 0.85}
        # shoulders follow the upper arms a little
        for s, nm in ((1, "L"), (-1, "R")):
            sh = J["UpperArm_" + nm]
            dd = (p - sh).length
            if s * p.x > s * sh.x - 0.05 * H and dd < 0.08 * H:
                t = 0.4 * (1.0 - smoothstep(0.02 * H, 0.08 * H, dd))
                w = {k: v * (1 - t) for k, v in w.items()}
                w["UpperArm_" + nm] = w.get("UpperArm_" + nm, 0.0) + t
        # the neck top follows the head
        if p.z > J["Head"].z - 0.03 * H:
            t = smoothstep(J["Head"].z - 0.03 * H, J["Head"].z + 0.005 * H, p.z)
            w = {k: v * (1 - t) for k, v in w.items()}
            w["Head"] = w.get("Head", 0.0) + t
        # hips and the coat skirt follow the thighs (the legs swing inside a long coat)
        hip_z = J["Thigh_L"].z
        if p.z < hip_z + 0.02 * H:
            for s, nm in ((1, "L"), (-1, "R")):
                hip = J["Thigh_" + nm]
                if s * p.x > -0.01 * H:
                    down_t = smoothstep(hip_z + 0.02 * H, hip_z - 0.06 * H, p.z)
                    front = smoothstep(0.06 * H, -0.04 * H, p.y)
                    lateral = 1.0 - smoothstep(0.0, 0.11 * H, abs(p.x - hip.x))
                    t = down_t * (0.25 + 0.5 * front) * lateral
                    if p.z < F.H * 0.455:   # a coat or tunic skirt below the crotch
                        t = min(0.85, t + 0.25 * smoothstep(F.H * 0.455, F.H * 0.33, p.z) * front)
                    w = {k: v * (1 - t) for k, v in w.items()}
                    w["Thigh_" + nm] = w.get("Thigh_" + nm, 0.0) + t
            if p.z < F.H * 0.45 and "Coat" in J:
                t = 0.35 * smoothstep(F.H * 0.45, F.H * 0.32, p.z)
                w = {k: v * (1 - t) for k, v in w.items()}
                w["Coat"] = w.get("Coat", 0.0) + t
    tot = sum(w.values())
    return {k: v / tot for k, v in w.items() if v > 1e-4}


def build_rig(J, name="Rig"):
    """An armature whose bones point along +Z (rest rotations stay identity in Godot)."""
    arm = bpy.data.armatures.new(name)
    ao = bpy.data.objects.new(name, arm)
    bpy.context.scene.collection.objects.link(ao)
    bpy.context.view_layer.objects.active = ao
    bpy.ops.object.mode_set(mode="EDIT")
    eb = {}
    order = list(PART_PARENT.keys()) + list(EXTRA_PARENT.keys())
    for n in order:
        if n not in J:
            continue
        b = arm.edit_bones.new(n)
        b.head = J[n]
        b.tail = J[n] + Vector((0, 0, 0.05))
        eb[n] = b
    for n, b in eb.items():
        par = PART_PARENT.get(n, EXTRA_PARENT.get(n))
        if par and par in eb:
            b.parent = eb[par]
    bpy.ops.object.mode_set(mode="OBJECT")
    return ao


# ================================================================== geometry helpers
def mesh_objects():
    return sorted((o for o in bpy.context.scene.objects if o.type == "MESH"), key=lambda o: o.name)


def tris(objs):
    n = 0
    for o in objs:
        o.data.calc_loop_triangles()
        n += len(o.data.loop_triangles)
    return n


def select(objs, active=None):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = active or objs[0]


def duplicate(objs, suffix):
    out = []
    for o in objs:
        c = o.copy()
        c.data = o.data.copy()
        c.name = o.name + suffix
        bpy.context.scene.collection.objects.link(c)
        out.append(c)
    return out


def triangulate(objs):
    """Triangles only: the exported tangents (MikkTSpace) then match the baked tangent space."""
    import bmesh
    for o in objs:
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
        bm.to_mesh(o.data)
        bm.free()
        o.data.update()


def apply_world(o):
    o.data.transform(o.matrix_world)
    o.matrix_world = Matrix.Identity(4)


def build_cards():
    """Card objects (film mode): one object per part with its own strand-atlas UVs and normals."""
    objs = []
    for part, mb in Film.cards.items():
        if not mb.v:
            continue
        ob = mb.build(part + "_cards", origin=(0, 0, 0))
        me = ob.data
        uvl = me.uv_layers.new(name="UVMap")
        for poly in me.polygons:
            for li in poly.loop_indices:
                vi = me.loops[li].vertex_index
                uvl.data[li].uv = mb.uv.get(vi, (0.9, 0.9))
        me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
        nrm = [tuple(mb.nrm.get(me.loops[li].vertex_index, Vector((0, 0, 1)))) for li in range(len(me.loops))]
        try:
            me.normals_split_custom_set(nrm)
        except Exception as e:   # older API
            print("custom normals:", e)
        me.update()
        ob["cards"] = 1
        ob["part"] = part
        objs.append(ob)
    triangulate(objs)
    return objs


# ================================================================== UV atlas
UV_SCALE = {"Head": 2.4, "Forearm_L": 1.35, "Forearm_R": 1.35}


def unwrap(objs, face_rect=None):
    """One atlas for all parts: smart projection, the head and the hands enlarged (more texels on
    the face), packed together. face_rect (T10b, the portrait-kit heads): the face island's corners
    (UV layer "FaceUV", x >= 0) go to that rectangle as an affine map of FaceUV, pinned, and the
    other islands are packed round it (the face tiles were baked in FaceUV's tangent space)."""
    for o in objs:
        uv = o.data.uv_layers.get("UVMap") or o.data.uv_layers.new(name="UVMap")
        o.data.uv_layers.active = uv
    select(objs)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.context.scene.tool_settings.use_uv_select_sync = True
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(58), island_margin=0.002, area_weight=0.0, correct_aspect=True, scale_to_bounds=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    for o in objs:
        k = UV_SCALE.get(o.name.split(".")[0], 1.0)
        if k != 1.0:
            uv = o.data.uv_layers.active.data
            a = np.zeros(len(uv) * 2, dtype=np.float32)
            uv.foreach_get("uv", a)
            a *= k
            uv.foreach_set("uv", a)
    locked = False
    if face_rect is not None:
        x0, y0, x1, y1 = face_rect
        for o in objs:
            fl = o.data.uv_layers.get("FaceUV")
            if fl is None:
                continue
            uv = o.data.uv_layers["UVMap"]
            n = len(o.data.loops)
            f = np.zeros(n * 2, dtype=np.float32)
            fl.data.foreach_get("uv", f)
            f = f.reshape(n, 2)
            a = np.zeros(n * 2, dtype=np.float32)
            uv.data.foreach_get("uv", a)
            a = a.reshape(n, 2)
            isl = f[:, 0] >= 0.0
            a[isl, 0] = x0 + f[isl, 0] * (x1 - x0)
            a[isl, 1] = y0 + f[isl, 1] * (y1 - y0)
            uv.data.foreach_set("uv", a.ravel())
            pins = uv.pin_ensure()
            pins.data.foreach_set("value", isl.tolist())
            o.data.uv_layers.remove(fl)
            o.data.uv_layers.active = o.data.uv_layers["UVMap"]
            locked = True
    select(objs)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.select_all(action="SELECT")
    if locked:
        bpy.ops.uv.pack_islands(rotate=True, scale=True, margin=0.0065, shape_method="CONCAVE", pin=True, pin_method="LOCKED")
    else:
        bpy.ops.uv.pack_islands(rotate=True, scale=True, margin=0.0065, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")
    if locked:   # the pins are only for the packer
        for o in objs:
            pa = o.data.attributes.get(".pn.UVMap")
            if pa is not None:
                o.data.attributes.remove(pa)


# ================================================================== high-res sculpt
def _bump(p, c, r):
    d = (p - c).length / r
    return math.exp(-d * d)


def sculpt_disp(part, p, n, mat, F):
    """Procedural displacement (metres along the normal) of the high-res copy."""
    H = F.H
    d = 0.0
    L = Film.land
    if part == "Head" and mat.startswith("Skin") and not Film.animal and "c" in L:
        c, R = L["c"], L["head_R"]
        q = p - c
        h = (q.z + R.z) / (2 * R.z)
        front = max(0.0, -q.y / R.y)
        ax = q.x / R.x
        d += 0.00022 * math.sin(h * 210.0) * smoothstep(0.7, 0.78, h) * (1 - smoothstep(0.84, 0.88, h)) * front * gauss(ax, 0.6)   # forehead lines
        for s in (-1, 1):   # crow's feet
            r = math.hypot(ax - s * 0.6, h - 0.5)
            ang = math.atan2(h - 0.5, ax - s * 0.6)
            d += 0.00018 * math.sin(ang * 9.0) * math.exp(-(r / 0.08) ** 2)
    if part == "Head" and mat == "SkinLip":
        d += 0.0002 * math.sin(p.x * 900.0)       # vertical lip lines
    if part.startswith("Forearm") and mat.startswith("Skin") or mat == "Glove":
        # knuckles: bumps across the back of the hand near the finger roots
        s = 1 if part.endswith("L") else -1
        wr = F.side(F.wr, s)
        base_z = wr.z - 0.054 * H
        if p.z < wr.z - 0.03 * H:
            d += 0.0012 * gauss((p.z - base_z) / H, 0.006) * (0.5 + 0.5 * math.cos(p.y * 220.0)) * (1 if s * (p.x - wr.x) > 0 else 0.3)
    # landmarks under cloth: clavicles, deltoids, elbows, knees, wrists, ankles
    if part == "Body":
        for s in (-1, 1):
            a = Vector((s * 0.015 * H, -0.03 * H, F.neck_base - 0.012 * H))
            b = Vector((s * 0.09 * H, -0.01 * H, F.sh.z + 0.005 * H))
            dist = _dist_seg(p, a, b)
            d += 0.0018 * math.exp(-(dist / (0.012 * H)) ** 2) * (1 if p.y < 0 else 0)
    if part.startswith("UpperArm"):
        s = 1 if part.endswith("L") else -1
        d += 0.0015 * _bump(p, F.side(F.sh, s) + Vector((s * 0.022 * F.H, -0.004 * H, -0.03 * H)), 0.035 * H)
    if part.startswith("Forearm"):
        s = 1 if part.endswith("L") else -1
        d += 0.0016 * _bump(p, F.side(F.el, s) + Vector((0, 0.025 * H, 0)), 0.018 * H)
        d += 0.001 * _bump(p, F.side(F.wr, s) + Vector((s * 0.018 * H, 0.012 * H, 0.008 * H)), 0.008 * H)
    if part.startswith("Shin"):
        s = 1 if part.endswith("L") else -1
        d += 0.0012 * _bump(p, F.side(F.knee, s) + Vector((0, -0.03 * H, 0)), 0.022 * H)
        for k in (-1, 1):
            d += 0.0009 * _bump(p, F.side(F.ank, s) + Vector((k * 0.03 * H, 0.004 * H, 0.008 * H)), 0.012 * H)
    import filmcloth as FC   # T10c: the cloth's folds (armpit, elbow, waist, knee, ankle)
    d += FC.fold_disp(part, p, n, mat, F)
    return d


def make_high(objs, F):
    """High-res copy: Catmull-Clark subdivision and the procedural displacement; the face grid of
    the head goes back onto the exact face surface (nose, lips, lids sharper than the game mesh)."""
    high = duplicate(objs, "_hi")
    for k, o in enumerate(high):   # T10b: a part with a high-res source (a sculpted head) bakes from it
        part = o.name[:-3].split(".")[0]
        if part in Film.hires:
            import portraitkit as PK
            hv, hq = Film.hires[part]
            ob = PK.make_mesh(o.name, hv, hq, smooth=True)
            for m in o.data.materials:
                ob.data.materials.append(m)
            bpy.data.objects.remove(o, do_unlink=True)
            ob.name = part + "_hi"
            ob["hires"] = 1
            high[k] = ob
    for o in high:
        if o.get("hires"):
            continue
        if o.name.startswith("Head") and "face_rng" in Film.land:
            a, n = Film.land["face_rng"]
            att = o.data.attributes.new("face", "FLOAT", "POINT")
            vals = [1.0 if a <= i < a + n else 0.0 for i in range(len(o.data.vertices))]
            att.data.foreach_set("value", vals)
        apply_world(o)
        m = o.modifiers.new("sub", "SUBSURF")
        m.levels = m.render_levels = 2
        m.uv_smooth = "PRESERVE_BOUNDARIES"
        select([o])
        bpy.ops.object.modifier_apply(modifier="sub")
        me = o.data
        part = o.name[:-3]
        mats = [m.name.split(".")[0] if m else "" for m in me.materials]
        vmat = [""] * len(me.vertices)
        for poly in me.polygons:
            for vi in poly.vertices:
                vmat[vi] = mats[poly.material_index]
        nv = len(me.vertices)
        co = np.empty(nv * 3, np.float32)
        me.vertices.foreach_get("co", co)
        co = co.reshape(nv, 3)
        nrm = np.empty(nv * 3, np.float32)
        me.vertices.foreach_get("normal", nrm)   # read once: per-vertex access recomputes dirty normals
        nrm = nrm.reshape(nv, 3)
        fa = me.attributes.get("face")
        fvals = None
        if fa is not None and "face" in Film.land:
            fvals = np.zeros(nv, np.float32)
            fa.data.foreach_get("value", fvals)
            c, R, hh, shape = Film.land["face"]
        for i in range(nv):
            p = Vector(co[i])
            if fvals is not None and fvals[i] > 0.99:
                q = p - c
                h = (q.z + R.z) / (2 * R.z)
                xh = q.x / hh
                w = (1.0 - smoothstep(0.22, 0.33, abs(xh))) * (1.0 - smoothstep(0.86, 0.97, h)) * smoothstep(-0.05, 0.25, -q.y / R.y)
                if w > 0.0 and 0.0 < h < 1.0:
                    p.y = p.y + (c.y + shape.depth(xh, h) * hh - p.y) * w
            n = Vector(nrm[i])
            dd = sculpt_disp(part, p, n, vmat[i], F)
            if dd != 0.0:
                p = p + n * dd
            co[i] = p
        me.vertices.foreach_set("co", co.ravel())
        me.update()
    return high


# ================================================================== bakes
def _img(name, res, float_buf=False, non_color=True):
    i = bpy.data.images.new(name, res, res, alpha=True, float_buffer=float_buf)
    if non_color:
        i.colorspace_settings.name = "Non-Color"
    return i


def _pixels(img):
    a = np.empty(img.size[0] * img.size[1] * 4, dtype=np.float32)
    img.pixels.foreach_get(a)
    return a.reshape(img.size[1], img.size[0], 4)


def _gbuffer_material(target):
    """One material for the bake object: emission of position / normal / tangent / material id
    (switched per pass) and the target image node."""
    m = bpy.data.materials.new("BakeG")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    tan = nt.nodes.new("ShaderNodeTangent")
    tan.direction_type = "UV_MAP"
    tan.uv_map = "UVMap"
    att = nt.nodes.new("ShaderNodeAttribute")
    att.attribute_name = "mid"
    att.attribute_type = "GEOMETRY"
    enc = {}
    for key, sock in (("P", geo.outputs["Position"]), ("N", geo.outputs["Normal"]), ("T", tan.outputs["Tangent"])):
        mul = nt.nodes.new("ShaderNodeVectorMath")
        mul.operation = "MULTIPLY_ADD"
        nt.links.new(sock, mul.inputs[0])
        k = 0.25 if key == "P" else 0.5
        mul.inputs[1].default_value = (k, k, k)
        mul.inputs[2].default_value = (0.5, 0.5, 0.5)
        enc[key] = mul.outputs[0]
    dv = nt.nodes.new("ShaderNodeMath")
    dv.operation = "DIVIDE"
    nt.links.new(att.outputs["Fac"], dv.inputs[0])
    dv.inputs[1].default_value = 255.0
    comb = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(dv.outputs[0], comb.inputs[0])
    enc["M"] = comb.outputs[0]
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = target
    nt.nodes.active = tex
    return m, nt, em, enc, tex


def bake_all(low, high, res, fast=False):
    """G-buffer and the baked maps of the joined game mesh `low` (one object)."""
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.use_denoising = False
    sc.world = bpy.data.worlds.new("bake_world")
    sc.world.color = (1, 1, 1)
    sc.world.light_settings.distance = 0.12
    me = low.data
    # material ids as a face attribute
    names = [m.name.split(".")[0] if m else "" for m in me.materials]
    att = me.attributes.new("mid", "FLOAT", "FACE")
    att.data.foreach_set("value", [float(p.material_index) for p in me.polygons])
    keep = list(me.materials)
    hidden = [o for o in bpy.context.scene.objects if o is not low and o not in high and not o.hide_render]
    for o in hidden:   # the originals (and cards) coincide with the bake mesh: they would occlude everything
        o.hide_render = True
    target = _img("g", res, float_buf=True)
    mat, nt, em, enc, tex = _gbuffer_material(target)
    me.materials.clear()
    me.materials.append(mat)
    for o in high:
        o.hide_render = True
    select([low])
    out = {}
    t_start = __import__("time").time()
    for key in ("M", "P", "N", "T"):
        nt.links.new(enc[key], em.inputs["Color"])
        sc.cycles.samples = 1
        bpy.ops.object.bake(type="EMIT", use_clear=True, margin=0)
        out[key] = _pixels(target).copy()
    sc.cycles.samples = 8 if fast else 48
    ao_img = _img("ao", res)
    tex.image = ao_img
    bpy.ops.object.bake(type="AO", use_clear=True, margin=6)
    out["AO"] = _pixels(ao_img)[..., 0].copy()
    # tangent normals from the high-res copy (selected to active)
    for o in high:
        o.hide_render = False
    nimg = _img("nrm", res)
    tex.image = nimg
    select(high + [low], active=low)
    sc.render.bake.use_selected_to_active = True
    sc.render.bake.cage_extrusion = 0.003
    sc.render.bake.max_ray_distance = 0.009
    sc.cycles.samples = 2 if fast else 4
    bpy.ops.object.bake(type="NORMAL", normal_space="TANGENT", use_clear=True, margin=8, use_selected_to_active=True,
                        cage_extrusion=0.003, max_ray_distance=0.009)
    sc.render.bake.use_selected_to_active = False
    out["NG"] = _pixels(nimg)[..., :3].copy()
    print(f"  bakes {res}px in {__import__('time').time() - t_start:.0f}s")
    me.materials.clear()
    for m in keep:
        me.materials.append(m)
    for o in hidden:
        o.hide_render = False
    out["names"] = names
    return out


# ================================================================== numpy procedural textures
def _hash3(ix, iy, iz, seed):
    h = (ix.astype(np.int64) * 73856093) ^ (iy.astype(np.int64) * 19349663) ^ (iz.astype(np.int64) * 83492791) ^ (seed * 2654435761)
    h = (h ^ (h >> 13)) * 1274126177
    h = h ^ (h >> 16)
    return (h & 0xFFFFFF).astype(np.float32) / float(0xFFFFFF)


def vnoise(p, scale, seed=0):
    """Smooth 3D value noise in [-1, 1] of points p (..., 3) with features of `scale` metres."""
    q = p / scale
    i = np.floor(q)
    f = q - i
    u = f * f * (3 - 2 * f)
    ix, iy, iz = i[..., 0].astype(np.int64), i[..., 1].astype(np.int64), i[..., 2].astype(np.int64)
    out = 0.0
    for dx in (0, 1):
        wx = u[..., 0] if dx else 1 - u[..., 0]
        for dy in (0, 1):
            wy = u[..., 1] if dy else 1 - u[..., 1]
            for dz in (0, 1):
                wz = u[..., 2] if dz else 1 - u[..., 2]
                out = out + wx * wy * wz * _hash3(ix + dx, iy + dy, iz + dz, seed)
    return out * 2.0 - 1.0


def fbm(p, scale, octaves=4, seed=0, gain=0.5):
    out, amp, tot = 0.0, 1.0, 0.0
    for o in range(octaves):
        out = out + amp * vnoise(p, scale / (2.0 ** o), seed + o * 7)
        tot += amp
        amp *= gain
    return out / tot


def cells(p, scale, seed=0):
    """Distance to the nearest jittered cell point (Voronoi F1), in cell units."""
    q = p / scale
    i = np.floor(q)
    best = np.full(q.shape[:-1], 9.0, dtype=np.float32)
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dz in (-1, 0, 1):
                c = i + np.array([dx, dy, dz], dtype=np.float32)
                ci = c.astype(np.int64)
                jx = _hash3(ci[..., 0], ci[..., 1], ci[..., 2], seed)
                jy = _hash3(ci[..., 0], ci[..., 1], ci[..., 2], seed + 1)
                jz = _hash3(ci[..., 0], ci[..., 1], ci[..., 2], seed + 2)
                d = q - (c + np.stack([jx, jy, jz], -1))
                best = np.minimum(best, np.sqrt((d * d).sum(-1)))
    return best


def _smooth(a, lo, hi):
    t = np.clip((a - lo) / (hi - lo), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def fill_background(img, valid):
    """Pull-push fill of every texel outside the islands with the average of the nearby islands,
    so the mipmaps never blend the islands with an unrelated background colour."""
    levels = [(img * valid[..., None], valid.astype(np.float32))]
    while levels[-1][0].shape[0] > 1:
        c, w = levels[-1]
        h2, w2 = c.shape[0] // 2, c.shape[1] // 2
        c2 = c[:h2 * 2, :w2 * 2].reshape(h2, 2, w2, 2, -1).sum(axis=(1, 3))
        m2 = w[:h2 * 2, :w2 * 2].reshape(h2, 2, w2, 2).sum(axis=(1, 3))
        levels.append((c2, m2))
    filled = levels[-1][0] / np.maximum(levels[-1][1], 1e-6)[..., None]
    for c, w in reversed(levels[:-1]):
        up = np.repeat(np.repeat(filled, 2, 0), 2, 1)[:c.shape[0], :c.shape[1]]
        mean = c / np.maximum(w, 1e-6)[..., None]
        filled = np.where((w > 0)[..., None], mean, up)
    out = img.copy()
    out[~valid] = filled[~valid]
    return out


def dilate(img, valid, px=12):
    """Fills `px` texels beyond the islands from their nearest filled neighbours (bake margin)."""
    img = img.copy()
    v = valid.copy()
    for _ in range(px):
        acc = np.zeros_like(img)
        cnt = np.zeros(v.shape, dtype=np.float32)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0), (1, 1), (-1, -1), (1, -1), (-1, 1)):
            sv = np.roll(np.roll(v, dy, 0), dx, 1)
            si = np.roll(np.roll(img, dy, 0), dx, 1)
            acc += si * sv[..., None]
            cnt += sv
        grow = (~v) & (cnt > 0)
        img[grow] = acc[grow] / cnt[grow][:, None]
        v = v | grow
    return img


LOOK = {
    "Skin": "skin", "SkinLip": "lip", "SkinLid": "skin", "SkinEar": "skin", "EyeWhite": "eye", "Iris": "iris", "Pupil": "pupil",
    "Hair": "hair", "Shadow": "dark", "Glow": "glow", "Cloth": "cloth", "ClothB": "knit", "ClothDark": "cloth", "ClothBDark": "knit",
    "Trousers": "twill", "Leggings": "knit", "Bedroll": "canvas", "Hat": "cloth", "Leather": "leather", "Boot": "leather",
    "Glove": "leather", "Bag": "canvas", "Strap": "leather", "Metal": "metal", "Trim": "metal", "Reflect": "reflect", "Pack": "plastic",
    "Sole": "rubber", "Pad": "rubber", "Crate": "wood", "Pale": "fur", "Mask": "fur", "EarInner": "skin", "EarFur": "fur", "EarTip": "fur",
    "PawPad": "pad", "Claw": "claw", "PawDark": "fur", "Nose": "nose", "Lens": "glass", "Apron": "leather", "Badge": "metal",
    "SatchelStrap": "leather", "SatchelBag": "canvas", "Vest": "canvas",
}


# T10b: what the tinted garments are made of, per kind (the builders call them Cloth / ClothB):
# cotton drill or canvas jackets, denim and twill trousers, knitted scarves and leggings
# T10c: "layers" are the pieces worn over the garments (filmcloth.LAYERS: vest, apron, satchel);
# "placket": False for open coats and robes (no placket down the front)
KIND_LOOK = {
    "colonist": {"Cloth": "canvas", "ClothDark": "canvas", "ClothB": "denim", "ClothBDark": "denim", "layers": ("vest",)},
    "trader": {"Cloth": "wool", "ClothDark": "wool", "ClothB": "knit", "ClothBWrap": "wool", "ClothBWrapKnot": "wool", "layers": ("satchel",),
               "placket": False},
    "porter": {"Cloth": "cloth", "ClothDark": "cloth", "ClothB": "cloth", "ClothBDark": "cloth", "layers": ("apron",)},
    "raccoon": {"Cloth": "canvas", "ClothDark": "canvas", "ClothB": "twill", "ClothBDark": "twill", "layers": ("apron",)},
    "fox": {"Cloth": "wool", "ClothDark": "wool", "ClothB": "knit", "Vest": "wool", "layers": ("vest",)},
    "rabbit": {"Cloth": "canvas", "ClothDark": "canvas", "ClothB": "knit", "ClothBDark": "knit", "layers": ("satchel",)},
    "alien": {"placket": False},
    "victor": {"ClothB": "cloth", "ClothBDark": "cloth", "Cloth": "twill", "ClothDark": "twill", "Hat": "wool"},
    "elena": {"Cloth": "wool", "ClothDark": "wool", "Trousers": "twill"},
}


def look_of(name):
    base = name.split(".")[0]
    kl = KIND_LOOK.get(Film.kind, {})
    if base in kl:
        return kl[base]
    lk = LOOK.get(base)
    if lk is None:
        for k, v in LOOK.items():
            if base.startswith(k):
                lk = v
                break
    if Film.animal and lk == "skin" and base in ("Skin", "SkinEar"):
        lk = "fur"
    return lk or "plastic"


def tinted_white(name, mat, skin_ref):
    """The base colour the bake multiplies its detail with: tinted classes are white (the crowd
    palette colours them in the shader), darker variants keep their ratio, fixed ones their colour."""
    base = name.split(".")[0]
    col = np.array(mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value[:3], dtype=np.float32) if mat else np.ones(3, np.float32)
    rough = float(mat.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value) if mat else 0.7
    metal = float(mat.node_tree.nodes["Principled BSDF"].inputs["Metallic"].default_value) if mat else 0.0
    if base.startswith("Glow"):
        return np.ones(3, np.float32), 0.5, 0.0
    if base.startswith("Hair"):
        return np.ones(3, np.float32) * 0.9, rough, 0.0
    if base.startswith("Skin"):
        return np.clip(col / np.maximum(skin_ref, 0.01), 0.0, 1.3) * 0.92, rough, 0.0
    if base.startswith("ClothB"):
        return np.ones(3, np.float32) * (0.62 if "Dark" in base else 0.95), rough, 0.0
    if base.startswith("Cloth"):
        return np.ones(3, np.float32) * (0.62 if "Dark" in base else 0.95), rough, 0.0
    return col, rough, metal


def _cavity(ng, valid):
    """Concavity of the baked normal map (divergence of its x/y over the texels): > 0 in the inside of a
    fold or a crease, < 0 on a ridge or an edge (T10b: the folds' occlusion, worn edges)."""
    n = ng * 2.0 - 1.0
    dx = (np.roll(n[..., 0], -1, 1) - np.roll(n[..., 0], 1, 1)) * 0.5
    dy = (np.roll(n[..., 1], -1, 0) - np.roll(n[..., 1], 1, 0)) * 0.5
    c = -(dx + dy)
    c = np.where(valid, c, 0.0)
    acc = np.zeros_like(c)
    for oy in (-1, 0, 1):
        for ox in (-1, 0, 1):
            acc += np.roll(np.roll(c, oy, 0), ox, 1)
    return acc / 9.0


def synth(G, mats, F, seed=7):
    """Albedo, ORM and normal maps from the G-buffer (see the module docstring)."""
    import time
    t0 = time.time()
    res = G["P"].shape[0]
    valid = G["M"][..., 3] > 0.5
    mid = np.rint(G["M"][..., 0] * 255.0).astype(np.int32)
    P = (G["P"][..., :3] - 0.5) * 4.0
    N = G["N"][..., :3] * 2.0 - 1.0
    N /= np.maximum(np.linalg.norm(N, axis=-1, keepdims=True), 1e-6)
    T = G["T"][..., :3] * 2.0 - 1.0
    T = T - N * (T * N).sum(-1, keepdims=True)
    T /= np.maximum(np.linalg.norm(T, axis=-1, keepdims=True), 1e-6)
    # bitangent handedness from the position along v (rows)
    dPdv = np.roll(P, -1, 0) - np.roll(P, 1, 0)
    vv = valid & np.roll(valid, -1, 0) & np.roll(valid, 1, 0)
    Bc = np.cross(N, T)
    sign = np.where((Bc * dPdv).sum(-1) < 0, -1.0, 1.0)
    sign = np.where(vv, sign, 1.0)
    B = Bc * sign[..., None]
    # texel size (m) -> a pattern finer than ~4 texels fades out (no moire)
    dxp = np.linalg.norm(np.roll(P, -1, 1) - P, axis=-1)
    dyp = np.linalg.norm(np.roll(P, -1, 0) - P, axis=-1)
    okx = valid & np.roll(valid, -1, 1)
    oky = valid & np.roll(valid, -1, 0)
    ts = np.clip(np.where(okx, dxp, np.where(oky, dyp, 0.002)), 0.0003, 0.006)

    def bl(scale, sel):
        return _smooth(scale / ts[sel], 3.0, 6.0)
    skin_ref = np.ones(3, np.float32)
    names = G["names"]
    for i, nm in enumerate(names):
        if nm == "Skin":
            skin_ref = np.array(mats[i].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value[:3], np.float32)
    alb = np.ones((res, res, 3), np.float32)
    rough = np.full((res, res), 0.7, np.float32)
    metal = np.zeros((res, res), np.float32)
    height_fns = {}
    looks = {}
    for i, nm in enumerate(names):
        sel = valid & (mid == i)
        if not sel.any():
            continue
        col, r0, m0 = tinted_white(nm, mats[i], skin_ref)
        lk = look_of(nm)
        looks[i] = lk
        alb[sel] = col
        rough[sel] = r0
        metal[sel] = 1.0 if m0 > 0.5 else 0.0
    p = P
    L = Film.land
    # ---- per look (on the texels of that look only)
    def region(lk):
        m = np.zeros(valid.shape, bool)
        for i, l in looks.items():
            if l == lk:
                m |= valid & (mid == i)
        return m
    ao = G["AO"]
    z = P[..., 2]
    # skin
    for lk in ("skin", "lip"):
        sel = region(lk)
        if not sel.any():
            continue
        q = p[sel]
        mot = fbm(q, 0.02, 3, seed + 1)
        a = alb[sel] * (1.0 + 0.03 * mot[:, None])
        red = np.zeros(len(q), np.float32)
        for key, rad, k in (("nose", 0.022, 0.5), ("cheek_l", 0.03, 0.55), ("cheek_r", 0.03, 0.55), ("chin", 0.02, 0.25),
                            ("ear_l", 0.03, 0.6), ("ear_r", 0.03, 0.6), ("forehead", 0.03, 0.12)):
            if key in L:
                d = np.linalg.norm(q - np.array(L[key], np.float32), axis=-1)
                red = np.maximum(red, k * np.exp(-(d / rad) ** 2))
        hands = (q[:, 2] < F.wr.z + 0.01) & (q[:, 2] > F.wr.z - 0.13)
        red = np.maximum(red, 0.25 * hands)
        red *= 0.7 + 0.3 * (0.5 + 0.5 * fbm(q, 0.008, 2, seed + 2))
        a *= (1.0 - np.stack([0.0, 0.11, 0.1]) * red[:, None])
        # the lips (vermilion) painted on the continuous face: SkinLip's colour ratio, smoother
        if "face" in L and lk == "skin":
            fc, fR, fhh, _shape = L["face"]
            lipc = None
            for i2, nm2 in enumerate(names):
                if nm2.split(".")[0] == "SkinLip":
                    lipc = np.array(mats[i2].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value[:3], np.float32)
            if lipc is not None:
                xh = q[:, 0] / fhh
                vv = (q[:, 2] - (fc.z - fR.z)) / (2 * fR.z)
                up = 0.238 - 0.03 * (np.abs(xh) / 0.105) ** 2 - 0.006 * np.exp(-(xh / 0.02) ** 2)
                lo = 0.148 + 0.035 * (np.abs(xh) / 0.105) ** 2
                m = _smooth(vv - lo, 0.0, 0.006) * _smooth(up - vv, 0.0, 0.005) * _smooth(0.104 - np.abs(xh), 0.0, 0.012) * (q[:, 1] < fc.y - fR.y * 0.4)
                ratio = np.clip(lipc / np.maximum(skin_ref, 0.01), 0.3, 1.2)
                a = a * (1.0 - m[:, None]) + a * ratio[None, :] * m[:, None]
                rough[sel] = rough[sel] * (1.0 - 0.4 * m)
        # the mouth line and the nostrils in shadow
        if "mouth" in L and "corner_l" in L:
            mz = float(L["mouth"].z)
            hw = abs(float(L["corner_l"].x))
            line = np.exp(-((q[:, 2] - mz) / 0.0011) ** 2) * (1.0 - _smooth(np.abs(q[:, 0]), hw * 0.85, hw * 1.05)) * (q[:, 1] < float(L["mouth"].y) + 0.01)
            a *= (1.0 - 0.55 * line)[:, None]
        for key in ("nostril_l", "nostril_r"):
            if key in L:
                d = np.linalg.norm((q - np.array(L[key], np.float32)) * np.array([1.0, 0.6, 1.6]), axis=-1)
                a *= (1.0 - 0.75 * np.exp(-(d / 0.0035) ** 2))[:, None]
        if lk == "skin":
            fr = cells(q, 0.004, seed + 3)
            spots = (1.0 - _smooth(fr, 0.12, 0.3)) * (0.5 + 0.5 * vnoise(q, 0.05, seed + 4) > 0.55)
            face = np.zeros(len(q), np.float32)
            if "nose" in L:
                face = np.exp(-(np.linalg.norm(q - np.array(L["nose"], np.float32), axis=-1) / 0.07) ** 2)
            a *= (1.0 - 0.07 * spots * face * bl(0.004, sel))[:, None] * np.array([1.0, 0.985, 0.97])
            mole = (1.0 - _smooth(cells(q, 0.03, seed + 5), 0.0, 0.04)) * (vnoise(q, 0.1, seed + 6) > 0.74)
            a *= (1.0 - 0.18 * mole)[:, None]
            pores = cells(q, 0.0011, seed + 7)
            r = rough[sel] * (1.0 + 0.1 * fbm(q, 0.01, 2, seed + 8))
            if "nose" in L:   # oily T-zone
                tz = np.exp(-(np.linalg.norm(q - np.array(L["nose"], np.float32), axis=-1) / 0.035) ** 2)
                tz = np.maximum(tz, np.exp(-(np.linalg.norm(q - np.array(L.get("forehead", L["nose"]), np.float32), axis=-1) / 0.04) ** 2) * 0.7)
                r = r * (1.0 - 0.3 * tz)
            rough[sel] = np.clip(r, 0.25, 0.85)
            height_fns[lk] = (lambda qq, s=seed: -0.00007 * (1.0 - _smooth(cells(qq, 0.0018, s + 7), 0.0, 0.5)) + 0.00005 * fbm(qq, 0.005, 2, s + 9), sel,
                              bl(0.0018, sel))
        else:
            a *= (1.0 + 0.06 * vnoise(q * np.array([1.0, 1.0, 8.0]), 0.004, seed + 10))[:, None]
            rough[sel] = 0.32
            height_fns[lk] = (lambda qq, s=seed: 0.00006 * np.sin(qq[:, 0] * 900.0), sel, bl(0.007, sel))
        alb[sel] = a
    # cloth family (T10b: workwear). The weave's period is set by the texel size (four texels at least,
    # so it shows instead of fading out: a coarse canvas, a denim twill, knit ribs), per material:
    # cotton drill, waxed canvas, denim, wool, knit; faded where the sun and the wear reach (shoulders,
    # thighs and knees of denim, the edges), dirt at the hems, and the folds' occlusion deepened.
    curv = _cavity(G["NG"], valid)
    for lk, mult, amp in (("cloth", 4.0, 0.07), ("twill", 4.5, 0.1), ("denim", 4.5, 0.14), ("knit", 5.5, 0.1), ("canvas", 4.0, 0.12),
                          ("wool", 4.0, 0.05)):
        sel = region(lk)
        if not sel.any():
            continue
        q = p[sel]
        n = N[sel]
        a = alb[sel]
        per = float(np.median(ts[sel])) * mult
        slub = fbm(q * np.array([1.0, 1.0, 3.0]), 0.03, 3, seed + 20)
        a = a * (1.0 + (0.09 if lk in ("denim", "canvas") else 0.05) * slub[:, None])
        if lk in ("twill", "denim"):
            w = np.sin((q[:, 0] + q[:, 2] * 1.0 + q[:, 1]) / per * TAU)
        elif lk == "knit":
            w = np.sin(q[:, 2] / per * TAU) * np.sin((q[:, 0] + q[:, 1]) / (per * 1.5) * TAU)
        elif lk == "wool":
            w = fbm(q, per * 1.5, 2, seed + 24)
        else:
            w = np.sin(q[:, 2] / per * TAU) * np.sin((q[:, 0] - q[:, 1]) / per * TAU)
        a = a * (1.0 + amp * 0.5 * w[:, None])
        fade = _smooth(n[:, 2], 0.3, 0.9) * _smooth(q[:, 2], F.H * 0.55, F.H * 0.8)   # sun-faded shoulders
        a = a * (1.0 + 0.12 * fade[:, None])
        if lk == "denim":   # worn lighter on the thigh fronts and the knees, whiskers at the hips
            front = _smooth(-n[:, 1], 0.2, 0.8)
            legs = _smooth(q[:, 2], F.H * 0.12, F.H * 0.22) * (1.0 - _smooth(q[:, 2], F.H * 0.42, F.H * 0.5))
            wear = front * legs * (0.6 + 0.4 * fbm(q, 0.04, 2, seed + 25))
            a = a * (1.0 + 0.35 * wear[:, None] * np.array([1.0, 1.05, 1.1]))
        edge = np.clip(-curv[sel] * 3.0, 0.0, 1.0)   # convex edges and seams rubbed lighter
        a = a * (1.0 + 0.18 * edge[:, None])
        dirt = _smooth(-q[:, 2], -0.45, -0.05) * (0.6 + 0.4 * fbm(q, 0.05, 3, seed + 21))
        a = a * (1.0 - 0.32 * dirt[:, None] * np.array([1.0, 1.02, 1.1]))
        fold = np.clip(curv[sel] * 4.0, 0.0, 1.0)     # the inside of a fold
        ao[sel] = ao[sel] ** 1.6 * (1.0 - 0.35 * fold)
        grime = 1.0 - ao[sel]
        a = a * (1.0 - 0.3 * grime[:, None])
        stain = (fbm(q, 0.06, 3, seed + 22) > 0.45) * 0.12
        a = a * (1.0 - stain[:, None] * np.array([0.8, 0.9, 1.1]))
        # stitching along the recorded seams and round the hems
        st = np.zeros(len(q), np.float32)
        for poly in Film.seams:
            pts = np.array([tuple(v) for v in poly], np.float32)
            for k in range(len(pts) - 1):
                a0, b0 = pts[k], pts[k + 1]
                ab = b0 - a0
                ln = float(np.linalg.norm(ab))
                if ln < 1e-5:
                    continue
                t = np.clip(((q - a0) @ ab) / (ln * ln), 0.0, 1.0)
                d = np.linalg.norm(q - (a0 + t[:, None] * ab), axis=-1)
                for off in (0.006, -0.006):
                    near = np.exp(-((d - abs(off)) / 0.0011) ** 2)
                    dash = (np.sin((t * ln) / 0.0045 * TAU) > 0.1)
                    st = np.maximum(st, near * dash)
        for hz, cx, cy, hw, hd, hh_ in Film.hems:
            for off in (0.0, hh_):
                zz = hz + off
                near = np.exp(-((q[:, 2] - zz) / 0.0012) ** 2)
                ang = np.arctan2(q[:, 1] - cy, q[:, 0] - cx) * (hw + hd) * 0.5
                st = np.maximum(st, near * (np.sin(ang / 0.0045 * TAU) > 0.1))
        a = a * (1.0 - 0.18 * st[:, None])
        alb[sel] = a
        r = rough[sel] * (1.0 + 0.08 * slub)
        if lk == "canvas":   # waxed: smoother, a little sheen where it is not worn
            r = r * (0.82 + 0.18 * edge)
        rough[sel] = np.clip(r + 0.1 * dirt, 0.5 if lk == "canvas" else 0.55, 0.98)
        h_amp = {"denim": 0.00016, "twill": 0.00013, "canvas": 0.00014, "knit": 0.00018, "cloth": 0.0001, "wool": 0.00008}[lk]
        if lk in ("twill", "denim"):
            hf = (lambda qq, per=per, h_amp=h_amp: h_amp * np.abs(np.sin((qq[:, 0] + qq[:, 2] + qq[:, 1]) / per * math.pi)))
        elif lk == "knit":
            hf = (lambda qq, per=per, h_amp=h_amp: h_amp * np.abs(np.sin(qq[:, 2] / per * math.pi)) * np.abs(np.sin((qq[:, 0] + qq[:, 1]) / (per * 1.5) * TAU)))
        elif lk == "wool":
            hf = (lambda qq, per=per, h_amp=h_amp, s=seed: h_amp * fbm(qq, per * 1.5, 2, s + 24))
        else:
            hf = (lambda qq, per=per, h_amp=h_amp: h_amp * np.sin(qq[:, 2] / per * TAU) * np.sin((qq[:, 0] - qq[:, 1]) / per * TAU))
        height_fns[lk] = (hf, sel, 1.0)
        height_fns[lk + "_slub"] = (lambda qq, s=seed: 0.00015 * fbm(qq * np.array([1.0, 1.0, 3.0]), 0.03, 2, s + 20), sel, 1.0)
    # leather
    sel = region("leather")
    if sel.any():
        q = p[sel]
        grain = cells(q, 0.0016, seed + 30)
        crease = _smooth(cells(q, 0.018, seed + 31), 0.0, 0.08)
        a = alb[sel] * (1.0 - 0.08 * (1.0 - _smooth(grain, 0.2, 0.6)) * bl(0.0016, sel))[:, None]
        a = a * (0.85 + 0.15 * crease)[:, None]
        scuff = _smooth(fbm(q, 0.03, 3, seed + 32), 0.25, 0.6) * (1.0 - ao[sel])
        a = a * (1.0 + 0.35 * scuff)[:, None]
        alb[sel] = a
        rough[sel] = np.clip(0.45 + 0.2 * scuff + 0.1 * (1 - crease), 0.35, 0.8)
        height_fns["leather"] = (lambda qq, s=seed: -0.0001 * (1.0 - _smooth(cells(qq, 0.0016, s + 30), 0.0, 0.6)), sel, bl(0.0016, sel))
        height_fns["leather_crease"] = (lambda qq, s=seed: -0.0003 * (1.0 - _smooth(cells(qq, 0.018, s + 31), 0.0, 0.08)), sel, 1.0)
    # metal
    for lk in ("metal", "reflect", "plastic"):
        sel = region(lk)
        if not sel.any():
            continue
        q = p[sel]
        brush = vnoise(q * np.array([1.0, 1.0, 40.0]), 0.02, seed + 40)
        sc = np.zeros(len(q), np.float32)
        for k in range(3):
            dirn = np.array([math.cos(k * 2.1), math.sin(k * 2.1), 0.4 * k - 0.4], np.float32)
            dirn /= np.linalg.norm(dirn)
            x = q @ dirn
            sc = np.maximum(sc, (np.abs(np.sin(x / 0.0009 + 3.0 * vnoise(q, 0.01, seed + 41 + k))) > 0.995) * (vnoise(q, 0.02, seed + 44 + k) > 0.2))
        sc = sc * bl(0.003, sel)
        a = alb[sel] * (1.0 + 0.04 * brush[:, None]) * (1.0 + 0.25 * sc[:, None])
        a = a * (1.0 - 0.3 * (1.0 - ao[sel]))[:, None]
        alb[sel] = a
        base_r = {"metal": 0.32, "reflect": 0.3, "plastic": 0.45}[lk]
        rough[sel] = np.clip(base_r + 0.08 * brush - 0.15 * sc + 0.25 * (1.0 - ao[sel]), 0.12, 0.8)
    # rubber, wood, pads, claws, glass
    for lk, rr in (("rubber", 0.88), ("pad", 0.6), ("claw", 0.35), ("glass", 0.08), ("wood", 0.75)):
        sel = region(lk)
        if not sel.any():
            continue
        q = p[sel]
        if lk == "wood":
            g = np.sin((q[:, 0] + 0.3 * fbm(q, 0.02, 2, seed + 50)) / 0.004 * TAU)
            alb[sel] = alb[sel] * (0.9 + 0.1 * g)[:, None]
        else:
            alb[sel] = alb[sel] * (1.0 + 0.06 * fbm(q, 0.006, 3, seed + 51))[:, None]
        alb[sel] *= (1.0 - 0.3 * (1.0 - ao[sel]))[:, None]
        rough[sel] = rr
    # hair cap and fur: strands along the flow
    for lk in ("hair", "fur"):
        sel = region(lk)
        if not sel.any():
            continue
        q = p[sel]
        n = N[sel]
        if lk == "hair" and "c" in L:
            crown = np.array(L["c"], np.float32) + np.array([0, 0, float(L["head_R"].z)], np.float32)
            flow = q - crown
        elif lk == "fur" and Film.fur_flow is not None:   # T10b: the head's coat grows its own way
            flow = np.asarray(Film.fur_flow(q), np.float32)
        else:
            flow = np.tile(np.array([0.0, 0.6, -1.0], np.float32), (len(q), 1))
        flow = flow - n * (flow * n).sum(-1, keepdims=True)
        flow /= np.maximum(np.linalg.norm(flow, axis=-1, keepdims=True), 1e-6)
        across = np.cross(n, flow)
        u = (q * across).sum(-1)
        v = (q * flow).sum(-1)
        qq = np.stack([u / 0.0024, v / 0.016, (q * n).sum(-1) / 0.01], -1)
        strands = vnoise(qq, 1.0, seed + 60) * 0.6 + vnoise(qq * 2.3, 1.0, seed + 61) * 0.4
        a = alb[sel] * (0.82 + 0.18 * strands)[:, None]
        clump = fbm(q, 0.015, 2, seed + 62)
        a = a * (0.92 + 0.1 * clump)[:, None]
        a = a * (1.0 - 0.35 * (1.0 - ao[sel]))[:, None]
        alb[sel] = a
        rough[sel] = 0.62 if lk == "hair" else 0.78   # T10b: a matte cap under the strands (0.42 shone like a helmet)

        # T10b: the coat's markings on the tinted fur (the shader keeps them untinted: ORM blue)
        if lk == "fur" and Film.marks is not None:
            tinted = np.zeros(len(q), bool)
            for i, l in looks.items():
                if l == "fur" and names[i].split(".")[0] in ("Skin", "SkinEar"):
                    tinted |= (mid[sel] == i)
            if tinted.any():
                w_, col = Film.marks(q[tinted])
                det = (0.82 + 0.18 * strands[tinted])[:, None] * (1.0 - 0.35 * (1.0 - ao[sel][tinted]))[:, None]
                aa = a[tinted]
                aa = aa * (1.0 - w_[:, None]) + col * det * w_[:, None]
                a[tinted] = aa
                alb[sel] = a
                mm = metal[sel]
                mm[tinted] = w_
                metal[sel] = mm
        # fur strands need their direction: store for the normal pass
        if lk == "fur":
            fur_n = np.stack([(across * T[sel]).sum(-1), (across * B[sel]).sum(-1)], -1)
            Film._fur = (sel, fur_n, strands)
        else:
            Film._hairdir = (sel, np.stack([(across * T[sel]).sum(-1), (across * B[sel]).sum(-1)], -1), strands)
    # eyes: sclera, iris, limbal ring, pupil (painted from each eye's centre and forward axis)
    for lk in ("eye", "iris", "pupil"):
        sel = region(lk)
        if not sel.any() or not Film.eyes:
            continue
        q = p[sel]
        a = alb[sel]
        best = np.full(len(q), 1e9, np.float32)
        th = np.zeros(len(q), np.float32)
        ph = np.zeros(len(q), np.float32)
        icol = np.zeros((len(q), 3), np.float32)
        for (ctr, fwd, er, ic) in Film.eyes:
            c = np.array(ctr, np.float32)
            f = np.array(fwd, np.float32)
            d = q - c
            dist = np.linalg.norm(d, axis=-1)
            m = np.abs(dist - er) < best
            dn = d / np.maximum(dist[:, None], 1e-6)
            t = np.arccos(np.clip(dn @ f, -1, 1))
            up = np.array([0, 0, 1], np.float32)
            rt = np.cross(f, up)
            angle = np.arctan2(dn @ up, dn @ rt)
            best = np.where(m, np.abs(dist - er), best)
            th = np.where(m, t, th)
            ph = np.where(m, angle, ph)
            icol = np.where(m[:, None], np.array(ic, np.float32)[None, :] * 1.0, icol)
        iris_r = 0.5 if not Film.animal else 0.95
        pupil_r = 0.2 if not Film.animal else 0.5
        sclera = np.array([0.93, 0.89, 0.86], np.float32)[None, :] * (1.0 - 0.1 * _smooth(th, 1.0, 1.6)[:, None])
        horiz = np.abs(np.cos(ph))
        pink = _smooth(th, 0.8, 1.4) * horiz
        sclera = sclera * (1.0 - pink[:, None] * np.array([0.0, 0.2, 0.18]))
        vein = (np.abs(vnoise(np.stack([th * 30.0, ph * 4.0, np.zeros_like(th)], -1), 1.0, seed + 70)) < 0.06) * _smooth(th, 0.7, 1.3)
        sclera = sclera * (1.0 - 0.3 * vein[:, None] * np.array([0.0, 0.6, 0.6]))
        fib = 0.75 + 0.25 * vnoise(np.stack([ph * 18.0, th * 6.0, np.zeros_like(th)], -1), 1.0, seed + 71)
        ring = _smooth(th, iris_r * 0.82, iris_r)
        irisc = icol * fib[:, None] * (1.0 - 0.6 * ring[:, None]) * (1.0 + 0.4 * (1.0 - _smooth(th, pupil_r, pupil_r * 1.6)))[:, None]
        pupil = 1.0 - _smooth(th, pupil_r * 0.9, pupil_r)
        is_iris = 1.0 - _smooth(th, iris_r * 0.98, iris_r * 1.04)
        col = sclera * (1 - is_iris[:, None]) + irisc * is_iris[:, None]
        col = col * (1 - pupil[:, None]) + np.array([0.015, 0.012, 0.012], np.float32) * pupil[:, None]
        if not Film.animal:
            a = col / np.maximum(alb[sel], 0.05) * alb[sel] if lk != "eye" else col
        else:   # T10b: the animal eye is iris all over, with its pupil (a fox's is a vertical slit)
            sl = Film.eye_slit
            px = th * np.cos(ph) / max(1.0 - sl, 0.15)
            pz = th * np.sin(ph)
            pr = 0.42 if sl > 0 else 0.5
            pup = 1.0 - _smooth(np.sqrt(px * px + pz * pz), pr * 0.88, pr)
            limb = _smooth(th, 1.05, 1.35)
            a = (icol if lk == "eye" else alb[sel]) * fib[:, None] * (1.0 - 0.55 * limb[:, None])
            a = a * (1 - pup[:, None]) + np.array([0.012, 0.01, 0.01], np.float32)[None, :] * pup[:, None]
        alb[sel] = a
        rough[sel] = 0.04
    # dark shadow parts, glow, wet nose
    sel = region("nose")
    if sel.any():
        q = p[sel]
        alb[sel] = alb[sel] * (0.85 + 0.15 * _smooth(cells(q, 0.002, seed + 80), 0.1, 0.5))[:, None]
        rough[sel] = 0.12
        height_fns["nose"] = (lambda qq, s=seed: -0.00015 * (1.0 - _smooth(cells(qq, 0.002, s + 80), 0.05, 0.45)), sel, bl(0.002, sel))
    # ---- detail normals: height gradients along T and B (finite differences in 3D)
    det = np.zeros((res, res, 2), np.float32)
    eps = 0.00025
    for lk, (fn, sel, k) in height_fns.items():
        q = p[sel]
        h0 = fn(q)
        if np.isscalar(h0) or (hasattr(h0, "size") and h0.size == 1):
            continue
        ht = fn(q + T[sel] * eps)
        hb = fn(q + B[sel] * eps)
        det[sel, 0] += -(ht - h0) / eps * k
        det[sel, 1] += -(hb - h0) / eps * k
    for key in ("_fur", "_hairdir"):
        if hasattr(Film, key):
            sel, dirn, strands = getattr(Film, key)
            k = 0.35 if key == "_fur" else 0.25
            det[sel] += dirn * (strands[:, None] * k)
            delattr(Film, key)
    ng = G["NG"] * 2.0 - 1.0
    # bake outliers (a ray that hit another layer): far from their neighbourhood or nearly sideways -> the blurred value
    acc = np.zeros_like(ng)
    cnt = np.zeros(valid.shape, np.float32)
    for dy in (-2, -1, 0, 1, 2):
        for dx in (-2, -1, 0, 1, 2):
            sv = np.roll(np.roll(valid, dy, 0), dx, 1)
            acc += np.roll(np.roll(ng, dy, 0), dx, 1) * sv[..., None]
            cnt += sv
    blur = acc / np.maximum(cnt, 1.0)[..., None]
    bad = (np.linalg.norm(ng - blur, axis=-1) > 0.45) | (ng[..., 2] < 0.35)
    ng = np.where(bad[..., None], blur, ng)
    ng[..., 2] = np.maximum(ng[..., 2], 0.3)
    det = np.clip(det, -0.8, 0.8)
    nx = ng[..., 0] + det[..., 0]
    ny = ng[..., 1] + det[..., 1]
    nz = ng[..., 2]
    nl = np.sqrt(nx * nx + ny * ny + nz * nz) + 1e-6
    nrm = np.stack([nx / nl, ny / nl, nz / nl], -1) * 0.5 + 0.5
    nrm[~valid] = (0.5, 0.5, 1.0)
    alb = np.clip(alb, 0.0, 1.0)
    orm = np.stack([np.clip(ao, 0.0, 1.0), np.clip(rough, 0.03, 1.0), metal], -1)
    grown = dilate(valid[..., None].astype(np.float32), valid)[..., 0] > 0.5   # where the margin reaches
    alb = fill_background(dilate(alb, valid), grown)
    orm = fill_background(dilate(orm, valid), grown)
    nrm = fill_background(dilate(nrm, valid), grown)
    print(f"  textures synthesised in {time.time() - t0:.0f}s")
    return alb, orm, nrm


def save_png(arr, path, res=None, srgb=False):
    """arr (h, w, 3|4) floats 0..1 (row 0 = bottom, Blender's order) -> PNG."""
    h, w = arr.shape[:2]
    img = bpy.data.images.new(path.stem, w, h, alpha=arr.shape[2] == 4)
    img.colorspace_settings.name = "sRGB" if srgb else "Non-Color"
    a = arr if arr.shape[2] == 4 else np.concatenate([arr, np.ones((h, w, 1), np.float32)], -1)
    if srgb:   # linear albedo -> sRGB bytes
        rgb = a[..., :3]
        a = a.copy()
        a[..., :3] = np.where(rgb <= 0.0031308, rgb * 12.92, 1.055 * np.power(np.clip(rgb, 0, 1), 1 / 2.4) - 0.055)
        img.colorspace_settings.name = "Non-Color"   # write the bytes as they are
    img.pixels.foreach_set(a.astype(np.float32).ravel())
    img.filepath_raw = str(path)
    img.file_format = "PNG"
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save()
    bpy.data.images.remove(img)


IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="res://{res}"

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/uastc_level=0
compress/rdo_quality_loss=0.0
compress/hdr_compression=1
compress/normal_map={nm}
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/channel_remap/red=0
process/channel_remap/green=1
process/channel_remap/blue=2
process/channel_remap/alpha=3
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=1
"""


def write_import(path, normal=False):
    """Godot import settings of a texture: VRAM compressed (S3TC on desktop, ETC2 for the web on
    phones; the project imports both), mipmaps; normal maps as two-channel normal maps. Written only
    when missing or not compressed (Godot keeps the file and adds its uid and paths)."""
    imp = path.with_suffix(path.suffix + ".import")
    if imp.exists() and "compress/mode=2" in imp.read_text() and ("compress/normal_map=1" in imp.read_text()) == normal:
        return
    res = path.relative_to(C.ROOT / "game").as_posix()
    imp.write_text(IMPORT.format(res=res, nm=1 if normal else 0))


def downsample(a, k):
    h, w = a.shape[:2]
    return a.reshape(h // k, k, w // k, k, a.shape[2]).mean(axis=(1, 3))


# ================================================================== strand atlas (hair curves)
def render_strands(path, res=512):
    """strands.png: hair, fur, lash and brow strands as Blender hair curves rendered with Cycles
    (orthographic, transparent): luminance (root darker, a brightness per strand) and coverage."""
    C.reset()
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 24
    sc.render.film_transparent = True
    sc.render.resolution_x = sc.render.resolution_y = res
    sc.view_settings.view_transform = "Standard"
    rnd = random.Random(23)
    hc = bpy.data.hair_curves.new("Strands")
    strands = []

    def add(pts, r0, r1):
        strands.append((pts, r0, r1))
    # world y = texture v (Blender UVs: v = 0 is the bottom row). hair (x 0 .. 0.5): four clumps, roots at v ~ 0
    for col in range(4):
        x0 = col * 0.125
        for i in range(70 + col * 10):
            x = x0 + rnd.uniform(0.012, 0.113)
            top = rnd.uniform(0.0, 0.08)
            bot = rnd.uniform(0.75, 1.0)
            wav = rnd.uniform(-0.01, 0.01)
            pts = [(x + wav * math.sin(t * 5 + i) + (t ** 2) * rnd.uniform(-0.012, 0.012), top + (bot - top) * t) for t in np.linspace(0, 1, 8)]
            add(pts, rnd.uniform(0.0011, 0.0019), 0.0003)
    # fur tufts (x 0.5 .. 0.75), two rows
    for col in range(2):
        for row in range(2):
            x0, y0 = 0.5 + col * 0.125, row * 0.5
            for i in range(90):
                x = x0 + 0.0625 + rnd.gauss(0, 0.024)
                x = min(x0 + 0.115, max(x0 + 0.01, x))
                L = rnd.uniform(0.25, 0.46)
                tipx = x + (x - (x0 + 0.0625)) * 0.6 + rnd.uniform(-0.01, 0.01)
                pts = [(x + (tipx - x) * t, y0 + 0.02 + L * t) for t in np.linspace(0, 1, 6)]
                add(pts, rnd.uniform(0.0016, 0.0026), 0.0002)
    # lashes (x 0.75 .. 1, y 0 .. 0.5): roots along the bottom of the region, curling up
    for i in range(46):
        x = 0.76 + 0.23 * (i + rnd.uniform(0, 1)) / 46
        L = rnd.uniform(0.3, 0.44) * (1.0 - 0.5 * abs((x - 0.875) / 0.125) ** 2)
        pts = [(x + 0.03 * t * t, 0.02 + L * t) for t in np.linspace(0, 1, 6)]
        add(pts, 0.0026, 0.0004)
    # brows (x 0.75 .. 1, y 0.5 .. 1): short slanted hairs
    for i in range(160):
        x = 0.76 + rnd.uniform(0, 0.22)
        y = 0.52 + rnd.uniform(0.05, 0.42)
        L = rnd.uniform(0.05, 0.1)
        pts = [(x + L * t, y - L * 0.4 * t) for t in np.linspace(0, 1, 4)]
        add(pts, 0.0016, 0.0004)
    hc.add_curves([len(s[0]) for s in strands])
    pos = []
    rad = []
    for pts, r0, r1 in strands:
        n = len(pts)
        for k, (x, y) in enumerate(pts):
            pos.append((x, y, 0.0))
            rad.append(r0 + (r1 - r0) * (k / (n - 1)))
    hc.position_data.foreach_set("vector", np.array(pos, np.float32).ravel())
    ra = hc.attributes.get("radius") or hc.attributes.new("radius", "FLOAT", "POINT")
    ra.data.foreach_set("value", np.array(rad, np.float32))
    ob = bpy.data.objects.new("Strands", hc)
    sc.collection.objects.link(ob)
    m = bpy.data.materials.new("StrandLum")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    info = nt.nodes.new("ShaderNodeHairInfo")
    ramp = nt.nodes.new("ShaderNodeMapRange")
    nt.links.new(info.outputs["Intercept"], ramp.inputs[0])
    ramp.inputs[3].default_value = 0.72   # root a little darker
    ramp.inputs[4].default_value = 1.0
    mixr = nt.nodes.new("ShaderNodeMapRange")
    nt.links.new(info.outputs["Random"], mixr.inputs[0])
    mixr.inputs[3].default_value = 0.72
    mixr.inputs[4].default_value = 1.0
    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    nt.links.new(ramp.outputs[0], mul.inputs[0])
    nt.links.new(mixr.outputs[0], mul.inputs[1])
    nt.links.new(mul.outputs[0], em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    hc.materials.append(m)
    cam = bpy.data.cameras.new("Cam")
    cam.type = "ORTHO"
    cam.ortho_scale = 1.0
    co = bpy.data.objects.new("Cam", cam)
    co.location = (0.5, 0.5, 1.0)
    sc.collection.objects.link(co)
    sc.camera = co
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.filepath = str(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.render.render(write_still=True)
    print(f"[film] strands -> {path}")
