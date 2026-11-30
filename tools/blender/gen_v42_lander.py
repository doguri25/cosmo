"""v4.2 exploration pod (spec v4.2 §7b): the Arcadia's lander, an original design in the warp ship's
design language (gen_v41_ship.py): layered armour plates, panel lines, livery bands, hazard stripes,
decals, cyan glow trim, greebles, baked PBR textures.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v42_lander.py [--fast] [--no-bake]
Output: game/assets/models/ship/lander.glb with its baked textures embedded (Godot extracts them on
import as lander_<name>.png; their .import files use VRAM compression, mipmaps):
  albedo 2048, normal 2048, orm 1024 (R ambient occlusion, G roughness, B metallic), emission 1024.
Godot generates the mesh LODs on import (meshes/generate_lods).

Size: the same footprint and height as the CC0 crew lander it replaces (planet_world.gd POD_SHELTER_R,
the spawn point, near_pod, the light beam and the 3.6 m collision cylinder fit it): inside
x, y in +-3.85 m, z 0 .. 6.35 m, the foot pads on the ground at z = 0.
Blender: metres, +Z up, the hatch toward -Y (Godot +Z), port = +X.
Nodes:
  Hull                 descent stage, legs, foot pads, engine, cabin, ladder, porch, greebles (baked)
  Canopy               cabin windows (glass)
  Windows              warm cabin light behind the glass
  Lights               floodlights and the glowing hatch frame
  NavLight_Port (red, +X), NavLight_Starboard (green, -X), Beacon (white, mast top)
Deterministic: fixed seeds, the same file on every run.
"""
import math
import pathlib
import random
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402
import bmesh  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import common as C  # noqa: E402
import gen_v41_ship as SH  # noqa: E402
from gen_v41_ship import AMBER, AX, AY, AZ, BLACK, DARK, GLOW, HEAT, METAL, NAVY, PAINT, frame_matrix  # noqa: E402

ARGS = sys.argv[1:]
FAST = "--fast" in ARGS
BAKE = "--no-bake" not in ARGS
SH.FAST = FAST
SH.RES = 512 if FAST else 2048
SH.TMP = pathlib.Path("/tmp/lander_bake")
SH.DECALS = {
    "name": (0.02, 0.98, 0.76, 0.98),
    "name_ko": (0.10, 0.90, 0.52, 0.74),
    "number": (0.02, 0.48, 0.27, 0.50),
    "big": (0.52, 0.98, 0.02, 0.50),
    "code": (0.02, 0.48, 0.02, 0.25),
}
SH.DECAL_TEXT = {"name": "ARCADIA", "name_ko": "탐사정", "number": "EL-01 L", "big": "L1", "code": "EXO-LENS"}
SMALL = 512 if FAST else 1024          # orm and emission
THREADS = int(next((a.split("=")[1] for a in ARGS if a.startswith("--threads=")), "2"))
LIMIT_XY, LIMIT_Z = 3.85, 6.35

# ------------------------------------------------------------------ dimensions
BUS_Z0, BUS_Z1 = 1.38, 2.56            # descent stage
BUS_R = 2.02                           # octagon circumradius
CAB_Z0, CAB_Z1 = 2.56, 5.05            # crew cabin
LEG_HINGE_R, LEG_HINGE_Z = 2.08, 2.28
PAD_R, PAD_RAD, PAD_H = 4.5, 0.46, 0.16
OCT = [math.tau * (i + 0.5) / 8 - math.pi / 2 for i in range(8)]   # face centres: i=0.. front is -Y


def ring(z, r, n=8, rot=0.0, sx=1.0, sy=1.0):
    return [Vector((r * sx * math.cos(rot + math.tau * j / n), r * sy * math.sin(rot + math.tau * j / n), z)) for j in range(n)]


def oct_ring(z, r, sy=1.0):
    """Octagon with flats facing the axes (a vertex every 45 degrees offset by 22.5)."""
    return ring(z, r / math.cos(math.pi / 8), 8, math.pi / 8, 1.0, sy)


def along(a, b):
    a, b = Vector(a), Vector(b)
    return SH._along((a + b) * 0.5, b - a), (b - a).length


def rod(bld, a, b, r, pid, segs=10):
    m, ln = along(a, b)
    bld.cone(m, r, r, ln, segs, pid)


def face_frame(i, z, r=BUS_R):
    """Point and axes on octagon face i (0 = front, counter-clockwise seen from above): p, n, u (along
    the face, horizontal), v (up)."""
    a = -math.pi / 2 + i * math.tau / 8
    n = Vector((math.cos(a), math.sin(a), 0.0))
    u = Vector((-math.sin(a), math.cos(a), 0.0))
    p = n * r + Vector((0, 0, z))
    return p, n, u, AZ.copy()


def box_on(bld, p, n, u, v, w, h, t, pid, lift=0.0):
    """A box lying on a face: w along u, h along v, t out along n."""
    c = p + n * (lift + t * 0.5)
    return bld.box(frame_matrix(c, u, v, n, (w, h, t)), pid)


# ------------------------------------------------------------------ parts
def descent_stage(b, rng):
    rings = [oct_ring(BUS_Z0, BUS_R * 0.86), oct_ring(BUS_Z0 + 0.14, BUS_R), oct_ring(BUS_Z1 - 0.12, BUS_R),
             oct_ring(BUS_Z1, BUS_R * 0.9)]
    b.solid_loft(rings, PAINT)
    for i in range(8):   # layered armour: two plates per face with a navy livery band on the diagonals
        for k, (z0, z1) in enumerate(((BUS_Z0 + 0.2, BUS_Z0 + 0.62), (BUS_Z0 + 0.68, BUS_Z1 - 0.16))):
            p, n, u, v = face_frame(i, (z0 + z1) * 0.5)
            w = 2 * BUS_R * math.sin(math.pi / 8) * 0.9
            pid = NAVY if (i % 2 == 1 and k == 1) else PAINT
            box_on(b, p, n, u, v, w * rng.uniform(0.82, 0.94), (z1 - z0), 0.05, pid)
        if i % 2 == 0:   # hazard band along the lower edge
            p, n, u, v = face_frame(i, BUS_Z0 + 0.1)
            box_on(b, p, n, u, v, 2 * BUS_R * math.sin(math.pi / 8) * 0.85, 0.1, 0.035, AMBER, lift=0.02)
        # glow trim at the top edge
        p, n, u, v = face_frame(i, BUS_Z1 - 0.08)
        box_on(b, p, n, u, v, 2 * BUS_R * math.sin(math.pi / 8) * 0.7, 0.03, 0.03, GLOW, lift=0.03)
    # decals: name on the front, number on the sides
    for i, key, w, h in ((0, "name", 1.35, 0.38), (2, "number", 1.1, 0.42), (6, "number", 1.1, 0.42), (4, "code", 1.0, 0.36)):
        p, n, u, v = face_frame(i, BUS_Z0 + 0.95)
        SH._decal_panel(b, p + n * 0.06, u, n, w, h, key, pid=NAVY if key != "number" else PAINT, lift=0.025)
    # RCS quads on the diagonal corners (vertices of the octagon)
    for j in range(8):
        if j % 2:
            continue
        a = math.pi / 8 + j * math.tau / 8
        d = Vector((math.cos(a), math.sin(a), 0))
        t = Vector((-math.sin(a), math.cos(a), 0))
        c = d * (BUS_R + 0.12) + Vector((0, 0, BUS_Z1 - 0.32))
        b.box(frame_matrix(c, t, AZ, d, (0.32, 0.32, 0.22)), DARK)
        for dd in (t, -t, AZ, -AZ):
            m, _ = along(c + dd * 0.12, c + dd * 0.3)
            b.cone(m, 0.035, 0.06, 0.18, 8, HEAT)
    # underside: dark heat shield, propellant tanks between the legs
    b.cone(frame_matrix(Vector((0, 0, BUS_Z0 - 0.04)), AX, AY, AZ), BUS_R * 0.84, BUS_R * 0.84, 0.08, 16, BLACK)
    for j in range(4):
        a = j * math.pi / 2
        c = Vector((math.cos(a) * 1.15, math.sin(a) * 1.15, BUS_Z0 - 0.32))
        b.ico(frame_matrix(c, AX, AY, AZ), 0.4, 2, METAL if j % 2 else DARK)
        b.cone(frame_matrix(c + Vector((0, 0, 0.3)), AX, AY, AZ), 0.18, 0.22, 0.22, 10, DARK)
    # floodlight housings on the front quarter faces
    for i in (1, 7):
        p, n, u, v = face_frame(i, BUS_Z0 + 0.32)
        box_on(b, p, n, u, v, 0.34, 0.22, 0.16, DARK, lift=0.05)


def engine(b):
    """Main descent engine under the stage: mount, throat and a bell, heat-tinted."""
    prof = [(0.34, BUS_Z0 - 0.06), (0.30, BUS_Z0 - 0.2), (0.24, BUS_Z0 - 0.32), (0.32, BUS_Z0 - 0.5), (0.5, BUS_Z0 - 0.72),
            (0.66, BUS_Z0 - 0.9)]
    rings = [ring(z, r, 20) for r, z in prof]
    b.solid_loft(rings, HEAT, cap0=True, cap1=False)
    inner = [ring(z, r * 0.92, 20) for r, z in prof[2:]]
    b.solid_loft(inner, BLACK, cap0=False, cap1=False)
    for j in range(6):   # mount struts
        a = j * math.tau / 6
        rod(b, (math.cos(a) * 0.8, math.sin(a) * 0.8, BUS_Z0 - 0.04), (math.cos(a) * 0.3, math.sin(a) * 0.3, BUS_Z0 - 0.3), 0.04, DARK, 6)


def legs(b):
    for j in range(4):
        a = math.pi / 4 + j * math.pi / 2
        d = Vector((math.cos(a), math.sin(a), 0))
        t = Vector((-math.sin(a), math.cos(a), 0))
        hinge = d * LEG_HINGE_R + Vector((0, 0, LEG_HINGE_Z))
        foot = d * PAD_R + Vector((0, 0, PAD_H + 0.12))
        # hinge block on the stage
        b.box(frame_matrix(hinge - d * 0.05, t, AZ, d, (0.42, 0.4, 0.32)), DARK)
        # primary strut: an outer cylinder (painted, armoured) over a shock-absorber rod
        knee = hinge.lerp(foot, 0.62)
        rod(b, hinge, knee, 0.155, PAINT, 12)
        rod(b, hinge.lerp(foot, 0.6), hinge.lerp(foot, 0.66), 0.18, DARK, 12)         # collar
        rod(b, knee, foot, 0.09, METAL, 12)                                         # piston rod
        # armour plate and hazard band on the upper strut
        m, ln = along(hinge.lerp(foot, 0.1), hinge.lerp(foot, 0.5))
        b.box(m @ Matrix.Translation((0, 0.12, 0)) @ Matrix.Diagonal((0.2, 0.05, ln, 1)), NAVY if j % 2 else PAINT)
        m, ln = along(hinge.lerp(foot, 0.52), hinge.lerp(foot, 0.58))
        b.cone(m, 0.166, 0.166, ln, 12, AMBER)
        # secondary struts from the stage's lower corners to the knee
        for s in (-1, 1):
            base = d * (BUS_R * 0.9) + t * (s * 0.55) + Vector((0, 0, BUS_Z0 + 0.1))
            rod(b, base, knee + Vector((0, 0, -0.05)), 0.065, DARK, 8)
            b.box(frame_matrix(base, t, AZ, d, (0.16, 0.16, 0.12)), DARK)
        # deployment actuator
        rod(b, hinge + Vector((0, 0, -0.35)) - d * 0.1, hinge.lerp(foot, 0.35), 0.04, METAL, 8)
        # foot pad: a dished disc on a ball joint
        b.ico(frame_matrix(foot, AX, AY, AZ), 0.11, 2, DARK)
        prof = [(0.05, 0.0), (PAD_RAD * 0.8, 0.012), (PAD_RAD, 0.06), (PAD_RAD * 0.96, PAD_H), (0.16, PAD_H + 0.03)]
        c = d * PAD_R
        rings = [ring(z, r, 24) for r, z in prof]
        for rg in rings:
            for p in rg:
                p += c
        b.solid_loft(rings, PAINT)
        rod(b, c + Vector((0, 0, PAD_H)), foot, 0.06, METAL, 8)
        # a hazard ring round the pad rim
        rr = [ring(z, r + 0.004, 24) for r, z in ((PAD_RAD * 0.995, 0.07), (PAD_RAD * 0.975, 0.11))]
        for rg in rr:
            for p in rg:
                p += c
        b.solid_loft(rr, AMBER, cap0=False, cap1=False)


def cabin(b, glass, win, lights, rng):
    """The crew cabin: a faceted pressure hull with a window band, the front hatch with a porch and a
    ladder, a docking hatch on top, an antenna mast and dish, handrails, RCS quads, decals."""
    prof = [(1.48, CAB_Z0), (1.6, CAB_Z0 + 0.22), (1.6, CAB_Z0 + 1.2), (1.52, CAB_Z0 + 1.75), (1.26, CAB_Z1 - 0.3),
            (0.82, CAB_Z1 - 0.06), (0.62, CAB_Z1)]
    rings = [oct_ring(z, r, 0.92) for r, z in prof]
    b.solid_loft(rings, PAINT)
    # armour plates on the lower cabin faces (skip the front face: the hatch)
    for i in range(8):
        p, n, u, v = face_frame(i, CAB_Z0 + 0.7, 1.6)
        p = Vector((p.x, p.y * 0.92, p.z))
        w = 2 * 1.6 * math.sin(math.pi / 8) * 0.86
        if i != 0:
            box_on(b, p, n, u, v, w, 0.85, 0.045, NAVY if i in (2, 6) else PAINT, lift=0.0)
        # upper band
        p2, n2, u2, v2 = face_frame(i, CAB_Z0 + 1.45, 1.57)
        p2 = Vector((p2.x, p2.y * 0.92, p2.z))
        if i not in (0, 1, 7):
            box_on(b, p2, n2, u2, v2, w * 0.9, 0.36, 0.04, PAINT, lift=0.0)
    # window band over the three front faces
    for i in (7, 0, 1):
        p, n, u, v = face_frame(i, CAB_Z0 + 1.48, 1.56)
        p = Vector((p.x, p.y * 0.92, p.z))
        w = 2 * 1.56 * math.sin(math.pi / 8) * 0.8
        box_on(b, p, n, u, v, w + 0.12, 0.5, 0.05, DARK, lift=0.0)
        box_on(glass, p, n, u, v, w, 0.36, 0.03, DARK, lift=0.04)
        box_on(win, p, n, u, v, w * 0.96, 0.33, 0.02, GLOW, lift=0.025)
    # front hatch: frame, door, glowing seam, hazard surround, handle
    p, n, u, v = face_frame(0, CAB_Z0 + 0.66, 1.6)
    p = Vector((p.x, p.y * 0.92, p.z))
    box_on(b, p, n, u, v, 1.06, 1.32, 0.06, AMBER, lift=0.0)
    box_on(b, p, n, u, v, 0.92, 1.18, 0.09, DARK, lift=0.0)
    box_on(b, p, n, u, v, 0.8, 1.06, 0.1, PAINT, lift=0.02)
    box_on(lights, p, n, u, v, 0.86, 0.025, 0.02, GLOW, lift=0.12)
    box_on(b, p + v * 0.05 + u * 0.28, n, u, v, 0.06, 0.32, 0.06, METAL, lift=0.12)
    SH._decal_panel(b, p + v * 0.36 + n * 0.13, u, n, 0.5, 0.22, "big", pid=NAVY, lift=0.01)
    # porch platform in front of the hatch, railings, ladder to the ground
    porch_y = p.y
    b.box(frame_matrix(Vector((0, porch_y - 0.45, CAB_Z0 - 0.04)), AX, AY, AZ, (1.25, 0.95, 0.08)), DARK)
    for x in (-0.55, -0.27, 0.0, 0.27, 0.55):   # grating
        b.box(frame_matrix(Vector((x, porch_y - 0.45, CAB_Z0 + 0.005)), AX, AY, AZ, (0.04, 0.9, 0.02)), METAL)
    for s in (-1, 1):
        x = s * 0.6
        rod(b, (x, porch_y - 0.05, CAB_Z0), (x, porch_y - 0.05, CAB_Z0 + 0.95), 0.025, METAL, 6)
        rod(b, (x, porch_y - 0.9, CAB_Z0), (x, porch_y - 0.9, CAB_Z0 + 0.95), 0.025, METAL, 6)
        rod(b, (x, porch_y - 0.05, CAB_Z0 + 0.95), (x, porch_y - 0.9, CAB_Z0 + 0.95), 0.025, METAL, 6)
        rod(b, (x, porch_y - 0.05, CAB_Z0 + 0.5), (x, porch_y - 0.9, CAB_Z0 + 0.5), 0.02, METAL, 6)
    top = Vector((0, porch_y - 0.92, CAB_Z0 - 0.06))
    bot = Vector((0, -3.15, 0.04))
    for s in (-1, 1):
        rod(b, top + Vector((s * 0.3, 0, 0.9)), bot + Vector((s * 0.3, 0, 0)), 0.035, METAL, 8)
    k = 9
    for i in range(1, k):
        q = top.lerp(bot, i / k)
        rod(b, q + Vector((-0.3, 0, 0)), q + Vector((0.3, 0, 0)), 0.022, DARK, 6)
    b.box(frame_matrix(bot + Vector((0, 0, 0.02)), AX, AY, AZ, (0.8, 0.3, 0.04)), DARK)
    # docking hatch and handrails on top
    b.cone(frame_matrix(Vector((0, 0, CAB_Z1 + 0.06)), AX, AY, AZ), 0.5, 0.46, 0.12, 20, DARK)
    b.cone(frame_matrix(Vector((0, 0, CAB_Z1 + 0.13)), AX, AY, AZ), 0.38, 0.36, 0.06, 20, METAL)
    for i in range(8):
        a0, a1 = i * math.tau / 8, (i + 0.7) * math.tau / 8
        rod(b, (math.cos(a0) * 0.68, math.sin(a0) * 0.68 * 0.92, CAB_Z1 - 0.02), (math.cos(a1) * 0.68, math.sin(a1) * 0.68 * 0.92,
                                                                                  CAB_Z1 - 0.02), 0.02, METAL, 6)
    # antenna mast with the beacon and a high-gain dish on a boom (behind the hatch, +Y)
    mast0 = Vector((0.35, 0.55, CAB_Z1 - 0.1))
    rod(b, mast0, mast0 + Vector((0, 0, 1.08)), 0.045, METAL, 8)
    rod(b, mast0 + Vector((0, 0, 0.6)), mast0 + Vector((0.18, 0, 0.6)), 0.03, METAL, 6)
    boom0 = Vector((-0.45, 0.45, CAB_Z1 - 0.05))
    boom1 = boom0 + Vector((-0.35, 0.25, 0.45))
    rod(b, boom0, boom1, 0.05, DARK, 8)
    dish_c = boom1 + Vector((-0.05, 0.05, 0.12))
    dprof = [(0.02, -0.02), (0.18, 0.0), (0.34, 0.05), (0.46, 0.12), (0.47, 0.14), (0.0, 0.03)]
    dm = Vector((-0.4, -0.5, 0.75)).normalized().to_track_quat("Z", "Y").to_matrix().to_4x4()
    drings = []
    for r, z in dprof:
        drings.append([dish_c + (dm @ Vector((r * math.cos(math.tau * j / 20), r * math.sin(math.tau * j / 20), z))) for j in range(20)])
    b.solid_loft(drings, PAINT, cap0=False, cap1=False)
    rod(b, dish_c, dish_c + dm.to_3x3() @ Vector((0, 0, 0.32)), 0.02, METAL, 6)
    # RCS quads and equipment boxes on the cabin sides
    for i in (2, 6):
        p, n, u, v = face_frame(i, CAB_Z0 + 1.95, 1.4)
        b.box(frame_matrix(p + n * 0.12, u, v, n, (0.3, 0.3, 0.2)), DARK)
        for dd in (u, -u, v, -v):
            m, _ = along(p + n * 0.12 + dd * 0.12, p + n * 0.12 + dd * 0.28)
            b.cone(m, 0.03, 0.055, 0.16, 8, HEAT)
    for i in (3, 4, 5):
        for k2 in range(3):
            p, n, u, v = face_frame(i, CAB_Z0 + 0.35 + k2 * 0.42, 1.6)
            p = Vector((p.x, p.y * 0.92, p.z))
            box_on(b, p + u * rng.uniform(-0.25, 0.25), n, u, v, rng.uniform(0.2, 0.45), rng.uniform(0.15, 0.3),
                   rng.uniform(0.06, 0.14), (DARK, METAL, PAINT)[k2], lift=0.04)
    # handrails along the cabin flanks
    for i in (2, 6, 3, 5):
        p, n, u, v = face_frame(i, CAB_Z0 + 1.05, 1.6)
        p = Vector((p.x, p.y * 0.92, p.z)) + n * 0.16
        rod(b, p - u * 0.35, p + u * 0.35, 0.022, METAL, 6)
        for s in (-1, 1):
            rod(b, p + u * (s * 0.33), p + u * (s * 0.33) - n * 0.14, 0.02, METAL, 6)
    # decals on the cabin flanks
    for i, key in ((2, "name"), (6, "name_ko")):
        p, n, u, v = face_frame(i, CAB_Z0 + 0.62, 1.62)
        p = Vector((p.x, p.y * 0.92, p.z))
        SH._decal_panel(b, p + n * 0.05, u, n, 1.05, 0.34, key, pid=NAVY if key == "name" else PAINT, lift=0.02)
    # glow trim rings round the cabin top
    for z in (CAB_Z0 + 1.82,):
        for i in range(8):
            p, n, u, v = face_frame(i, z, 1.48)
            p = Vector((p.x, p.y * 0.92, p.z))
            box_on(b, p, n, u, v, 2 * 1.5 * math.sin(math.pi / 8) * 0.8, 0.03, 0.02, GLOW, lift=0.04)
    # floodlights (emissive lenses, separate object)
    for i in (1, 7):
        p, n, u, v = face_frame(i, BUS_Z0 + 0.32)
        box_on(lights, p, n, u, v, 0.26, 0.14, 0.02, GLOW, lift=0.21)
    return mast0 + Vector((0, 0, 1.1))


def nav_lights(b, mats, beacon_at):
    out = []
    for name, x, m in (("NavLight_Port", 1, mats["red"]), ("NavLight_Starboard", -1, mats["green"])):
        c = Vector((x * (BUS_R + 0.02), 0.0, BUS_Z1 - 0.1))
        b.box(frame_matrix(c, AY, AZ, AX * x, (0.16, 0.12, 0.08)), DARK)
        bpy.ops.mesh.primitive_uv_sphere_add(radius=0.07, segments=12, ring_count=6, location=c + AX * x * 0.07)
        o = C.active()
        o.name = name
        o.data.materials.append(m)
        out.append(o)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.09, segments=12, ring_count=6, location=beacon_at)
    o = C.active()
    o.name = "Beacon"
    o.data.materials.append(mats["white"])
    out.append(o)
    return out


# ------------------------------------------------------------------ build
def build():
    C.reset()
    rng = random.Random(42)
    decal_img = SH.decal_atlas() if BAKE else None
    hull = SH.Builder()
    glass = SH.Builder()
    win = SH.Builder()
    lights = SH.Builder()
    descent_stage(hull, rng)
    engine(hull)
    legs(hull)
    beacon_at = cabin(hull, glass, win, lights, rng)
    m_glass = SH.pbr("Canopy", (0.02, 0.05, 0.07), 0.05, 0.6, emit=(0.06, 0.30, 0.40), strength=0.5)
    m_win = SH.pbr("Windows", (1.0, 0.86, 0.62), 0.4, 0.0, emit=(1.0, 0.80, 0.55), strength=2.5)
    m_light = SH.pbr("Lights", (0.85, 0.95, 1.0), 0.3, 0.0, emit=(0.75, 0.92, 1.0), strength=6.0)
    mats = {"red": SH.pbr("NavRed", (1.0, 0.1, 0.08), 0.3, 0.0, emit=(1.0, 0.06, 0.04), strength=6.0),
            "green": SH.pbr("NavGreen", (0.1, 1.0, 0.3), 0.3, 0.0, emit=(0.05, 1.0, 0.25), strength=6.0),
            "white": SH.pbr("NavWhite", (1.0, 1.0, 1.0), 0.3, 0.0, emit=(1.0, 1.0, 1.0), strength=8.0)}
    nav_lights(hull, mats, beacon_at)
    m_flat = SH.pbr("HullFlat", (0.6, 0.62, 0.64), 0.45, 0.2)
    hull_o = hull.obj("Hull", [m_flat])
    glass.obj("Canopy", [m_glass])
    win.obj("Windows", [m_win])
    lights.obj("Lights", [m_light])
    print(f"[lander] before bevel: tris={C.tri_count()}")
    bpy.ops.object.select_all(action="DESELECT")
    hull_o.select_set(True)
    bpy.context.view_layer.objects.active = hull_o
    bv = hull_o.modifiers.new("bevel", "BEVEL")
    bv.width = 0.012
    bv.segments = 1
    bv.limit_method = "ANGLE"
    bv.angle_limit = math.radians(34)
    bv.use_clamp_overlap = True
    bv.harden_normals = True
    for p in hull_o.data.polygons:
        p.use_smooth = True
    bpy.ops.object.modifier_apply(modifier=bv.name)
    for o in bpy.context.scene.objects:
        if o.type == "MESH" and o.name != "Hull":
            bpy.ops.object.select_all(action="DESELECT")
            o.select_set(True)
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.shade_smooth_by_angle(angle=math.radians(40))
    bpy.ops.object.select_all(action="DESELECT")
    hull_o.select_set(True)
    bpy.context.view_layer.objects.active = hull_o
    hull_o.data.uv_layers.active = hull_o.data.uv_layers["UVMap"]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.002, area_weight=0.0, correct_aspect=True,
                             scale_to_bounds=False)
    bpy.ops.uv.pack_islands(margin=0.003, rotate=True)
    bpy.ops.object.mode_set(mode="OBJECT")
    if BAKE:
        bpy.context.scene.render.threads_mode = "FIXED"
        bpy.context.scene.render.threads = THREADS
        images = SH.bake(hull_o, decal_img)
        for k in ("orm", "emission"):
            images[k].scale(SMALL, SMALL)
            images[k].pack()
        hull_o.data.materials.clear()
        hull_o.data.materials.append(SH.final_material(images))
    for o in list(bpy.context.scene.objects):
        if o.type != "MESH":
            continue
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        tm = o.modifiers.new("tri", "TRIANGULATE")
        tm.keep_custom_normals = True
        tm.quad_method = "SHORTEST_DIAGONAL"
        bpy.ops.object.modifier_apply(modifier=tm.name)
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            if "pid" in o.data.attributes:
                o.data.attributes.remove(o.data.attributes["pid"])
            if "decal_uv" in o.data.uv_layers:
                o.data.uv_layers.remove(o.data.uv_layers["decal_uv"])
    # footprint check: the same box as the lander it replaces
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            for v in o.data.vertices:
                w = o.matrix_world @ v.co
                lo = Vector(map(min, lo, w))
                hi = Vector(map(max, hi, w))
    print(f"[lander] bbox x {lo.x:.2f}..{hi.x:.2f}  y {lo.y:.2f}..{hi.y:.2f}  z {lo.z:.2f}..{hi.z:.2f}")
    assert max(-lo.x, hi.x, -lo.y, hi.y) <= LIMIT_XY and hi.z <= LIMIT_Z and abs(lo.z) < 0.01, "lander outside the footprint"
    out = C.MODELS / "ship"
    out.mkdir(parents=True, exist_ok=True)
    path = out / "lander.glb"
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
                              export_tangents=True, export_vertex_color="NONE", export_image_format="AUTO")
    names = sorted(o.name for o in bpy.context.scene.objects)
    print(f"[lander] lander.glb tris={C.tri_count()} objects={len(names)}")
    print("[lander] nodes:", ", ".join(names))


if __name__ == "__main__":
    build()
