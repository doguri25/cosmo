"""City faces from the portrait head kit (v4.2 T10b: "도시 캐릭터들을 실사영화풍으로 더 다듬어줘").

The human city characters' heads are portraitkit.Head heads (T11): the same anthropometric skull,
brow, orbits, cheekbones, cheek fat, jaw, chin, nose, lips and lids as the story portraits, made into
game meshes and texture tiles here:

  * the game head (pk_head): a portraitkit.Head SDF (ears off, the eye hollows filled, the neck cut
    under the jaw) sampled along rays from a centre inside the head on a latitude-longitude grid,
    dense over the face (about 6.5k triangles); the eyeballs, a blinking upper lid, lash and brow
    cards, ears meshed from the kit's ear SDF, the hair cap and cards of the film kit on top. The
    colonist, trader and porter share ONE such head (NEUTRAL, the average of the citizens' faces), so
    one set of face tiles fits all three; Elena and Victor each get a head built from their own spec
    (Victor's is his T11 portrait's: gen_v42_portraits.CAST["npc_victor"]["head"]).
  * the face island: the grid's front 200 degrees (ears to ears, chin to crown) has its own UV
    parametrisation (FaceUV: longitude x latitude) and a small locked rectangle of the kind's atlas
    (UV1 = an affine map of FaceUV, so the mesh tangents equal the tangents the tiles were baked in).
  * the face tiles (bake_tiles): eight citizens (FACES) and the two NPCs, each a portraitkit.Head of
    its own meshed at about 1 mm, baked onto the game head's face island with Cycles: tangent normals
    (the variant's nose, brow, cheekbones, lids, lips and age folds over the shared low mesh),
    ambient occlusion and the portrait skin's base colour (portraitlook.skin_material: mottling,
    redness, freckles, moles, stubble, lips, the women's flush and lash line) divided by its tone, so
    the crowd's per-person skin tint still colours it. One atlas of 5 x 2 tiles of TILE px:
    textures/citizens/faces_albedo.png (sRGB ratio, A = AO) and faces_normal.png.

Frames: the portrait frame (metres, +Z up, the face toward -Y, the eye line at z = 0) is the game
frame up to a translation (to_game); scale 1, a real head.
Deterministic: fixed seeds; the ray tables are cached by spec in the temp directory.
"""
import hashlib
import json
import math
import pathlib
import tempfile

import bpy
import numpy as np
from mathutils import Vector

import common as C
import gen_v3_assets as V
import filmface_clean as CLEAN  # noqa: E402
import portraitkit as PK
import sdfkit as S
from charkit import Q, ell, smoothstep

ROOT = pathlib.Path(__file__).resolve().parents[2]
CACHE = pathlib.Path(tempfile.gettempdir()) / "exolens_pkhead"
TEX = ROOT / "game" / "assets" / "textures" / "citizens"
SPEC_JSON = ROOT / "game" / "data" / "city_faces.json"

TILE = 384                     # px per face tile
GRID = (5, 2)                  # tiles across, down: the eight citizens, then Victor and Elena
NPC_TILE = {"victor": 8, "elena": 9}
CUT_Z = -0.18                  # the head's own neck is cut here, inside the collar (portrait frame; T10c,
                               # was -0.14 under the chin, a seam in sight); the body's neck carries the
                               # kit neck's sections on down to the shoulders. The face tiles were baked
                               # with -0.14: only their neck rows differ, and those the shader takes from
                               # the kind's bake (crowd_film: the tile's lower edge)
CUT_Z_PART = -0.14             # T10c: the neck below this belongs to the body's part (the head part ends here)
CENTRE = np.array([0.0, 0.010, -0.012])
RE = np.array([0.077, 0.100, 0.132])    # the ray parametrisation's ellipsoid (directions only)
ISLAND = 100.0                 # the face island: this many degrees either side of the front
FACE_RECT = (0.0, 0.0, 0.17, 0.17)   # the face island's locked rectangle in a kind's atlas (Blender UV)
HEAD_HH = 0.232                # the head height these heads are (chin to crown): FilmFig's hh for these kinds
PK_KINDS = ("colonist", "trader", "porter", "elena", "victor")
EYE_RECESS = 0.0016            # the grid sits this far inside the eyeball in the eye opening

# ------------------------------------------------------------------ the faces
# the citizens' shared head: the average of the eight faces below (sex and age half way)
NEUTRAL = dict(fem=0.5, woman=0.5, age=0.4, W=1.0, D=0.99, forehead=0.45, brow=0.85, orbit=0.98, cheekbone=1.1,
               cheek_fat=0.55, fat=0.5, jaw=0.98, jaw_angle=0.9, chin=0.97, chin_w=0.95, nose=0.99, nose_w=1.06,
               bridge=0.88, hump=0.12, nose_tip=1.0, nose_proj=0.95, lips=1.04, lip_lo=1.08, eye_open=0.94, lid=0.4,
               epi=0.13, tilt=0.0012)

# eight people of the colony (age, sex, ancestry by anthropometric cues; no make-up, no caricature).
# tone: the sRGB skin the bake paints with (only its ratio is kept: the crowd's tint gives the colour)
FACES = [
    dict(name="m30_north", tone=(0.86, 0.67, 0.55), skin=dict(moles=0.4, freckles=0.15, stubble=0.45, oily=0.5),
         head=dict(age=0.3, W=0.98, D=1.02, forehead=0.55, brow=1.1, orbit=1.05, cheekbone=1.05, cheek_fat=0.35, fat=0.4, jaw=1.05,
                   jaw_angle=1.15, jaw_def=1.2, chin=1.05, chin_proj=1.05, nose=1.08, nose_w=0.95, bridge=1.15, hump=0.25,
                   nose_tip=0.95, lips=0.9, lip_up=0.85, eye_open=0.95, lid=0.55, tilt=0.0008)),
    dict(name="m55_west_african", tone=(0.55, 0.38, 0.27), skin=dict(moles=0.3, stubble=0.35, oily=0.6),
         head=dict(age=0.62, W=1.05, D=1.0, forehead=0.6, brow=1.05, cheekbone=1.1, cheek_fat=0.65, fat=0.7, jaw=1.1, jaw_def=0.8,
                   chin_w=1.15, nose=1.0, nose_w=1.35, bridge=0.7, nose_tip=1.2, nose_up=0.1, nose_proj=0.95, lips=1.25, lip_up=1.2,
                   lip_lo=1.25, mouth_w=1.1, eye_open=0.95, lid=0.4)),
    dict(name="m20_east_asian", tone=(0.84, 0.66, 0.51), skin=dict(moles=0.3, stubble=0.15, oily=0.5),
         head=dict(age=0.12, fem=0.1, W=1.02, D=0.96, H=0.98, forehead=0.4, brow=0.8, orbit=0.85, cheekbone=1.2, cheek_fat=0.6,
                   fat=0.5, chin=0.95, nose=0.92, nose_w=1.05, bridge=0.6, nose_proj=0.85, lip_lo=1.05, eye_open=0.85,
                   tilt=0.0016, lid=0.2, epi=0.45)),
    dict(name="m65_mediterranean", tone=(0.72, 0.53, 0.40), skin=dict(moles=0.8, stubble=0.35, oily=0.35),
         head=dict(age=0.88, W=0.98, D=1.04, H=1.01, forehead=0.65, brow=1.2, orbit=1.15, temple=1.3, cheekbone=1.1, cheek_fat=0.3,
                   fat=0.35, chin=1.05, face_h=1.03, nose=1.15, nose_w=1.05, bridge=1.2, hump=0.6, nose_tip=1.05, nose_up=-0.3,
                   nose_proj=1.1, lips=0.85, lip_up=0.75, eye_open=0.85, lid=0.2, tilt=-0.0004, ear=1.1)),
    dict(name="w30_north", tone=(0.90, 0.72, 0.60), lip=(0.78, 0.45, 0.44), skin=dict(freckles=0.3, moles=0.3, flush=0.45, lashline=0.5),
         head=dict(fem=1.0, woman=1.0, age=0.3, W=0.97, D=0.98, forehead=0.3, brow=0.55, orbit=0.95, cheekbone=1.1, cheek_h=0.002,
                   cheek_fat=0.6, fat=0.45, jaw=0.92, jaw_angle=0.65, chin=0.92, chin_w=0.85, nose=0.92, nose_w=0.9, nose_tip=0.9,
                   nose_up=0.15, lips=1.08, lip_lo=1.12, bow=1.25, eye_w=1.02, tilt=0.002, lid=0.6)),
    dict(name="w55_latin", tone=(0.76, 0.56, 0.42), lip=(0.66, 0.40, 0.38), skin=dict(moles=0.5, flush=0.3, lashline=0.4, oily=0.45),
         head=dict(fem=1.0, woman=1.0, age=0.6, forehead=0.4, brow=0.6, cheekbone=1.05, cheek_fat=0.75, fat=0.7, jaw=0.98, jaw_angle=0.8,
                   chin=0.95, nose_w=1.12, bridge=0.85, nose_tip=1.1, lips=1.05, eye_open=0.92, lid=0.4)),
    dict(name="w20_east_asian", tone=(0.90, 0.74, 0.61), lip=(0.80, 0.46, 0.46), skin=dict(moles=0.4, flush=0.5, lashline=0.6, oily=0.4),
         head=dict(fem=1.0, woman=1.0, age=0.08, W=0.96, D=0.95, forehead=0.2, brow=0.45, orbit=0.85, cheekbone=1.05, cheek_fat=0.85,
                   fat=0.5, jaw=0.92, jaw_angle=0.6, chin=0.88, chin_w=0.82, nose=0.88, nose_w=0.96, bridge=0.6, nose_tip=0.9,
                   nose_up=0.2, nose_proj=0.8, lips=1.05, lip_lo=1.12, bow=1.2, eye_open=0.95, tilt=0.0018, lid=0.25, epi=0.6)),
    dict(name="w40_east_african", tone=(0.50, 0.34, 0.25), lip=(0.42, 0.26, 0.24), skin=dict(moles=0.3, flush=0.25, lashline=0.6, oily=0.55),
         head=dict(fem=1.0, woman=1.0, age=0.4, W=0.96, H=1.01, forehead=0.3, brow=0.65, orbit=1.05, cheekbone=1.2, cheek_h=0.003,
                   cheek_fat=0.55, fat=0.4, jaw=0.9, chin=0.95, chin_w=0.8, face_h=1.02, nose=0.98, nose_w=1.1, bridge=0.95, hump=0.15,
                   nose_tip=0.95, lips=1.15, lip_up=1.1, lip_lo=1.2, eye_w=1.04, lid=0.55, tilt=0.0015)),
]
# which faces a kind's people may have (the porters: mostly men, the burly figure)
FACE_SETS = {"colonist": [0, 1, 2, 3, 4, 5, 6, 7], "trader": [0, 1, 2, 3, 4, 5, 6, 7], "porter": [0, 1, 2, 3, 5, 7]}

# 엘레나 국장, in her forties: an oval face with high cheekbones, a straight nose, a calm firm mouth
ELENA = dict(name="elena", tone=(0.86, 0.68, 0.56), lip=(0.70, 0.40, 0.38), skin=dict(moles=0.4, flush=0.3, lashline=0.55, freckles=0.1),
             head=dict(fem=1.0, woman=1.0, age=0.5, W=0.97, D=0.98, forehead=0.35, brow=0.6, cheekbone=1.15, cheek_h=0.002, cheek_fat=0.5,
                       fat=0.42, jaw=0.95, jaw_angle=0.75, chin=0.97, chin_w=0.85, nose=0.97, nose_w=0.92, bridge=1.05, nose_tip=0.9,
                       nose_proj=0.97, lip_lo=1.05, bow=1.2, eye_open=0.95, lid=0.5, tilt=0.0015, ear=0.95, neck=0.95))


def victor_spec():
    """Victor's face is his story portrait's (T11): gen_v42_portraits.CAST["npc_victor"], read, not copied."""
    import gen_v42_portraits as G
    c = G.CAST["npc_victor"]
    return dict(name="victor", tone=tuple(c["tone"]), skin=dict(c.get("skin", {}), stubble=c.get("stubble", 0.0)), head=dict(c["head"]))


def npc_spec(kind):
    return victor_spec() if kind == "victor" else ELENA


def head_spec(kind):
    """The game head's spec for a kind: the NPCs their own, the citizens the shared NEUTRAL."""
    return npc_spec(kind)["head"] if kind in NPC_TILE else NEUTRAL


HEADS_JSON = SPEC_JSON.parent / "city_heads.json"


def head_grid():
    """The head grid a face tile is a tangent-space map for (T10c): a tile baked against one grid and laid
    on another lands its corrections in the wrong places (white streaks on the cheeks, nose, lips, chin)."""
    return {"row_step": ROW_STEP, "front_cols": FRONT_COLS, "cut_z": CUT_Z, "v_neck": V_NECK, "island": ISLAND}


def write_heads_json():
    """game/data/city_heads.json: the head grid the game's heads are built on (written with the characters;
    city_faces.json's head_grid is written with the tiles, the two must agree)."""
    HEADS_JSON.write_text(json.dumps({"head_grid": head_grid()}, indent=1, sort_keys=True) + "\n")


def mouth_corners_fuv(spec):
    """FaceUV (u, v) of the mouth's corners of a face spec: the kit's modiolus, where the bake leaves a
    small knob that the key light turns into a white spot (v4.3 #22: filmface_clean smooths it)."""
    s = dict(spec["head"])
    h = PK.Head(**dict(s, ear=0))
    mw = s.get("mouth_w", 1.0) * 1.06 * (1.0 - 0.05 * s.get("fem", 0.0))
    R = rows(False)
    v0, v1 = R[1], R[-2]
    out = []
    for side in (1, -1):
        q = (np.array([side * 0.0285 * mw, -0.089, h.mouth_z - 0.001]) - CENTRE) / RE
        az = math.atan2(q[1], q[0])
        v = (1.0 + q[2] / np.linalg.norm(q)) * 0.5
        out.append([round(c, 5) for c in _fuv(az, v, v0, v1)])
    return out


def tile_specs():
    """(tile, the face's spec) of every tile in the atlas."""
    return [(k, f) for k, f in enumerate(FACES)] + [(NPC_TILE[n], npc_spec(n)) for n in NPC_TILE]


def write_spec_json():
    """game/data/city_faces.json: what the game and its tests read about the faces (tiles, sets, the
    face rectangle, the specs the heads were built from, the head grid the tiles were baked against)."""
    data = {"tile": TILE, "grid": list(GRID), "rect": list(FACE_RECT), "npc_tile": NPC_TILE, "sets": FACE_SETS, "head_grid": head_grid(),
            "mouth_corners": {str(k): mouth_corners_fuv(f) for k, f in tile_specs()},
            "faces": [{"name": f["name"], "head": f["head"]} for f in FACES], "neutral": NEUTRAL,
            "npcs": {k: {"head": npc_spec(k)["head"]} for k in NPC_TILE}}
    SPEC_JSON.write_text(json.dumps(data, indent=1, sort_keys=True) + "\n")


# ------------------------------------------------------------------ the head as rays
def _dirs(az, v):
    ph = np.arccos(np.clip(1.0 - 2.0 * v, -1.0, 1.0))
    d = np.stack([np.cos(az) * np.sin(ph) * RE[0], np.sin(az) * np.sin(ph) * RE[1], -np.cos(ph) * RE[2]], -1)
    return d / np.linalg.norm(d, axis=-1, keepdims=True)


def _az_v(d):
    """The (azimuth, v) of directions d (inverse of _dirs)."""
    q = d / RE
    q = q / np.linalg.norm(q, axis=-1, keepdims=True)
    az = np.arctan2(q[..., 1], q[..., 0])
    v = (1.0 + q[..., 2]) * 0.5
    return az, v


class PKHead:
    """A portraitkit.Head as a game head: the closed SDF (ears off, the eye hollows filled with the
    eyeballs, the neck cut under the jaw) and its surface along rays from CENTRE."""

    def __init__(self, spec):
        self.spec = dict(spec)
        self.h = PK.Head(**dict(spec, ear=0))
        self.full = PK.Head(**spec)
        self.eyes = [np.array([s * self.h.eye[0], self.h.eye[1], self.h.eye[2]]) for s in (1, -1)]
        self.R_eye = self.h.R_eye
        self._table = None

    def sdf(self, p, eye_r=None, cut=CUT_Z):
        d = self.h.sdf(p)
        r = self.R_eye + 0.0004 if eye_r is None else eye_r
        for e in self.eyes:
            d = np.minimum(d, S.sph(p, e, r))
        return np.maximum(d, cut - p[:, 2])

    def rays(self, dirs, step=0.0015, r1=0.24):
        """Distance from CENTRE along each unit ray to the first exit from the head (the innermost
        surface: overhangs such as the nose tip stay, nothing behind them is skipped)."""
        n = len(dirs)
        lo = np.zeros(n)
        hi = np.full(n, r1)
        found = np.zeros(n, bool)
        t = step
        while t < r1 and not found.all():
            idx = np.nonzero(~found)[0]
            d = self.sdf(CENTRE + dirs[idx] * t)
            out = d > 0
            hit = idx[out]
            hi[hit] = t
            lo[hit] = t - step
            found[hit] = True
            t += step
        for _ in range(14):
            m = (lo + hi) * 0.5
            d = self.sdf(CENTRE + dirs * m[:, None])
            inside = d < 0
            lo = np.where(inside, m, lo)
            hi = np.where(inside, hi, m)
        r = (lo + hi) * 0.5
        # in the eye opening the grid sits inside the game's eyeball
        p = CENTRE + dirs * r[:, None]
        for e in self.eyes:
            de = np.linalg.norm(p - e, axis=1)
            on = de < self.R_eye + 0.0009
            if on.any():
                q = e + (p[on] - e) / de[on, None] * (self.R_eye - EYE_RECESS)
                r[on] = np.linalg.norm(q - CENTRE, axis=1)
        return r

    def hrays(self, origins, dirs, step=0.0015, r1=0.12):
        """Distance along horizontal rays from points on the neck's axis to the first way out."""
        n = len(dirs)
        lo = np.zeros(n)
        hi = np.full(n, r1)
        found = np.zeros(n, bool)
        t = step
        while t < r1 and not found.all():
            idx = np.nonzero(~found)[0]
            d = self.sdf(origins[idx] + dirs[idx] * t)
            hit = idx[d > 0]
            hi[hit] = t
            lo[hit] = t - step
            found[hit] = True
            t += step
        for _ in range(14):
            m = (lo + hi) * 0.5
            inside = self.sdf(origins + dirs * m[:, None]) < 0
            lo = np.where(inside, m, lo)
            hi = np.where(inside, hi, m)
        return (lo + hi) * 0.5

    def table(self, na=360, nv=181):
        """Surface distances on a (v, az) table (cached on disk by spec)."""
        if self._table is not None:
            return self._table
        key = hashlib.sha1(json.dumps([sorted(self.spec.items()), na, nv, CUT_Z, list(CENTRE), list(RE), EYE_RECESS],
                                      default=str).encode()).hexdigest()[:16]
        path = CACHE / f"pkhead_{key}.npy"
        if path.exists():
            t = np.load(path)
        else:
            az = np.linspace(-math.pi, math.pi, na, endpoint=False)
            v = np.linspace(0.0, 1.0, nv)
            A, Vv = np.meshgrid(az, v)
            t = self.rays(_dirs(A.ravel(), Vv.ravel())).reshape(nv, na)
            CACHE.mkdir(parents=True, exist_ok=True)
            np.save(path, t)
        self._table = t
        return t

    def radius(self, az, v):
        """Bilinear lookup of the table (az wraps, v clamps)."""
        t = self.table()
        nv, na = t.shape
        x = (np.asarray(az) + math.pi) / (2 * math.pi) * na
        y = np.clip(np.asarray(v), 0.0, 1.0) * (nv - 1)
        x0 = np.floor(x).astype(int)
        y0 = np.clip(np.floor(y).astype(int), 0, nv - 2)
        fx, fy = x - x0, y - y0
        x0 %= na
        x1 = (x0 + 1) % na
        a = t[y0, x0] * (1 - fx) + t[y0, x1] * fx
        b = t[y0 + 1, x0] * (1 - fx) + t[y0 + 1, x1] * fx
        return a * (1 - fy) + b * fy

    def point(self, az, v, exact=False):
        d = _dirs(np.asarray(az, float), np.asarray(v, float))
        r = self.rays(d.reshape(-1, 3)).reshape(d.shape[:-1]) if exact else self.radius(az, v)
        return CENTRE + d * np.asarray(r)[..., None]

    def toward(self, p):
        """The surface point on the ray from CENTRE through p (portrait frame)."""
        az, v = _az_v(np.asarray(p, float) - CENTRE)
        return self.point(az, v, exact=True)

    def chin_z(self):
        return float(self.point(-math.pi / 2, 0.16, exact=True)[2])


# ------------------------------------------------------------------ the grid
ROW_STEP = 0.0125              # the face rows' spacing (rows()); T10b baked its tiles with 0.011
FRONT_COLS = 32                # the face's columns (cols()); T10b: 36
V_NECK = 0.16                  # rows under this go round the neck (horizontal rays from its axis)
NECK_Y = 0.026                 # the neck's axis (portrait frame)


def rows(lod):
    if lod:
        return [0.0, 0.08, 0.15, 0.22, 0.28, 0.33, 0.38, 0.43, 0.48, 0.53, 0.58, 0.64, 0.7, 0.77, 0.84, 0.91, 0.96, 1.0]
    r = [0.0, 0.035, 0.07, 0.1, 0.13, 0.16, 0.19, 0.215]
    v = 0.24
    while v < 0.625:   # T10c: 0.0125 (was 0.011): the clothes took the triangles; the face's detail is in its tile
        r.append(round(v, 4))
        v += ROW_STEP
    r += [0.645, 0.67, 0.695, 0.72, 0.745, 0.77, 0.8, 0.83, 0.86, 0.89, 0.92, 0.95, 0.975, 1.0]
    return r


def cols(lod):
    """Azimuths (rad, front = -pi/2), dense over the face, with columns at the island's edges."""
    front, back = (12, 6) if lod else (FRONT_COLS, 10)
    out = []
    for i in range(front + 1):   # -160 .. -20 degrees, denser toward the middle
        u = -1.0 + 2.0 * i / front
        out.append(-90.0 + 70.0 * math.copysign(abs(u) ** 1.25, u))
    side = [-90 - ISLAND, -90 - 85.0] if lod else [-90 - ISLAND, -90 - 90.0, -90 - 80.0]
    out = side + out + [-180.0 - a for a in reversed(side)]
    a0, a1 = -90 + ISLAND, 270 - ISLAND   # the back, evenly
    out += [a0 + (a1 - a0) * (k + 1) / (back + 1) for k in range(back)]
    return [math.radians(a) for a in out]


def _fuv(az, v, v0, v1):
    """FaceUV of a grid point of the island: longitude (warped: the face gets more texels than the
    sides) x latitude, both 0 .. 1."""
    a = (math.degrees(az) + 90.0) / ISLAND
    a = max(-1.0, min(1.0, a))
    u = 0.5 + 0.5 * (1.3 * a - 0.3 * a ** 3)
    return (u, (v - v0) / (v1 - v0))


def grid(head, lod=False):
    """The head grid (portrait frame): verts (N, 3) and per face (vertex indices, FaceUV per corner or
    None outside the island, lip flag)."""
    R, A = rows(lod), cols(lod)
    nA = len(A)
    inner = R[1:-1]
    AA, VV = np.meshgrid(np.array(A), np.array(inner))
    pts = head.point(AA.ravel(), VV.ravel(), exact=True).reshape(len(inner), nA, 3)
    # under the jaw the head is not star-shaped from CENTRE (the chin hangs over the throat): the rows
    # below V_NECK go round the neck instead, on horizontal rays from its axis, from a clean ring at the
    # cut up to the first radial row (the submental surface closes between them, no holes, no rags)
    k = next(i for i, v in enumerate(inner) if v >= V_NECK)
    if k > 0:
        dirs = np.stack([np.cos(np.array(A)) * RE[0], np.sin(np.array(A)) * RE[1], np.zeros(nA)], -1)
        dirs /= np.linalg.norm(dirs, axis=1, keepdims=True)
        for i in range(k):
            t = (i / k) ** 0.85
            zz = (CUT_Z + 0.0005) + (pts[k, :, 2] - 0.004 - (CUT_Z + 0.0005)) * t
            o = np.stack([np.zeros(nA), np.full(nA, NECK_Y), zz], -1)
            pts[i] = o + dirs * head.hrays(o, dirs)[:, None]
    bottom = np.array([0.0, NECK_Y, CUT_Z])
    top = head.point(np.array([-math.pi / 2]), np.array([R[-1]]), exact=True)[0]
    verts = [bottom] + [pts[i, j] for i in range(len(inner)) for j in range(nA)] + [top]
    vid = lambda i, j: 1 + i * nA + (j % nA)   # noqa: E731
    top_id = len(verts) - 1
    lip = head.h.regions(np.array(verts))["lip"]
    faces = []
    a_lo, a_hi = math.radians(-90 - ISLAND) - 1e-6, math.radians(-90 + ISLAND) + 1e-6
    v0, v1 = inner[0], inner[-1]
    # T10c: no cap under the neck (it pulled the lowest ring's normals down: a dark line over the
    # body's neck); the neck goes on inside the body's
    for i in range(len(inner) - 1):
        for j in range(nA):
            q = (vid(i, j), vid(i, j + 1), vid(i + 1, j + 1), vid(i + 1, j))
            ja, jb = A[j], A[(j + 1) % nA]
            isl = a_lo <= ja <= a_hi and a_lo <= jb <= a_hi and jb > ja
            fuv = None
            if isl:
                fuv = [_fuv(ja, inner[i], v0, v1), _fuv(jb, inner[i], v0, v1), _fuv(jb, inner[i + 1], v0, v1), _fuv(ja, inner[i + 1], v0, v1)]
            faces.append((q, fuv, float(np.mean([lip[k] for k in q])) > 0.5))
    for j in range(nA):
        faces.append(((vid(len(inner) - 1, j), vid(len(inner) - 1, j + 1), top_id), None, False))
    return np.array(verts), faces


# ------------------------------------------------------------------ the game head
class Frame:
    """Portrait frame -> game frame (a translation): the chin on F.chin, the neck over the body's."""

    def __init__(self, F, head):
        self.o = np.array([0.0, 0.02 * F.H - 0.027, F.chin - head.chin_z()])

    def __call__(self, p):
        q = np.asarray(p, float) + self.o
        return Vector(q) if q.ndim == 1 else [Vector(x) for x in q]

    def back(self, p):
        return np.asarray(p, float) - self.o


def _decimated(verts, quads, target):
    """(verts, tris) of a quad mesh collapsed to about `target` triangles (Blender's decimate)."""
    me = bpy.data.meshes.new("_dec")
    me.from_pydata([tuple(v) for v in verts], [], [tuple(int(i) for i in q) for q in quads])
    ob = bpy.data.objects.new("_dec", me)
    bpy.context.scene.collection.objects.link(ob)
    me.calc_loop_triangles()
    n = len(me.loop_triangles)
    m = ob.modifiers.new("d", "DECIMATE")
    m.ratio = min(1.0, target / max(n, 1))
    dg = bpy.context.evaluated_depsgraph_get()
    ev = ob.evaluated_get(dg)
    em = ev.to_mesh()
    em.calc_loop_triangles()
    vs = [tuple(v.co) for v in em.vertices]
    ts = [tuple(t.vertices) for t in em.loop_triangles]
    ev.to_mesh_clear()
    bpy.data.objects.remove(ob, do_unlink=True)
    bpy.data.meshes.remove(me)
    return vs, ts


def pk_ears(mb, head, to_game, mat, lod):
    """The kit's ears (portraitkit.Head._ear), meshed and collapsed to a game budget."""
    if head.spec.get("ear", 1.0) <= 0:
        return {}
    full = head.full
    ec = full.ear_c
    out = {}
    if lod:
        for s, nm in ((1, "l"), (-1, "r")):
            c = np.array([s * ec[0], ec[1], ec[2]])
            ell(mb, to_game(c + np.array([s * 0.002, 0.003, 0.0])), (0.008, 0.016, 0.03), mat, seg=6, rings=4)
            out["ear_" + nm] = to_game(c)
        return out
    lo = ec - np.array([0.03, 0.04, 0.045])
    hi = ec + np.array([0.035, 0.04, 0.045])
    verts, quads = S.mesh_sdf(lambda p: full._ear(p), lo, hi, 0.0016, smooth=2)
    # keep what stands out of the head (the root inside the skull is never seen)
    vs, ts = _decimated(verts, quads, Q.n(170, 60))
    vs = np.array(vs)
    keep = head.sdf(vs) > -0.004
    for s, nm in ((1, "l"), (-1, "r")):
        w = vs * np.array([s, 1.0, 1.0])
        tris = [t for t in ts if keep[list(t)].any()]
        if s < 0:
            tris = [t[::-1] for t in tris]
        used = sorted({i for t in tris for i in t})
        remap = {o: k for k, o in enumerate(used)}
        mb.add([to_game(w[i]) for i in used], [tuple(remap[i] for i in t) for t in tris], mat)
        out["ear_" + nm] = to_game(np.array([s * ec[0], ec[1], ec[2]]))
    return out


def pk_head(mb, F, S_, M, kind):
    """The game head of kind `kind` (film / far build): the PKHead grid with the face island's
    FaceUV recorded on the MB (mb.fuv: face index -> corner UVs), eyes, the blinking upper lid, lash and
    brow cards, ears, the film kit's hair (and beard); landmarks for the bake and the rig."""
    import filmkit as FK
    from filmkit import Film
    lod = Q.lod
    spec = head_spec(kind)
    head = PKHead(spec)
    to_game = Frame(F, head)
    verts, faces = grid(head, lod)
    base = len(mb.v)
    gv = to_game(verts)
    skin, lip = M["skin"], M.get("lip", M["skin"])
    fl = []
    fm = []
    fuvs = {}
    first = len(mb.f)
    for k, (q, fuv, is_lip) in enumerate(faces):
        fl.append(q)
        fm.append(lip if is_lip else skin)
        if fuv is not None:
            fuvs[first + k] = fuv
    mb.add(gv, fl, fm)
    if not hasattr(mb, "fuv"):
        mb.fuv = {}
    mb.fuv.update(fuvs)
    Film.land["pk_rng"] = (base, len(verts))
    # ---- eyes: eyeball with a cornea bulge (iris and pupil painted by the bake), the upper lid that
    # blinks (hidden inside the head's lid while open), lashes, brows
    er = head.R_eye
    out = {}
    lid_m = M.get("lid", skin)
    for s, nm in ((1, "l"), (-1, "r")):
        e = head.eyes[0 if s > 0 else 1]
        ctr = to_game(e)
        fwd = Vector((s * 0.05, -1.0, 0.0)).normalized()
        start = len(mb.v)
        ell(mb, ctr, (er, er, er), M["white"], seg=12 if not lod else 9, rings=9 if not lod else 6)   # T10c: lighter (behind the lids)
        for k in range(start, len(mb.v)):
            d = (mb.v[k] - ctr).normalized()
            t = d.dot(fwd)
            if t > 0.84:
                mb.v[k] = mb.v[k] + d * er * 0.07 * smoothstep(0.84, 0.98, t)
        if lod:
            ell(mb, ctr + fwd * er * 0.9, (er * 0.48, er * 0.16, er * 0.48), M["iris"], seg=8, rings=3)
            ell(mb, ctr + fwd * er * 1.0, (er * 0.2, er * 0.07, er * 0.2), M["pupil"], seg=6, rings=3)
        Film.eyes.append((ctr.copy(), fwd, er, tuple(M["iris"].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value)[:3]))
        side, up = Vector((s, 0, 0)), Vector((0, 0, 1))

        def on_eye(al, el, r, ctr=ctr, fwd=fwd, side=side, up=up):
            al, el = math.radians(al), math.radians(el)
            return ctr + (fwd * math.cos(el) * math.cos(al) + side * math.cos(el) * math.sin(al) + up * math.sin(el)) * r
        top = head.h.fissure["top"][1]
        peak = math.degrees(math.asin(min(0.95, max(0.1, top / er)))) + 1.0

        def margin(al):
            t = max(-1.0, min(1.0, (al - 3.0) / (70.0 if al > 0 else 62.0)))
            return peak * math.cos(t * math.pi / 2) ** 0.7 - 2.0 * abs(t)
        if not lod:   # the upper lid band: from the margin up into the socket; the Lid bone turns it down
            na, ne = 14, 5
            lv, lf = [], []
            for a_i in range(na + 1):
                al = -74 + 150 * a_i / na
                m0 = margin(al)
                for e_i in range(ne + 1):
                    t = e_i / ne
                    lv.append(on_eye(al, m0 + (78.0 - m0) * t, er * (1.035 + 0.03 * t)))
            for a_i in range(na):
                for e_i in range(ne):
                    q0 = a_i * (ne + 1) + e_i
                    q1 = q0 + ne + 1
                    quad = (q0, q1, q1 + 1, q0 + 1)
                    lf.append(quad if s > 0 else tuple(reversed(quad)))
            mb.add(lv, lf, lid_m)
        lid_pts = [on_eye(al, margin(al) + 2.0, er * 1.13) for al in (-56, -28, 2, 32, 64)]
        if FK.film():
            FK.lash_card(lid_pts, fwd, s, er, M)
        # brows over the brow ridge (the kit's brow band), a tube and cards
        bz = (0.0135, 0.0185, 0.0165) if head.spec.get("woman", 0) < 0.5 else (0.0145, 0.0205, 0.018)
        bp = [to_game(head.toward(np.array([[s * xx, e[1] - 0.03, zz]]))[0] + np.array([0.0, -0.0008, 0.0]))
              for xx, zz in zip((0.012, 0.031, 0.05), bz)]
        bw = 0.75
        V.tube(mb, V.smooth(bp, 2), [0.22 * er * bw, 0.3 * er * bw, 0.28 * er * bw, 0.2 * er * bw, 0.07 * er * bw], M["brow"], n=5, sx=0.36,
               up=(0, -1, 0))
        if FK.film():
            FK.brow_cards(bp, s, er, S_, M)
        out["eye_" + nm] = ctr
    out.update(pk_ears(mb, head, to_game, skin, lod))
    # landmarks (portrait frame -> game)
    h = head.h
    lm = {"nose": h.tip, "mouth": np.array([0.0, h.yb_m - 0.004, h.mouth_z]), "chin": np.array([0.0, -0.075, -0.108]),
          "cheek_l": np.array([0.045, -0.075, -0.025]), "cheek_r": np.array([-0.045, -0.075, -0.025]),
          "forehead": np.array([0.0, -0.09, 0.05]), "nostril_l": h.tip + np.array([0.011, 0.012, -0.007]),
          "nostril_r": h.tip + np.array([-0.011, 0.012, -0.007]), "corner_l": np.array([0.025, -0.09, h.mouth_z]),
          "corner_r": np.array([-0.025, -0.09, h.mouth_z])}
    for k, p in lm.items():
        out[k] = to_game(head.toward(np.array([p]))[0])
    c = to_game(CENTRE)
    R = Vector(tuple(RE))

    def shape(p):   # an ellipsoid point (relative to c) -> the head surface along its ray
        q = np.array([[p.x, p.y, p.z]])
        az, v = _az_v(q)
        d = _dirs(az, v)[0]
        r = float(head.radius(az, v)[0])
        return Vector(tuple(d * r))

    def surf(az_deg, hv, push=0.0):
        az = math.radians(az_deg)
        p = Vector(tuple(head.point(np.array([az]), np.array([hv]))[0]))
        q = to_game(np.array(p))
        return q + (q - c).normalized() * push
    out.update({"c": c, "R": R, "surf": surf, "shape": shape})
    Film.land.update({k: v.copy() for k, v in out.items() if isinstance(v, Vector)})
    Film.land["head_R"] = R.copy()
    Film.land["pk"] = (head, to_game)
    Film.hair_k = 1.6   # a fuller head of hair over the kit's skull (the crop read as a helmet)
    try:
        FK.film_hair(mb, F, S_, M, c, R, shape)
    finally:
        Film.hair_k = 1.0
    if S_.beard:
        import charkit as K
        K.beard(mb, F, S_, M, surf)
        if FK.film():
            FK.beard_cards(F, S_, M, surf)
    return out


def pk_neck(b, F, skin, kind):
    """The base of the neck under a PKHead (the head carries the kit's neck down to the collar, CUT_Z):
    from the shoulders up to the cut with the kit neck's cross-sections there, and a little way up inside."""
    import charkit as K
    head = PKHead(head_spec(kind))
    to_game = Frame(F, head)
    H = F.H
    secs = []
    ax = np.array([0.0, 0.026, 0.0])
    # T10c: flush with the head's lowest ring, then straight up a little way inside it (no top ring
    # turned up to the sky: a bright line) and only then in
    for zp, shrink in ((CUT_Z - 0.03, 0.0), (CUT_Z - 0.012, 0.0), (CUT_Z - 0.002, -0.0003), (CUT_Z + 0.005, 0.0006), (CUT_Z + 0.01, 0.009)):
        hw = _extent(head, ax + np.array([0, 0, zp]), (1, 0, 0))
        fr = _extent(head, ax + np.array([0, 0, zp]), (0, -1, 0))
        bk = _extent(head, ax + np.array([0, 0, zp]), (0, 1, 0))
        g = to_game(ax + np.array([0.0, (bk - fr) * 0.5, zp]))
        secs.append((0.0, g.y, g.z, hw - shrink, (fr + bk) * 0.5 - shrink))
    lowest = secs[0]
    zs = [z for z in (F.neck_base - 0.035 * H, F.neck_base - 0.012 * H, F.neck_base + 0.012 * H) if z < lowest[2] - 0.008]
    base = []
    for k, z in enumerate(zs):   # widen into the trapezius toward the shoulders
        f = 1.0 + 0.32 * (1.0 - k / max(1, len(zs) - 1)) + 0.06
        base.append((0.0, lowest[1] - 0.004 * (1 - k / max(1, len(zs) - 1)), z, lowest[3] * f, lowest[4] * (f * 0.92)))
    K.loft42(b, base + secs, skin, n=22, p=2.05, per=2, cap1=False)


def _extent(head, o, d):
    d = np.array(d, float)
    r = np.linspace(0.0, 0.09, 361)
    p = np.asarray(o)[None, :] + r[:, None] * d[None, :]
    dd = head.h.sdf(p)
    out = np.nonzero(dd >= 0)[0]   # the first way out from the axis (not the farthest inside point: the jaw is ahead)
    return float(r[max(out[0] - 1, 0)]) if len(out) else float(r[-1])


# ------------------------------------------------------------------ the face tiles
def _island_object(head, name="FaceLow"):
    """The face island of a head's grid as its own mesh (portrait frame) with the FaceUV map."""
    verts, faces = grid(head, False)
    isl = [(q, fuv) for q, fuv, _ in faces if fuv is not None]
    used = sorted({i for q, _ in isl for i in q})
    remap = {o: k for k, o in enumerate(used)}
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(verts[i]) for i in used], [], [tuple(remap[i] for i in q) for q, _ in isl])
    uv = me.uv_layers.new(name="FaceUV")
    for poly, (q, fuv) in zip(me.polygons, isl):
        for k, li in enumerate(poly.loop_indices):
            uv.data[li].uv = fuv[k]
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    import filmkit as FK
    FK.triangulate([ob])
    return ob


def _high_object(head, spec, h=0.0011):
    """A variant's head meshed at about 1 mm with its portrait skin as an emission (the base colour)."""
    import portraitlook as L
    fn = lambda p: head.sdf(p, eye_r=head.R_eye, cut=CUT_Z - 0.035)   # noqa: E731  (the neck goes on below the low's cut)
    lo, hi = (-0.1, -0.15, CUT_Z - 0.04), (0.1, 0.13, 0.135)
    verts, quads = S.mesh_sdf(fn, lo, hi, h, smooth=2)
    ob = PK.make_mesh("FaceHigh", verts, quads)
    reg = head.h.regions(verts)
    for k, v in reg.items():
        PK.add_vcol(ob, k, v)
    tone = L.srgb(spec["tone"])
    sk = dict(spec.get("skin", {}))
    m = L.skin_material("FaceSkin", tone, lip=L.srgb(spec["lip"]) if spec.get("lip") else None, stubble=sk.pop("stubble", 0.0),
                        age=spec["head"].get("age", 0.3), fem=spec["head"].get("fem", 0.0), seed=len(spec["name"]) * 7 + 3,
                        displace=False, **{k: v for k, v in sk.items() if k in ("freckles", "moles", "oily", "fuzz", "flush", "lashline", "blush")})
    nt = m.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    src = bsdf.inputs["Base Color"].links[0].from_socket
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(src, em.inputs["Color"])
    out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    ob.data.materials.append(m)
    return ob, np.array(tone)


def bake_tile(low_head, spec, res):
    """Normal, AO and base colour (as a ratio to the tone) of variant `spec` on low_head's face island."""
    import filmkit as FK
    C.reset()
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.use_denoising = False
    sc.world = bpy.data.worlds.new("bake_world")
    sc.world.color = (1, 1, 1)
    sc.world.light_settings.distance = 0.06
    low = _island_object(low_head)
    hi_head = PKHead(spec["head"])
    high, tone = _high_object(hi_head, spec)
    out = {}
    for key, kind, samples in (("N", "NORMAL", 4), ("AO", "AO", 64), ("A", "EMIT", 6)):
        img = bpy.data.images.new("t_" + key, res, res, alpha=True, float_buffer=True)
        img.colorspace_settings.name = "Non-Color"
        mat = bpy.data.materials.new("bk_" + key)
        mat.use_nodes = True
        tn = mat.node_tree.nodes.new("ShaderNodeTexImage")
        tn.image = img
        mat.node_tree.nodes.active = tn
        low.data.materials.clear()
        low.data.materials.append(mat)
        sc.cycles.samples = samples
        FK.select([high, low], active=low)
        sc.render.bake.use_selected_to_active = True
        bpy.ops.object.bake(type=kind, normal_space="TANGENT", use_clear=True, margin=4, use_selected_to_active=True,
                            cage_extrusion=0.016, max_ray_distance=0.032, uv_layer="FaceUV")
        a = np.empty(res * res * 4, np.float32)
        img.pixels.foreach_get(a)
        out[key] = a.reshape(res, res, 4)
    ratio = out["A"][..., :3] / np.maximum(tone, 0.02)
    # the portrait skin's redness and lip colour are made for a studio key; in the street a third of it
    lum = (ratio * np.array([0.3, 0.59, 0.11], np.float32)).sum(-1, keepdims=True)
    ratio = ratio + (lum - ratio) * 0.35
    ao = np.clip(out["AO"][..., 0], 0.0, 1.0) ** 1.7   # the creases of a face read at a distance (eyes, nostrils, mouth)
    # a ray that found nothing leaves black: those texels are filled from their neighbours
    hit = (out["A"][..., :3].sum(-1) > 0.01) & (out["N"][..., :3].sum(-1) > 0.05)
    return {"N": out["N"][..., :3], "AO": ao, "A": np.clip(ratio, 0.0, 1.0), "valid": (out["N"][..., 3] > 0.5) & hit}


def _fill(img, valid):
    """The bake margin grown outward; anything left (a tile's island covers almost all of it) the mean."""
    import filmkit as FK
    out = FK.dilate(img, valid, 12)
    grown = FK.dilate(valid[..., None].astype(np.float32), valid, 12)[..., 0] > 0.5
    out[~grown] = img[valid].mean(axis=0)
    return out


def bake_tiles(which=None, fast=False):
    """faces_albedo.png (RGBA) and faces_normal.png: the eight citizens and the two NPCs."""
    import filmkit as FK
    res = 256 if fast else TILE * 2
    cols_, rows_ = GRID
    alb = np.ones((rows_ * TILE, cols_ * TILE, 4), np.float32)
    nrm = np.tile(np.array([0.5, 0.5, 1.0], np.float32), (rows_ * TILE, cols_ * TILE, 1))
    pa, pn = TEX / "faces_albedo.png", TEX / "faces_normal.png"
    if which is not None and pa.exists():   # re-bake some tiles into the existing atlas
        alb = _load_png(pa, 4)
        nrm = _load_png(pn, 3)
    neutral = PKHead(NEUTRAL)
    jobs = [(k, neutral, f) for k, f in enumerate(FACES)] + [(NPC_TILE[n], PKHead(npc_spec(n)["head"]), npc_spec(n)) for n in NPC_TILE]
    for k, low_head, spec in jobs:
        if which is not None and k not in which:
            continue
        t = bake_tile(low_head, spec, res)
        v = t["valid"]
        a = np.concatenate([t["A"], t["AO"][..., None]], -1)
        a = _fill(a, v)
        n = _fill(t["N"], v)
        if res != TILE:
            a = _resize(a, TILE)
            n = _resize(n, TILE)
        # v4.3 #22: the knobs at the mouth's corners and the lines under the jaw out of the tile
        a, n = CLEAN.clean_tile(a, n, [(c[1] * TILE, c[0] * TILE) for c in mouth_corners_fuv(spec)])
        tx, ty = k % cols_, k // cols_
        r0 = (rows_ - 1 - ty) * TILE          # Blender rows: 0 = bottom; tile row 0 is the top of the image
        alb[r0:r0 + TILE, tx * TILE:(tx + 1) * TILE] = a
        nrm[r0:r0 + TILE, tx * TILE:(tx + 1) * TILE] = n
        print(f"[faces] tile {k} ({spec['name']}) baked")
    FK.save_png(alb, pa, srgb=True)
    FK.save_png(nrm, pn)
    FK.write_import(pa)
    FK.write_import(pn, normal=True)
    write_spec_json()


def _resize(a, size):
    k = a.shape[0] // size
    if k * size == a.shape[0]:
        return a.reshape(size, k, size, k, a.shape[2]).mean(axis=(1, 3))
    ys = (np.arange(size) + 0.5) * a.shape[0] / size
    idx = np.clip(ys.astype(int), 0, a.shape[0] - 1)
    return a[idx][:, idx]


def _load_png(path, ch):
    img = bpy.data.images.load(str(path))
    img.colorspace_settings.name = "Non-Color"
    a = np.empty(img.size[0] * img.size[1] * 4, np.float32)
    img.pixels.foreach_get(a)
    a = a.reshape(img.size[1], img.size[0], 4)
    bpy.data.images.remove(img)
    if ch == 4:   # sRGB bytes back to linear (save_png wrote them encoded)
        rgb = a[..., :3]
        a = a.copy()
        a[..., :3] = np.where(rgb <= 0.04045, rgb / 12.92, ((rgb + 0.055) / 1.055) ** 2.4)
        return a
    return a[..., :ch]

