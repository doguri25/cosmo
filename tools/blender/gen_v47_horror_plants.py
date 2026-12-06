"""The v4.7 plant-form cosmic horrors (spec v4.7 §H1): two rooted archetypes for the early planets.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v47_horror_plants.py [name ...]   (no arguments = both)
Then import in Godot once (tools/godot.sh --headless --path game --import).

Built with tools/blender/creature_kit.py like gen_v44_horrors.py (smooth lofted stalks and pods, a baked
albedo + normal atlas, vertex ambient occlusion, a one-piece far LOD creature_<name>_lod.glb), within the
v4.7 budgets (2.5-6k triangles near, <= 1.5k far, 512² atlas). Original designs; no blood or wounds: the
wrongness is in the shape (eyes where buds should be, mouths ringed with pale nubs where a pitcher
plant has a lip) and in how they move (horror_creature.gd: "heed", "snap"). Conventions: metres, +Z up,
models face Blender -Y (Godot +Z), the base on z = 0. "Skin*" materials take the species hide colour,
"Glow*" the species colour and emit, other names keep their baked colour. Parts are flat siblings in the
file (creature_kit); the game nests them (horror_creature.gd):
  creature_eye_bloom    a clump of six stalks, each tipped with a lidded eyeball instead of a bud
                        Stalk_0..5 (pivot at its base), Bulb_0..5 (the eye; pivot at its centre, +Z
                        Godot = the gaze), Lid_0..5 (a hood behind the eye, pivot at the eye's centre:
                        turned half a turn about X it covers the front), GlowEye (the iris: it blinks)
  creature_maw_pitcher  three human-high pods in a rosette, each mouth ringed with pale blunt nubs and
                        glowing inside. Pod_0..2 (pivot at its base: it rears back and lunges),
                        Rim_0..2 (the lip and its nubs, pivot at the mouth's centre: it opens and purses),
                        GlowMaw (the throat)
"""
import math
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402,F401
import bmesh  # noqa: E402
from mathutils import Vector  # noqa: E402

import creature_kit as K  # noqa: E402
from gen_v44_horrors import gaunt_hide, stare_eye, wet_flesh  # noqa: E402

TAU = math.tau
V = Vector


def _turn_faces(o, toward):
    """Reverse a piece's faces when most of them point away from toward(face centre) -> direction
    (the inside of a funnel must face its axis to be seen from above)."""
    me = o.data
    me.update()
    score = 0.0
    for f in me.polygons:
        score += f.normal.dot(toward(f.center + o.location))
    if score < 0.0:
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
        bm.to_mesh(me)
        bm.free()
        me.update()
    return o


# ================================================================== eye_bloom
STALKS = [  # azimuth (deg, 0 = +X), tip height, outward reach, eye radius
    (100, 1.38, 0.30, 0.105),
    (160, 1.06, 0.44, 0.085),
    (215, 1.52, 0.24, 0.11),
    (275, 0.96, 0.46, 0.08),
    (330, 1.24, 0.38, 0.095),
    (30, 1.14, 0.42, 0.09),
]


def eye_bloom():
    """A rooted clump (H1): a knotted root crown in a skirt of broad drooping leaves, six fibrous stalks
    rising in slow S-curves to different heights, each ending not in a bud but in a glossy eyeball
    (wet pale sclera, a glowing iris, a black pupil) held in two clasping sepals, with a leathery hood
    behind it that is the eyelid: half a turn forward over the top and it covers the eye."""
    K.begin("creature_eye_bloom", seed=4701)
    K.mat("Skin", gaunt_hide(back=0.72, belly=0.95, mottle=0.32, veins=0.5, vein_scale=9.0, wrinkle=0.45, sinew=0.3, sinew_scale=70.0),
          rough=0.6, bump=1.4)
    K.mat("EyeWet", K.eyeball(iris=(0.03, 0.03, 0.03), pupil="round", sclera=(0.8, 0.79, 0.72), ring=0.08), rough=0.02, cavity=0.0)
    K.mat("GlowEye", stare_eye(iris=(1.0, 0.96, 0.8), sclera=(0.05, 0.045, 0.04), pupil=0.34, iris_r=0.9), rough=0.03, cavity=0.0)
    body = K.Part("Body", tris=380)
    els = [K.ellip((0, 0, 0.07), 0.17, (1.0, 1.0, 0.62), k=2.4), K.ball((0, 0, 0.15), 0.1, k=2.6)]
    for k in range(7):   # knotted roots sprawling out of the crown into the ground
        a = k / 7 * TAU + 0.3
        d = V((math.cos(a), math.sin(a), 0.0))
        els += K.chain([d * 0.1 + V((0, 0, 0.06)), d * 0.24 + V((0, 0, 0.03)), d * 0.36 + V((0, 0, -0.01))], [0.05, 0.035, 0.02], k=3.0)
    crown = body.blob(els, "Skin", res=0.016, tris=None, wobble=0.006, wobble_scale=7.0)
    K.decimate(crown, 300)
    for k in range(5):   # broad leaves drooping to the ground
        a = k / 5 * TAU + 0.6
        d = V((math.cos(a), math.sin(a), 0.0))
        body.petal(d * 0.1 + V((0, 0, 0.06)), d + V((0, 0, 0.32)), "Skin", length=0.46, width=0.19, cup=0.04, curl=-0.13,
                   nu=6, nv=3, thick=0.012)
    for i, (az, h, reach, r) in enumerate(STALKS):
        a = math.radians(az)
        d = V((math.cos(a), math.sin(a), 0.0))
        base = d * 0.07 + V((0, 0, 0.12))
        side = V((-d.y, d.x, 0.0)) * (0.05 if i % 2 else -0.05)
        tip = base + d * reach + V((0, 0, h - 0.12))
        pts = [base, base + d * 0.04 + V((0, 0, 0.3 * h)) + side, base + d * reach * 0.45 + V((0, 0, 0.6 * h)) - side,
               base + d * reach * 0.85 + V((0, 0, 0.88 * h)) + side * 0.5, tip]
        stalk = K.Part("Stalk_%d" % i, pivot=base, uv=0.8)
        stalk.tube(pts, [0.036, 0.029, 0.023, 0.019, 0.024], "Skin", n=7, per=3, cap0="flat", cap1="round", twist=1.2)
        centre = tip + V((0, 0, r * 0.82))
        for s in (1, -1):   # two sepals clasping the eye from below
            sd = (V((0, 0, 1.0)) + d * 0.5 * s + V((-d.y, d.x, 0.0)) * 0.6 * s).normalized()
            stalk.petal(tip - V((0, 0, 0.01)), sd, "Skin", length=r * 1.25, width=r * 0.9, cup=r * 0.35, curl=r * 0.3, up=-d * s,
                        nu=3, nv=2, thick=0.008)
        bulb = K.Part("Bulb_%d" % i, pivot=centre, uv=1.6)
        gaze = V((0, -1.0, 0))   # Godot +Z: every eye looks forward in the file; the game aims them
        bulb.eye(centre, r, gaze, "EyeWet", seg=10, rings=7)
        bulb.eye(centre + gaze * r * 0.72, (r * 0.64, r * 0.64, r * 0.33), gaze, "GlowEye", seg=10, rings=4)
        # the lid: a leathery hood over the back half of the eye (Blender +Y = Godot -Z); turned half
        # a turn about X it covers the front
        R = r * 1.13

        def hood(u, v, c=centre, R=R):
            th = 0.1 + v * (math.pi / 2 + 0.06 - 0.1)
            ph = u * TAU
            return c + V((math.sin(th) * math.cos(ph), math.cos(th), math.sin(th) * math.sin(ph))) * R
        lid = K.Part("Lid_%d" % i, pivot=centre, uv=0.9)
        lid.sheet(hood, "Skin", nu=10, nv=3, thick=0.012)
    K.finish(tex=512, ground=True, budget=6000)


# ================================================================== maw_pitcher
POD_LEAN = math.radians(17.0)
POD_H = 1.62
OUTER = [(0.0, 0.0), (0.07, 0.012), (0.13, 0.1), (0.2, 0.32), (0.25, 0.62), (0.255, 0.9), (0.22, 1.15), (0.165, 1.36),
         (0.148, 1.48), (0.168, 1.56), (0.2, POD_H)]
INNER = [(0.2, POD_H), (0.168, 1.53), (0.125, 1.4), (0.06, 1.3), (0.0, 1.27)]


def maw_pitcher():
    """Three pitcher pods as tall as the explorer (H1), leaning out of a rosette of strap leaves: each a
    gourd-ribbed, vein-netted pod with a waist below a flared mouth. The mouth is ringed with a soft pale
    lip set with blunt inward-pointing nubs (Rim), and the funnel inside glows (GlowMaw)."""
    K.begin("creature_maw_pitcher", seed=4702)
    K.mat("Skin", gaunt_hide(back=0.62, belly=0.95, mottle=0.4, veins=0.55, vein_scale=5.5, wrinkle=0.35, sinew=0.35, sinew_scale=40.0),
          rough=0.48, bump=1.5)
    K.mat("Nub", wet_flesh((0.9, 0.82, 0.75), veins=0.18, vein_scale=20.0), rough=0.32, cavity=0.45)
    K.mat("GlowMaw", K.glow_veins(0.85, 0.38, 9.0), glow=True, rough=0.2)
    body = K.Part("Body", tris=300)
    els = [K.ellip((0, 0, 0.09), 0.22, (1.0, 1.0, 0.55), k=2.4)]
    dirs = []
    for i in range(3):
        a = -math.pi / 2 + i * TAU / 3   # pod 0 faces forward (Blender -Y)
        d = V((math.cos(a), math.sin(a), 0.0))
        dirs.append(d)
        base = d * 0.13 + V((0, 0, 0.12))
        axis = (d * math.sin(POD_LEAN) + V((0, 0, math.cos(POD_LEAN)))).normalized()
        els.append(K.capsule(base - axis * 0.05, base + axis * 0.18, 0.13, k=2.6))
    crown = body.blob(els, "Skin", res=0.018, tris=None, wobble=0.006, wobble_scale=6.0)
    K.decimate(crown, 230)
    for k in range(5):   # strap leaves splayed on the ground
        a = k / 5 * TAU + 0.35
        d = V((math.cos(a), math.sin(a), 0.0))
        body.petal(d * 0.14 + V((0, 0, 0.05)), d + V((0, 0, 0.18)), "Skin", length=0.72, width=0.24, cup=0.05, curl=-0.09,
                   nu=6, nv=3, thick=0.014)
    for i, d in enumerate(dirs):
        base = d * 0.13 + V((0, 0, 0.12))
        axis = (d * math.sin(POD_LEAN) + V((0, 0, math.cos(POD_LEAN)))).normalized()
        M = K.xform(base, K.aim(axis))
        pod = K.Part("Pod_%d" % i, pivot=base, uv=1.0)
        shell = pod.lathe(OUTER, "Skin", n=14, per=2, M=M, cap=False,
                          k=lambda u, v: 1.0 + 0.05 * math.cos(u * TAU * 7) * math.sin(math.pi * min(1.0, v * 1.15)))
        K.displace(shell, 0.008, 5.0)
        throat = pod.lathe(INNER, "GlowMaw", n=12, per=1, M=M, cap=False)

        def inward(p, b=base, ax=axis):
            q = b + ax * (p - b).dot(ax)
            return (q - p) + ax * 0.3
        _turn_faces(throat, inward)
        mouth = base + axis * POD_H
        rim = K.Part("Rim_%d" % i, pivot=mouth, uv=1.3)
        u0 = axis.cross(V((0, 0, 1)) if abs(axis.z) < 0.99 else V((1, 0, 0))).normalized()
        u1 = axis.cross(u0).normalized()
        ring = [mouth + (u0 * math.cos(t) + u1 * math.sin(t)) * 0.2 for t in [j / 16 * TAU for j in range(17)]]
        rim.tube(ring, 0.032, "Nub", n=6, per=1, cap0=None, cap1=None)
        for j in range(10):   # blunt pale nubs round the lip, leaning in over the mouth
            t = (j + 0.5) / 10 * TAU
            out = u0 * math.cos(t) + u1 * math.sin(t)
            p = mouth + out * 0.19 + axis * 0.02
            rim.horn(p, (-out * 0.75 + axis * 0.65).normalized(), 0.085 + 0.025 * (j % 3 == 0), 0.022, "Nub", n=4, per=1, cap0=None,
                     lod=False)
    K.finish(tex=512, ground=True, budget=6000)


ALL = (eye_bloom, maw_pitcher)

if __name__ == "__main__":
    wanted = set(sys.argv[1:])
    for fn in ALL:
        if not wanted or fn.__name__ in wanted:
            fn()
    K.summary()
