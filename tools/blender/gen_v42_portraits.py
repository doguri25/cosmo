"""v4.2 portraits (spec v4.2 §2, T11): the six protagonists and four supporting characters as
photographic busts rendered with Cycles. The same people, clothes and colours as the v4 models
(gen_v4_characters.py), as render-only high-detail models:
  - a head of its own for every character (portraitkit.Head: skull, brow, orbits, cheekbones and
    cheek fat, jaw, chin, nose, lips, ears, age folds, the sex-dimorphic cues), meshed with surface
    nets and diced by Cycles' adaptive subdivision for the pore displacement;
  - skin with regional subsurface scattering, pores, peach fuzz, an oily T-zone, mottling, freckles,
    moles, veins and age lines; eyes with a limbal ring, a wet sclera, a tear line and a caruncle;
  - strand hair with a soft hairline, flyaways, frizz and root-to-tip colour; brows, lashes, beards,
    stubble; a red fox's groomed coat (guard hair over an undercoat) for Hana;
  - woven and knitted cloth (a real knitted scarf for Hana, a tied scarf knot for the trader), PBR gear;
  - a studio like a portrait photographer's: an 85 mm lens at f/2.8, a large softbox key, a bounce
    fill, a hair light and accent rims, AgX; rendered at 1024 px and finished to 512 px (Lanczos,
    a faint chromatic aberration and grain on the colour only).
T11b (the three women and Hana only; every cue is a per-character parameter that is off by default,
so the other six portraits build exactly as before): a woman's bone structure and soft tissue
(portraitkit.Head woman=1: an upright, rounded forehead, no brow ridge, a shorter nose and philtrum,
a soft narrow jaw, a small round chin, full cheeks, a slim neck, a defined vermilion border), a
woman's shoulders (Body woman=1), a natural flush and lash line (skin flush / lashline), higher, finer
brows, longer lashes, hair that frames the face (portraithair locks, baby hairs, loft, drape; the
undercut's long top falling to one side); Hana's eyes seated under a brow and her ear tufts standing.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v42_portraits.py [id ...] [options]
  (no ids = all ten)
  --fast           384 px render, few samples, coarse meshes (layout checks)
  --out=DIR        write the portraits to DIR instead of game/assets/portraits
  --res=N          render size (default 1024; the finish filters it down to --size)
  --size=N         output size (default 512)
  --samples=N      Cycles samples (default 96, adaptive, denoised)
  --threads=N      render threads (default 3)
Output: <id>.png, 512 x 512 RGBA, transparent background (the title's role card and the dialogue /
ending frames draw their own backdrop). Fixed seeds: the same images on every run. All designs are
original.
"""
import math
import pathlib
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import portraithair as HR  # noqa: E402
import portraitkit as PK  # noqa: E402
import portraitlook as L  # noqa: E402
import sdfkit as S  # noqa: E402
from sdfkit import cap, ell, smax, smin, sph  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OPT = dict(a[2:].split("=", 1) for a in sys.argv[1:] if a.startswith("--") and "=" in a)
FAST = "--fast" in sys.argv
OUT = pathlib.Path(OPT["out"]) if "out" in OPT else ROOT / "game" / "assets" / "portraits"
RES = int(OPT.get("res", 384 if FAST else 1024))
SIZE = int(OPT.get("size", RES // 2 if FAST else 512))
SAMPLES = int(OPT.get("samples", 20 if FAST else 96))
VOX = 0.0015 if FAST else 0.00105
THREADS = int(OPT.get("threads", 3))


def hexcol(h):
    h = h.lstrip("#")
    return L.srgb(tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)))


def nrm(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


def saturate(c, k):
    """An sRGB colour with its saturation scaled by k about its luminance."""
    c = np.asarray(c, dtype=float)
    y = c @ np.array([0.2126, 0.7152, 0.0722])
    return tuple(np.clip(y + (c - y) * k, 0.0, 1.0))


# ================================================================== body and garments
class Body:
    """Shoulders, chest and upper arms under the clothes (z from the neck base down to the frame)."""

    def __init__(self, sw=1.0, chest=1.0, fem=0.0, bulk=1.0, arms_out=0.0, woman=0.0):
        self.sw, self.chest, self.fem, self.bulk, self.arms_out = sw, chest, fem, bulk, arms_out
        self.woman = woman

    def sculpt(self, p):
        sw, b, fem = self.sw * (1 - 0.1 * self.fem), self.bulk, self.fem
        if self.woman > 0:
            return self._woman(p, sw, b)
        sc = S.Sculpt(p)
        sc.ell((0, 0.018, -0.325), (0.150 * sw * self.chest, 0.096 * b, 0.15), 0.0)                     # rib cage
        sc.ell((0, 0.055, -0.28), (0.140 * sw, 0.065 * b, 0.13), 0.04)                                   # back
        sc.cap((0.03, 0.036, -0.150), (0.150 * sw, 0.030, -0.214), 0.036 * b, 0.040 * b, k=0.045, mirror=True)  # trapezius
        sc.sph((0.170 * sw, 0.022, -0.240), 0.050 * b, 0.045, mirror=True)                               # deltoid
        ax = 0.20 * sw + self.arms_out
        sc.cap((0.176 * sw, 0.024, -0.248), (ax, 0.036, -0.54), 0.047 * b, 0.043 * b, k=0.035, mirror=True)  # upper arm
        if fem > 0.5:
            sc.ell((0.055, -0.052, -0.305), (0.060, 0.050, 0.055), 0.05, mirror=True)                    # bust
        else:
            sc.ell((0.065, -0.048, -0.282), (0.075, 0.045, 0.055), 0.05, mirror=True)                    # pectorals
        sc.cap((0, 0.028, -0.14), (0, 0.028, -0.25), 0.060 * b, 0.072 * b, k=0.05)                      # base of the neck
        return sc

    def _woman(self, p, sw, b):
        """A woman's shoulders (T11b, woman > 0): a slimmer base of the neck, a low, thin trapezius
        sloping from the neck, narrower, rounder shoulders and slimmer upper arms, the bust."""
        wo = self.woman
        sc = S.Sculpt(p)
        sc.ell((0, 0.018, -0.325), (0.150 * sw * self.chest * (1.0 - 0.04 * wo), 0.092 * b, 0.15), 0.0)  # rib cage
        sc.ell((0, 0.055, -0.28), (0.136 * sw, 0.062 * b, 0.13), 0.04)                                   # back
        sc.cap((0.03, 0.037, -0.152 - 0.004 * wo), (0.147 * sw, 0.030, -0.218), 0.033 * b, 0.038 * b, k=0.05, mirror=True)  # trapezius
        sc.sph((0.166 * sw, 0.022, -0.242), 0.046 * b, 0.045, mirror=True)                               # deltoid
        ax = 0.195 * sw + self.arms_out
        sc.cap((0.172 * sw, 0.024, -0.250), (ax, 0.036, -0.54), 0.043 * b, 0.039 * b, k=0.035, mirror=True)  # upper arm
        sc.ell((0.056, -0.052, -0.338), (0.062, 0.056, 0.060), 0.05, mirror=True)                         # bust, low and round
        sc.cap((0, 0.028, -0.14), (0, 0.028, -0.25), 0.058 * b, 0.071 * b, k=0.05)                       # base of the neck
        return sc

    def sdf(self, p):
        return self.sculpt(p).d


def folds(p, amp=0.0016, seed=0, freq=1.0):
    """Cloth folds: soft, uneven drape folds falling from the shoulders toward the chest, a few creases
    round the upper arms and from the neck toward the armpits, over broad low swells; every family is
    warped and faded in and out by slow noise so nothing repeats."""
    nz = NOISE[seed % len(NOISE)]
    w = nz.fbm(p, 7.0 * freq, 3)
    mod = np.clip(nz(p * 1.0, 11.0 * freq) * 1.8 + 0.5, 0.0, 1.0)
    ax = np.abs(p[:, 0])
    z = p[:, 2]
    sx = np.sign(p[:, 0])
    ph1 = (p[:, 0] + sx * (z + 0.2) * 0.35) * 150.0 * freq + w * 5.0
    r1 = (1.0 - np.abs(np.sin(ph1))) ** 2.5 * PK.sstep(-0.22, -0.32, z)
    ph2 = z * 210.0 * freq + w * 6.0 + ax * 60.0
    r2 = (1.0 - np.abs(np.sin(ph2))) ** 3 * PK.sstep(0.17, 0.21, ax)
    ph3 = (ax * 0.7 - z * 0.7) * 120.0 * freq + w * 4.0
    r3 = (1.0 - np.abs(np.sin(ph3))) ** 3 * PK.sstep(-0.17, -0.23, z) * PK.sstep(0.04, 0.09, ax)
    swell = nz.fbm(p + 3.0, 16.0 * freq, 3)
    return amp * (0.55 * r1 * mod + 0.4 * r2 * mod + 0.6 * r3 * (1.0 - mod) + 0.9 * swell - 0.25)


NOISE = [S.Noise(s) for s in range(4)]


def neck_hole(p, r=0.066, cy=0.026):
    """The garment's neck opening: a vertical cylinder round the neck."""
    q = p - np.array([0, cy, 0])
    return np.sqrt(q[:, 0] ** 2 + (q[:, 1] * 0.95) ** 2) - r


def garment(body, t=0.006, neck_r=0.066, v_depth=0.0, v_width=0.0, seed=0, amp=0.0016, bottom=-0.62, open_front=0.0,
            extra=None):
    """A garment surface: the body inflated by t, cloth folds, a neck opening (round, or a V of depth
    v_depth and half width v_width at the collar), cut off below z = bottom."""
    def f(p):
        sc = body.sculpt(p)
        d = sc.d - t + folds(p, amp, seed)
        d = smax(d, -(neck_hole(p, neck_r)), 0.006)
        if v_depth > 0:
            # V opening: two planes meeting at the bottom of the V on the front
            zt = -0.205
            zb = zt - v_depth
            ax = np.abs(p[:, 0])
            edge = v_width * np.clip((p[:, 2] - zb) / max(zt - zb, 1e-6), 0, 1.4)
            vcut = np.maximum(ax - edge, zb - p[:, 2])
            vcut = np.maximum(vcut, p[:, 1] + 0.0)          # front half only
            d = smax(d, -vcut, 0.004)
        if open_front > 0:
            d = smax(d, -np.maximum(np.abs(p[:, 0]) - open_front, p[:, 1] + 0.02), 0.003)
        if extra is not None:
            d = extra(p, d)
        return np.maximum(d, bottom - p[:, 2])
    return f


def mesh(name, fn, mat, lo, hi, h, subdiv=1, adaptive=False):
    """An SDF meshed at spacing h. Coarse cloth meshes (h >= 2.4 mm) are not subdivided at render time
    (the machine is shared and memory is tight); the head and fine parts are; adaptive=True dices
    the mesh to about 1.5 px for the displacement."""
    if h >= 0.0024 and not adaptive:
        subdiv = 0
    ob, v, q = PK.sdf_object(name, fn, lo, hi, h, mat, smooth_iters=2, subdiv=subdiv)
    if adaptive and not FAST:
        m = ob.modifiers["sub"]
        m.use_adaptive_subdivision = True
        m.adaptive_pixel_size = 1.5
    return ob, v


tube = PK.tube
lathe = PK.lathe


def head_ring(fn, z, off, c=(0, 0.012), n=64, tilt=0.0):
    """Points round the head at height z (tilted by tilt rad, front lower), off metres outside the
    surface: for straps and hat bands."""
    pts = []
    for i in range(n):
        a = 2 * math.pi * i / n
        d = np.array([math.sin(a), -math.cos(a), 0.0])
        zz = z + tilt * math.cos(a) * 0.05
        lo_, hi_ = 0.0, 0.15
        for _ in range(30):
            mid = (lo_ + hi_) * 0.5
            p = np.array([[c[0] + d[0] * mid, c[1] + d[1] * mid, zz]])
            if fn(p)[0] < 0:
                lo_ = mid
            else:
                hi_ = mid
        r = hi_ + off
        pts.append((c[0] + d[0] * r, c[1] + d[1] * r, zz))
    return pts


def surface_point(fn, origin, direction, off=0.0):
    """The first point along a ray from outside origin toward direction where fn < 0, pushed off."""
    o = np.asarray(origin, dtype=float)
    d = np.asarray(direction, dtype=float)
    d = d / np.linalg.norm(d)
    t = 0.0
    for _ in range(400):
        v = fn((o + d * t)[None, :])[0]
        if v < 1e-4:
            break
        t += max(v * 0.8, 2e-4)
    p = o + d * t
    g = S.gradient(fn, p[None, :], 2e-4)[0]
    return p + g / np.linalg.norm(g) * off, g / np.linalg.norm(g)


def snap(fn, pts, off):
    """Moves points onto the surface of fn (a garment) and then off metres out along its normal."""
    p = np.asarray(pts, dtype=float).copy()
    for _ in range(4):
        d = fn(p) - off
        g = S.gradient(fn, p, 3e-4)
        g /= np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-9)
        p -= g * d[:, None]
    return p


def strap(name, fn, pts, width, mat, off=0.004, n=48):
    """A flat strap lying on the surface fn through the guide points pts (resampled to n points)."""
    P = np.asarray(pts, dtype=float)
    seg = np.linalg.norm(np.diff(P, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    u = np.linspace(0, s[-1], n)
    Q = np.column_stack([np.interp(u, s, P[:, i]) for i in range(3)])
    Q = snap(fn, Q, off)
    # orient the flat side along the surface normal
    g = S.gradient(fn, Q, 3e-4)
    g /= np.linalg.norm(g, axis=1, keepdims=True)
    tg = np.gradient(Q, axis=0)
    tg /= np.linalg.norm(tg, axis=1, keepdims=True)
    side = np.cross(tg, g)
    side /= np.linalg.norm(side, axis=1, keepdims=True)
    verts, faces = [], []
    t = 0.0022
    for i in range(n):
        for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            verts.append(Q[i] + side[i] * a * width * 0.5 + g[i] * b * t)
    for i in range(n - 1):
        for j in range(4):
            j2 = (j + 1) % 4
            faces.append((i * 4 + j, i * 4 + j2, (i + 1) * 4 + j2, (i + 1) * 4 + j))
    ob = PK.make_mesh(name, np.array(verts), np.array(faces), mat)
    bv = ob.modifiers.new("bevel", "BEVEL")
    bv.width = 0.0012
    bv.segments = 2
    return ob


def neckline(name, fn, r, mat, cy=0.026, rad=0.0034, n=72):
    """A rolled hem along a round neck opening of the garment fn (hides the cut edge): for each angle
    the top of the garment just outside the opening, found by bisection."""
    pts = []
    for i in range(n):
        a = 2 * math.pi * i / n
        x, y = math.sin(a) * (r + 0.0035), cy - math.cos(a) * (r + 0.0035) / 0.95
        lo_, hi_ = -0.32, -0.1
        if fn(np.array([[x, y, lo_]]))[0] > 0:
            continue
        for _ in range(26):
            mid = (lo_ + hi_) * 0.5
            if fn(np.array([[x, y, mid]]))[0] < 0:
                lo_ = mid
            else:
                hi_ = mid
        pts.append((math.sin(a) * (r + 0.0015), cy - math.cos(a) * (r + 0.0015) / 0.95, lo_ - 0.0012))
    if len(pts) > 8:
        tube(name, pts, rad, mat, n=8, closed=len(pts) == n)


# ================================================================== the build
class Ctx:
    """What a character's outfit needs: the head, its sdf, scalp vertices, rng, materials."""


def build_human(C):
    """Head (with its shading masks) for a human character spec C."""
    ctx = Ctx()
    ctx.rng = np.random.default_rng(C.get("seed", 1))
    head = PK.Head(**C["head"])
    ctx.head = head
    fn = head.sdf
    ctx.fn = fn
    tone = L.srgb(saturate(C["tone"], C.get("tone_sat", 1.0)))
    sk = C.get("skin", {})
    skin = L.skin_material("Skin", tone, lip=L.srgb(C["lip"]) if C.get("lip") else None, stubble=C.get("stubble", 0.0),
                           age=C["head"].get("age", 0.3), fem=C["head"].get("fem", 0.0), seed=C.get("seed", 1), **sk)
    ctx.skin = skin
    ctx.tone = tone
    ob, verts = mesh("Head", fn, skin, (-0.1, -0.14, -0.235), (0.1, 0.12, 0.135), VOX, adaptive=True)
    reg = head.regions(verts)
    for k, v in reg.items():
        PK.add_vcol(ob, k, v)
    ctx.verts = verts
    ctx.head_ob = ob
    return ctx


def dress_eyes(ctx, C, cam_pos):
    h = ctx.head
    look = Vector(C.get("look", tuple(cam_pos)))
    for s in (1, -1):
        c = Vector((s * h.eye[0], h.eye[1], h.eye[2]))
        L.make_eye(f"Eye{'L' if s > 0 else 'R'}", c, look, h.R_eye, L.srgb(C["iris"]), seed=C.get("seed", 1) + s,
                   glow_iris=C.get("glow_iris"), pupil=C.get("pupil", 0.34))
        L.eye_wet(h, s, ctx.tone)


def dress_hair(ctx, C):
    h, fn, verts, rng = ctx.head, ctx.fn, ctx.verts, ctx.rng
    hc = C["hair"]
    mat = L.hair_material("HairMat", **hc.get("mat", {}))
    bmat = L.hair_material("BrowMat", **C.get("brow_mat", hc.get("mat", {})))
    if hc.get("style"):
        kw = {k: v for k, v in hc.items() if k not in ("style", "mat", "n")}
        HR.scalp(h, fn, verts, hc["style"], mat, rng, n=hc.get("n", 50000), n_guides=900, **kw)
    fem = C["head"].get("fem", 0.0)
    HR.eyebrows(h, fn, verts, bmat, rng, n=C.get("brow_n", int(1300 - 450 * fem)), thick=C.get("brow_thick", 1.0),
                arch=C.get("brow_arch", 1.0 + 0.8 * fem), length=C.get("brow_len", 0.0085), lift=C.get("brow_lift", 0.0))
    HR.eyelashes(h, L.hair_material("LashMat", melanin=0.95, redness=0.1, rough=0.4, tip_light=0.0, root_dark=0.0), rng,
                 n_up=C.get("lash_n", int(95 + 75 * fem)), n_lo=int(40 + 15 * fem), length=C.get("lash", 0.0088 + 0.0025 * fem),
                 clump=0.35 + 0.4 * fem, **C.get("lash_kw", {}))
    if C.get("beard"):
        b = C["beard"]
        HR.beard(h, fn, verts, mat if b.get("same", True) else bmat, rng, kind=b.get("kind", "full"), n=b.get("n", 14000),
                 length=b.get("length", 0.012))
    if C.get("stubble_hair"):
        HR.beard(h, fn, verts, L.hair_material("StubbleMat", **C.get("stubble_mat", hc.get("mat", {}))), rng, kind="stubble",
                 n=C["stubble_hair"], length=0.0012)
    if C.get("fuzz_hair", 1):
        HR.peach_fuzz(h, fn, verts, L.hair_material("FuzzMat", melanin=0.25, redness=0.3, rough=0.4, tip_light=0.0, root_dark=0.0),
                      rng, n=int(C.get("fuzz_n", 14000)))


def frame_and_render(C, out, extra_focus=None, seed=0):
    accent = hexcol(C["accent"])
    yaw = C.get("yaw", -16.0)
    target = Vector(C.get("target", (0.0, -0.02, -0.068)))
    cam = L.studio(target, accent, dist=C.get("dist", 1.18), res=RES, samples=SAMPLES, yaw=yaw, cam_height=C.get("cam_h", 0.03),
                   key=C.get("key", 1.0), rim=C.get("rim", 1.0), fstop=C.get("fstop", 2.8), threads=THREADS,
                   exposure=C.get("exposure", -0.25), hair_light=C.get("hair_light", 1.0), fill=C.get("fill", 1.0))
    L.focus_on(cam, extra_focus or Vector((0.03, -0.09, 0.0)))
    sc = bpy.context.scene
    import gc
    gc.collect()
    raw = out.with_name(out.stem + ".raw.png")
    sc.render.filepath = str(raw)
    t = time.time()
    bpy.ops.render.render(write_still=True)
    print(f"  rendered {raw.name} ({RES} px, {SAMPLES} spp) in {time.time() - t:.0f} s")
    L.finish(raw, out, size=SIZE, seed=seed)
    if "--keep-raw" not in sys.argv:
        raw.unlink()
    print(f"  finished {out.name} ({SIZE} px)")


HEAD_PARTS = ("Head", "Eye", "Tear", "Caruncle", "Hair", "Bun", "Ponytail", "Flyaways", "Brows", "Lashes", "Beard", "Stubble",
              "PeachFuzz", "Glass", "Goggle", "EarCup", "EarPad", "Mic", "Antenna", "Visor", "Hat", "Monocle", "Cap", "Pencil",
              "NosePad", "Fur", "Whiskers")


def pose_head(C, cam_pos):
    """Turns the head on the neck a little (pose = (turn, nod, tilt) degrees: toward the camera, chin
    down, toward the character's left shoulder) so the sitter is not squared up like a mannequin, and
    re-aims the eyes at the lens."""
    turn, nod, tilt = C.get("pose", (0.0, 0.0, 0.0))
    if not (turn or nod or tilt):
        return
    from mathutils import Euler, Matrix
    piv = bpy.data.objects.new("HeadPivot", None)
    bpy.context.scene.collection.objects.link(piv)
    piv.location = C.get("pivot", (0.0, 0.025, -0.135))
    parts = [o for o in bpy.context.scene.objects if o.parent is None and o is not piv and o.name.startswith(HEAD_PARTS)]
    bpy.context.view_layer.update()
    for o in parts:
        mw = o.matrix_world.copy()
        o.parent = piv
        o.matrix_parent_inverse = piv.matrix_world.inverted()
        o.matrix_world = mw
    piv.rotation_mode = "XYZ"
    piv.rotation_euler = Euler((math.radians(nod), math.radians(tilt), math.radians(turn)), "XYZ")
    bpy.context.view_layer.update()
    for o in parts:
        if o.name.startswith("Eye") and not o.name.endswith("Cornea") and o.type == "MESH" and len(o.data.vertices) > 2000:
            loc = o.matrix_world.to_translation()
            d = (Vector(cam_pos) - loc).normalized()
            o.matrix_world = Matrix.LocRotScale(loc, (-d).to_track_quat("Y", "Z"), Vector((1, 1, 1)))
    bpy.context.view_layer.update()


def cam_position(C):
    yaw = math.radians(C.get("yaw", -16.0))
    target = Vector(C.get("target", (0.0, -0.02, -0.068)))
    return target + Vector((-math.sin(yaw) * C.get("dist", 1.12), -math.cos(yaw) * C.get("dist", 1.12), C.get("cam_h", 0.02)))


# ================================================================== gear
def goggles(ctx, lens_mat, strap_mat, frame_mat, z=0.082, up_tilt=0.0, lens_r=0.021):
    """Goggles pushed up on the forehead: two lens cups over the hair line and a strap round the head."""
    fn = ctx.fn
    hair_off = 0.010
    ring = head_ring(fn, z, hair_off, tilt=up_tilt)
    tube("GoggleStrap", ring, 0.0085, strap_mat, n=10, closed=True, profile=(0.35, 1.0))
    for s in (1, -1):
        p, nrm_ = surface_point(fn, (s * 0.033, -0.2, z + 0.004), (0, 1, 0), hair_off + 0.006)
        axis = Vector(nrm_.tolist())
        rot = axis.to_track_quat("Z", "Y").to_matrix()
        R = np.array(rot)
        lathe(f"GoggleCup{s}", [(0.0, 0.0), (lens_r + 0.004, 0.0), (lens_r + 0.005, 0.006), (lens_r + 0.003, 0.016),
                                (lens_r, 0.018), (0.0, 0.0185)], frame_mat, n=40, center=p, rot=R)
        lathe(f"GoggleLens{s}", [(0.0, 0.0195), (lens_r * 0.95, 0.0185), (lens_r * 0.96, 0.0175), (0.0, 0.0185)], lens_mat, n=40,
              center=p, rot=R)
    p0, _ = surface_point(fn, (0.0, -0.2, z + 0.004), (0, 1, 0), hair_off + 0.012)
    tube("GoggleBridge", [p0 + np.array([-0.012, 0, 0]), p0 + np.array([0.012, 0, 0])], 0.004, frame_mat, n=8)


def glasses(ctx, frame_mat, lens_mat, w=0.0185, hgt=0.0135, z=0.0005, temple_to=0.074):
    """Thin rectangular glasses with rounded corners, a bridge and arms back to the ears."""
    h = ctx.head
    e = h.eye
    yf = e[1] - 0.0225
    for s in (1, -1):
        cx = s * (e[0] + 0.001)
        pts = []
        for i in range(48):
            a = 2 * math.pi * i / 48
            cx_, cz_ = math.cos(a), math.sin(a)
            # superellipse (rounded rectangle)
            px = math.copysign(abs(cx_) ** 0.45, cx_) * w
            pz = math.copysign(abs(cz_) ** 0.45, cz_) * hgt
            pts.append((cx + px, yf + 0.0015 * (px * s / w) ** 2 * 1.5 + 0.004 * (px * s / w), z + pz))
        tube(f"GlassRim{s}", pts, 0.0009, frame_mat, n=8, closed=True)
        lv = [(cx, yf + 0.0005, z)] + [p for p in pts]
        faces = [(0, 1 + i, 1 + (i + 1) % 48) for i in range(48)]
        PK.make_mesh(f"GlassLens{s}", np.array(lv), np.array(faces), lens_mat)
        tip = (s * (e[0] + w + 0.002), yf + 0.004, z + hgt * 0.6)
        tube(f"GlassArm{s}", [tip, (s * 0.068, yf + 0.03, z + 0.008), (s * 0.072, h.ear_c[1] - 0.006, z + 0.004),
                              (s * 0.071, h.ear_c[1] + 0.012, z - 0.012)], 0.0008, frame_mat, n=6)
    tube("GlassBridge", [(-(e[0] - w) + 0.0005, yf, z + 0.004), (0, yf - 0.002, z + 0.006), ((e[0] - w) - 0.0005, yf, z + 0.004)], 0.0009,
         frame_mat, n=6)


def headset(ctx, metal, dark, side=-1, antenna=False, glow_mat=None, mic=True):
    """An ear cup over the ear on side (1 left, -1 right) with a band over the head, a mic boom."""
    h = ctx.head
    ec = h.ear_c * np.array([side, 1, 1]) + np.array([side * 0.016, 0.0, 0.004])
    axis = np.array([side, 0.0, 0.0])
    lathe(f"EarCup{side}", [(0.0, -0.006), (0.024, -0.006), (0.027, 0.0), (0.026, 0.012), (0.018, 0.016), (0.0, 0.017)], metal, n=40,
          center=ec, rot=np.array(Vector(axis.tolist()).to_track_quat("Z", "Y").to_matrix()))
    lathe(f"EarPad{side}", [(0.0, -0.007), (0.02, -0.007), (0.023, -0.003), (0.0, -0.002)], dark, n=32,
          center=ec, rot=np.array(Vector(axis.tolist()).to_track_quat("Z", "Y").to_matrix()))
    if mic:
        tube(f"Mic{side}", [ec + np.array([side * 0.004, -0.012, -0.008]), ec + np.array([side * 0.0, -0.06, -0.045]),
                            np.array([side * 0.028, -0.1, -0.068])], 0.0018, dark, n=8)
    if antenna:
        a0 = ec + np.array([side * 0.012, 0.004, 0.012])
        tube(f"Antenna{side}", [a0, a0 + np.array([side * 0.006, 0.01, 0.075])], [0.002, 0.0012], metal, n=8)
        bpy.ops.mesh.primitive_uv_sphere_add(radius=0.004, location=tuple(a0 + np.array([side * 0.006, 0.01, 0.078])))
        bpy.context.active_object.data.materials.append(glow_mat or metal)


def visor(ctx, mat, frame, cover=(-1, 1), z=0.002, height=0.016):
    """A curved transparent visor in front of the eyes (cover = x range in eye units: -1 right .. 1 left)."""
    h = ctx.head
    e = h.eye
    R0 = 0.115
    cy = e[1] - 0.026 + R0
    verts, faces = [], []
    n = 40
    a0, a1 = -0.5 * cover[1], -0.5 * cover[0]
    for i in range(n + 1):
        a = a0 + (a1 - a0) * i / n
        x = math.sin(a) * R0
        y = cy - math.cos(a) * R0
        for zz in (z - height, z + height):
            verts.append((-x, y, zz))
    for i in range(n):
        faces.append((2 * i, 2 * i + 2, 2 * i + 3, 2 * i + 1))
    ob = PK.make_mesh("Visor", np.array(verts), np.array(faces), mat)
    sol = ob.modifiers.new("solid", "SOLIDIFY")
    sol.thickness = 0.0015
    pts = [verts[2 * i + 1] for i in range(n + 1)]
    tube("VisorFrame", pts, 0.0016, frame, n=8)


# ================================================================== characters
def researcher(C):
    """서윤하: a pale field coat with lapels over a teal field suit with a stand collar, a satchel strap
    across the chest, a clipped scanner; hair up in a bun; thin metal glasses."""
    ctx = build_human(C)
    body = Body(sw=0.92, fem=1.0, woman=1.0)
    coat = L.fabric("Coat", L.srgb((0.86, 0.9, 0.88)), rough=0.8, sheen=0.4, weave=7000, kind="twill")
    suit = L.fabric("Suit", L.srgb((0.12, 0.42, 0.40)), rough=0.7, sheen=0.35, weave=7800)
    leather = L.pbr("Leather", L.srgb((0.42, 0.28, 0.16)), rough=0.5, bump=0.3, scale=500)
    metal = L.pbr("Metal", L.srgb((0.72, 0.74, 0.77)), rough=0.25, metal=1.0, scratches=0.4)
    lo, hi = (-0.3, -0.16, -0.62), (0.3, 0.17, -0.14)
    sf = garment(body, t=0.004, neck_r=0.062, seed=1, amp=0.0008)
    mesh("Suit", sf, suit, lo, hi, 0.0028)
    neckline("SuitHem", sf, 0.062, suit)

    cf = garment(body, t=0.011, neck_r=0.07, v_depth=0.12, v_width=0.034, seed=2, amp=0.0026)
    mesh("Coat", cf, coat, lo, hi, 0.0026)
    # stand collar of the suit
    collar = lambda p: smax(S.shell(np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.028) * 1.02) ** 2) - 0.0625, 0.0022),  # noqa: E731
                            np.abs(p[:, 2] + 0.195) - 0.014, 0.002)
    mesh("Collar", collar, suit, (-0.08, -0.06, -0.22), (0.08, 0.1, -0.17), 0.0012)
    # satchel strap from the right shoulder to the left hip
    st = [(-0.13, 0.03, -0.2), (-0.09, -0.1, -0.26), (0.03, -0.13, -0.37), (0.12, -0.12, -0.47), (0.18, -0.08, -0.6)]
    strap("Strap", cf, st, 0.026, leather, off=0.003)
    sc_ = snap(cf, [(-0.085, -0.15, -0.34)], 0.012)[0]
    b = S.box
    mesh("Scanner", lambda p: b(p, sc_, (0.022, 0.008, 0.032), rnd=0.004), metal, sc_ - 0.05, sc_ + 0.05, 0.0009)
    scr = L.glow("ScreenGlow", L.srgb((0.3, 1.0, 0.75)), 3.0)
    mesh("ScannerScreen", lambda p: b(p, sc_ + np.array([0, -0.0085, 0.006]), (0.015, 0.0012, 0.016), rnd=0.002), scr,
         sc_ - 0.05, sc_ + 0.05, 0.0007)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    glasses(ctx, metal, L.coated_lens("Lens", (0.97, 0.98, 1.0)))
    return ctx


def commercial(C):
    """바레크 오: a burgundy long coat with a gold-trimmed shoulder mantle and a high gold collar, gold
    toggles, a warm scarf; a trimmed full beard and swept hair."""
    ctx = build_human(C)
    body = Body(sw=1.06, bulk=1.1, chest=1.05)
    coat = L.fabric("Coat", L.srgb((0.42, 0.08, 0.13)), rough=0.65, sheen=0.7, weave=6300, kind="twill")
    gold = L.pbr("Gold", L.srgb((0.92, 0.70, 0.30)), rough=0.28, metal=1.0, scratches=0.3)
    lo, hi = (-0.32, -0.17, -0.62), (0.32, 0.18, -0.14)
    mesh("Coat", garment(body, t=0.010, neck_r=0.07, seed=3, amp=0.0018), coat, lo, hi, 0.0028)

    def mantle(p):
        # a short shoulder capelet over the coat, open at the neck, ending in a gold hem
        d = body.sdf(p) - 0.019 + folds(p, 0.0022, 1, 0.8)
        d = smax(d, -neck_hole(p, 0.086), 0.006)
        return smax(d, -(p[:, 2] + 0.30 + 0.05 * np.clip(np.abs(p[:, 0]) - 0.1, 0, 1)), 0.004)
    mesh("Mantle", mantle, coat, lo, hi, 0.0028)
    mesh("MantleTrim", lambda p: smax(mantle(p) - 0.0015, np.abs(p[:, 2] + 0.296 + 0.05 * np.clip(np.abs(p[:, 0]) - 0.1, 0, 1)) - 0.0045,
                                       0.0015), gold, lo, hi, 0.0018)
    # high collar (gold edged) and a scarf knot
    col = lambda p: smax(smax(S.shell(np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.03) * 1.05) ** 2) - 0.08, 0.003),  # noqa: E731
                              np.abs(p[:, 2] + 0.176) - 0.03, 0.002), -np.maximum(np.abs(p[:, 0]) - 0.03, p[:, 1] + 0.02), 0.004)
    mesh("Collar", col, coat, (-0.11, -0.09, -0.22), (0.11, 0.13, -0.13), 0.0013)
    mesh("CollarTrim", lambda p: smax(smax(S.shell(np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.03) * 1.05) ** 2) - 0.0805, 0.0036),
                                             np.abs(p[:, 2] + 0.147) - 0.0025, 0.001),
                                        -np.maximum(np.abs(p[:, 0]) - 0.03, p[:, 1] + 0.02), 0.002), gold,
         (-0.11, -0.09, -0.16), (0.11, 0.13, -0.13), 0.0009)
    scarf_knot(L.knit("Scarf", L.srgb((0.85, 0.62, 0.22)), stitch=0.0030, sheen=0.6, rib=True),
               over=lambda p: np.minimum(mantle(p), body.sdf(p) - 0.013))
    coat_f = garment(body, t=0.010, neck_r=0.07, seed=3, amp=0.0018)
    mesh("CoatTrim", lambda p: np.maximum(np.maximum(np.abs(p[:, 0] - 0.012) - 0.006, np.abs(coat_f(p) + 0.0005) - 0.0016),
                                          np.maximum(-0.62 - p[:, 2], p[:, 2] + 0.3)), gold, lo, hi, 0.0016)
    for i, z in enumerate((-0.33, -0.39, -0.45)):
        q = snap(coat_f, [(0.012, -0.15, z)], 0.003)[0]
        tube(f"Toggle{i}", [q + np.array([-0.024, -0.002, 0]), q + np.array([0.024, -0.002, 0])], 0.0048, gold, n=10)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    return ctx


def scarf_knot(mat, over=None):
    """The trader's scarf: a loop round the neck inside the high collar, tied at the throat in a
    simple knot (one turn of the scarf wrapped round both ends) with the two tails hanging out over
    the coat, splayed and softly pleated. Knitted, as real displacement."""
    nz = NOISE[3]

    def pleats(amp, freq):
        def f(s, v):
            return amp * np.sin(v * freq + s * 7.0 + 1.5 * nz(np.column_stack([s * 2, v * 4, s]), 5.0)) * np.clip(s * 30, 0, 1)
        return f
    # the loop round the neck, above the coat's edge and under the beard
    loop = []
    for t in np.linspace(0, 1, 70):
        th = math.radians(30 + 300 * t)
        loop.append((math.sin(th) * 0.062, 0.026 - math.cos(th) * 0.066, -0.142 - 0.010 * math.cos(th)))
    PK.band("ScarfLoop", np.array(loop), 0.034, 0.010, mat, n_w=18, folds=pleats(0.0018, 220.0))
    kc = np.array([0.0, -0.090, -0.168])
    # the two ends coming down from the loop into the knot
    for sgn in (1, -1):
        p0 = np.array(loop[0 if sgn > 0 else -1])
        P = [p0 + (kc + np.array([sgn * 0.006, 0.002, 0.008]) - p0) * u + np.array([0, -0.006, 0]) * math.sin(u * math.pi)
             for u in np.linspace(0, 1, 16)]
        PK.band(f"ScarfEnd{sgn}", np.array(P), np.linspace(0.032, 0.026, 16), 0.008, mat,
                up=np.tile([0.0, 0.0, 1.0], (16, 1)) * 0.3 + np.tile([sgn * 1.0, 0.0, 0.0], (16, 1)), n_w=16, folds=pleats(0.0012, 260.0))
    # the knot: one turn wrapped round both ends, a little tilted
    K = []
    for t in np.linspace(0, 1, 40):
        th = 2 * math.pi * 1.08 * t
        K.append(kc + np.array([math.sin(th) * 0.0215, -math.cos(th) * 0.0125 + 0.002, -0.008 * t + 0.002 * math.sin(th)]))
    PK.band("ScarfKnot", np.array(K), 0.034, 0.010, mat, n_w=20, folds=pleats(0.0026, 220.0))
    # the tails, out of the knot's bottom over the coat
    for sgn, (dx, L_) in ((1, (0.026, 0.150)), (-1, (-0.030, 0.175))):
        P, U = [], []
        for u in np.linspace(0, 1, 30):
            P.append(kc + np.array([sgn * 0.004 + dx * u ** 1.3, -0.008 - 0.018 * math.sin(u * 2.0) + 0.002 * u, -0.012 - L_ * u]))
            tw = 0.25 * sgn * math.sin(u * 2.0)
            U.append((math.cos(tw), math.sin(tw) * 0.4, 0.0))
        P = np.array(P)
        if over is not None:   # lie on the coat, never in it
            for _ in range(60):
                inside = over(P) < 0.0075
                if not inside.any():
                    break
                P[inside, 1] -= 0.001
        PK.band(f"ScarfTail{sgn}", P, np.linspace(0.036, 0.066, 30), 0.0085, mat, up=np.array(U), n_w=28,
                folds=pleats(0.0022, 140.0), adaptive=True)


def explorer(C):
    """미르 안: a sand-orange windbreaker with a rolled hood and a high zip, a blue scarf, goggles pushed
    up on the forehead, pack straps and the lost expedition's compass on a cord."""
    ctx = build_human(C)
    body = Body(sw=0.96, bulk=0.95)
    jack = L.fabric("Jacket", L.srgb((0.82, 0.45, 0.16)), rough=0.5, sheen=0.25, weave=10000, fuzz=0.1, kind="ripstop")
    seam = L.fabric("JacketDark", L.srgb((0.55, 0.28, 0.10)), rough=0.6, sheen=0.2, weave=10000)
    scarf = L.knit("Scarf", L.srgb((0.2, 0.42, 0.55)), stitch=0.0050, rib=True)
    leather = L.pbr("Leather", L.srgb((0.35, 0.22, 0.12)), rough=0.5, bump=0.3, scale=500)
    brass = L.pbr("Brass", L.srgb((0.78, 0.62, 0.35)), rough=0.3, metal=1.0, scratches=0.5)
    lo, hi = (-0.3, -0.16, -0.62), (0.3, 0.17, -0.14)
    jf = garment(body, t=0.012, neck_r=0.07, seed=4, amp=0.0032)
    mesh("Jacket", jf, jack, lo, hi, 0.0026)
    # zip line and a yoke seam (dark)
    mesh("Zip", lambda p: np.maximum(np.maximum(np.abs(p[:, 0]) - 0.003, np.abs(body.sdf(p) - 0.0135) - 0.0012),
                                     np.maximum(-0.6 - p[:, 2], p[:, 2] + 0.21)), seam, lo, hi, 0.0016)
    # rolled hood behind the neck
    hood = lambda p: np.sqrt((np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.04) * 1.1) ** 2) - 0.085) ** 2 + ((p[:, 2] + 0.19) * 1.2) ** 2) \
        - 0.022 - 0.003 * NOISE[1](p, 90)  # noqa: E731
    mesh("Hood", lambda p: smax(hood(p), -(p[:, 1] - 0.0), 0.02), jack, (-0.14, -0.04, -0.26), (0.14, 0.16, -0.13), 0.0018)

    # a loose knitted snood: two bunched turns round the neck, the ends tucked in at the back
    P = []
    for t in np.linspace(0, 1, 120):
        th = math.radians(150 + 720 * t)
        r = 0.080 + 0.012 * t + 0.003 * math.sin(th * 2.5)
        P.append((math.sin(th) * r, 0.026 - math.cos(th) * r * 1.04, -0.176 + 0.024 * t + 0.004 * math.sin(th * 1.5)))
    nzs = NOISE[3]
    PK.band("Scarf", np.array(P), 0.044, 0.016, scarf, n_w=30, adaptive=True,
            folds=lambda s_, v: 0.0045 * np.sin(v * 150.0 + s_ * 11.0 + 2.0 * nzs(np.column_stack([s_ * 3, v * 3, s_]), 5.0)))
    for s in (1, -1):   # pack straps over the shoulders
        st = [(s * 0.1, 0.1, -0.2), (s * 0.115, 0.0, -0.2), (s * 0.11, -0.1, -0.27), (s * 0.105, -0.12, -0.38), (s * 0.11, -0.11, -0.6)]
        strap(f"PackStrap{s}", jf, st, 0.034, leather, off=0.0035)
        bk = snap(jf, [(s * 0.106, -0.15, -0.40)], 0.008)[0]
        tube(f"Buckle{s}", [bk + np.array([-0.018, 0, 0]), bk + np.array([0.018, 0, 0])], 0.004, brass, n=8)
    cz = snap(jf, [(0.03, -0.15, -0.33)], 0.009)[0]
    cord = snap(jf, [(-0.045, -0.15, -0.225), (-0.02, -0.15, -0.27), (0.016, -0.15, -0.31)], 0.003)
    tube("Cord", list(cord) + [cz + np.array([0, 0.004, 0.02])], 0.0013, leather, n=6)
    R = np.array(Vector((0, -1, 0)).to_track_quat("Z", "Y").to_matrix())
    lathe("Compass", [(0.0, 0.0), (0.019, 0.0), (0.021, 0.004), (0.02, 0.009), (0.0, 0.01)], brass, n=40, center=cz, rot=R)
    lathe("CompassGlass", [(0.0, 0.0105), (0.017, 0.0095), (0.0, 0.0095)], L.glow("CompassGlow", L.srgb((0.4, 0.85, 1.0)), 2.5),
          n=32, center=cz, rot=R)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    goggles(ctx, L.pbr("GoggleLens", L.srgb((0.2, 0.55, 0.75)), rough=0.05, metal=0.3, emit=L.srgb((0.3, 0.75, 1.0)),
                       emit_strength=0.6, coat=1.0), leather, brass, z=0.066)
    return ctx


def engineer(C):
    """도하 킴: a work vest over bare arms (the coverall tied at the waist is out of frame), welding
    goggles pushed up, cropped hair, a grease smudge."""
    ctx = build_human(C)
    body = Body(sw=1.06, bulk=1.05)
    tank = L.fabric("Vest", L.srgb((0.80, 0.78, 0.72)), rough=0.85, sheen=0.4, weave=5200, kind="canvas")
    cover = L.fabric("Coverall", L.srgb((0.30, 0.38, 0.48)), rough=0.8, sheen=0.3, weave=4500, kind="canvas")
    leather = L.pbr("Leather", L.srgb((0.22, 0.15, 0.10)), rough=0.5, bump=0.3, scale=500)
    metal = L.pbr("Metal", L.srgb((0.62, 0.64, 0.68)), rough=0.3, metal=1.0, scratches=0.6)
    lo, hi = (-0.32, -0.16, -0.62), (0.32, 0.17, -0.14)
    # bare shoulders and arms in skin
    def arms(p):
        sc = body.sculpt(p)
        return sc.d
    mesh("Arms", arms, ctx.skin, lo, hi, 0.0028)

    def vest(p, d):
        # sleeveless: cut away the arms and shoulders outside the straps
        ax = np.abs(p[:, 0])
        return smax(d, ax - (0.118 + 0.22 * np.clip(-0.26 - p[:, 2], 0, 1)), 0.008)
    vf = garment(body, t=0.005, neck_r=0.064, v_depth=0.04, v_width=0.03, seed=5, amp=0.0016, extra=vest)
    mesh("Vest", vf, tank, lo, hi, 0.0026)
    # a coverall strap over the left shoulder (the coverall itself hangs from the waist out of frame)
    st = [(0.1, 0.1, -0.2), (0.108, 0.0, -0.205), (0.1, -0.1, -0.28), (0.09, -0.125, -0.45), (0.085, -0.115, -0.62)]
    strap("Strap", vf, st, 0.036, cover, off=0.003)
    cl = snap(vf, [(0.092, -0.15, -0.36)], 0.007)[0]
    tube("StrapClip", [cl + np.array([-0.02, 0, 0]), cl + np.array([0.02, 0, 0])], 0.006, metal, n=8)
    # pencil behind the right ear
    h = ctx.head
    tube("Pencil", [(-0.07, h.ear_c[1] - 0.02, h.ear_c[2] + 0.03), (-0.074, h.ear_c[1] + 0.05, h.ear_c[2] + 0.04)], 0.0035,
         L.pbr("Pencil", L.srgb((0.9, 0.65, 0.15)), rough=0.5), n=6)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    goggles(ctx, L.pbr("WeldLens", L.srgb((0.08, 0.2, 0.16)), rough=0.05, metal=0.4, coat=1.0), leather, metal, z=0.078, lens_r=0.023)
    return ctx


def mercenary(C):
    """카야 렌: a dark bodysuit under an armoured vest with plates, a shoulder guard with a red accent,
    a visor headset with a glowing red lens over the right eye; red hair, shaved sides."""
    ctx = build_human(C)
    body = Body(sw=1.0, fem=1.0, bulk=1.0, woman=1.0)
    suit = L.fabric("Suit", L.srgb((0.14, 0.15, 0.18)), rough=0.55, sheen=0.3, weave=10000)
    armor = L.pbr("Armor", L.srgb((0.27, 0.30, 0.34)), rough=0.4, metal=0.4, scratches=0.7, bump=0.2)
    accent = L.pbr("Accent", L.srgb((0.85, 0.22, 0.25)), rough=0.35, metal=0.2, scratches=0.3)
    metal = L.pbr("Metal", L.srgb((0.55, 0.57, 0.6)), rough=0.3, metal=1.0, scratches=0.5)
    lo, hi = (-0.32, -0.16, -0.62), (0.32, 0.17, -0.14)
    sf = garment(body, t=0.004, neck_r=0.062, seed=6, amp=0.0012)
    mesh("Suit", sf, suit, lo, hi, 0.0028)
    neckline("SuitHem", sf, 0.062, suit)
    col = lambda p: smax(S.shell(np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.028) * 1.02) ** 2) - 0.064, 0.0025),  # noqa: E731
                         np.abs(p[:, 2] + 0.192) - 0.02, 0.002)
    mesh("Collar", col, suit, (-0.08, -0.06, -0.22), (0.08, 0.1, -0.16), 0.0012)

    def vest(p):
        d = body.sdf(p) - 0.02
        d = smax(d, -neck_hole(p, 0.085), 0.01)
        ax = np.abs(p[:, 0])
        d = smax(d, ax - 0.14, 0.01)
        return np.maximum(d, -0.62 - p[:, 2])
    mesh("Vest", vest, armor, lo, hi, 0.0024)
    for i, z in enumerate((-0.27, -0.325, -0.38)):
        pl = lambda p, z=z: smax(S.box(p, (0, -0.105, z), (0.12, 0.03, 0.022), rnd=0.006), -(body.sdf(p) - 0.024), 0.004)  # noqa: E731
        mesh(f"Plate{i}", pl, armor, (-0.15, -0.16, z - 0.04), (0.15, -0.05, z + 0.04), 0.0014)
    mesh("Badge", lambda p: smax(S.box(p, (0.06, -0.125, -0.29), (0.012, 0.03, 0.03), rnd=0.003), -(body.sdf(p) - 0.03), 0.003), accent,
         (0.03, -0.16, -0.33), (0.09, -0.08, -0.25), 0.001)
    sh = lambda p: smax(sph(p, (0.165, 0.02, -0.245), 0.072), -sph(p, (0.165, 0.02, -0.26), 0.064), 0.004)  # noqa: E731
    sh2 = lambda p: smax(sh(p), -(p[:, 2] + 0.275), 0.006)  # noqa: E731
    mesh("ShoulderGuard", sh2, armor, (0.07, -0.08, -0.29), (0.26, 0.11, -0.16), 0.0016)
    mesh("ShoulderStripe", lambda p: smax(sh2(p) - 0.001, np.abs(p[:, 2] + 0.262) - 0.005, 0.001), accent, (0.07, -0.08, -0.29),
         (0.26, 0.11, -0.16), 0.0012)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    headset(ctx, metal, L.pbr("Rubber", L.srgb((0.06, 0.06, 0.07)), rough=0.7), side=-1, mic=False)
    vis = L.coated_lens("VisorGlass", L.srgb((1.0, 0.72, 0.74)), 0.5)
    visor(ctx, vis, metal, cover=(-0.92, -0.2), z=0.003, height=0.0095)
    return ctx


def archaeologist(C):
    """이오 바스: a striped poncho with a geometric band, a wide-brimmed hat, a satchel strap, a monocle
    magnifier on the right eye; grey hair and moustache."""
    ctx = build_human(C)
    body = Body(sw=0.98)
    poncho = L.fabric("Poncho", L.srgb((0.55, 0.38, 0.22)), rough=0.9, sheen=0.5, weave=2850, fuzz=0.8, kind="canvas",
                      pattern=(L.srgb((0.3, 0.42, 0.55)), 22.0, "Z"))
    cream = L.fabric("Band", L.srgb((0.88, 0.8, 0.62)), rough=0.9, sheen=0.5, weave=2850, fuzz=0.8, kind="canvas",
                     pattern=(L.srgb((0.62, 0.22, 0.16)), 140.0, "X"))
    shirt = L.fabric("Shirt", L.srgb((0.3, 0.27, 0.22)), rough=0.85, weave=6300)
    hat = L.fabric("Hat", L.srgb((0.38, 0.28, 0.18)), rough=0.85, sheen=0.25, weave=2500, fuzz=0.8, kind="felt")
    band = L.fabric("HatBand", L.srgb((0.3, 0.42, 0.55)), rough=0.8, weave=6300, kind="twill")
    leather = L.pbr("Leather", L.srgb((0.30, 0.20, 0.12)), rough=0.55, bump=0.3, scale=500)
    brass = L.pbr("Brass", L.srgb((0.78, 0.66, 0.38)), rough=0.3, metal=1.0, scratches=0.4)
    lo, hi = (-0.34, -0.17, -0.62), (0.34, 0.17, -0.14)
    mesh("Shirt", garment(body, t=0.004, neck_r=0.062, seed=7, amp=0.0008), shirt, lo, hi, 0.003)

    def pon(p):
        # a wide cone from the neck over the shoulders (drapes, does not follow the arms)
        q = p - np.array([0, 0.02, -0.17])
        rr = np.sqrt(q[:, 0] ** 2 + (q[:, 1] * 1.35) ** 2)
        cone = rr - (0.075 + np.clip(-q[:, 2], 0, None) * 1.45)
        d = smin(cone, body.sdf(p) - 0.016, 0.03)
        # the wool falls from the shoulders in broad vertical folds that deepen toward the hem
        ang = np.arctan2(q[:, 0], -q[:, 1])
        drape = np.sin(ang * 13.0 + 2.5 * NOISE[2](p, 12.0)) * np.clip(-(q[:, 2] + 0.06) * 6.0, 0.0, 1.0)
        d = d + 0.0045 * drape + folds(p, 0.002, 2, 0.6)
        d = smax(d, -neck_hole(p, 0.071), 0.006)
        d = smax(d, p[:, 2] + 0.163, 0.006)                  # the rolled neck edge of the poncho
        return np.maximum(d, -0.62 - p[:, 2])
    mesh("Poncho", pon, poncho, lo, hi, 0.0028)
    mesh("PonchoBand", lambda p: smax(pon(p) - 0.0015, np.abs(p[:, 2] + 0.47) - 0.022, 0.002), cream, lo, hi, 0.0022)
    # the rolled neck of the poncho: a soft wool roll round the opening
    roll = []
    for i in range(72):
        a = 2 * math.pi * i / 72
        r = 0.079 + 0.0025 * math.sin(a * 5 + 1.0)
        roll.append((math.sin(a) * r, 0.02 - math.cos(a) * r / 1.35, -0.166 + 0.002 * math.sin(a * 3)))
    tube("PonchoRoll", roll, 0.0105, poncho, n=14, closed=True, profile=(1.0, 0.8))
    st = [(-0.14, 0.0, -0.21), (-0.09, -0.13, -0.29), (0.04, -0.16, -0.4), (0.16, -0.13, -0.6)]
    strap("Strap", pon, st, 0.028, leather, off=0.007)
    # hat: crown and wide brim, a band
    h = ctx.head
    top = 0.128
    R = np.array(Vector((0, 0.18, 1.0)).normalized().to_track_quat("Z", "Y").to_matrix())
    prof = [(0.0, top + 0.055), (0.05, top + 0.052), (0.074, top + 0.03), (0.08, top - 0.02), (0.083, top - 0.05),
            (0.16, top - 0.062), (0.172, top - 0.058), (0.168, top - 0.052), (0.086, top - 0.044), (0.078, top - 0.04), (0.0, top - 0.04)]
    lathe("Hat", prof, hat, n=72, center=(0, 0.004, -0.0), rot=R, scale=(1.0, 1.1, 1.0))
    lathe("HatBand", [(0.0832, top - 0.047), (0.0835, top - 0.03), (0.0, top - 0.03)], band, n=72, center=(0, 0.004, 0), rot=R,
          scale=(1.0, 1.1, 1.0))
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    # monocle on the right eye
    e = h.eye * np.array([-1, 1, 1]) + np.array([0, -0.019, 0.0])
    R2 = np.array(Vector((0.15, -1, 0.05)).to_track_quat("Z", "Y").to_matrix())
    lathe("Monocle", [(0.0155, -0.002), (0.0175, -0.002), (0.0178, 0.003), (0.0155, 0.003), (0.0155, -0.002)], brass, n=48, center=e, rot=R2)
    lathe("MonocleLens", [(0.0, 0.0012), (0.0158, 0.0005), (0.0, -0.0004)], L.coated_lens("MonoGlass", (0.98, 0.96, 0.9), 0.5), n=40,
          center=e, rot=R2)
    tube("MonocleChain", [e + np.array([-0.016, 0.002, -0.006]), e + np.array([-0.03, 0.02, -0.06]), (-0.06, -0.05, -0.2)], 0.0009, brass, n=6)
    return ctx


def npc_victor(C):
    """빅터: a big grey-bearded veteran mechanic: a work shirt with a collar under a leather apron bib,
    a flat cap, a screwdriver in the apron pocket."""
    ctx = build_human(C)
    body = Body(sw=1.12, bulk=1.22, chest=1.1)
    shirt = L.fabric("Shirt", L.srgb((0.36, 0.42, 0.5)), rough=0.85, sheen=0.35, weave=7000, kind="twill")
    apron = L.pbr("Apron", L.srgb((0.38, 0.24, 0.14)), rough=0.55, bump=0.5, scale=260, scratches=0.5, grain=0.6)
    metal = L.pbr("Metal", L.srgb((0.55, 0.57, 0.6)), rough=0.3, metal=1.0, scratches=0.5)
    cap_m = L.fabric("Cap", L.srgb((0.25, 0.27, 0.30)), rough=0.85, sheen=0.3, weave=4200, fuzz=0.8, kind="canvas")
    lo, hi = (-0.36, -0.18, -0.62), (0.36, 0.18, -0.14)
    mesh("Shirt", garment(body, t=0.006, neck_r=0.07, v_depth=0.05, v_width=0.03, seed=8, amp=0.0018), shirt, lo, hi, 0.0028)
    for s in (1, -1):   # shirt collar points
        mesh(f"CollarPt{s}", lambda p, s=s: smax(S.box(p, (s * 0.04, -0.06, -0.212), (0.03, 0.022, 0.003),
                                                         R=S.rot_matrix(0.7, 0.0, s * 0.5), rnd=0.002), -(body.sdf(p) - 0.006), 0.002),
             shirt, (s * 0.04 - 0.06, -0.12, -0.27), (s * 0.04 + 0.06, 0.0, -0.17), 0.0011)

    def bib(p):
        b_ = body.sdf(p)
        d = np.maximum(b_ - 0.0165, 0.0115 - b_)          # a 5 mm leather shell over the shirt
        ax = np.abs(p[:, 0])
        return np.maximum(d, np.maximum(ax - (0.072 + 0.08 * np.clip(-0.24 - p[:, 2], 0, 1)),
                                                                                    np.maximum(p[:, 2] + 0.222, p[:, 1] + 0.02)))
    mesh("Apron", bib, apron, lo, hi, 0.002)
    shf = lambda p: body.sdf(p) - 0.008  # noqa: E731
    for s in (1, -1):
        strap(f"ApronStrap{s}", shf, [(s * 0.062, -0.15, -0.226), (s * 0.068, -0.12, -0.205), (s * 0.082, -0.04, -0.186), (s * 0.088, 0.07, -0.19)],
              0.026, apron, off=0.004)
        rv = snap(shf, [(s * 0.064, -0.15, -0.230)], 0.009)[0]
        tube(f"Rivet{s}", [rv, rv + np.array([0, -0.004, 0])], 0.0042, metal, n=8)
    tube("Screwdriver", [(0.04, -0.125, -0.36), (0.043, -0.13, -0.29)], 0.0035, L.pbr("Handle", L.srgb((0.85, 0.3, 0.1)), rough=0.4), n=8)
    tube("ScrewShaft", [(0.043, -0.13, -0.29), (0.044, -0.131, -0.265)], 0.0014, metal, n=6)
    # flat cap: a soft crown that sits down over the head to the forehead, and a short peak
    Wh = ctx.head.s["W"]

    def cap_fn(p):
        q = p - np.array([0, 0.012, 0.023])
        crown = ell(q, (0, -0.004, 0.012), (0.085 * Wh, 0.106, 0.098))
        crown = smax(crown, -(p[:, 2] - (0.060 + 0.22 * np.clip(p[:, 1] + 0.02, 0, 1) * 0.1)), 0.004)   # cut below the band line
        crown = smax(crown, -ell(q, (0, -0.004, 0.0), (0.0765 * Wh, 0.097, 0.0905)), 0.002)             # hollow
        peak = smax(ell(p, (0, -0.090, 0.066), (0.066, 0.04, 0.0055)), p[:, 1] + 0.07, 0.004)
        return smin(crown, peak, 0.006)
    mesh("Cap", cap_fn, cap_m, (-0.11, -0.14, 0.048), (0.11, 0.13, 0.15), 0.0013)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    return ctx


def npc_lyra_analyst(C):
    """라이라: a tidy navy observatory uniform with silver piping and a stand collar, epaulettes, a
    signal-analysis visor across the eyes and a headset with an antenna; a ponytail."""
    ctx = build_human(C)
    body = Body(sw=0.92, fem=1.0, woman=1.0)
    uni = L.fabric("Uniform", L.srgb((0.12, 0.15, 0.30)), rough=0.7, sheen=0.6, weave=7800, kind="twill")
    silver = L.pbr("Silver", L.srgb((0.80, 0.82, 0.86)), rough=0.22, metal=1.0, scratches=0.2)
    metal = L.pbr("Metal", L.srgb((0.6, 0.62, 0.68)), rough=0.3, metal=1.0, scratches=0.4)
    lo, hi = (-0.3, -0.16, -0.62), (0.3, 0.17, -0.14)
    uf = garment(body, t=0.007, neck_r=0.064, seed=9, amp=0.0012)
    mesh("Uniform", uf, uni, lo, hi, 0.0028)
    neckline("UniformHem", uf, 0.064, silver, rad=0.0026)
    col = lambda p: smax(S.shell(np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.028) * 1.02) ** 2) - 0.064, 0.0025),  # noqa: E731
                         np.abs(p[:, 2] + 0.19) - 0.018, 0.002)
    mesh("Collar", lambda p: smax(col(p), -np.maximum(np.abs(p[:, 0]) - 0.012, p[:, 1] + 0.03), 0.002), uni, (-0.08, -0.06, -0.22),
         (0.08, 0.1, -0.16), 0.0012)
    mesh("CollarPiping", lambda p: smax(S.shell(np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.028) * 1.02) ** 2) - 0.0642, 0.0032),
                                         np.abs(p[:, 2] + 0.1725) - 0.0016, 0.0008), silver, (-0.08, -0.06, -0.18), (0.08, 0.1, -0.165), 0.0008)
    # front placket piping, slightly off centre
    mesh("Piping", lambda p: np.maximum(np.maximum(np.abs(p[:, 0] - 0.018) - 0.0025, np.abs(body.sdf(p) - 0.0085) - 0.0014),
                                        np.maximum(-0.62 - p[:, 2], p[:, 2] + 0.205)), silver, lo, hi, 0.0013)
    for s in (1, -1):
        ep = lambda p, s=s: smax(S.box(p, (s * 0.135, 0.02, -0.228), (0.05, 0.028, 0.004), R=S.rot_matrix(0, s * 0.35, 0), rnd=0.003),  # noqa: E731
                                 -(body.sdf(p) - 0.0075), 0.002)
        mesh(f"Epaulette{s}", ep, silver, (s * 0.135 - 0.07, -0.03, -0.27), (s * 0.135 + 0.07, 0.07, -0.19), 0.0012)
    badge = L.glow("Badge", L.srgb((0.55, 0.6, 1.0)), 3.0)
    mesh("BadgeLight", lambda p: smax(S.box(p, (-0.06, -0.1, -0.29), (0.016, 0.03, 0.005), rnd=0.002), -(body.sdf(p) - 0.0095), 0.0015),
         badge, (-0.09, -0.14, -0.31), (-0.03, -0.06, -0.27), 0.0008)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    vis = L.coated_lens("VisorGlass", L.srgb((0.86, 0.84, 1.0)), 0.5)
    visor(ctx, vis, metal, cover=(-1.6, 1.6), z=0.004, height=0.0088)
    headset(ctx, metal, L.pbr("Rubber", L.srgb((0.06, 0.06, 0.07)), rough=0.7), side=1, antenna=True,
            glow_mat=L.glow("AntennaGlow", L.srgb((0.6, 0.6, 1.0)), 6.0), mic=False)
    headset(ctx, metal, L.pbr("Rubber2", L.srgb((0.06, 0.06, 0.07)), rough=0.7), side=-1, mic=True)
    return ctx


# ------------------------------------------------------------------ the fox-folk merchant
class FoxHead:
    """A red fox's head on a person's shoulders (Hana): a narrow skull with wide cheek arches, a long
    slender muzzle with a slight stop, a lower jaw tucked under it, a black rhinarium with comma
    nostrils, black lips, large triangular ears cupped forward, almond eyes set obliquely under a
    soft brow, a thick neck. Frame and API as portraitkit.Head (eye, fissure, tip, ear_c, sdf,
    regions)."""

    O = np.array([0.0, 0.0, -0.040])    # the head sits this much lower than a person's: a short neck under the jaw
    K = 1.14                             # and a little larger than a real fox's, to sit on a person's shoulders
    P = np.array([0.0, 0.026, -0.170])   # (scaled about the base of the neck)

    def __init__(self):
        self.s = dict(W=1.0, fem=0.6, age=0.2)
        # the model frame (*_m): the fox head as modelled; the world frame: scaled by K about P
        self.R_eye_m = 0.0095
        # T11b: the eyes sit back in their sockets under a soft brow, the lids drawn to a fox's almond
        self.eye_m = np.array([0.0250, -0.0488, 0.0118]) + self.O
        self.fis_m = dict(inner=(-0.0096, -0.0036), outer=(0.0100, 0.0036), top=(-0.0010, 0.0047), bottom=(0.0016, -0.0041))
        self.tip_m = np.array([0.0, -0.1585, -0.0175]) + self.O
        self.ear_c_m = np.array([0.0335, 0.0080, 0.0760]) + self.O
        self.ear_R = S.rot_matrix(-0.20, 0.0, 0.0) @ S.rot_matrix(0.0, 0.38, 0.0)   # leans back, then out
        K = self.K
        self.R_eye = self.R_eye_m * K
        self.eye, self.tip, self.ear_c = self.to_w(self.eye_m), self.to_w(self.tip_m), self.to_w(self.ear_c_m)
        self.mouth_z = self.to_w(np.array([0.0, 0.0, -0.040 + self.O[2]]))[2]
        self.fissure = {k: (v[0] * K, v[1] * K) for k, v in self.fis_m.items()}
        (self.cu, self.ru), (self.cl, self.rl) = PK.Head._circle(self.fissure["inner"], self.fissure["top"], self.fissure["outer"]), \
            PK.Head._circle(self.fissure["inner"], self.fissure["bottom"], self.fissure["outer"])
        f = self.fis_m
        (self.cu_m, self.ru_m), (self.cl_m, self.rl_m) = PK.Head._circle(f["inner"], f["top"], f["outer"]), \
            PK.Head._circle(f["inner"], f["bottom"], f["outer"])

    def to_m(self, p):
        return self.P + (np.asarray(p, dtype=float) - self.P) / self.K

    def to_w(self, p):
        return self.P + (np.asarray(p, dtype=float) - self.P) * self.K

    def aperture2d_m(self, pm):
        q = np.stack([pm[:, 0] - self.eye_m[0], pm[:, 2] - self.eye_m[2]], axis=1)
        return np.maximum(np.linalg.norm(q - self.cu_m, axis=1) - self.ru_m, np.linalg.norm(q - self.cl_m, axis=1) - self.rl_m)

    def ear_local_m(self, pm):
        """Model points (mirrored to +X) in the left ear's frame: x across, y through (front -y), z up its height."""
        return S.local(pm, self.ear_c_m, self.ear_R)

    def ear_local(self, p):
        return self.ear_local_m(self.to_m(p))

    def _ear(self, pm):
        l = self.ear_local_m(pm)
        H = 0.088
        h = np.clip(l[:, 2] / H, 0.0, 1.0)
        w = 0.0265 * (1.0 - h) ** 0.85 + 0.0030
        xw = np.clip(np.abs(l[:, 0]) / w, 0.0, 1.0)
        ys = 0.0085 * (1.0 - xw ** 2) * (1.0 - 0.6 * h) - 0.0030       # cupped: the middle sits back, the rims come forward
        th = 0.0034 * (1.0 - 0.5 * h) + 0.0012
        d = np.maximum(np.maximum(np.abs(l[:, 1] - ys) - th, np.abs(l[:, 0]) - w), np.maximum(-l[:, 2] - 0.012, l[:, 2] - H))
        # a soft inner hollow behind the front rims
        return d * 0.8

    def sdf(self, p):
        return self.K * self._sdf(self.to_m(p) - self.O)

    def _sdf(self, p):
        """The head in its own frame (the model frame before the offset O)."""
        O = self.O
        e, R = self.eye_m - O, self.R_eye_m
        tip = self.tip_m - O
        sc = S.Sculpt(p)
        sc.ell((0, 0.020, 0.032), (0.045, 0.062, 0.046), 0.0)                                       # cranium
        sc.ell((0, -0.022, 0.024), (0.034, 0.036, 0.030), 0.020)                                    # forehead
        sc.ell((0.040, -0.016, 0.002), (0.013, 0.030, 0.015), 0.020, mirror=True)                  # cheek arches
        sc.ell((0.030, -0.040, -0.006), (0.016, 0.026, 0.018), 0.016, mirror=True)                 # under the eyes
        sc.ell((0.0255, -0.047, 0.0235), (0.0120, 0.0105, 0.0055), 0.007, mirror=True)              # the brow over the eye
        sc.ell((0.0270, -0.049, -0.0005), (0.0120, 0.0105, 0.0050), 0.006, mirror=True)             # the cheek under it
        # muzzle: tapered, narrow and tall-ish; the nose bridge runs straight to the rhinarium
        sc.add(lambda q: cap(q * np.array([1.18, 1.0, 1.0]), (0, -0.045, -0.003), (0, -0.148, -0.0150), 0.0235, 0.0090),
               (0, -0.095, -0.01), 0.08, 0.016)
        sc.cap((0, -0.050, 0.010), (0, -0.140, -0.0085), 0.0085, 0.0050, k=0.012)                   # nasal bridge
        sc.add(lambda q: cap(q * np.array([1.25, 1.0, 1.0]), (0, -0.040, -0.026), (0, -0.128, -0.0305), 0.0190, 0.0072),
               (0, -0.085, -0.028), 0.07, 0.010)                                                    # lower jaw
        sc.ell((0, -0.118, -0.0335), (0.0085, 0.012, 0.0065), 0.006)                                # chin
        sc.ell((0.032, -0.010, -0.030), (0.020, 0.030, 0.024), 0.020, mirror=True)                 # jowl / ruff base
        # rhinarium (nose pad) with a philtrum groove and comma nostrils
        sc.ell(tip, (0.0094, 0.0078, 0.0070), 0.004)
        sc.cap(tip + np.array([0, -0.0076, -0.0010]), tip + np.array([0, -0.004, -0.0090]), 0.0007, k=0.0008, cut=True)
        sc.ell((0.0050, tip[1] - 0.0045, tip[2] - 0.0005), (0.0022, 0.0030, 0.0016), 0.0008, mirror=True,
               R=S.rot_matrix(0, 0.5, 0.35), cut=True)
        # mouth line: from under the nose back to the corner, curving up
        ml = [(0.0, tip[1] + 0.008, -0.0285), (0.009, -0.132, -0.0305), (0.019, -0.100, -0.0320), (0.024, -0.072, -0.0300),
              (0.0255, -0.058, -0.0255)]
        sc.chain(ml, [0.0010, 0.0011, 0.0011, 0.0010, 0.0008], k=0.0012, mirror=True, cut=True)
        # eyes: lids round the eyeball, the almond opening
        sc.sph(e, R + 0.0019, 0.0040, mirror=True)

        def cutf(q):
            return np.maximum(np.maximum(self.aperture2d_m(q + O), q[:, 1] - (e[1] - 0.002)), np.linalg.norm(q - e, axis=1) - (R + 0.0045))
        sc.cut(cutf, e, R + 0.0045, 0.0007, mirror=True)
        sc.sph(e, R + 0.0003, 0.0003, mirror=True, cut=True)
        # ears
        sc.add(lambda q: self._ear(q + O), self.ear_c_m - O + np.array([0.01, 0.0, 0.045]), 0.07, 0.010, mirror=True)
        # neck
        sc.add(lambda q: cap(q * np.array([0.95, 1, 1]), (0, 0.022, -0.020), (0, 0.030, -0.20), 0.040, 0.052), (0, 0.026, -0.11), 0.16, 0.030)
        return sc.d

    def nostrils(self, p):
        tip = self.tip_m
        q = p.copy()
        q[:, 0] = np.abs(q[:, 0])
        return ell(q, (0.0050, tip[1] - 0.0045, tip[2] - 0.0005), (0.0022, 0.0030, 0.0016), R=S.rot_matrix(0, 0.5, 0.35))

    def nose_pad(self, p):
        """The rhinarium as its own surface just over the head's nose: the nostrils and the groove cut in."""
        return self.K * self.nose_pad_m(self.to_m(p))

    def nose_pad_m(self, p):
        tip = self.tip_m
        d = ell(p, tip, (0.0097, 0.0081, 0.0073))
        d = smax(d, -self.nostrils(p), 0.0008)
        d = smax(d, -cap(p, tip + np.array([0, -0.0080, -0.0010]), tip + np.array([0, -0.004, -0.0092]), 0.0007), 0.0008)
        return smax(d, -(p[:, 1] - (tip[1] + 0.004)), 0.002)

    def regions(self, v):
        z = np.zeros(len(v))
        return dict(lip=z, red=z, lid=z, under=z, beard=z, brow=z)

    # -------------------------------------------------- the coat's markings
    def markings(self, p):
        """(white, black, dark) masks of a red fox's coat at points p: the white of the upper lip,
        cheeks, chin and throat; the black of the ear backs and tips, the lips, the eye rims; dark
        tear lines from the inner eye corners and a darker muzzle top by the nose."""
        p = self.to_m(p) - self.O
        x, y, z = p[:, 0], p[:, 1], p[:, 2]
        ax = np.abs(x)
        # the white: below a line from the nose's underside back under the eye to the cheek ruff
        zl = np.interp(y, [-0.17, -0.13, -0.09, -0.06, -0.03, 0.0, 0.04], [-0.022, -0.020, -0.013, -0.006, -0.008, -0.020, -0.050])
        zl = zl + 0.004 * NOISE[1](p, 140.0)
        white = PK.sstep(zl + 0.002, zl - 0.004, z) * PK.sstep(0.06, 0.04, y)
        white = np.maximum(white, PK.sstep(-0.060, -0.075, z) * PK.sstep(0.05, 0.03, y))        # chin, throat
        l = self.ear_local_m(np.column_stack([ax, y, z]) + self.O)
        on_ear = (l[:, 2] > 0.004) & (np.abs(l[:, 0]) < 0.034)
        H = 0.088
        h = np.clip(l[:, 2] / H, 0, 1)
        w = 0.0265 * (1.0 - h) ** 0.85 + 0.0030
        xw = np.clip(np.abs(l[:, 0]) / w, 0.0, 1.0)
        ys = 0.0085 * (1.0 - xw ** 2) * (1.0 - 0.6 * h) - 0.0030
        back = on_ear & (l[:, 1] > ys)
        black = np.where(back, PK.sstep(0.008, 0.022, l[:, 2]), 0.0)
        black = np.maximum(black, on_ear * PK.sstep(0.058, 0.068, l[:, 2]))                        # tips
        inner = on_ear & (l[:, 1] <= ys) & (l[:, 2] < 0.062)
        # tear lines and a darker muzzle top
        a = np.array([0.0165, -0.060, 0.0060])
        b = np.array([0.0150, -0.092, -0.0115])
        q = np.column_stack([ax, y, z])
        t = np.clip(((q - a) @ (b - a)) / ((b - a) @ (b - a)), 0, 1)
        dl = np.linalg.norm(q - (a + t[:, None] * (b - a)), axis=1)
        dark = PK.sstep(0.0035, 0.0012, dl) * (1 - 0.6 * t)
        dark = np.maximum(dark, 0.45 * PK.sstep(-0.130, -0.150, y) * PK.sstep(-0.024, -0.014, z) * PK.sstep(0.012, 0.004, ax))
        return white, black, dark, inner.astype(float)


def npc_hana(C):
    """하나: a red-fox merchant: a teal long coat with a high collar, a chunky amber knitted scarf
    wound twice round the neck with one end hanging, a glowing brooch; a groomed red coat (guard hair
    over a soft undercoat) with a white chin, cheeks and throat, black ear backs, black lips, a wet
    black nose, amber eyes with vertical slit pupils, whiskers."""
    ctx = Ctx()
    ctx.rng = rng = np.random.default_rng(C.get("seed", 31))
    head = FoxHead()
    ctx.head, ctx.fn = head, head.sdf
    russet, russet_d = np.array(L.srgb((0.80, 0.37, 0.12))), np.array(L.srgb((0.60, 0.25, 0.08)))
    white_c, cream = np.array(L.srgb((0.95, 0.93, 0.89))), np.array(L.srgb((0.92, 0.84, 0.72)))
    black_c, brown = np.array(L.srgb((0.055, 0.042, 0.038))), np.array(L.srgb((0.20, 0.10, 0.05)))

    def colour(p, under=False):
        wh, bl, dk, inn = head.markings(p)
        base = russet + (russet_d - russet) * PK.sstep(-0.02, 0.06, p[:, 1])[:, None] * PK.sstep(0.0, 0.06, p[:, 2])[:, None]
        c = base * (1 - wh[:, None]) + white_c * wh[:, None]
        c = c * (1 - inn[:, None]) + cream * inn[:, None]
        c = c * (1 - dk[:, None]) + brown * dk[:, None]
        c = c * (1 - bl[:, None]) + black_c * bl[:, None]
        if under:   # the undercoat: greyer and paler under the russet
            g = np.array(L.srgb((0.55, 0.47, 0.40)))
            c = c * 0.55 + g * 0.45 * (1 - wh[:, None]) + c * 0.45 * wh[:, None]
        return c * np.random.default_rng(2 + under).uniform(0.86, 1.1, (len(p), 1))

    # the skin under the fur: dark where the fur is dark, a darker version of the coat elsewhere
    skin = bpy.data.materials.new("FurSkin")
    t = L.NT(skin)
    sb = t.bsdf(Base_Color=t.attr("fcol", "Color"), Roughness=0.55)
    sb.inputs["Subsurface Weight"].default_value = 0.2
    sb.inputs["Subsurface Scale"].default_value = 0.002
    t.output(sb)
    ob, verts = mesh("Head", head.sdf, skin, (-0.1, -0.175, -0.235), (0.1, 0.11, 0.15), VOX)
    ctx.verts = verts
    fc = colour(verts) * 0.55
    rim = np.minimum(np.linalg.norm(verts - head.eye, axis=1), np.linalg.norm(verts - head.eye * np.array([-1, 1, 1]), axis=1))
    lid = PK.sstep(head.R_eye + 0.0045, head.R_eye + 0.0020, rim)
    fc = fc * (1 - lid[:, None]) + black_c * lid[:, None]
    vmm = head.to_m(verts)
    lipm = PK.sstep(0.0035, 0.0015, np.abs(vmm[:, 2] - head.O[2] - np.interp(vmm[:, 1], [-0.16, -0.13, -0.10, -0.072, -0.058],
                                                                              [-0.0285, -0.0305, -0.0320, -0.0300, -0.0255]))) * (vmm[:, 1] < -0.05)
    fc = fc * (1 - lipm[:, None]) + black_c * lipm[:, None]
    inn_v = head.markings(verts)[3]                        # the skin inside the ears: dark, under the tufts
    fc = fc * (1 - inn_v[:, None]) + np.array(L.srgb((0.17, 0.12, 0.11)))[None, :] * inn_v[:, None]
    a = ob.data.attributes.new("fcol", "FLOAT_COLOR", "POINT")
    a.data.foreach_set("color", np.concatenate([fc, np.ones((len(fc), 1))], axis=1).astype(np.float32).ravel())
    # the wet nose: black leather with a cobblestone grain and a moist coat
    pad = bpy.data.materials.new("NosePad")
    t = L.NT(pad)
    obj = t.coords("Object")
    cell = t.voronoi(obj, 2200.0, 1.0, feature="DISTANCE_TO_EDGE")
    hgt = t.sstep(0.0, 0.12, cell)
    bp = t.node("ShaderNodeBump", Strength=0.7, Distance=0.0004)
    t.set(bp, "Height", hgt)
    nb = t.bsdf(Base_Color=t.mix(t.math("MULTIPLY", hgt, 0.5), (0.012, 0.010, 0.010), (0.035, 0.028, 0.027)), Roughness=0.22,
                Normal=bp.outputs["Normal"])
    nb.inputs["Coat Weight"].default_value = 1.0
    nb.inputs["Coat Roughness"].default_value = 0.06
    t.output(nb)
    mesh("NosePadSkin", head.nose_pad, pad, head.tip - 0.02, head.tip + 0.02, 0.0005)
    # ---- the coat, the collar, the knitted scarf, the brooch
    body = Body(sw=0.92, fem=0.6)
    coat = L.fabric("Coat", L.srgb((0.15, 0.36, 0.42)), rough=0.7, sheen=0.5, weave=6300, kind="twill")
    lo, hi = (-0.3, -0.16, -0.62), (0.3, 0.17, -0.14)
    hf = garment(body, t=0.01, neck_r=0.068, seed=10, amp=0.0016)
    mesh("Coat", hf, coat, lo, hi, 0.0028)
    neckline("CoatHem", hf, 0.068, coat)
    col = lambda p: smax(S.shell(np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.028) * 1.02) ** 2) - 0.072, 0.003),  # noqa: E731
                         np.abs(p[:, 2] + 0.19) - 0.026, 0.002)
    mesh("Collar", lambda p: smax(col(p), -np.maximum(np.abs(p[:, 0]) - 0.02, p[:, 1] + 0.03), 0.003), coat,
         (-0.09, -0.07, -0.23), (0.09, 0.11, -0.15), 0.0013)
    scarf_knit(ctx, L.knit("Scarf", L.srgb((0.96, 0.68, 0.20)), stitch=0.0058, rib=True))
    bro = np.array([0.050, -0.122, -0.300])
    mesh("Brooch", lambda p: ell(p, bro, (0.013, 0.006, 0.013)), L.pbr("BroochGold", L.srgb((0.9, 0.7, 0.3)), rough=0.25, metal=1.0),
         bro - 0.03, bro + 0.03, 0.0007)
    mesh("BroochGem", lambda p: ell(p, bro + np.array([0, -0.004, 0]), (0.008, 0.005, 0.008)), L.glow("Gem", L.srgb((1.0, 0.6, 0.2)), 4.0),
         bro - 0.03, bro + 0.03, 0.0006)
    # ---- eyes: amber with vertical slits, looking a little past the camera
    cp = cam_position(C)
    for s in (1, -1):
        c = Vector((s * head.eye[0], head.eye[1], head.eye[2]))
        L.make_eye(f"Eye{s}", c, cp, head.R_eye, L.srgb(C["iris"]), seed=5 + s, slit=0.78, pupil=0.42, iris_r=0.0072 * head.K,
                   iris_size=0.0070 * head.K)
        L.eye_wet(head, s, (0.2, 0.08, 0.07))
    # ---- fur: a groomed guard coat over a soft undercoat
    vm = verts
    keep = np.linalg.norm(vm - head.tip, axis=1) > 0.0115
    for s in (1, -1):
        keep &= np.linalg.norm(vm - head.eye * np.array([s, 1, 1]), axis=1) > head.R_eye + 0.0034
    keep &= vm[:, 2] > -0.128
    keep &= lipm < 0.5
    wh, bl, dk, inn = head.markings(vm)

    def flen(pw):
        p = head.to_m(pw)
        x, y, z = p[:, 0], p[:, 1], p[:, 2] - head.O[2]
        ax = np.abs(x)
        eyes = np.minimum(np.linalg.norm(p - head.eye_m, axis=1), np.linalg.norm(p - head.eye_m * np.array([-1, 1, 1]), axis=1))
        near_eye = np.clip((eyes - head.R_eye_m - 0.003) / 0.008, 0.45, 1.0)       # fur right up to the lids
        L0 = 0.0060 + 0.0030 * PK.sstep(0.0, 0.06, y)                                    # forehead -> crown
        L0 = L0 - 0.0028 * PK.sstep(-0.07, -0.11, y)                                     # short on the muzzle
        ruff = PK.sstep(0.026, 0.045, ax) * PK.sstep(0.012, -0.010, z) * PK.sstep(-0.075, -0.045, y)
        L0 = L0 + 0.0150 * ruff                                                           # the cheek ruff
        L0 = L0 + 0.0070 * PK.sstep(-0.045, -0.075, z)                                    # throat
        _, _, _, inner = head.markings(pw)
        l = head.ear_local_m(np.column_stack([ax, y, z]) + head.O)
        ear = (l[:, 2] > 0.004) & (np.abs(l[:, 0]) < 0.034)
        L0 = np.where(ear, 0.0032 + 0.0012 * inner, L0)
        return L0 * near_eye * head.K

    def ffield(pw, t):
        p = head.to_m(pw)
        x, y, z = p[:, 0], p[:, 1], p[:, 2] - head.O[2]
        n = len(p)
        sx = np.sign(x)
        ax = np.abs(x)
        back = nrm(np.column_stack([sx * 0.15, np.ones(n), np.full(n, 0.25)]))
        side = nrm(np.column_stack([sx * 0.35, np.ones(n), np.full(n, -0.25)]))
        ruff = nrm(np.column_stack([sx * 1.0, np.full(n, 0.45), np.full(n, -0.7)]))
        down = nrm(np.column_stack([sx * 0.1, np.full(n, 0.35), -np.ones(n)]))
        nape = nrm(np.column_stack([sx * 0.2, np.full(n, 0.7), np.full(n, -0.7)]))
        up = nrm(np.column_stack([np.zeros(n), np.full(n, 0.25), np.ones(n)]))
        wside = PK.sstep(0.008, 0.020, ax)[:, None]
        wruff = (PK.sstep(0.022, 0.040, ax) * PK.sstep(0.010, -0.008, z) * PK.sstep(-0.080, -0.055, y))[:, None]
        wdown = PK.sstep(-0.028, -0.045, z)[:, None] * PK.sstep(0.03, 0.015, ax)[:, None]
        wnape = PK.sstep(0.02, 0.05, y)[:, None]
        l = head.ear_local_m(np.column_stack([ax, y, z]) + head.O)
        wear = ((l[:, 2] > 0.0) & (np.abs(l[:, 0]) < 0.036)).astype(float)[:, None]
        f = back * (1 - wside) + side * wside
        f = f * (1 - wruff) + ruff * wruff
        f = f * (1 - wdown) + down * wdown
        f = f * (1 - wnape) + nape * wnape
        ear_up = (head.ear_R @ np.array([0.0, 0.0, 1.0]))
        eu = np.tile(ear_up, (n, 1))
        eu[:, 0] *= sx
        f = f * (1 - wear) + nrm(eu + up * 0.2) * wear
        # the white tufts inside the ear stand out of the opening, forward and up
        h = np.clip(l[:, 2] / 0.088, 0, 1)
        w_ = 0.0265 * (1.0 - h) ** 0.85 + 0.0030
        ys = 0.0085 * (1.0 - np.clip(np.abs(l[:, 0]) / w_, 0, 1) ** 2) * (1.0 - 0.6 * h) - 0.0030
        win = (wear[:, 0] > 0) & (l[:, 1] <= ys) & (l[:, 2] < 0.064)
        tuft = np.tile(head.ear_R @ nrm(np.array([0.0, -0.9, 0.55])), (n, 1))
        tuft[:, 0] *= sx
        tuft = nrm(tuft - np.column_stack([sx * 0.35, np.zeros(n), np.zeros(n)]))
        f = np.where(win[:, None], tuft, f)
        return nrm(f)

    guard = L.hair_material("Fur", attr_color="color", rough=0.30, tip_light=-0.18, root_dark=0.12, random_color=0.0)
    soft = L.hair_material("Undercoat", attr_color="color", rough=0.45, tip_light=0.05, root_dark=0.15, random_color=0.0)
    w = keep.astype(float) * (1.0 - 0.8 * inn)               # the inside of the ears is left to the tufts
    groots, gnr = HR.sample_surface(head.sdf, verts, w, 2600, rng)
    gl = flen(groots) * rng.uniform(0.85, 1.15, len(groots))
    G = HR.grow(head.sdf, groots, gnr, gl, 7, ffield, lift=0.30, stiff=0.55, gravity=0.08, offset=(0.0004, 0.0022), noise=0.06, rng=rng)
    roots, nr = HR.sample_surface(head.sdf, verts, w, 64000, rng)
    Cg = HR.children(head.sdf, G, groots, roots, clump=0.55, frizz=0.00012, length_var=0.25, rng=rng, offset=0.0006)
    Cg = HR.shorten(Cg, roots, np.clip(flen(roots) / np.maximum(gl[HR.nearest(roots, groots)], 1e-6), 0.3, 1.0))
    HR.curves("FurGuard", Cg, 0.000040, 0.000010, guard, color=colour(roots))
    uroots, unr = HR.sample_surface(head.sdf, verts, w, 70000, rng)
    U = HR.grow(head.sdf, uroots, unr, flen(uroots) * 0.55 * rng.uniform(0.7, 1.1, len(uroots)), 4, ffield, lift=0.55, stiff=0.35,
                offset=(0.0003, 0.0012), noise=0.25, rng=rng)
    HR.curves("FurUnder", U, 0.000030, 0.000014, soft, color=colour(uroots, under=True))
    ear_tufts(head, verts, rng)
    HR.eyelashes(head, L.hair_material("LashMat", melanin=0.95, tip_light=0.0, root_dark=0.0), rng, n_up=34, n_lo=0, length=0.0045,
                 clump=0.2)
    # whiskers: mystacial on the muzzle sides, a pair over each eye, a few on the cheeks
    Wk = []
    for s in (1, -1):
        for i in range(7):
            r0 = head.to_w(np.array([s * (0.0105 + 0.0022 * (i % 4)), -0.138 + 0.0055 * i, -0.0230 - 0.0018 * (i // 2)]) + head.O)
            d = nrm(np.array([s * 1.0, 0.35 + 0.05 * i, -0.06 + 0.03 * (i % 3)]))
            L_ = (0.040 + 0.012 * rng.uniform()) * head.K
            Wk.append(np.stack([r0 + d * L_ * u + np.array([0, 0.004, -0.010]) * u * u for u in np.linspace(0, 1, 8)]))
        for i in range(2):
            r0 = head.eye * np.array([s, 1, 1]) + np.array([s * (-0.002 + 0.004 * i), -0.004, 0.0105])
            d = nrm(np.array([s * 0.5, -0.2, 1.0]))
            Wk.append(np.stack([r0 + d * 0.020 * u + np.array([s * 0.006, 0.004, 0]) * u * u for u in np.linspace(0, 1, 8)]))
    HR.curves("Whiskers", np.array(Wk), 0.00012, 0.00002, L.hair_material("Whisk", melanin=0.98, rough=0.25, tip_light=-0.0, root_dark=0.0))
    return ctx


def ear_tufts(head, verts, rng, n=9000):
    """The white tufts inside a red fox's ears (T11b): long, fine guard hairs from the inner edges and
    the lower half of the ear opening, standing out of the opening in clumps that fan up and in
    toward the ear's midline, over the dark inner skin (so they read as fur, not a pale lining)."""
    pm = head.to_m(verts)
    ax = np.abs(pm[:, 0])
    l = head.ear_local_m(np.column_stack([ax, pm[:, 1], pm[:, 2]]))
    inn = head.markings(verts)[3]
    H = 0.088
    h = np.clip(l[:, 2] / H, 0, 1)
    w_ = 0.0265 * (1.0 - h) ** 0.85 + 0.0030
    edge = np.clip(np.abs(l[:, 0]) / w_, 0, 1)
    wt = inn * (0.30 + 0.70 * PK.sstep(0.35, 0.85, edge)) * PK.sstep(0.60, 0.15, h)
    roots, nr = HR.sample_surface(head.sdf, verts, wt + 1e-9 * (wt > 0), n, rng)
    rm = head.to_m(roots)
    sx = np.sign(rm[:, 0])
    lr = head.ear_local_m(np.column_stack([np.abs(rm[:, 0]), rm[:, 1], rm[:, 2]]))
    hr = np.clip(lr[:, 2] / H, 0, 1)
    side_in = -np.sign(lr[:, 0])                                 # toward the ear's midline
    E = head.ear_R
    ex, ef, eu = E @ np.array([1.0, 0, 0]), E @ np.array([0, -1.0, 0]), E @ np.array([0, 0, 1.0])

    def mir(v):
        out = np.tile(v, (len(sx), 1))
        out[:, 0] *= sx
        return out
    EX, EF, EU = mir(ex), mir(ef), mir(eu)
    k = rng.uniform(0.6, 1.4, n)

    def field(p, t):
        m = len(p)
        return nrm(EF[:m] * (1.15 - 0.30 * t) + EU[:m] * (0.25 + 0.90 * t) * k[:m, None] + EX[:m] * (side_in[:m, None] * 0.45 * t))
    L_ = (0.010 + 0.011 * (1.0 - hr)) * head.K * rng.uniform(0.65, 1.15, n)
    P = HR.grow(head.sdf, roots, nr, L_, 7, field, lift=0.75, stiff=0.5, gravity=0.04, offset=(0.0002, 0.0018), noise=0.08, rng=rng)
    # clumps: the tips of neighbouring hairs drawn together
    cid = HR.nearest(roots, roots[rng.choice(n, 150, replace=False)])
    tt = np.linspace(0, 1, P.shape[1])[None, :, None]
    for c in np.unique(cid):
        sel = cid == c
        cen = P[sel].mean(axis=0, keepdims=True)
        P[sel] = P[sel] + (cen - P[sel]) * 0.7 * tt ** 1.2
    P[:, 0] = roots
    col = np.array(L.srgb((0.93, 0.90, 0.84)))[None, :] * rng.uniform(0.85, 1.08, (n, 1))
    mat = L.hair_material("EarTuft", attr_color="color", rough=0.35, tip_light=0.05, root_dark=0.10, random_color=0.0)
    return HR.curves("FurTuft", P, 0.000065, 0.000012, mat, color=col)


def scarf_knit(ctx, mat):
    """Hana's chunky knitted scarf: wound twice round the neck (bunched into deep folds there), one
    end hanging down the front and the other tucked under it; the knit is real displacement."""
    pts, ups, wid = [], [], []

    def add(p, u, w):
        pts.append(p)
        ups.append(u)
        wid.append(w)
    # the hanging end, from its fringe up to the neck (front, the character's left)
    for t in np.linspace(0, 1, 24):
        z = -0.42 + 0.27 * t
        add((0.040 - 0.030 * t + 0.005 * math.sin(t * 5), -0.122 + 0.030 * t * t - 0.008 * math.sin(t * math.pi), z),
            (1.0, 0.30 * t, 0.15 * t), 0.090 - 0.030 * t)
    # two turns round the neck above the collar, rising, the second looser and fuller
    for t in np.linspace(0, 1, 100)[1:]:
        th = math.radians(8 + 700 * t)
        r = 0.064 + 0.013 * t + 0.003 * math.sin(th * 3)
        z = -0.152 + 0.030 * t - 0.007 * math.cos(th)
        add((math.sin(th) * r, 0.026 - math.cos(th) * r * 1.04, z), (0.0, 0.0, 1.0), 0.054 - 0.006 * math.sin(th * 2))
    # the other end, tucked down under the hanging one
    last = np.array(pts[-1])
    for t in np.linspace(0, 1, 16)[1:]:
        add(last + np.array([-0.012 * t, -0.012 * t - 0.006 * math.sin(t * math.pi), -0.13 * t]), (1.0, 0.0, 0.3 * (1 - t)),
            0.052 + 0.026 * t)
    P = np.array(pts)
    s_len = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(P, axis=0), axis=1))])
    nz = NOISE[2]

    def folds(s, v):
        wrap = (s > 0.20) & (s < s_len[-1] - 0.10)
        a = np.where(wrap, 0.0045, 0.0018)
        return a * np.sin(v * 160.0 + s * 9.0 + 2.0 * nz(np.column_stack([s * 3, v * 3, s]), 6.0)) \
            + 0.0015 * np.sin(s * 60.0 + v * 20.0)
    PK.band("Scarf", P, np.array(wid), 0.014, mat, up=np.array(ups), n_w=36, folds=folds, adaptive=True)


def npc_archivist(C):
    """아키비스트: an Architect archive construct: a hexagonal mask of pale stone with glowing base-6
    glyph eyes, a crystal crest, a dark stone body of hex plates with a glowing core, floating glyph rings."""
    ctx = Ctx()
    stone = L.pbr("Stone", L.srgb((0.20, 0.22, 0.26)), rough=0.65, metal=0.1, bump=0.6, scale=180, scratches=0.6)
    pale = L.pbr("Mask", L.srgb((0.78, 0.80, 0.82)), rough=0.38, metal=0.15, bump=0.35, scale=260, scratches=0.4, coat=0.3)
    cry = L.pbr("Crystal", L.srgb((0.4, 0.75, 0.9)), rough=0.05, transmission=0.9, ior=1.6, emit=L.srgb((0.3, 0.8, 1.0)), emit_strength=1.2)
    gl = L.glow("Glyph", L.srgb((0.25, 0.9, 1.0)), 9.0)

    def hexd(q, r, h):
        """Hexagonal prism along z, circumradius r, half height h."""
        k = np.array([-0.8660254, 0.5, 0.57735])
        a = np.abs(q)
        xy = a[:, :2].copy()
        dd = np.minimum(xy @ k[:2], 0.0)
        xy -= 2.0 * dd[:, None] * k[:2]
        lim = np.clip(xy[:, 0], -k[2] * r, k[2] * r)
        dx = np.linalg.norm(np.column_stack([xy[:, 0] - lim, xy[:, 1] - r]), axis=1) * np.sign(xy[:, 1] - r)
        dz = a[:, 2] - h
        return np.minimum(np.maximum(dx, dz), 0.0) + np.linalg.norm(np.column_stack([np.maximum(dx, 0), np.maximum(dz, 0)]), axis=1)

    # mask: a hexagon seen from the front (prism along y), bevelled, tapering to the chin
    def mask(p):
        q = p - np.array([0, -0.02, 0.0])
        q2 = np.column_stack([q[:, 0], q[:, 2], q[:, 1]])
        d = hexd(q2 * np.array([1.0, 0.82, 1.0]), 0.105, 0.06) - 0.004
        d = smin(d, ell(p, (0, 0.03, 0.02), (0.09, 0.08, 0.1)), 0.02)
        for s in (1, -1):   # eye sockets (the glyphs sit inside)
            d = smax(d, -S.box(p, (s * 0.04, -0.085, 0.012), (0.03, 0.02, 0.018), rnd=0.006), 0.004)
        d = smax(d, -S.box(p, (0, -0.088, -0.05), (0.03, 0.02, 0.004), rnd=0.002), 0.002)
        # engraved base-6 glyph lines on the brow and the cheeks, and a bevelled rim
        for k in range(3):
            d = smax(d, -S.box(p, (0, -0.086, 0.052 + k * 0.011), (0.05 - 0.012 * k, 0.012, 0.0012), rnd=0.0005), 0.0008)
        for s in (1, -1):
            for k in range(3):
                d = smax(d, -S.box(p, (s * (0.05 + k * 0.009), -0.084, -0.02), (0.0012, 0.012, 0.012 - 0.003 * k), rnd=0.0005), 0.0008)
        rim = np.abs(hexd(q2 * np.array([1.0, 0.82, 1.0]), 0.098, 0.07)) - 0.0012
        d = smax(d, -np.maximum(rim, p[:, 1] + 0.07), 0.0008)
        return d
    mesh("Mask", mask, pale, (-0.13, -0.12, -0.13), (0.13, 0.13, 0.12), 0.0012)
    for s in (1, -1):
        for k in range(3):   # base-6 glyph: three bars in each eye
            c = np.array([s * 0.04, -0.072, 0.012 + (k - 1) * 0.0105])
            w = 0.022 - 0.004 * k
            mesh(f"Glyph{s}{k}", lambda p, c=c, w=w: S.box(p, c, (w, 0.004, 0.0028), rnd=0.0012), gl, c - 0.04, c + 0.04, 0.0008)
    mesh("MouthGlyph", lambda p: S.box(p, (0, -0.074, -0.05), (0.024, 0.004, 0.0022), rnd=0.001), gl, (-0.05, -0.1, -0.07),
         (0.05, -0.05, -0.03), 0.0008)
    # crystal crest
    for i, (x, h_, tilt) in enumerate(((0, 0.11, 0.0), (0.03, 0.07, -0.3), (-0.03, 0.075, 0.28), (0.055, 0.045, -0.5),
                                       (-0.055, 0.05, 0.5))):
        base = np.array([x, 0.02, 0.1])
        tipp = base + np.array([math.sin(tilt) * h_ * 0.6, 0.03, h_])
        mesh(f"Crystal{i}", lambda p, b=base, t=tipp: cap(p, b, t, 0.016 - 0.003 * (i > 0), 0.001), cry,
             np.minimum(base, tipp) - 0.03, np.maximum(base, tipp) + 0.03, 0.001)
    # neck and body: stacked hex plates round a glowing core
    def body(p):
        d = cap(p, (0, 0.02, -0.09), (0, 0.03, -0.2), 0.03, 0.04)
        for i, z in enumerate((-0.22, -0.28, -0.34, -0.40, -0.46, -0.52)):
            w = 0.15 + 0.02 * min(i, 3)
            q = p - np.array([0, 0.02, z])
            d = smin(d, hexd(q * np.array([1.0, 1.4, 1.0]), w, 0.022) - 0.003, 0.004)
        sh = smin(sph(p * np.array([1, 1, 1]), (0.16, 0.02, -0.24), 0.05), sph(p, (-0.16, 0.02, -0.24), 0.05), 0.001)
        d = smin(d, sh, 0.02)
        d = smax(d, -ell(p, (0, -0.11, -0.33), (0.045, 0.04, 0.05)), 0.006)
        return np.maximum(d, -0.62 - p[:, 2])
    mesh("Body", body, stone, (-0.26, -0.15, -0.62), (0.26, 0.17, -0.06), 0.0026)
    mesh("Core", lambda p: ell(p, (0, -0.088, -0.33), (0.03, 0.02, 0.035)), L.glow("Core", L.srgb((0.3, 0.9, 1.0)), 8.0),
         (-0.05, -0.12, -0.38), (0.05, -0.05, -0.28), 0.0012)
    # glyph rings floating round the shoulders
    for i, (z, r, tilt) in enumerate(((-0.25, 0.25, 0.18), (-0.36, 0.22, -0.12))):
        pts = [(math.cos(a) * r, 0.02 + math.sin(a) * r * 0.55, z + math.sin(a) * tilt * 0.3) for a in np.linspace(0, 2 * math.pi, 96,
                                                                                                                   endpoint=False)]
        tube(f"Ring{i}", pts, 0.0035, gl, n=8, closed=True)
    ctx.head = None
    return ctx


# ================================================================== the cast
CAST = {
    # 서윤하, 29: an East Asian woman's oval face, a low nasal bridge, a soft single-to-low lid crease
    # with a slight epicanthic fold, straight brows, full cheeks, a small soft chin; black hair up in a bun
    # with face-framing locks. T11b: a woman's bone structure (the woman cues), warmer skin with a natural flush.
    "researcher": dict(build=researcher, pose=(4.0, 2.0, 3.0), accent="#34d399", yaw=-20, seed=11, exposure=-0.34, rim=0.55, fill=1.35,
                       hair_light=0.45,
                       tone=(0.91, 0.73, 0.60), lip=(0.80, 0.44, 0.45),
                       iris=(0.24, 0.14, 0.08),
                       head=dict(fem=1.0, woman=1.0, age=0.15, W=0.97, D=0.95, H=0.98, forehead=0.2, brow=0.5, orbit=0.85, cheekbone=1.05,
                                 cheek_h=0.002, cheek_fat=0.95, fat=0.55, jaw=0.95, jaw_angle=0.7, chin=0.9, chin_w=0.85, chin_proj=0.9,
                                 nose=0.9, nose_w=0.96, bridge=0.6, nose_tip=0.92, nose_up=0.25, nose_proj=0.8, lips=1.08, lip_up=1.0,
                                 lip_lo=1.15, mouth_w=1.0, bow=1.3, eye_open=1.0, eye_w=0.98, tilt=0.0018, lid=0.25, epi=0.6,
                                 ear=0.93, neck=0.95),
                       skin=dict(freckles=0.05, moles=0.5, oily=0.4, fuzz=0.3, flush=0.55, lashline=0.6),
                       hair=dict(style="bun", mat=dict(melanin=0.99, redness=0.2, tip_light=0.015, root_dark=0.0, rough=0.42), n=50000, front=0.063,
                                 temple=0.046, soft=0.010, tie=(0.0, 0.074, 0.090), bun_r=0.034, frizz=1.2, tendrils=90,
                                 loft=(0.0040, 0.0110, 0.0050), drape=0.8,
                                 locks=[dict(n=2, per=230, length=(0.105, 0.115), phi=(0.12, 0.42), sweep=0.9, drop=0.004, spread=0.022,
                                             clump=0.1, stand=0.007, lift=0.3, hug=0.005, root_off=0.0018, var=(0.45, 1.05),
                                             r=0.000038),
                                        dict(n=2, per=200, length=(0.105, 0.12), phi=(0.85, 1.15), spread=0.016, clump=0.2, drop=0.020)],
                                 baby=dict(n=650, front=0.063, temple=0.046)),
                       brow_thick=0.62, brow_arch=0.75, brow_lift=0.0025, lash_n=190, lash_kw=dict(r_up=0.000055),
                       brow_mat=dict(melanin=0.97, redness=0.2, tip_light=0.0, root_dark=0.0)),
    # 바레크 오, 41: a broad, warm face with strong cheekbones, a big nose with a hump, deep-set eyes
    # under heavy brows, laugh lines, a trimmed full beard and swept-back hair.
    "commercial": dict(build=commercial, pose=(5.0, -3.0, -2.0), accent="#fbbf24", yaw=-22, seed=12, tone=(0.62, 0.43, 0.31), iris=(0.16, 0.10, 0.06),
                       head=dict(age=0.45, W=1.04, D=1.02, forehead=0.6, brow=1.15, orbit=1.1, cheekbone=1.15, cheek_fat=0.5, fat=0.6,
                                 jaw=1.06, jaw_angle=1.1, chin=1.05, chin_w=1.15, chin_proj=1.05, nose=1.1, nose_w=1.15, bridge=1.15,
                                 hump=0.5, nose_tip=1.1, nose_up=-0.15, nose_proj=1.05, lips=1.05, lip_lo=1.1, mouth_w=1.05, smile=0.35,
                                 eye_open=0.95, lid=0.55, tilt=0.0005, ear=1.05),
                       skin=dict(moles=0.5, oily=0.6, fuzz=0.15),
                       hair=dict(style="swept", length=0.06, mat=dict(melanin=0.95, redness=0.15, tip_light=0.08), n=52000, front=0.074,
                                 part=-0.02, recede=0.004, frizz=1.2),
                       beard=dict(kind="full", length=0.011, n=22000), stubble=0.35, brow_thick=1.2, brow_arch=0.8),
    # 미르 안, 17: a teenager's face, neither boyish nor girlish: round young cheeks, a small nose with
    # a low bridge, large clear eyes, smooth skin with a few sun freckles; messy black hair.
    "explorer": dict(build=explorer, pose=(3.0, 0.0, 4.0), accent="#38bdf8", yaw=-16, seed=13, tone=(0.86, 0.68, 0.53), iris=(0.14, 0.09, 0.06),
                     head=dict(fem=0.3, age=0.0, W=0.98, D=0.98, H=0.99, forehead=0.35, brow=0.7, orbit=0.9, cheekbone=1.0,
                               cheek_fat=0.85, fat=0.55, jaw=0.92, jaw_angle=0.8, chin=0.95, chin_w=0.9, nose=0.9, nose_w=0.98,
                               bridge=0.75, nose_tip=1.0, nose_up=0.25, lips=1.0, lip_lo=1.05, mouth_w=0.96, eye_open=1.05,
                               eye_w=1.0, tilt=0.0016, lid=0.45, epi=0.3, ear=1.0),
                     skin=dict(freckles=0.15, moles=0.3, oily=0.5, fuzz=0.35),
                     hair=dict(style="swept", length=0.07, mat=dict(melanin=0.97, redness=0.1, tip_light=0.06), n=56000, part=0.025, frizz=1.6,
                               fly=0.03),
                     brow_thick=0.85, brow_arch=0.8),
    # 도하 킴, 35: an East Asian man's angular face: wide cheekbones, a square jaw, a flat broad nose
    # bridge, hooded single lids, thin lips, stubble, cropped hair, a grease smudge on the cheek.
    "engineer": dict(build=engineer, pose=(2.0, 1.0, -1.5), accent="#fb923c", yaw=-20, seed=14, rim=0.35, hair_light=0.7,
                     tone=(0.84, 0.64, 0.49), iris=(0.13, 0.09, 0.06),
                     head=dict(age=0.35, W=1.03, D=0.97, H=0.98, forehead=0.45, brow=0.95, orbit=0.9, cheekbone=1.25, cheek_h=0.001,
                               cheek_fat=0.35, fat=0.4, jaw=1.08, jaw_angle=1.2, jaw_def=1.2, chin=1.0, chin_w=1.1, chin_proj=0.95,
                               nose=0.95, nose_w=1.08, bridge=0.7, nose_tip=1.05, nose_proj=0.9, lips=0.9, lip_up=0.85, mouth_w=1.0,
                               eye_open=0.85, eye_w=1.0, tilt=0.0015, lid=0.2, epi=0.35, ear=1.0),
                     skin=dict(moles=0.4, oily=0.7, fuzz=0.1, grease=(0.55, (-0.046, -0.074, -0.046), 0.011)),
                     hair=dict(style="crop", length=0.017, mat=dict(melanin=0.995, redness=0.1, tip_light=0.004, root_dark=0.0), n=64000, frizz=1.6),
                     stubble=0.5, stubble_hair=26000, brow_thick=1.1, brow_arch=0.6,
                     brow_mat=dict(melanin=0.99, redness=0.1, tip_light=0.0, root_dark=0.0)),
    # 카야 렌, 32: a lean, athletic woman's face: high cheekbones, a small, firm jaw, a straight nose,
    # upswept almond eyes, freckles; dark copper hair in an undercut, the long top falling to her left.
    # T11b: a woman's bone structure (the woman cues), softer jaw-to-neck line, a natural flush.
    "mercenary": dict(build=mercenary, pose=(6.0, 3.0, 0.0), accent="#f43f5e", yaw=-24, seed=15, tone=(0.76, 0.56, 0.42), lip=(0.70, 0.40, 0.39),
                      iris=(0.20, 0.32, 0.22), fill=1.35, rim=0.8,
                      head=dict(fem=1.0, woman=1.0, age=0.25, W=0.97, D=1.0, forehead=0.3, brow=0.5, orbit=1.0, cheekbone=1.2, cheek_h=0.003,
                                cheek_fat=0.7, fat=0.45, jaw=0.9, jaw_angle=0.6, jaw_def=1.0, chin=0.9, chin_w=0.8, nose=0.88,
                                nose_w=0.86, bridge=1.0, nose_tip=0.86, nose_up=0.15, nose_proj=0.92, lips=1.12, lip_up=1.0, lip_lo=1.15,
                                bow=1.3, eye_open=1.0, eye_w=1.02, tilt=0.0028, lid=0.6, ear=0.92),
                      skin=dict(freckles=0.4, moles=0.3, oily=0.4, fuzz=0.3, flush=0.45, lashline=0.55),
                      hair=dict(style="undercut", length=0.06, mat=dict(melanin=0.68, redness=1.0, tip_light=0.10), n=46000, part=-0.018,
                                temple=0.062, front=0.068, frizz=1.2,
                                fall=dict(side=1.0, length=0.150, back=0.065, top_w=0.054)),
                      brow_thick=0.62, brow_arch=1.2, brow_lift=0.002, lash_n=185, lash_kw=dict(r_up=0.000052),
                      brow_mat=dict(melanin=0.70, redness=0.95, tip_light=0.0, root_dark=0.0)),
    # 이오 바스, 58: a long, lean scholar's face: a high forehead with lines, a large aquiline nose,
    # deep-set eyes with crow's feet and bags, hollow temples and cheeks, a grey moustache, big ears.
    "archaeologist": dict(build=archaeologist, pose=(3.0, -2.0, 3.0), accent="#a78bfa", yaw=-18, seed=16,
                          tone=(0.70, 0.51, 0.39), iris=(0.20, 0.32, 0.40),
                          head=dict(age=0.85, W=0.98, D=1.04, H=1.02, forehead=0.7, brow=1.25, orbit=1.15, temple=1.4, cheekbone=1.1,
                                    cheek_fat=0.3, fat=0.35, jaw=0.98, jaw_angle=0.9, chin=1.1, chin_proj=1.0, face_h=1.04,
                                    nose=1.18, nose_w=1.05, bridge=1.2, hump=0.7, nose_tip=1.1, nose_up=-0.4, nose_proj=1.1, lips=0.85,
                                    lip_up=0.7, mouth_w=1.02, smile=0.15, eye_open=0.85, lid=0.15, tilt=-0.0005, ear=1.12, ear_out=1.1),
                          skin=dict(moles=0.8, oily=0.35, fuzz=0.15),
                          hair=dict(style="crop", length=0.012, mat=dict(melanin=0.25, redness=0.1, grey=0.6), n=24000,
                                    front=0.075, recede=0.01, mask=lambda v: (v[:, 2] < 0.068).astype(float)),
                          beard=dict(kind="moustache", length=0.012, n=6000), stubble=0.3, brow_thick=1.3, brow_arch=0.7,
                          brow_mat=dict(melanin=0.2, grey=0.5)),
    # 빅터, 60s: the big grey-bearded veteran mechanic (T10's NPC model matches this): a broad heavy
    # head, a bulbous nose, deep-set blue eyes under a heavy brow, a weathered face, a flat cap.
    "npc_victor": dict(build=npc_victor, pose=(4.0, 0.0, -2.0), accent="#f59e0b", yaw=-20, seed=17, tone=(0.80, 0.60, 0.48), iris=(0.18, 0.24, 0.32),
                       head=dict(age=0.95, W=1.07, D=1.03, H=0.98, forehead=0.65, brow=1.4, orbit=1.15, cheekbone=1.1, cheek_fat=0.6,
                                 fat=0.85, jaw=1.12, jaw_def=0.6, chin=1.1, chin_w=1.2, nose=1.2, nose_w=1.22, bridge=1.05, hump=0.3,
                                 nose_tip=1.3, nose_up=-0.2, nose_proj=1.05, lips=0.95, mouth_w=1.05, eye_open=0.82, lid=0.1,
                                 tilt=-0.0008, ear=1.12, neck=1.12),
                       skin=dict(moles=0.7, oily=0.45, fuzz=0.15),
                       hair=dict(style="crop", length=0.011, mat=dict(melanin=0.15, grey=0.7), n=22000,
                                 mask=lambda v: (v[:, 2] < 0.066).astype(float)),
                       beard=dict(kind="full", length=0.02, n=26000), stubble=0.3, brow_thick=1.4,
                       brow_mat=dict(melanin=0.12, grey=0.6)),
    "npc_hana": dict(build=npc_hana, pose=(4.0, 0.0, 6.0), accent="#fb923c", yaw=-24, seed=18, iris=(0.88, 0.58, 0.12), target=(0.0, -0.03, -0.055),
                     dist=1.24),
    "npc_archivist": dict(build=npc_archivist, accent="#22d3ee", yaw=-14, seed=19, target=(0.0, -0.01, -0.06), dist=1.28),
    # 라이라, 20s: a delicate heart-shaped face: large eyes, a small upturned nose, full lips, high
    # cheekbones, a narrow pointed chin; violet hair in a ponytail with soft face-framing locks.
    # T11b: a woman's bone structure (the woman cues), a natural flush.
    "npc_lyra_analyst": dict(build=npc_lyra_analyst, pose=(4.0, 2.0, 5.0), accent="#818cf8", yaw=-20, seed=20, fill=1.3,
                             tone=(0.90, 0.73, 0.62), lip=(0.78, 0.44, 0.47),
                             iris=(0.30, 0.20, 0.45),
                             head=dict(fem=1.0, woman=1.0, age=0.05, W=0.95, D=0.97, H=0.98, forehead=0.2, brow=0.45, orbit=0.95, cheekbone=1.2,
                                       cheek_h=0.003, cheek_fat=0.7, fat=0.45, jaw=0.9, jaw_angle=0.6, chin=0.88, chin_w=0.8,
                                       chin_proj=0.95, nose=0.84, nose_w=0.85, bridge=0.95, nose_tip=0.84, nose_up=0.4, nose_proj=0.88,
                                       lips=1.1, lip_up=1.05, lip_lo=1.15, mouth_w=0.95, bow=1.35, eye_open=1.05, eye_w=1.05, tilt=0.0022,
                                       lid=0.7, ear=0.9, neck=0.95),
                             skin=dict(freckles=0.03, moles=0.3, oily=0.35, fuzz=0.35, flush=0.5, lashline=0.6),
                             hair=dict(style="pony", mat=dict(direct=L.srgb((0.20, 0.12, 0.32))), n=48000, front=0.064, temple=0.048,
                                       tie=(0.0, 0.1, 0.04), frizz=1.0, tendrils=150, tendril_len=0.085, loft=(0.0030, 0.0090, 0.0040),
                                       drape=0.6, locks=[dict(n=2, per=230, length=(0.10, 0.11), phi=(0.12, 0.42), sweep=0.9, drop=0.004,
                                                              spread=0.022, clump=0.1, stand=0.007, lift=0.3, hug=0.005, root_off=0.0018,
                                                              var=(0.45, 1.05), r=0.000038),
                                                         dict(n=2, per=180, length=(0.10, 0.12), phi=(0.80, 1.10), spread=0.016, clump=0.15,
                                                              drop=0.020)],
                                       baby=dict(n=600, front=0.064, temple=0.048)),
                             brow_mat=dict(direct=L.srgb((0.14, 0.09, 0.2))), brow_thick=0.6, brow_arch=1.3, brow_lift=0.002, lash_n=190,
                             lash_kw=dict(r_up=0.000055)),
}


def render(id_):
    C = CAST[id_]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    t = time.time()
    C["build"](C)
    pose_head(C, cam_position(C))
    print(f"[{id_}] built in {time.time() - t:.0f} s")
    if "--build-only" in sys.argv:
        return
    focus = None
    if id_ in ("npc_hana",):
        focus = Vector((0.03, -0.095, 0.004))
    if id_ == "npc_archivist":
        focus = Vector((0.04, -0.09, 0.01))
    out = OUT / f"{id_}.png"
    OUT.mkdir(parents=True, exist_ok=True)
    frame_and_render(C, out, focus, seed=C.get("seed", 0))


if __name__ == "__main__":
    ids = ARGS or list(CAST)
    for i in ids:
        if i not in CAST:
            sys.exit(f"unknown id {i!r}; choose from {', '.join(CAST)}")
    for i in ids:
        render(i)
