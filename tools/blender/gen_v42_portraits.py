"""v4.2 portraits (spec v4.2 §2): the six protagonists and four supporting characters as realistic,
photographic busts rendered with Cycles. The same people, clothes and colours as the v4 models
(gen_v4_characters.py), now as render-only high-detail models: an anatomical head sculpted from
signed-distance primitives (sdfkit / portraitkit), skin with subsurface scattering, pores and
roughness variation, eyes with a refracting cornea and catch-lights, strand hair (hair curves),
cloth with folds, PBR gear, a 3-point studio with a soft environment and shallow depth of field.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v42_portraits.py [id ...] [--fast]
  (no ids = all ten)   --fast: 256 px, few samples (layout checks)
Output: game/assets/portraits/<id>.png, 512 x 512 RGBA, transparent background (the title's role
card and the dialogue / ending frames draw their own backdrop). Fixed seeds: the same images on every
run. All designs are original.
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
OUT = ROOT / "game" / "assets" / "portraits"
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
FAST = "--fast" in sys.argv
RES = 256 if FAST else 512
SAMPLES = 24 if FAST else 112
VOX = 0.0016 if FAST else 0.00105
THREADS = int(next((a.split("=")[1] for a in sys.argv if a.startswith("--threads=")), "3"))


def hexcol(h):
    h = h.lstrip("#")
    return L.srgb(tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)))


def nrm(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


# ================================================================== body and garments
class Body:
    """Shoulders, chest and upper arms under the clothes (z from the neck base down to the frame)."""

    def __init__(self, sw=1.0, chest=1.0, fem=0.0, bulk=1.0, arms_out=0.0):
        self.sw, self.chest, self.fem, self.bulk, self.arms_out = sw, chest, fem, bulk, arms_out

    def sculpt(self, p):
        sw, b, fem = self.sw * (1 - 0.1 * self.fem), self.bulk, self.fem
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

    def sdf(self, p):
        return self.sculpt(p).d


def folds(p, amp=0.0016, seed=0, freq=1.0):
    """Cloth folds: crossed sine ridges warped by noise, strongest from the shoulders to the armpits."""
    nz = NOISE[seed % len(NOISE)]
    w = nz.fbm(p, 18.0 * freq, 3)
    a = np.sin((p[:, 0] * 0.55 + p[:, 2] * 0.85) * 140.0 * freq + w * 4.0)
    b = np.sin((-p[:, 0] * 0.7 + p[:, 2] * 0.7) * 170.0 * freq + w * 3.0 + 1.3)
    c = np.sin(p[:, 2] * 210.0 * freq + w * 5.0) * np.clip(np.abs(p[:, 0]) * 6.0 - 0.8, 0, 1)   # bunching on the arms
    mod = np.clip(nz(p * 1.0, 30.0 * freq) * 1.6 + 0.4, 0.0, 1.0)
    return amp * (0.5 * a * mod + 0.35 * b * (1 - mod) + 0.45 * c)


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


def mesh(name, fn, mat, lo, hi, h, subdiv=1):
    ob, v, q = PK.sdf_object(name, fn, lo, hi, h, mat, smooth_iters=2, subdiv=subdiv)
    return ob, v


def tube(name, pts, radius, mat, n=12, closed=False, profile=None, twist_up=(0, 0, 1)):
    """A tube mesh along pts (list of 3-vectors) with radius (float or per point); profile scales the
    cross-section (sx, sy) for straps."""
    pts = np.asarray(pts, dtype=float)
    m = len(pts)
    rad = np.full(m, radius) if np.ndim(radius) == 0 else np.asarray(radius, dtype=float)
    sx, sy = profile or (1.0, 1.0)
    verts, faces = [], []
    up = np.array(twist_up, dtype=float)
    for i in range(m):
        if closed:
            tg = pts[(i + 1) % m] - pts[i - 1]
        else:
            tg = pts[min(i + 1, m - 1)] - pts[max(i - 1, 0)]
        tg = tg / max(np.linalg.norm(tg), 1e-9)
        u = np.cross(tg, up)
        if np.linalg.norm(u) < 1e-6:
            u = np.cross(tg, np.array([1.0, 0, 0]))
        u /= np.linalg.norm(u)
        v = np.cross(u, tg)
        for j in range(n):
            a = 2 * math.pi * j / n
            verts.append(pts[i] + (u * math.cos(a) * sx + v * math.sin(a) * sy) * rad[i])
    rings = m if closed else m - 1
    for i in range(rings):
        i2 = (i + 1) % m
        for j in range(n):
            j2 = (j + 1) % n
            faces.append((i * n + j, i * n + j2, i2 * n + j2, i2 * n + j))
    ob = PK.make_mesh(name, np.array(verts), np.array(faces), mat)
    if not closed:
        # caps
        me = ob.data
        import bmesh
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.holes_fill(bm, edges=bm.edges, sides=n)
        bm.to_mesh(me)
        bm.free()
    m_ = ob.modifiers.new("sub", "SUBSURF")
    m_.levels = 0
    m_.render_levels = 1
    return ob


def lathe(name, prof, mat, n=48, center=(0, 0, 0), rot=None, scale=(1, 1, 1)):
    """Surface of revolution of prof [(r, z), ...] round the local Z axis."""
    verts, faces = [], []
    for (r, z) in prof:
        for j in range(n):
            a = 2 * math.pi * j / n
            verts.append((r * math.cos(a) * scale[0], r * math.sin(a) * scale[1], z * scale[2]))
    for i in range(len(prof) - 1):
        for j in range(n):
            j2 = (j + 1) % n
            faces.append((i * n + j, i * n + j2, (i + 1) * n + j2, (i + 1) * n + j))
    v = np.array(verts)
    if rot is not None:
        v = v @ np.asarray(rot).T
    v += np.asarray(center)
    ob = PK.make_mesh(name, v, np.array(faces), mat)
    m_ = ob.modifiers.new("sub", "SUBSURF")
    m_.levels = 0
    m_.render_levels = 1
    return ob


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
    """Head, eyes, brows, lashes, hair, facial hair for a human character spec C."""
    ctx = Ctx()
    ctx.rng = np.random.default_rng(C.get("seed", 1))
    head = PK.Head(**C["head"])
    ctx.head = head
    fn = head.sdf
    ctx.fn = fn
    tone = L.srgb(C["tone"])
    skin = L.skin_material("Skin", tone, lip=L.srgb(C["lip"]) if C.get("lip") else None, stubble=C.get("stubble", 0.0),
                           age=C["head"].get("age", 0.3), freckles=C.get("freckles", 0.0), seed=C.get("seed", 1))
    ctx.skin = skin
    ctx.tone = tone
    ob, verts = mesh("Head", fn, skin, (-0.1, -0.135, -0.235), (0.1, 0.118, 0.135), VOX)
    reg = head.regions(verts)
    for k, v in reg.items():
        PK.add_vcol(ob, k, v)
    ctx.verts = verts
    return ctx


def dress_eyes(ctx, C, cam_pos):
    h = ctx.head
    for s in (1, -1):
        c = Vector((s * h.eye[0], h.eye[1], h.eye[2]))
        L.make_eye(f"Eye{'L' if s > 0 else 'R'}", c, cam_pos, h.R_eye, L.srgb(C["iris"]), seed=C.get("seed", 1) + s,
                   glow_iris=C.get("glow_iris"))


def dress_hair(ctx, C):
    h, fn, verts, rng = ctx.head, ctx.fn, ctx.verts, ctx.rng
    hc = C["hair"]
    mat = L.hair_material("HairMat", **hc.get("mat", {}))
    bmat = L.hair_material("BrowMat", **C.get("brow_mat", hc.get("mat", {})))
    if hc.get("style"):
        kw = {k: v for k, v in hc.items() if k not in ("style", "mat", "n")}
        HR.scalp(h, fn, verts, hc["style"], mat, rng, n=hc.get("n", 50000), n_guides=700, **kw)
    fem = C["head"].get("fem", 0.0)
    HR.eyebrows(h, fn, verts, bmat, rng, n=C.get("brow_n", int(900 - 380 * fem)), thick=C.get("brow_thick", 1.0),
                arch=C.get("brow_arch", 1.0 + 0.8 * fem))
    HR.eyelashes(h, L.hair_material("LashMat", melanin=0.95, redness=0.1, rough=0.4), rng, n_up=int(70 + 30 * fem),
                 length=C.get("lash", 0.0085))
    if C.get("beard"):
        b = C["beard"]
        HR.beard(h, fn, verts, mat if b.get("same", True) else bmat, rng, kind=b.get("kind", "full"), n=b.get("n", 14000),
                 length=b.get("length", 0.012))


def frame_and_render(C, out, extra_focus=None):
    accent = hexcol(C["accent"])
    yaw = C.get("yaw", -16.0)
    target = Vector(C.get("target", (0.0, -0.02, -0.068)))
    cam = L.studio(target, accent, dist=C.get("dist", 1.12), res=RES, samples=SAMPLES, yaw=yaw, cam_height=C.get("cam_h", 0.02),
                   key=C.get("key", 26.0), rim=C.get("rim", 22.0), fstop=C.get("fstop", 3.5), threads=THREADS)
    L.focus_on(cam, extra_focus or Vector((0.03, -0.09, 0.0)))
    sc = bpy.context.scene
    sc.render.filepath = str(out)
    t = time.time()
    bpy.ops.render.render(write_still=True)
    print(f"  rendered {out.name} in {time.time() - t:.0f} s")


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
    body = Body(sw=0.92, fem=1.0)
    coat = L.fabric("Coat", L.srgb((0.86, 0.9, 0.88)), rough=0.8, sheen=0.4, weave=1100)
    suit = L.fabric("Suit", L.srgb((0.12, 0.42, 0.40)), rough=0.7, sheen=0.35, weave=1400)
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
    glasses(ctx, metal, L.glass("Lens", (0.95, 0.97, 1.0), 0.0, 1.5))
    return ctx


def commercial(C):
    """바레크 오: a burgundy long coat with a gold-trimmed shoulder mantle and a high gold collar, gold
    toggles, a warm scarf; a trimmed full beard and swept hair."""
    ctx = build_human(C)
    body = Body(sw=1.06, bulk=1.1, chest=1.05)
    coat = L.fabric("Coat", L.srgb((0.42, 0.08, 0.13)), rough=0.65, sheen=0.7, weave=1300)
    gold = L.pbr("Gold", L.srgb((0.92, 0.70, 0.30)), rough=0.28, metal=1.0, scratches=0.3)
    scarf = L.fabric("Scarf", L.srgb((0.85, 0.62, 0.22)), rough=0.9, sheen=0.6, weave=600, fuzz=0.6)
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
    def scarf_fn(p):
        q = p - np.array([0, 0.03, -0.205])
        r = np.sqrt(q[:, 0] ** 2 + q[:, 1] ** 2)
        d = np.sqrt((r - 0.072) ** 2 + (q[:, 2] * 1.3) ** 2) - 0.013 - 0.003 * NOISE[2](p, 120)
        knot = ell(p, (0.0, -0.086, -0.222), (0.024, 0.017, 0.021))
        return smin(d, knot, 0.008)
    mesh("Scarf", scarf_fn, scarf, (-0.1, -0.12, -0.36), (0.1, 0.12, -0.17), 0.0015)
    coat_f = garment(body, t=0.010, neck_r=0.07, seed=3, amp=0.0018)
    mesh("CoatTrim", lambda p: np.maximum(np.maximum(np.abs(p[:, 0] - 0.012) - 0.006, np.abs(coat_f(p) + 0.0005) - 0.0016),
                                          np.maximum(-0.62 - p[:, 2], p[:, 2] + 0.3)), gold, lo, hi, 0.0016)
    for i, z in enumerate((-0.33, -0.39, -0.45)):
        q = snap(coat_f, [(0.012, -0.15, z)], 0.003)[0]
        tube(f"Toggle{i}", [q + np.array([-0.024, -0.002, 0]), q + np.array([0.024, -0.002, 0])], 0.0048, gold, n=10)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    return ctx


def explorer(C):
    """미르 안: a sand-orange windbreaker with a rolled hood and a high zip, a blue scarf, goggles pushed
    up on the forehead, pack straps and the lost expedition's compass on a cord."""
    ctx = build_human(C)
    body = Body(sw=0.96, bulk=0.95)
    jack = L.fabric("Jacket", L.srgb((0.82, 0.45, 0.16)), rough=0.55, sheen=0.25, weave=1600, fuzz=0.1)
    seam = L.fabric("JacketDark", L.srgb((0.55, 0.28, 0.10)), rough=0.6, sheen=0.2, weave=1600)
    scarf = L.fabric("Scarf", L.srgb((0.2, 0.42, 0.55)), rough=0.9, sheen=0.6, weave=700, fuzz=0.6)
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

    def scarf_fn(p):
        # a loose wrapped snood: two rolled turns round the neck with soft vertical folds
        q = p - np.array([0, 0.026, -0.172])
        r = np.sqrt(q[:, 0] ** 2 + (q[:, 1] * 1.04) ** 2)
        ang = np.arctan2(q[:, 0], -q[:, 1])
        fold = 0.0035 * np.sin(ang * 11.0 + 2.0 * NOISE[3](p, 40)) + 0.003 * NOISE[1](p, 90)
        t1 = np.sqrt((r - 0.082 - fold) ** 2 + ((q[:, 2] + 0.002) * 1.0) ** 2) - 0.018
        t2 = np.sqrt((r - 0.092 - fold) ** 2 + ((q[:, 2] + 0.028) * 1.1) ** 2) - 0.02
        return smin(t1, t2, 0.008)
    mesh("Scarf", scarf_fn, scarf, (-0.13, -0.14, -0.25), (0.13, 0.14, -0.13), 0.0014)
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
    tank = L.fabric("Vest", L.srgb((0.80, 0.78, 0.72)), rough=0.85, sheen=0.4, weave=1500)
    cover = L.fabric("Coverall", L.srgb((0.30, 0.38, 0.48)), rough=0.8, sheen=0.3, weave=1200)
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
    body = Body(sw=1.0, fem=1.0, bulk=1.0)
    suit = L.fabric("Suit", L.srgb((0.14, 0.15, 0.18)), rough=0.55, sheen=0.3, weave=1800)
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
    vis = L.glass("VisorGlass", L.srgb((1.0, 0.72, 0.74)), 0.02, 1.45)
    visor(ctx, vis, metal, cover=(-0.92, -0.2), z=0.003, height=0.0095)
    return ctx


def archaeologist(C):
    """이오 바스: a striped poncho with a geometric band, a wide-brimmed hat, a satchel strap, a monocle
    magnifier on the right eye; grey hair and moustache."""
    ctx = build_human(C)
    body = Body(sw=0.98)
    poncho = L.fabric("Poncho", L.srgb((0.55, 0.38, 0.22)), rough=0.9, sheen=0.5, weave=500, fuzz=0.6,
                      pattern=(L.srgb((0.3, 0.42, 0.55)), 22.0, "Z"))
    cream = L.fabric("Band", L.srgb((0.88, 0.8, 0.62)), rough=0.9, sheen=0.5, weave=500, fuzz=0.6,
                     pattern=(L.srgb((0.62, 0.22, 0.16)), 140.0, "X"))
    shirt = L.fabric("Shirt", L.srgb((0.3, 0.27, 0.22)), rough=0.85, weave=1200)
    hat = L.fabric("Hat", L.srgb((0.38, 0.28, 0.18)), rough=0.85, sheen=0.2, weave=400, fuzz=0.8)
    band = L.fabric("HatBand", L.srgb((0.3, 0.42, 0.55)), rough=0.8, weave=900)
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
        d = d + folds(p, 0.003, 2, 0.6)
        d = smax(d, -neck_hole(p, 0.071), 0.006)
        d = smax(d, p[:, 2] + 0.163, 0.006)                  # the rolled neck edge of the poncho
        return np.maximum(d, -0.62 - p[:, 2])
    mesh("Poncho", pon, poncho, lo, hi, 0.0028)
    mesh("PonchoBand", lambda p: smax(pon(p) - 0.0015, np.abs(p[:, 2] + 0.47) - 0.022, 0.002), cream, lo, hi, 0.0022)
    st = [(-0.14, 0.0, -0.21), (-0.09, -0.13, -0.29), (0.04, -0.16, -0.4), (0.16, -0.13, -0.6)]
    strap("Strap", pon, st, 0.028, leather, off=0.003)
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
    lathe("MonocleLens", [(0.0, 0.0012), (0.0158, 0.0005), (0.0, -0.0004)], L.glass("MonoGlass", (0.98, 0.96, 0.9), 0.0, 1.5), n=40,
          center=e, rot=R2)
    tube("MonocleChain", [e + np.array([-0.016, 0.002, -0.006]), e + np.array([-0.03, 0.02, -0.06]), (-0.06, -0.05, -0.2)], 0.0009, brass, n=6)
    return ctx


def npc_victor(C):
    """빅터: a big grey-bearded veteran mechanic: a work shirt with a collar under a leather apron bib,
    a flat cap, a screwdriver in the apron pocket."""
    ctx = build_human(C)
    body = Body(sw=1.12, bulk=1.22, chest=1.1)
    shirt = L.fabric("Shirt", L.srgb((0.36, 0.42, 0.5)), rough=0.85, sheen=0.35, weave=1100)
    apron = L.pbr("Apron", L.srgb((0.38, 0.24, 0.14)), rough=0.55, bump=0.5, scale=260, scratches=0.5)
    metal = L.pbr("Metal", L.srgb((0.55, 0.57, 0.6)), rough=0.3, metal=1.0, scratches=0.5)
    cap_m = L.fabric("Cap", L.srgb((0.25, 0.27, 0.30)), rough=0.85, sheen=0.3, weave=500, fuzz=0.8)
    lo, hi = (-0.36, -0.18, -0.62), (0.36, 0.18, -0.14)
    mesh("Shirt", garment(body, t=0.006, neck_r=0.07, v_depth=0.05, v_width=0.03, seed=8, amp=0.0018), shirt, lo, hi, 0.0028)
    for s in (1, -1):   # shirt collar points
        mesh(f"CollarPt{s}", lambda p, s=s: smax(S.box(p, (s * 0.04, -0.06, -0.212), (0.03, 0.022, 0.003),
                                                         R=S.rot_matrix(0.7, 0.0, s * 0.5), rnd=0.002), -(body.sdf(p) - 0.006), 0.002),
             shirt, (s * 0.04 - 0.06, -0.12, -0.27), (s * 0.04 + 0.06, 0.0, -0.17), 0.0011)

    def bib(p):
        d = body.sdf(p) - 0.012
        ax = np.abs(p[:, 0])
        return np.maximum(np.maximum(d, -(body.sdf(p) - 0.0165)), np.maximum(ax - (0.075 + 0.08 * np.clip(-0.26 - p[:, 2], 0, 1)),
                                                                                    np.maximum(p[:, 2] + 0.245, p[:, 1] + 0.02)))
    mesh("Apron", bib, apron, lo, hi, 0.002)
    shf = lambda p: body.sdf(p) - 0.008  # noqa: E731
    for s in (1, -1):
        strap(f"ApronStrap{s}", shf, [(s * 0.066, -0.15, -0.25), (s * 0.066, -0.12, -0.225), (s * 0.062, -0.03, -0.19), (s * 0.056, 0.08, -0.18)],
              0.02, apron, off=0.003)
        rv = snap(shf, [(s * 0.066, -0.15, -0.252)], 0.009)[0]
        tube(f"Rivet{s}", [rv, rv + np.array([0, -0.004, 0])], 0.0042, metal, n=8)
    tube("Screwdriver", [(0.04, -0.125, -0.36), (0.043, -0.13, -0.29)], 0.0035, L.pbr("Handle", L.srgb((0.85, 0.3, 0.1)), rough=0.4), n=8)
    tube("ScrewShaft", [(0.043, -0.13, -0.29), (0.044, -0.131, -0.265)], 0.0014, metal, n=6)
    # flat cap: a soft crown that sits down over the head to the forehead, and a short peak
    Wh = ctx.head.s["W"]

    def cap_fn(p):
        q = p - np.array([0, 0.012, 0.035])
        crown = ell(q, (0, -0.004, 0.012), (0.085 * Wh, 0.106, 0.098))
        crown = smax(crown, -(p[:, 2] - (0.072 + 0.22 * np.clip(p[:, 1] + 0.02, 0, 1) * 0.1)), 0.004)   # cut below the band line
        crown = smax(crown, -ell(q, (0, -0.004, 0.0), (0.0765 * Wh, 0.097, 0.0905)), 0.002)             # hollow
        peak = smax(ell(p, (0, -0.088, 0.078), (0.066, 0.04, 0.0055)), p[:, 1] + 0.07, 0.004)
        return smin(crown, peak, 0.006)
    mesh("Cap", cap_fn, cap_m, (-0.11, -0.14, 0.06), (0.11, 0.13, 0.16), 0.0013)
    dress_eyes(ctx, C, cam_position(C))
    dress_hair(ctx, C)
    return ctx


def npc_lyra_analyst(C):
    """라이라: a tidy navy observatory uniform with silver piping and a stand collar, epaulettes, a
    signal-analysis visor across the eyes and a headset with an antenna; a ponytail."""
    ctx = build_human(C)
    body = Body(sw=0.92, fem=1.0)
    uni = L.fabric("Uniform", L.srgb((0.10, 0.13, 0.26)), rough=0.6, sheen=0.5, weave=1500)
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
    vis = L.glass("VisorGlass", L.srgb((0.86, 0.84, 1.0)), 0.02, 1.3)
    visor(ctx, vis, metal, cover=(-1.6, 1.6), z=0.004, height=0.0088)
    headset(ctx, metal, L.pbr("Rubber", L.srgb((0.06, 0.06, 0.07)), rough=0.7), side=1, antenna=True,
            glow_mat=L.glow("AntennaGlow", L.srgb((0.6, 0.6, 1.0)), 6.0), mic=False)
    headset(ctx, metal, L.pbr("Rubber2", L.srgb((0.06, 0.06, 0.07)), rough=0.7), side=-1, mic=True)
    return ctx


# ------------------------------------------------------------------ the fox-folk merchant
class FoxHead(PK.Head):
    """A fox-folk head: a fox skull and muzzle, tall ears, amber eyes with lids, a black nose pad."""

    def __init__(self, **kw):
        super().__init__(**kw)
        self.eye = np.array([0.031, -0.068, 0.006])
        self.R_eye = 0.0122
        self.fissure = dict(inner=(-0.0125, -0.0036), outer=(0.0138, 0.0046), top=(-0.0005, 0.0078), bottom=(0.0025, -0.0062))
        (self.cu, self.ru), (self.cl, self.rl) = self._circle(self.fissure["inner"], self.fissure["top"], self.fissure["outer"]), \
            self._circle(self.fissure["inner"], self.fissure["bottom"], self.fissure["outer"])
        self.tip = np.array([0.0, -0.172, -0.036])
        self.ear_c = np.array([0.046, 0.022, 0.088])

    def sdf(self, p):
        e, R = self.eye, self.R_eye
        sc = S.Sculpt(p)
        sc.ell((0, 0.015, 0.03), (0.068, 0.085, 0.075), 0.0)                                   # skull
        sc.ell((0, -0.045, 0.012), (0.056, 0.05, 0.05), 0.02)                                  # brow / forehead
        sc.ell((0.045, -0.02, -0.03), (0.03, 0.045, 0.04), 0.025, mirror=True)                # cheeks
        sc.cap((0, -0.065, -0.018), (0, -0.162, -0.034), 0.032, 0.0095, k=0.024)               # muzzle top
        sc.cap((0, -0.06, -0.048), (0, -0.148, -0.050), 0.025, 0.0075, k=0.02)                 # muzzle bottom / jaw
        sc.ell((0.05, -0.035, -0.04), (0.03, 0.04, 0.035), 0.02, mirror=True)                  # cheek ruff
        sc.ell((0, -0.03, -0.07), (0.045, 0.05, 0.03), 0.025)                                  # jaw
        sc.ell(self.tip, (0.0105, 0.009, 0.0085), 0.005)                                       # nose pad
        sc.ell((0.0045, self.tip[1] + 0.001, self.tip[2] - 0.004), (0.0026, 0.004, 0.0022), 0.001, mirror=True, cut=True)  # nostrils
        sc.cap((0, -0.168, -0.046), (0, -0.12, -0.058), 0.0012, k=0.0015, cut=True)            # mouth line
        sc.sph(e, R + 0.0018, 0.005, mirror=True)

        def cutf(q):
            return np.maximum(np.maximum(self.aperture2d(q), q[:, 1] - (e[1] - 0.002)), np.linalg.norm(q - e, axis=1) - (R + 0.006))
        sc.cut(cutf, e, R + 0.006, 0.0008, mirror=True)
        sc.sph(e, R + 0.00035, 0.0003, mirror=True, cut=True)
        # tall ears: flattened cones, hollow on the front
        def ear(q):
            Rm = S.rot_matrix(-0.25, 0.0, 0.0) @ S.rot_matrix(0.0, -0.32, 0.0)
            l = S.local(q, self.ear_c, Rm)
            hh = np.clip(l[:, 2] / 0.085, 0, 1)
            w = 0.038 * (1 - hh) + 0.004
            d = np.maximum(np.sqrt(l[:, 0] ** 2 + (l[:, 1] * 3.0) ** 2) - w, np.maximum(-l[:, 2] - 0.01, l[:, 2] - 0.085))
            hollow = np.sqrt(l[:, 0] ** 2 + ((l[:, 1] + 0.006) * 3.0) ** 2) - (w - 0.004)
            hollow = np.maximum(hollow, np.maximum(-l[:, 2], l[:, 2] - 0.075))
            hollow = np.maximum(hollow, l[:, 1] + 0.004)
            return smax(d * 0.8, -hollow * 0.8, 0.002)
        sc.add(ear, self.ear_c + np.array([0, 0, 0.04]), 0.07, 0.012, mirror=True)
        sc.add(lambda q: cap(q * np.array([0.95, 1, 1]), (0, 0.02, -0.04), (0, 0.03, -0.22), 0.05, 0.056), (0, 0.025, -0.13), 0.15, 0.03)
        return sc.d

    def regions(self, v):
        n = len(v)
        z = np.zeros(n)
        return dict(lip=z, red=z, lid=z, under=z, beard=z, brow=z)


def npc_hana(C):
    """하나: a fox-folk spice merchant: a teal long coat with a high collar, an amber scarf, a glowing
    brooch; orange fur with a pale muzzle and cheeks, dark ear tips, amber eyes."""
    ctx = Ctx()
    ctx.rng = rng = np.random.default_rng(C.get("seed", 31))
    head = FoxHead()
    ctx.head, ctx.fn = head, head.sdf
    under = L.pbr("FurSkin", L.srgb((0.55, 0.32, 0.16)), rough=0.8)
    ob, verts = mesh("Head", head.sdf, under, (-0.1, -0.175, -0.235), (0.1, 0.11, 0.21), VOX * 1.1)
    ctx.verts = verts
    pad = L.pbr("NosePad", L.srgb((0.05, 0.04, 0.04)), rough=0.25, bump=0.6, scale=900, coat=0.6)
    mesh("NosePadSkin", lambda p: ell(p, head.tip, (0.0108, 0.0093, 0.0088)), pad, head.tip - 0.02, head.tip + 0.02, 0.0007)
    body = Body(sw=0.92, fem=0.6)
    coat = L.fabric("Coat", L.srgb((0.15, 0.36, 0.42)), rough=0.7, sheen=0.5, weave=1300)
    scarf = L.fabric("Scarf", L.srgb((0.96, 0.70, 0.22)), rough=0.9, sheen=0.6, weave=700, fuzz=0.6)
    lo, hi = (-0.3, -0.16, -0.62), (0.3, 0.17, -0.14)
    hf = garment(body, t=0.01, neck_r=0.068, seed=10, amp=0.0018)
    mesh("Coat", hf, coat, lo, hi, 0.0028)
    neckline("CoatHem", hf, 0.068, coat)
    col = lambda p: smax(S.shell(np.sqrt(p[:, 0] ** 2 + ((p[:, 1] - 0.028) * 1.02) ** 2) - 0.072, 0.003),  # noqa: E731
                         np.abs(p[:, 2] + 0.19) - 0.026, 0.002)
    mesh("Collar", lambda p: smax(col(p), -np.maximum(np.abs(p[:, 0]) - 0.02, p[:, 1] + 0.03), 0.003), coat,
         (-0.09, -0.07, -0.23), (0.09, 0.11, -0.15), 0.0013)

    def scarf_fn(p):
        q = p - np.array([0, 0.028, -0.168])
        r = np.sqrt(q[:, 0] ** 2 + (q[:, 1] * 1.04) ** 2)
        ang = np.arctan2(q[:, 0], -q[:, 1])
        fold = 0.0035 * np.sin(ang * 10.0 + 2.0 * NOISE[0](p, 40)) + 0.003 * NOISE[2](p, 90)
        t1 = np.sqrt((r - 0.08 - fold) ** 2 + (q[:, 2] + 0.004) ** 2) - 0.018
        t2 = np.sqrt((r - 0.09 - fold) ** 2 + ((q[:, 2] + 0.03) * 1.1) ** 2) - 0.02
        return smin(t1, t2, 0.008)
    mesh("Scarf", scarf_fn, scarf, (-0.13, -0.14, -0.24), (0.13, 0.14, -0.12), 0.0014)
    bro = np.array([-0.045, -0.118, -0.28])
    mesh("Brooch", lambda p: ell(p, bro, (0.013, 0.006, 0.013)), L.pbr("BroochGold", L.srgb((0.9, 0.7, 0.3)), rough=0.25, metal=1.0),
         bro - 0.03, bro + 0.03, 0.0007)
    mesh("BroochGem", lambda p: ell(p, bro + np.array([0, -0.004, 0]), (0.008, 0.005, 0.008)), L.glow("Gem", L.srgb((1.0, 0.6, 0.2)), 4.0),
         bro - 0.03, bro + 0.03, 0.0006)
    # eyes
    cp = cam_position(C)
    for s in (1, -1):
        c = Vector((s * head.eye[0], head.eye[1], head.eye[2]))
        L.make_eye(f"Eye{s}", c, cp, head.R_eye, L.srgb(C["iris"]), seed=5 + s)
    # fur: orange body colour, pale muzzle / cheeks / chin, dark ear backs and tips
    def colour(p):
        muzzle = (p[:, 2] < -0.036 + 0.12 * (-p[:, 1] - 0.07)) & (p[:, 1] < -0.03)
        cheek = np.exp(-(((np.abs(p[:, 0]) - 0.05) / 0.025) ** 2 + ((p[:, 2] + 0.05) / 0.03) ** 2 + ((p[:, 1] + 0.035) / 0.05) ** 2))
        cheek = np.maximum(cheek, (p[:, 2] < -0.075).astype(float))      # chin and throat
        inner_ear = (p[:, 2] > 0.09) & (p[:, 1] < 0.02)
        ear_tip = p[:, 2] > 0.155
        base = np.array(L.srgb((0.92, 0.48, 0.16)))
        pale_c = np.array(L.srgb((0.97, 0.93, 0.86)))
        dark = np.array(L.srgb((0.08, 0.05, 0.04)))
        c = np.repeat(base[None, :], len(p), axis=0)
        w = np.clip(muzzle * 1.0 + cheek * 1.2, 0, 1)[:, None]
        c = c * (1 - w) + pale_c * w
        c[inner_ear] = pale_c * 0.9
        c[ear_tip] = dark
        return c * np.random.default_rng(2).uniform(0.85, 1.1, (len(p), 1))

    def ffield(p, t):
        back = np.column_stack([np.sign(p[:, 0]) * 0.3, np.full(len(p), 1.0), np.full(len(p), -0.3)])
        on_muzzle = (p[:, 1] < -0.08)[:, None]
        cheek = (np.abs(p[:, 0]) > 0.045)[:, None] & (p[:, 2] < -0.01)[:, None]
        side = np.column_stack([np.sign(p[:, 0]) * 1.0, np.full(len(p), 0.4), np.full(len(p), -0.6)])
        ear = (p[:, 2] > 0.09)[:, None]
        up = np.column_stack([np.zeros(len(p)), np.full(len(p), 0.2), np.ones(len(p))])
        f = np.where(cheek, side, back)
        f = np.where(ear, up, f)
        f = np.where(on_muzzle, np.column_stack([np.zeros(len(p)), np.full(len(p), 1.0), np.zeros(len(p))]), f)
        return nrm(f)

    vm = verts
    keep = (np.linalg.norm(vm - head.tip, axis=1) > 0.012)
    for s in (1, -1):
        keep &= np.linalg.norm(vm - head.eye * np.array([s, 1, 1]), axis=1) > head.R_eye + 0.0075
    keep &= vm[:, 2] > -0.2
    def fl(p):
        eyes = np.minimum(np.linalg.norm(p - head.eye, axis=1), np.linalg.norm(p - head.eye * np.array([-1, 1, 1]), axis=1))
        near_eye = np.clip((eyes - head.R_eye - 0.006) / 0.01, 0.25, 1.0)
        return (0.006 + 0.010 * np.clip((np.abs(p[:, 0]) - 0.04) / 0.03, 0, 1) * (p[:, 2] < 0.0)
                + 0.004 * (p[:, 2] > 0.09) - 0.003 * (p[:, 1] < -0.09)) * near_eye
    furmat = L.hair_material("Fur", attr_color="color", rough=0.38)
    HR.fur(head.sdf, verts, keep.astype(float), furmat, rng, n=70000, length=fl, field=ffield, color=colour, npts=5,
           offset=(0.0004, 0.0025), r=0.00005)
    HR.eyelashes(head, L.hair_material("LashMat", melanin=0.95), rng, n_up=40, n_lo=0, length=0.006)
    # whiskers
    W = []
    for s in (1, -1):
        for i in range(5):
            r0 = np.array([s * (0.012 + 0.002 * i), -0.14 + 0.004 * i, -0.044 - 0.003 * i])
            W.append(np.stack([r0 + np.array([s * 0.05 * t, 0.02 * t, -0.01 * t + 0.008 * t * t]) for t in np.linspace(0, 1, 6)]))
    HR.curves("Whiskers", np.array(W), 0.00025, 0.00005, L.hair_material("Whisk", melanin=0.05, rough=0.3))
    return ctx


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
    "researcher": dict(build=researcher, accent="#34d399", yaw=-20, seed=11, tone=(0.93, 0.78, 0.68), lip=(0.80, 0.50, 0.50),
                       iris=(0.30, 0.18, 0.10),
                       head=dict(fem=1.0, jaw=0.82, chin=0.85, nose=0.82, nose_w=0.85, lips=1.15, brow=0.6, cheek=1.2, age=0.1,
                                 lid=0.35, tilt=0.0018, W=0.96, eye_open=1.08),
                       hair=dict(style="bun", mat=dict(melanin=0.9, redness=0.3), n=42000, front=0.071, tie=(0.0, 0.058, 0.112)),
                       brow_thick=0.7, lash=0.0098),
    "commercial": dict(build=commercial, accent="#fbbf24", yaw=-22, seed=12, tone=(0.62, 0.43, 0.31), iris=(0.16, 0.10, 0.06),
                       head=dict(jaw=1.08, chin=1.15, nose=1.12, nose_w=1.15, lips=1.05, brow=1.2, W=1.04, age=0.45, lid=0.55),
                       hair=dict(style="swept", length=0.06, mat=dict(melanin=0.95, redness=0.15), n=48000, front=0.074,
                                 part=-0.02),
                       beard=dict(kind="full", length=0.011, n=16000), stubble=0.4, brow_thick=1.2),
    "explorer": dict(build=explorer, accent="#38bdf8", yaw=-16, seed=13, tone=(0.86, 0.68, 0.53), iris=(0.14, 0.09, 0.06),
                     head=dict(fem=0.3, jaw=0.86, chin=0.92, nose=0.86, nose_w=0.92, lips=1.0, brow=0.75, cheek=1.12, age=0.0,
                               lid=0.3, W=0.97, eye_open=1.08),
                     hair=dict(style="swept", length=0.07, mat=dict(melanin=0.97, redness=0.1), n=52000, part=0.025),
                     stubble=0.0),
    "engineer": dict(build=engineer, accent="#fb923c", yaw=-20, seed=14, tone=(0.84, 0.64, 0.49), iris=(0.13, 0.09, 0.06),
                     head=dict(jaw=1.02, chin=1.05, nose=1.0, lips=0.95, brow=1.1, W=1.02, age=0.35, lid=0.35),
                     hair=dict(style="crop", length=0.014, mat=dict(melanin=0.95, redness=0.15), n=60000),
                     stubble=0.55, brow_thick=1.1),
    "mercenary": dict(build=mercenary, accent="#f43f5e", yaw=-24, seed=15, tone=(0.76, 0.56, 0.42), lip=(0.66, 0.40, 0.38),
                      iris=(0.20, 0.32, 0.22),
                      head=dict(fem=1.0, jaw=0.82, chin=0.9, nose=0.84, nose_w=0.86, lips=1.15, brow=0.55, cheek=1.25, age=0.15, lid=0.6,
                                W=0.96, eye_open=1.06),
                      brow_thick=0.75, lash=0.0098,
                      hair=dict(style="swept", length=0.055, mat=dict(melanin=0.55, redness=0.95), n=40000, part=-0.018,
                                temple=0.062, front=0.07),
                      brow_mat=dict(melanin=0.6, redness=0.9)),
    "archaeologist": dict(build=archaeologist, accent="#a78bfa", yaw=-18, seed=16, tone=(0.70, 0.51, 0.39), iris=(0.20, 0.32, 0.40),
                          head=dict(jaw=1.0, chin=1.1, nose=1.18, nose_w=1.05, lips=0.9, brow=1.25, age=0.85, lid=0.2, W=1.0),
                          hair=dict(style="crop", length=0.012, mat=dict(melanin=0.25, redness=0.1, grey=0.6), n=22000,
                                    front=0.075, mask=lambda v: (v[:, 2] < 0.068).astype(float)),
                          beard=dict(kind="moustache", length=0.012, n=5000), stubble=0.3, brow_thick=1.3,
                          brow_mat=dict(melanin=0.2, grey=0.5)),
    "npc_victor": dict(build=npc_victor, accent="#f59e0b", yaw=-20, seed=17, tone=(0.80, 0.60, 0.48), iris=(0.18, 0.24, 0.32),
                       head=dict(jaw=1.12, chin=1.15, nose=1.22, nose_w=1.15, lips=0.95, brow=1.4, W=1.07, age=1.0, lid=0.15, neck=1.12),
                       hair=dict(style="crop", length=0.011, mat=dict(melanin=0.15, grey=0.7), n=20000,
                                 mask=lambda v: (v[:, 2] < 0.066).astype(float)),
                       beard=dict(kind="full", length=0.02, n=20000), stubble=0.3, brow_thick=1.4,
                       brow_mat=dict(melanin=0.12, grey=0.6), key=24.0),
    "npc_hana": dict(build=npc_hana, accent="#fb923c", yaw=-24, seed=18, iris=(0.88, 0.58, 0.12), target=(0.0, -0.03, -0.055),
                     dist=1.2),
    "npc_archivist": dict(build=npc_archivist, accent="#22d3ee", yaw=-14, seed=19, target=(0.0, -0.01, -0.06), dist=1.25, key=20.0),
    "npc_lyra_analyst": dict(build=npc_lyra_analyst, accent="#818cf8", yaw=-20, seed=20, tone=(0.90, 0.73, 0.62), lip=(0.76, 0.44, 0.46),
                             iris=(0.30, 0.20, 0.45),
                             head=dict(fem=1.0, jaw=0.82, chin=0.85, nose=0.82, nose_w=0.84, lips=1.15, brow=0.6, cheek=1.2,
                                       age=0.05, lid=0.5, W=0.95, eye_open=1.1),
                             hair=dict(style="pony", mat=dict(direct=L.srgb((0.20, 0.12, 0.32))), n=40000,
                                       tie=(0.0, 0.1, 0.04)),
                             brow_mat=dict(direct=L.srgb((0.14, 0.09, 0.2))), brow_thick=0.7, lash=0.0098),
}


def render(id_):
    C = CAST[id_]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    t = time.time()
    C["build"](C)
    print(f"[{id_}] built in {time.time() - t:.0f} s")
    focus = None
    if id_ in ("npc_hana",):
        focus = Vector((0.03, -0.095, 0.004))
    if id_ == "npc_archivist":
        focus = Vector((0.04, -0.09, 0.01))
    out = OUT / f"{id_}.png"
    OUT.mkdir(parents=True, exist_ok=True)
    frame_and_render(C, out, focus)


if __name__ == "__main__":
    ids = ARGS or list(CAST)
    for i in ids:
        if i not in CAST:
            sys.exit(f"unknown id {i!r}; choose from {', '.join(CAST)}")
    for i in ids:
        render(i)
