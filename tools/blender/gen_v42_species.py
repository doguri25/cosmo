"""The v4.2 new archetypes (spec v4.2 §6.2-§6.4): three land animals for the new species and the
hostile ones, six underwater animals for the new "swim" species.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v42_species.py [name ...]   (no arguments = all)
Then import in Godot once (tools/godot.sh --headless --path game --import).

Built with tools/blender/creature_kit.py exactly like gen_creatures.py and gen_v4_lyra.py (smooth
metaball / lofted anatomy, a baked albedo + normal atlas, vertex ambient occlusion, a one-piece far
LOD creature_<name>_lod.glb), so the new animals have the same quality as the 27 older ones.
Original designs. Conventions: metres, +Z up, models face Blender -Y (Godot +Z), left = +X;
walkers and the seabed garden stand on z = 0, swimmers are centred on the origin (the game moves
that point through the water). "Skin*" materials take the species colour, "Glow*" the glow colour,
other names keep their baked colour. Animated parts (game/scripts/creatures/creature.gd):
  creature_thorn_boar     armoured charger: thorn-plated back, ram shield     Head, Leg_0..Leg_3
  creature_bloat_spitter  squat spitter: glowing throat sac, frilled head     Head, Pulse (sac), Leg_0..Leg_3
  creature_crest_grazer   long-necked grazer with a fan crest                 Head (neck base), Leg_0..Leg_3
  creature_shoal_fish     small schooling fish (drawn as a MultiMesh school)  Tail (its far model is one Body)
  creature_ribbon_eel     long ribbon-finned eel                              Seg_1..Seg_3 (undulate), Head
  creature_veil_ray       ray with see-through veils on its fins             Wing_L (+X) / Wing_R (-X), Tail
  creature_lantern_drifter deep-water glowing comb drifter                   Pulse (the core)
  creature_reef_fan       seabed garden of feather fans on a holdfast         Pulse (the fans)
  creature_fang_pike      hostile ambush fish with a gaping jaw               Jaw (opens), Tail
"""
import math
import random
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402,F401
from mathutils import Vector  # noqa: E402

import creature_kit as K  # noqa: E402

TAU = math.tau
V = Vector


# ================================================================== land
def thorn_boar():
    """Heavy territorial charger: a deep-chested, hump-shouldered body under overlapping armour plates
    with two rows of thorns and glowing seams, short tail, four stocky legs with split hooves
    (Leg_0..Leg_3) and a Head with a domed ram shield, glowing brow slits, small eyes and two
    forward-curving tusks."""
    K.begin("creature_thorn_boar", seed=4201)
    K.mat("Skin", K.skin(back=0.55, belly=1.0, mottle=0.4, mottle_scale=2.5, wrinkle=0.75, pores=0.5, spots=0.15, spot_scale=7.0),
          rough=0.6, bump=1.3)
    K.mat("Shell", K.chitin(back=0.7, belly=1.0, gloss_bands=0.15, band_scale=6.0, pits=0.7, mottle=0.3, plates=0.3, plate_scale=3.0,
                            color=(0.2, 0.17, 0.15)), rough=0.42, bump=1.4)
    K.mat("Tooth", K.keratin((0.86, 0.82, 0.7), rings=0.3), rough=0.35)
    K.mat("Dark", K.keratin((0.07, 0.06, 0.06), rings=0.2), rough=0.4)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 10.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.9, 0.45, 0.1), pupil="slit"), rough=0.05, cavity=0.0)
    body = K.Part("Body", tris=2700)
    els = K.chain([(0, -0.62, 0.78), (0, -0.3, 0.86), (0, 0.05, 0.82), (0, 0.4, 0.76), (0, 0.7, 0.7)],
                  [0.3, 0.36, 0.33, 0.3, 0.26], k=2.2)
    els += [K.ellip((0, -0.32, 0.62), 0.28, (1.0, 1.5, 0.9), k=2.4),          # deep chest
            K.ellip((0, -0.42, 1.0), 0.22, (1.1, 1.3, 0.8), k=2.6)]           # shoulder hump
    for s in (1, -1):
        els += [K.ellip((s * 0.2, -0.45, 0.72), 0.17, (0.8, 1.2, 1.2), k=2.6),   # shoulders
                K.ellip((s * 0.2, 0.52, 0.66), 0.18, (0.8, 1.3, 1.2), k=2.6)]    # haunches
    els += K.chain([(0, 0.85, 0.72), (0, 1.05, 0.62), (0, 1.15, 0.45)], [0.07, 0.05, 0.025], k=3.0)   # tail
    body.blob(els, "Skin", res=0.024, tris=1500, wobble=0.006, wobble_scale=5.0)
    # overlapping back plates, each a curved shell with a thorn pair; glowing seams between them
    back = [(-0.7, 1.04), (-0.4, 1.2), (-0.1, 1.18), (0.2, 1.12), (0.5, 1.04), (0.75, 0.94)]

    def back_z(y):
        for (y0, z0), (y1, z1) in zip(back, back[1:]):
            if y <= y1:
                t = max(0.0, (y - y0) / (y1 - y0))
                return z0 + (z1 - z0) * t
        return back[-1][1]
    for k in range(7):
        y = -0.6 + k * 0.2
        z = back_z(y)
        w = 0.34 - 0.02 * abs(k - 2)
        body.lathe([(0.0, 0.0), (0.6, 0.05), (0.95, 0.16), (1.0, 0.22), (0.6, 0.26), (0.0, 0.27)], "Shell", n=18, per=1,
                   M=K.xform((0, y, z - 0.11), (-0.3, 0, 0), (w, 0.15, 0.55)))
        for s in (1, -1):
            body.horn((s * w * 0.45, y + 0.02, z + 0.01), (s * 0.35, 0.45, 1.0), 0.16 + 0.04 * (k < 4), 0.035, "Dark", n=6, per=2,
                      bend=(0, 0.04, 0))
        if k < 6:
            zs = back_z(y + 0.1)
            body.tube([(-w * 0.8, y + 0.1, zs - 0.08), (0, y + 0.11, zs - 0.0), (w * 0.8, y + 0.1, zs - 0.08)], 0.014, "Glow", n=5, per=3)
    head = K.Part("Head", pivot=(0, -0.72, 0.8), uv=1.5, tris=1500)
    hc = V((0, -1.0, 0.7))
    head.blob(K.chain([(0, -0.72, 0.82), (0, -0.88, 0.76), hc], [0.22, 0.2, 0.19], k=2.4) +
              [K.ellip(hc + V((0, -0.12, -0.08)), 0.16, (1.0, 1.4, 0.8), k=2.6),            # snout
               K.ellip(hc + V((0, -0.3, -0.13)), 0.1, (1.25, 0.8, 0.7), k=3.0)], "Skin", res=0.02, tris=800)
    head.lathe([(0.0, 0.0), (0.7, 0.04), (1.0, 0.14), (0.95, 0.24), (0.5, 0.3), (0.0, 0.31)], "Shell", n=22, per=2,
               M=K.xform(hc + V((0, -0.02, 0.06)), (0.35, 0, 0), (0.23, 0.26, 0.5)))   # the ram shield: a bony boss on the skull
    for k in range(3):   # glowing brow grooves across the boss
        y = -0.93 - k * 0.08
        head.tube([(-0.15 + 0.02 * k, y + 0.03, 0.82 - 0.02 * k), (0, y, 0.87 - 0.03 * k), (0.15 - 0.02 * k, y + 0.03, 0.82 - 0.02 * k)],
                  0.012, "Glow", n=4, per=3)
    for s in (1, -1):
        head.eye(hc + V((s * 0.15, -0.06, 0.04)), 0.032, (s * 0.9, -0.6, 0.1), "Eye", seg=10, rings=7)
        head.horn(hc + V((s * 0.1, -0.3, -0.16)), (s * 0.5, -1.0, 0.25), 0.3, 0.045, "Tooth", n=7, per=3, bend=(0, -0.02, 0.12))
        head.ellipsoid(hc + V((s * 0.045, -0.4, -0.12)), (0.018, 0.012, 0.012), "Dark", seg=6, rings=4, lod=False)   # nostrils
        head.sheet(lambda u, v, s=s: hc + V((s * (0.16 + 0.08 * u), 0.08 + 0.06 * v, 0.16 + 0.12 * u - 0.05 * v)), "Skin", nu=3, nv=3,
                   thick=0.03)   # small ears behind the shield
    for i, (y, side) in enumerate([(-0.42, 1), (-0.42, -1), (0.5, 1), (0.5, -1)]):
        hip = V((side * 0.24, y, 0.66))
        back = y > 0
        if back:
            joints = [hip, V((side * 0.27, y + 0.08, 0.42)), V((side * 0.27, y + 0.02, 0.2)), V((side * 0.27, y - 0.02, 0.04))]
        else:
            joints = [hip, V((side * 0.27, y - 0.04, 0.4)), V((side * 0.27, y + 0.02, 0.18)), V((side * 0.27, y - 0.01, 0.04))]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=420)
        leg.limb(joints, [0.13, 0.09, 0.065, 0.06], "Skin", style="flesh", n=10, per=3, bulge=0.35)
        f = joints[-1]
        for dx in (-0.03, 0.03):   # split hooves
            leg.ellipsoid(f + V((dx, -0.03, -0.01)), (0.035, 0.06, 0.035), "Dark", seg=8, rings=5)
    K.finish(tex=512, ground=True)


def bloat_spitter():
    """Squat ranged defender: a toad-like warty body with glowing flank spots, four bent splayed legs
    (Leg_0..Leg_3), a Head with eyes on top, a wide lipped mouth and a collar frill of glowing-tipped
    spokes, and under the chin a see-through throat sac with glowing veins (Pulse) that swells before
    it spits."""
    K.begin("creature_bloat_spitter", seed=4203)
    K.mat("Skin", K.skin(back=0.5, belly=1.0, mottle=0.45, mottle_scale=3.0, wrinkle=0.6, pores=0.6, spots=0.3, spot_scale=6.0),
          rough=0.45, bump=1.4)
    K.mat("SkinFrill", K.membrane(base=0.9, veins=0.5, vein_scale=7.0), rough=0.35)
    K.mat("SkinSac", K.gel(base=0.95, veins=0.45, vein_scale=6.0, specks=0.2), rough=0.1, alpha=0.82, cavity=0.2)
    K.mat("Dark", K.keratin((0.07, 0.06, 0.07), rings=0.15), rough=0.35)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 12.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.95, 0.8, 0.2), pupil="slit"), rough=0.04, cavity=0.0)
    body = K.Part("Body", tris=2300)
    els = [K.ellip((0, 0.05, 0.42), 0.36, (1.25, 1.35, 0.85), k=2.2), K.ellip((0, 0.4, 0.38), 0.28, (1.2, 1.0, 0.8), k=2.4),
           K.ellip((0, -0.25, 0.44), 0.26, (1.2, 1.0, 0.8), k=2.4)]
    for s in (1, -1):
        els += [K.ellip((s * 0.3, -0.18, 0.38), 0.13, (0.9, 1.2, 1.0), k=2.8), K.ellip((s * 0.3, 0.4, 0.34), 0.15, (0.9, 1.2, 1.0), k=2.8)]
    els += K.chain([(0, 0.62, 0.34), (0, 0.85, 0.24), (0, 1.0, 0.12)], [0.1, 0.06, 0.025], k=3.0)
    trunk = body.blob(els, "Skin", res=0.022, tris=1500, wobble=0.008, wobble_scale=6.0)
    for p, n in K.surface_points(trunk, 55, seed=5, where=lambda p, n: n.z > 0.2):   # warts
        body.ellipsoid(p, (0.026, 0.026, 0.016), "Skin", seg=6, rings=4, rot=K.aim(n), lod=False)
    for k in range(9):   # glowing flank spots
        for s in (1, -1):
            y = -0.25 + k * 0.08
            body.ellipsoid((s * (0.42 - 0.012 * abs(k - 4)), y, 0.42 + 0.03 * math.sin(k)), (0.022, 0.03, 0.022), "Glow", seg=7, rings=4)
    head = K.Part("Head", pivot=(0, -0.38, 0.5), uv=1.5, tris=1500)
    hc = V((0, -0.58, 0.5))
    head.blob([K.ellip(hc, 0.22, (1.35, 1.0, 0.7), k=2.4), K.ellip(hc + V((0, -0.16, -0.04)), 0.16, (1.4, 0.8, 0.6), k=2.8)] +
              [K.ball(hc + V((s * 0.17, -0.02, 0.13)), 0.075, k=3.0) for s in (1, -1)], "Skin", res=0.016, tris=800)
    head.tube([hc + V((-0.24, -0.1, -0.05)), hc + V((0, -0.3, -0.07)), hc + V((0.24, -0.1, -0.05))], 0.018, "Dark", n=6, per=4)   # lip line
    for s in (1, -1):
        head.eye(hc + V((s * 0.17, -0.04, 0.17)), 0.05, (s * 0.6, -0.8, 0.5), "Eye", seg=12, rings=8)
        head.ellipsoid(hc + V((s * 0.05, -0.26, 0.04)), (0.012, 0.01, 0.008), "Dark", seg=6, rings=4, lod=False)
    for k in range(9):   # the collar frill: spokes with a membrane between, glowing tips
        a = math.pi * (0.1 + 0.8 * k / 8)
        d = V((math.cos(a), 0.25, math.sin(a) * 0.9))
        root = hc + V((math.cos(a) * 0.16, 0.12, math.sin(a) * 0.1))
        tip = root + d * 0.3
        head.tube([root, root + d * 0.15, tip], [0.016, 0.012, 0.006], "SkinFrill", n=5, per=2)
        head.ellipsoid(tip, 0.022, "Glow", seg=7, rings=4)
        if k < 8:
            a2 = math.pi * (0.1 + 0.8 * (k + 1) / 8)
            d2 = V((math.cos(a2), 0.25, math.sin(a2) * 0.9))
            r2 = hc + V((math.cos(a2) * 0.16, 0.12, math.sin(a2) * 0.1))
            head.sheet(lambda u, v, r1=root, d1=d, r2=r2, d2=d2: (r1 + d1 * 0.28 * v).lerp(r2 + d2 * 0.28 * v, u) + V((0, 0.02 * math.sin(math.pi * u) * v, 0)),
                       "SkinFrill", nu=3, nv=4, thick=0.012)
    sac = K.Part("Pulse", pivot=(0, -0.6, 0.3), uv=1.2, tris=700)
    sac.ellipsoid((0, -0.64, 0.28), (0.17, 0.15, 0.12), "SkinSac", seg=20, rings=12)
    for k in range(6):   # glowing veins across the sac
        a = k / 6 * TAU
        ring = [V((math.cos(a + t * 0.6) * 0.17 * math.sin(math.pi * (0.15 + 0.7 * t)), -0.64 + math.sin(a + t * 0.6) * 0.15 * math.sin(math.pi * (0.15 + 0.7 * t)),
                   0.28 - 0.12 * math.cos(math.pi * (0.15 + 0.7 * t)))) for t in [j / 6 for j in range(7)]]
        sac.tube(ring, 0.008, "Glow", n=4, per=1)
    for i, (y, side) in enumerate([(-0.2, 1), (-0.2, -1), (0.42, 1), (0.42, -1)]):
        hip = V((side * 0.34, y, 0.36))
        back = y > 0
        knee = V((side * 0.58, y + (0.12 if back else -0.06), 0.4))
        ank = V((side * 0.62, y + (0.0 if back else -0.12), 0.12))
        foot = V((side * 0.66, y + (-0.08 if back else -0.18), 0.02))
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.6, tris=380)
        leg.limb([hip, knee, ank, foot], [0.09, 0.07, 0.05, 0.04], "Skin", style="flesh", n=9, per=3, bulge=0.4)
        for t in (-1, 0, 1):   # three webbed toes with claws
            tip = foot + V((side * 0.05 + side * 0.03 * t, -0.1 + abs(t) * 0.03, -0.01))
            leg.tube([foot, tip], [0.024, 0.012], "Skin", n=5, per=1)
            leg.horn(tip, tip - foot, 0.03, 0.008, "Dark", n=3, per=1, lod=False)
    K.finish(tex=512, ground=True)


def crest_grazer():
    """Gentle herd grazer: a slender barrel body with high withers, faint stripes and a tufted tail,
    four long legs with two-toed hooves (Leg_0..Leg_3) and a long neck (Head, pivot at the neck
    base) carrying a soft-muzzled head with large eyes and a fan crest of ribbed membrane whose
    rib tips glow."""
    K.begin("creature_crest_grazer", seed=4205)
    K.mat("Skin", K.skin(back=0.55, belly=1.0, mottle=0.3, mottle_scale=2.0, wrinkle=0.45, pores=0.35, stripes=0.35, stripe_scale=3.2,
                         stripe_axis=(0, 1, 0.2)), rough=0.55, bump=1.1)
    K.mat("SkinCrest", K.membrane(base=0.9, veins=0.5, vein_scale=6.0), rough=0.35)
    K.mat("Dark", K.keratin((0.08, 0.07, 0.06), rings=0.2), rough=0.4)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 10.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.35, 0.22, 0.1), pupil="round"), rough=0.04, cavity=0.0)
    body = K.Part("Body", tris=2300)
    els = K.chain([(0, -0.55, 1.28), (0, -0.25, 1.26), (0, 0.1, 1.2), (0, 0.45, 1.18), (0, 0.7, 1.16)], [0.26, 0.3, 0.28, 0.26, 0.23], k=2.2)
    els += [K.ellip((0, -0.3, 1.1), 0.24, (0.9, 1.4, 1.0), k=2.4), K.ellip((0, -0.5, 1.45), 0.16, (0.9, 1.2, 0.8), k=2.6)]
    for s in (1, -1):
        els += [K.ellip((s * 0.16, -0.48, 1.2), 0.13, (0.8, 1.2, 1.3), k=2.6), K.ellip((s * 0.17, 0.55, 1.14), 0.15, (0.8, 1.3, 1.3), k=2.6)]
    els += K.chain([(0, 0.8, 1.2), (0, 1.05, 1.1), (0, 1.25, 0.85)], [0.06, 0.04, 0.025], k=3.0)
    body.blob(els, "Skin", res=0.024, tris=1700, wobble=0.004, wobble_scale=5.0)
    for k in range(10):   # the tail tuft
        a = k / 10 * TAU
        body.horn((0, 1.24, 0.88), (math.cos(a) * 0.3, 0.4, -1.0 + 0.2 * math.sin(a)), 0.2, 0.02, "Dark", n=4, per=2, lod=False)
    head = K.Part("Head", pivot=(0, -0.62, 1.38), uv=1.6, tris=2000)
    neck = [V((0, -0.62, 1.38)), V((0, -0.82, 1.62)), V((0, -0.98, 1.9)), V((0, -1.1, 2.12))]
    hc = V((0, -1.2, 2.2))
    head.blob(K.chain(neck, [0.16, 0.12, 0.1, 0.095], k=2.6) +
              [K.ellip(hc, 0.12, (0.9, 1.25, 0.85), k=2.6), K.ellip(hc + V((0, -0.2, -0.06)), 0.08, (0.85, 1.5, 0.75), k=3.0)],
              "Skin", res=0.016, tris=1000)
    for s in (1, -1):
        head.eye(hc + V((s * 0.09, -0.06, 0.05)), 0.042, (s * 0.85, -0.5, 0.15), "Eye", seg=12, rings=8)
        head.ellipsoid(hc + V((s * 0.035, -0.33, -0.05)), (0.014, 0.012, 0.01), "Dark", seg=6, rings=4, lod=False)
        head.petal(hc + V((s * 0.08, 0.06, 0.08)), (s * 0.6, 0.6, 0.5), "Skin", length=0.16, width=0.08, cup=0.02, curl=0.02, nu=5, nv=3)   # ears
    rib_tips = []
    for k in range(7):   # the crest: ribs along the back of the head and the top of the neck
        t = k / 6
        root = hc.lerp(neck[1], t * 0.9) + V((0, 0.04, 0.08))
        tip = root + V((0, 0.12 + 0.12 * t, 0.32 - 0.16 * abs(t - 0.3)))
        head.tube([root, root.lerp(tip, 0.5) + V((0, 0.03, 0)), tip], [0.016, 0.011, 0.005], "SkinCrest", n=5, per=2)
        head.ellipsoid(tip, 0.018, "Glow", seg=7, rings=4)
        rib_tips.append((root, tip))
    for k in range(6):
        (r1, t1), (r2, t2) = rib_tips[k], rib_tips[k + 1]
        head.sheet(lambda u, v, r1=r1, t1=t1, r2=r2, t2=t2: (r1.lerp(t1, v * 0.92)).lerp(r2.lerp(t2, v * 0.92), u) +
                   V((0.015 * math.sin(math.pi * u) * v, 0, 0)), "SkinCrest", nu=3, nv=4, thick=0.012)
    for i, (y, side) in enumerate([(-0.45, 1), (-0.45, -1), (0.55, 1), (0.55, -1)]):
        hip = V((side * 0.17, y, 1.14))
        back = y > 0
        if back:
            joints = [hip, V((side * 0.2, y + 0.16, 0.76)), V((side * 0.2, y + 0.02, 0.38)), V((side * 0.2, y + 0.06, 0.04))]
        else:
            joints = [hip, V((side * 0.2, y - 0.04, 0.72)), V((side * 0.2, y + 0.04, 0.36)), V((side * 0.2, y - 0.02, 0.04))]
        leg = K.Part("Leg_%d" % i, pivot=hip, uv=0.7, tris=420)
        leg.limb(joints, [0.1, 0.065, 0.045, 0.04], "Skin", style="flesh", n=9, per=3, bulge=0.35)
        f = joints[-1]
        for dx in (-0.022, 0.022):
            leg.ellipsoid(f + V((dx, -0.03, -0.012)), (0.024, 0.045, 0.03), "Dark", seg=8, rings=5)
    K.finish(tex=512, ground=True)


# ================================================================== water
def _fish_body(part, length, radii, material, n=18, per=3, flat=0.62, dz=0.0):
    """A fusiform fish body along -Y (head) .. +Y (tail): a lofted tube, laterally flattened."""
    pts = [V((0, -length / 2 + length * i / (len(radii) - 1), dz)) for i in range(len(radii))]
    return part.tube(pts, radii, material, n=n, per=per, sx=flat, sy=1.0, up=(0, 0, 1), cap0="round", cap1="point")


def shoal_fish():
    """Small schooling fish (0.36 m): a scaled, countershaded spindle with a gill cover, large eyes, a
    glowing lateral line and photophores, dorsal, pelvic and anal fins, and a forked Tail. Drawn in
    schools from its one-piece far model (game/scripts/creatures/swim_school.gd)."""
    K.begin("creature_shoal_fish", seed=4211)
    K.mat("Skin", K.scales(size=0.008, back=0.45, belly=1.0, rim=0.4, mottle=0.25, spots=0.2, spot_scale=30.0), rough=0.25, bump=1.0)
    K.mat("SkinFin", K.membrane(base=0.9, veins=0.55, vein_scale=40.0), rough=0.3)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 30.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.85, 0.75, 0.4), pupil="round"), rough=0.03, cavity=0.0)
    body = K.Part("Body", uv=1.0, tris=1900)
    _fish_body(body, 0.3, [0.0, 0.032, 0.046, 0.05, 0.044, 0.03, 0.015], "Skin", n=22, per=4, dz=0.0)
    body.tube([(0, -0.11, 0.0), (0, -0.09, 0.0)], [0.046, 0.05], "Skin", n=20, per=2, sx=0.66, cap0=None, cap1=None)   # gill-cover rim
    for s in (1, -1):
        body.eye((s * 0.016, -0.115, 0.01), 0.011, (s * 1.0, -0.25, 0.05), "Eye", seg=12, rings=8)
        body.tube([(s * 0.03, -0.098, -0.03), (s * 0.034, -0.094, 0.0), (s * 0.03, -0.098, 0.03)], 0.003, "Skin", n=4, per=3, lod=False)   # gill slit
        body.tube([(s * 0.031, -0.08 + 0.02 * k, 0.004) for k in range(10)], 0.0035, "Glow", n=4, per=1)      # lateral line
        for k in range(6):
            body.ellipsoid((s * 0.025, -0.07 + 0.03 * k, -0.03), 0.004, "Glow", seg=6, rings=4, lod=False)      # photophores
        body.petal((s * 0.025, -0.07, -0.02), (s * 0.7, 0.6, -0.3), "SkinFin", length=0.05, width=0.025, cup=0.004, curl=0.006, thick=0.003,
                   nu=5, nv=3)   # pectoral fins
    body.sheet(lambda u, v: (0.0, -0.04 + 0.1 * u, 0.044 + 0.05 * math.sin(math.pi * u ** 0.7) * v - 0.01 * u), "SkinFin", nu=8, nv=4,
               thick=0.004)   # dorsal fin
    body.sheet(lambda u, v: (0.0, 0.04 + 0.06 * u, -0.038 - 0.03 * math.sin(math.pi * u) * v), "SkinFin", nu=6, nv=3, thick=0.004)   # anal fin
    for s in (1, -1):
        body.petal((s * 0.01, 0.0, -0.045), (s * 0.2, 0.7, -0.6), "SkinFin", length=0.035, width=0.018, cup=0.003, curl=0.004, thick=0.003,
                   nu=4, nv=3, lod=False)   # pelvic fins
    tail = K.Part("Tail", pivot=(0, 0.13, 0.0), uv=0.9, tris=700)
    tail.tube([(0, 0.11, 0.0), (0, 0.15, 0.0), (0, 0.17, 0.0)], [0.018, 0.012, 0.009], "Skin", n=12, per=2, sx=0.5)

    def fork(u, v):
        s = v * 2 - 1
        spread = 0.06 * abs(s) ** 0.8
        return (0.0, 0.165 + 0.07 * u + 0.02 * u * (1 - abs(s)) - 0.035 * u * (1 - abs(s)) ** 2, s * (0.012 + spread * u) * 1.1)
    tail.sheet(fork, "SkinFin", nu=8, nv=10, thick=0.004)
    K.finish(tex=512, ground=False, lod_tris=520)


def ribbon_eel():
    """Long eel (2.4 m) in four pieces so it can undulate: the Head with a lower jaw, eyes, gill pores
    and a glowing chin barbel, and three body segments Seg_1..Seg_3 (pivots at their front ends)
    with a continuous ribbon fin above and below and rows of glowing spots."""
    K.begin("creature_ribbon_eel", seed=4213)
    K.mat("Skin", K.skin(back=0.45, belly=1.0, mottle=0.45, mottle_scale=6.0, wrinkle=0.3, pores=0.3, spots=0.35, spot_scale=12.0), rough=0.22,
          bump=0.9)
    K.mat("SkinFin", K.membrane(base=0.9, veins=0.55, vein_scale=14.0), rough=0.3)
    K.mat("Dark", K.flat((0.06, 0.05, 0.06)), rough=0.35)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 16.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.25, 0.7, 0.6), pupil="round"), rough=0.03, cavity=0.0)
    L = 2.4
    ys = [-1.2 + L * t for t in (0.0, 0.24, 0.48, 0.72, 1.0)]
    rad = [0.1, 0.095, 0.08, 0.056, 0.014]
    head = K.Part("Head", pivot=(0, ys[1], 0), uv=1.4, tris=1700)
    head.blob(K.chain([(0, -1.2, 0.0), (0, -1.1, 0.01), (0, -0.95, 0.0), (0, ys[1] + 0.05, 0.0)], [0.06, 0.09, 0.1, 0.1], k=2.6) +
              [K.ellip((0, -1.08, 0.04), 0.08, (0.85, 1.3, 0.7), k=3.0)], "Skin", res=0.012, tris=900)
    head.tube([(0, -1.18, -0.035), (0, -1.06, -0.05), (0, -0.92, -0.045)], [0.02, 0.035, 0.04], "Skin", n=9, per=3, sx=1.2, cap1=None)   # lower jaw
    head.tube([(0, -1.19, -0.04), (0, -1.24, -0.12), (0, -1.21, -0.22)], [0.008, 0.006, 0.003], "Skin", n=5, per=3)   # barbel
    head.ellipsoid((0, -1.21, -0.23), 0.018, "Glow", seg=8, rings=5)
    for s in (1, -1):
        head.eye((s * 0.055, -1.1, 0.05), 0.02, (s * 1.0, -0.4, 0.2), "Eye", seg=10, rings=7)
        for k in range(4):
            head.ellipsoid((s * 0.09, -0.9 + k * 0.03, -0.01), (0.006, 0.01, 0.012), "Dark", seg=6, rings=4, lod=False)   # gill pores
        for k in range(5):
            head.ellipsoid((s * 0.088, -1.0 + k * 0.1, 0.03), 0.008, "Glow", seg=6, rings=4)
    for i in range(1, 4):
        seg = K.Part("Seg_%d" % i, pivot=(0, ys[i], 0), uv=1.0, tris=900)
        # each segment starts a little inside the one before it (slimmer, open end hidden in the
        # other's rounded end), so the body reads as one smooth tube while it undulates
        y0, y1 = ys[i] - 0.1, ys[i + 1] + (0.03 if i < 3 else 0.0)
        r0, r1 = rad[i], rad[i + 1]
        seg.tube([(0, y0, 0), (0, ys[i] + 0.02, 0), (0, (ys[i] + y1) / 2, 0), (0, y1, 0)], [r0 * 0.93, r0, (r0 + r1) / 2, r1], "Skin",
                 n=14, per=3, sx=0.75, cap0="round" if i == 1 else None, cap1="round" if i < 3 else "point")
        for sgn in (1, -1):   # the ribbon fin above and below
            seg.sheet(lambda u, v, y0=y0, y1=y1, r0=r0, r1=r1, sgn=sgn: (0.0, y0 + (y1 - y0) * u,
                      sgn * ((r0 + (r1 - r0) * u) * 0.85 + (0.09 - 0.03 * u * (i == 3)) * v * (1 + 0.15 * math.sin(u * 9)))),
                      "SkinFin", nu=10, nv=3, thick=0.006)
        for s in (1, -1):
            for k in range(5):
                t = (k + 0.5) / 5
                r = r0 + (r1 - r0) * t
                seg.ellipsoid((s * r * 0.72, y0 + (y1 - y0) * t, 0.01), max(0.004, r * 0.11), "Glow", seg=6, rings=4)
    K.finish(tex=512, ground=False)


def veil_ray():
    """Bottom-loving ray (2.2 m span): a flat disc body with raised eyes, spiracles and gill slits,
    pectoral fins (Wing_L at +X, Wing_R at -X) edged with see-through frilled veils and glowing
    rosettes, and a whip Tail with a small barb and a glowing tip."""
    K.begin("creature_veil_ray", seed=4215)
    K.mat("Skin", K.skin(back=0.5, belly=1.0, mottle=0.4, mottle_scale=3.5, wrinkle=0.3, pores=0.45, spots=0.4, spot_scale=8.0), rough=0.35)
    K.mat("SkinVeil", K.membrane(base=0.95, veins=0.5, vein_scale=9.0), rough=0.2, alpha=0.6)
    K.mat("Dark", K.keratin((0.08, 0.07, 0.08), rings=0.15), rough=0.4)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 9.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.8, 0.7, 0.3), pupil="slit"), rough=0.04, cavity=0.0)
    body = K.Part("Body", tris=2000)
    body.blob([K.ellip((0, 0.0, 0.0), 0.42, (1.0, 1.45, 0.26), k=2.2), K.ellip((0, -0.42, 0.01), 0.26, (1.1, 0.9, 0.3), k=2.6),
               K.ellip((0, 0.42, 0.0), 0.2, (0.9, 1.3, 0.35), k=2.6)], "Skin", res=0.02, tris=1100, wobble=0.004)
    for s in (1, -1):
        body.blob([K.ball((s * 0.13, -0.36, 0.11), 0.055, k=3.0)], "Skin", res=0.012, tris=120)
        body.eye((s * 0.13, -0.37, 0.15), 0.03, (s * 0.6, -0.3, 1.0), "Eye", seg=10, rings=7)
        body.ellipsoid((s * 0.12, -0.24, 0.12), (0.02, 0.03, 0.01), "Dark", seg=6, rings=4, lod=False)   # spiracles
        for k in range(5):
            body.tube([(s * 0.1, -0.2 + k * 0.06, -0.12), (s * 0.18, -0.19 + k * 0.06, -0.115)], 0.006, "Dark", n=4, per=2, lod=False)
    for k in range(9):   # glowing dorsal ridge
        body.ellipsoid((0, -0.25 + k * 0.08, 0.13 - 0.008 * abs(k - 3)), (0.016, 0.026, 0.01), "Glow", seg=6, rings=4)
    wl = K.Part("Wing_L", pivot=(0.3, 0.0, 0.0), uv=1.0, tris=1100)

    def wing(u, v):
        x = 0.26 + 0.9 * u
        lead = -0.5 + 0.38 * u ** 1.2
        trail = 0.48 - 0.3 * u ** 0.9
        y = lead + (trail - lead) * v
        z = 0.03 * math.sin(math.pi * u) + 0.06 * u ** 3
        return (x, y, z)
    wl.sheet(wing, "Skin", nu=14, nv=8, thick=lambda u, v: 0.09 * (1 - u) ** 1.6 * math.sin(math.pi * (0.08 + 0.84 * v)) ** 0.6 + 0.01)

    def veil(u, v):
        a = V(wing(u, 1.0)) if u < 0.999 else V(wing(0.999, 1.0))
        p = V(wing(min(1.0, u), 1.0))
        out = V((0.25 * u, 0.35 * (1 - u) + 0.1, 0.0))
        return p + out.normalized() * (0.05 + 0.22 * v * (0.6 + 0.4 * math.sin(u * 11))) + V((0, 0, 0.03 * math.sin(u * 17 + v * 3) * v))
    wl.sheet(veil, "SkinVeil", nu=16, nv=4, thick=0.006)
    for k in range(4):
        u = 0.2 + k * 0.18
        p = V(wing(u, 0.45))
        for j in range(5):   # glowing rosettes of five spots
            a = j / 5 * TAU
            wl.ellipsoid(p + V((math.cos(a) * 0.035, math.sin(a) * 0.035, 0.045 * (1 - u) ** 1.6 + 0.006)), (0.012, 0.012, 0.005), "Glow",
                         seg=6, rings=4)
    wr = K.Part("Wing_R", pivot=(-0.3, 0.0, 0.0), uv=1.0, tris=1100)
    wl.build()
    wr.add(K.mirror_x([wl.obj]))
    tail = K.Part("Tail", pivot=(0, 0.55, 0.0), uv=0.7, tris=600)
    tp = [(0, 0.55, 0.0), (0, 0.9, 0.0), (0, 1.3, 0.02), (0, 1.75, 0.03)]
    tail.tube(tp, [0.05, 0.03, 0.016, 0.006], "Skin", n=9, per=4, sx=1.3, cap1="point")
    tail.horn((0, 1.0, 0.025), (0, 1.0, 0.25), 0.1, 0.012, "Dark", n=5, per=2)
    tail.ellipsoid((0, 1.74, 0.03), 0.02, "Glow", seg=8, rings=5)
    tail.sheet(lambda u, v: (0.0, 0.78 + 0.16 * u, 0.02 + 0.06 * math.sin(math.pi * u) * v), "Skin", nu=4, nv=3, thick=0.012)
    K.finish(tex=512, ground=False)


def lantern_drifter():
    """Deep-water drifter: a see-through barrel body with eight glowing comb rows, mouth lobes and two
    long feathery tentacles beaded with lights; inside it a glowing core (Pulse) that beats."""
    K.begin("creature_lantern_drifter", seed=4217)
    K.mat("Skin", K.gel(base=0.95, veins=0.3, vein_scale=4.0, specks=0.25), rough=0.06, alpha=0.6, cavity=0.15)
    K.mat("SkinLobe", K.gel(base=0.9, veins=0.45, vein_scale=7.0, specks=0.15), rough=0.1, alpha=0.75, cavity=0.2)
    K.mat("Glow", K.glow_veins(0.9, 0.25, 12.0), glow=True)
    K.mat("GlowCore", K.glow_veins(0.8, 0.45, 5.0), glow=True)
    body = K.Part("Body", tris=2300)
    prof = [(0.0, -0.42), (0.18, -0.4), (0.3, -0.3), (0.36, -0.1), (0.36, 0.12), (0.3, 0.3), (0.2, 0.42), (0.08, 0.47), (0.0, 0.48)]
    body.lathe(prof, "Skin", n=36, per=3, M=K.xform((0, 0, 0), (math.pi / 2, 0, 0), (1.0, 1.0, 1.25)),
               k=lambda u, v: 1.0 + 0.05 * math.cos(u * TAU * 8) ** 2)
    for c in range(8):   # comb rows: beads of light from end to end
        a = c / 8 * TAU
        for k in range(11):
            t = (k + 0.5) / 11
            zz = -0.42 + 0.9 * t
            r = 0.37 * math.sin(math.pi * (0.06 + 0.88 * t)) ** 0.7 * (1.0 + 0.05)
            body.ellipsoid((math.cos(a) * r, zz * 1.25, math.sin(a) * r), (0.018, 0.028, 0.018), "Glow", seg=6, rings=4)
    for k in range(4):   # mouth lobes at the front (-Y)
        a = k / 4 * TAU + 0.4
        d = V((math.cos(a), -0.5, math.sin(a)))
        body.petal((math.cos(a) * 0.14, -0.56, math.sin(a) * 0.14), d, "SkinLobe", length=0.2, width=0.16, cup=0.03, curl=-0.05, thick=0.02,
                   up=(0, -1, 0), nu=6, nv=4)
    rnd = random.Random(17)
    for s in (1, -1):   # two long feathery tentacles trailing behind (+Y)
        pts = [V((s * 0.2, 0.5, -0.05)), V((s * 0.32, 0.9, -0.2)), V((s * 0.26, 1.4, -0.32)), V((s * 0.36, 1.9, -0.3))]
        body.tube(pts, [0.02, 0.014, 0.01, 0.004], "SkinLobe", n=6, per=4)
        P = K.catmull(pts, 4)
        for i in range(2, len(P) - 1):
            for side in (1, -1):
                q = P[i]
                d = V((side * 0.8, 0.2, rnd.uniform(-0.3, 0.2)))
                body.horn(q, d, 0.08, 0.005, "SkinLobe", n=3, per=1, lod=False)
            if i % 2 == 0:
                body.ellipsoid(P[i], 0.016, "Glow", seg=6, rings=4)
    core = K.Part("Pulse", pivot=(0, 0.0, 0.0), uv=1.3, tris=600)
    core.ellipsoid((0, 0.0, 0.0), (0.11, 0.16, 0.11), "GlowCore", seg=18, rings=12)
    for k in range(4):
        a = k / 4 * TAU
        core.tube([(0, -0.15, 0), (math.cos(a) * 0.1, -0.35, math.sin(a) * 0.1), (math.cos(a) * 0.12, -0.52, math.sin(a) * 0.12)],
                  [0.02, 0.014, 0.008], "GlowCore", n=5, per=3)   # canals to the mouth
    K.finish(tex=512, ground=False)


def reef_fan():
    """Seabed garden: a stony holdfast gripping the bottom with root fingers, five stalks of feather
    fans (Pulse: the fans breathe) whose rims carry glowing polyps, and a ring of small bulb polyps."""
    K.begin("creature_reef_fan", seed=4219)
    K.mat("Skin", K.bark(back=0.7, belly=0.95, fibre=0.5, ridges=0.4, ridge_scale=14.0, knots=0.2), rough=0.7, bump=1.2)
    K.mat("SkinFan", K.membrane(base=0.92, veins=0.6, vein_scale=12.0), rough=0.35)
    K.mat("Stone", K.stone(color=(0.22, 0.2, 0.19), cracks=0.5, lichen=0.45, lichen_col=(0.2, 0.32, 0.27)), rough=0.85)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 14.0), glow=True)
    body = K.Part("Body", tris=2400)
    hold = body.blob([K.ellip((0, 0, 0.08), 0.32, (1.3, 1.1, 0.45), k=2.2)] +
                     [K.capsule((0, 0, 0.05), (math.cos(a) * 0.55, math.sin(a) * 0.5, -0.02), 0.06, k=3.0) for a in [k / 7 * TAU + 0.3 for k in range(7)]],
                     "Stone", res=0.025, tris=700, wobble=0.02, wobble_scale=5.0)
    del hold
    stalks = []
    rnd = random.Random(23)
    for k in range(5):
        a = k / 5 * TAU + 0.5
        base = V((math.cos(a) * 0.14, math.sin(a) * 0.12, 0.12))
        top = base + V((math.cos(a) * 0.22, math.sin(a) * 0.18, 0.75 + 0.25 * rnd.random()))
        mid = base.lerp(top, 0.5) + V((rnd.uniform(-0.06, 0.06), rnd.uniform(-0.06, 0.06), 0))
        body.tube([base, mid, top], [0.045, 0.03, 0.018], "Skin", n=8, per=3)
        stalks.append((base, mid, top, a))
    for k in range(10):   # bulb polyps around the foot
        a = k / 10 * TAU
        p = V((math.cos(a) * 0.36, math.sin(a) * 0.3, 0.06))
        body.tube([p, p + V((0, 0, 0.06)), p + V((math.cos(a) * 0.02, math.sin(a) * 0.02, 0.1))], [0.02, 0.026, 0.012], "Skin", n=6, per=2)
        body.ellipsoid(p + V((math.cos(a) * 0.02, math.sin(a) * 0.02, 0.12)), 0.014, "Glow", seg=6, rings=4)
    fans = K.Part("Pulse", pivot=(0, 0, 0.6), uv=1.2, tris=2600)
    for base, mid, top, a in stalks:
        out = V((math.cos(a), math.sin(a), 0.0))
        side = V((-math.sin(a), math.cos(a), 0.0))

        def fan(u, v, top=top, out=out, side=side, mid=mid):
            s = v * 2 - 1
            spine = mid.lerp(top, 0.3) + (top - mid) * 1.1 * u
            w = 0.24 * math.sin(math.pi * min(1.0, u * 1.05)) ** 0.7
            return spine + side * s * w + out * (0.05 * s * s + 0.04 * math.sin(u * 14 + s * 4)) + V((0, 0, -0.04 * s * s))
        fans.sheet(fan, "SkinFan", nu=12, nv=8, thick=0.008)
        for j in range(9):   # glowing polyps along the fan's rim
            u = 0.15 + 0.8 * j / 8
            for s in (-1.0, 1.0):
                fans.ellipsoid(V(fan(u, (s + 1) / 2)), 0.012, "Glow", seg=6, rings=4)
        fans.tube([V(fan(u / 8, 0.5)) for u in range(9)], 0.008, "Skin", n=5, per=1)   # mid-rib
        for j in range(10):   # feather barbs from the mid-rib to the rim, both sides
            u = 0.1 + 0.85 * j / 9
            for s in (0.0, 1.0):
                fans.tube([V(fan(u, 0.5)), V(fan(u + 0.03, 0.5 + (s - 0.5) * 0.6)), V(fan(u + 0.05, s))], 0.004, "Skin", n=3, per=1, lod=False)
    K.finish(tex=512, ground=True)


def fang_pike():
    """Territorial ambush fish (1.8 m): an armoured, keeled body with a tall dorsal sail, glowing
    warning stripes and pectoral fins, a gaping lower Jaw lined with needle teeth that drops open
    before it strikes, and a muscular Tail with a lunate fin."""
    K.begin("creature_fang_pike", seed=4221)
    K.mat("Skin", K.scales(size=0.03, back=0.42, belly=1.0, rim=0.45, mottle=0.3, spots=0.15, spot_scale=6.0), rough=0.3, bump=1.2)
    K.mat("SkinFin", K.membrane(base=0.88, veins=0.55, vein_scale=10.0), rough=0.3)
    K.mat("Bone", K.chitin(back=0.75, belly=1.0, gloss_bands=0.1, pits=0.8, mottle=0.3, color=(0.32, 0.3, 0.28)), rough=0.45, bump=1.4)
    K.mat("Tooth", K.keratin((0.9, 0.88, 0.8), rings=0.1), rough=0.3)
    K.mat("Glow", K.glow_veins(0.85, 0.3, 10.0), glow=True)
    K.mat("Eye", K.eyeball(iris=(0.95, 0.35, 0.1), pupil="round"), rough=0.03, cavity=0.0)
    body = K.Part("Body", tris=2600)
    body.blob(K.chain([(0, -0.82, 0.03), (0, -0.6, 0.04), (0, -0.3, 0.03), (0, 0.0, 0.0), (0, 0.32, -0.01), (0, 0.5, 0.0)],
                      [0.07, 0.13, 0.17, 0.17, 0.12, 0.07], k=2.4) +
              [K.ellip((0, -0.62, 0.1), 0.1, (0.9, 1.5, 0.6), k=3.0)], "Skin", res=0.02, tris=1500, wobble=0.003)
    for k in range(7):   # bony keeled scutes along the back
        y = -0.5 + k * 0.14
        body.ellipsoid((0, y, 0.165 - 0.012 * abs(k - 2)), (0.03, 0.06, 0.02), "Bone", seg=8, rings=5, rot=(0.2, 0, 0))
    body.sheet(lambda u, v: (0.0, -0.4 + 0.7 * u, 0.16 + 0.32 * math.sin(math.pi * u ** 0.6) * v * (1 - 0.3 * u) - 0.02 * u), "SkinFin",
               nu=14, nv=5, thick=0.008)   # the dorsal sail
    for k in range(6):
        u = (k + 0.5) / 6
        body.tube([(0, -0.4 + 0.7 * u, 0.16), (0, -0.4 + 0.7 * u + 0.02, 0.16 + 0.3 * math.sin(math.pi * u ** 0.6) * (1 - 0.3 * u))], 0.006,
                  "Bone", n=4, per=2, lod=False)
    for s in (1, -1):
        body.eye((s * 0.085, -0.62, 0.1), 0.038, (s * 1.0, -0.35, 0.25), "Eye", seg=12, rings=8)
        body.tube([(s * 0.1, -0.62 + 0.045 * math.cos(a), 0.1 + 0.045 * math.sin(a)) for a in [j / 10 * TAU for j in range(11)]], 0.007, "Glow",
                  n=4, per=1)   # glowing eye ring
        body.tube([(s * 0.07, -0.74, 0.14), (s * 0.1, -0.62, 0.15), (s * 0.08, -0.52, 0.12)], 0.016, "Bone", n=6, per=2)   # brow ridge
        for k in range(4):   # glowing warning stripes across the flanks
            y = -0.3 + k * 0.17
            body.tube([(s * 0.12, y, 0.12), (s * 0.165, y + 0.03, 0.0), (s * 0.12, y + 0.05, -0.12)], 0.012, "Glow", n=5, per=3)
        body.petal((s * 0.12, -0.36, -0.06), (s * 0.8, 0.5, -0.35), "SkinFin", length=0.22, width=0.1, cup=0.01, curl=0.02, thick=0.008,
                   nu=6, nv=3)
        body.tube([(s * 0.1, -0.5, -0.1), (s * 0.12, -0.47, -0.02), (s * 0.1, -0.5, 0.06)], 0.006, "Bone", n=4, per=3, lod=False)   # gill arc
    body.sheet(lambda u, v: (0.0, 0.1 + 0.3 * u, -0.12 - 0.12 * math.sin(math.pi * u) * v), "SkinFin", nu=6, nv=3, thick=0.008)   # anal fin
    jaw = K.Part("Jaw", pivot=(0, -0.55, -0.04), uv=1.4, tris=1300)
    jaw.blob(K.chain([(0, -0.55, -0.05), (0, -0.75, -0.06), (0, -0.98, -0.04)], [0.08, 0.06, 0.035], k=3.0), "Bone", res=0.014, tris=500)
    for s in (1, -1):
        for k in range(8):
            y = -0.62 - k * 0.045
            jaw.horn((s * (0.045 - k * 0.003), y, -0.02), (s * 0.15, -0.15, 1.0), 0.05 + 0.02 * (k < 3), 0.008, "Tooth", n=4, per=1)
    for k in range(6):   # upper teeth on the body's snout
        for s in (1, -1):
            body.horn((s * (0.04 - k * 0.004), -0.64 - k * 0.035, -0.01), (s * 0.1, -0.1, -1.0), 0.04, 0.007, "Tooth", n=4, per=1, lod=False)
    tail = K.Part("Tail", pivot=(0, 0.45, 0.0), uv=0.9, tris=900)
    tail.tube([(0, 0.42, 0.0), (0, 0.6, 0.0), (0, 0.76, 0.0)], [0.075, 0.045, 0.025], "Skin", n=12, per=3, sx=0.7)

    def lunate(u, v):
        s = v * 2 - 1
        return (0.0, 0.75 + 0.18 * u * (0.4 + 0.6 * abs(s)) - 0.06 * (1 - abs(s)) * u, s * (0.03 + 0.24 * u))
    tail.sheet(lunate, "SkinFin", nu=8, nv=10, thick=0.008)
    K.finish(tex=512, ground=False)


ALL = (thorn_boar, bloat_spitter, crest_grazer, shoal_fish, ribbon_eel, veil_ray, lantern_drifter, reef_fan, fang_pike)

if __name__ == "__main__":
    wanted = set(sys.argv[1:])
    for fn in ALL:
        if not wanted or fn.__name__ in wanted:
            fn()
    K.summary()
