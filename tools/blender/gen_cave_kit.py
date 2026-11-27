"""Generate the modular cave kit (one grid cell = 16 m).
Run: /root/tools/bpyenv/bin/python tools/blender/gen_cave_kit.py

Pieces (Godot orientation after the +Y-up export):
  cave_floor      16x16 m, faces +Y, origin at centre (y = 0)
  cave_ceiling    16x16 m, faces -Y, origin at centre (placed at ceiling height)
  cave_wall       16 m wide x 10 m tall, faces +Z, origin at bottom centre
  cave_pillar     rough column r~1.6 m, 10 m tall, hides seams at cell corners
  cave_stalactites  hanging cones, origin at the top
  cave_crystals   glowing crystal cluster ("Glow" material is recoloured per planet)
Displacement fades to zero at panel edges so neighbouring panels meet without gaps.
Collision is built in Godot from simple boxes, not from these meshes.
"""
import math
import random
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import common as C  # noqa: E402

CELL = 16.0
WALL_H = 10.0


def rock():
    return C.material("Skin", (0.6, 0.6, 0.62), rough=0.9)


def edge_fade(half_x, half_y):
    def f(co):
        fx = min(1.0, (half_x - abs(co.x)) / 2.0)
        fy = min(1.0, (half_y - abs(co.y)) / 2.0)
        return max(0.0, min(fx, fy))
    return f


def floor():
    C.reset()
    g = C.add_grid(24, 24, CELL, name="Floor")
    C.displace(g, 0.45, 0.25, 3, fade_fn=edge_fade(CELL / 2, CELL / 2), axis=(0, 0, 1))
    C.displace(g, 0.12, 1.1, 4, fade_fn=edge_fade(CELL / 2, CELL / 2), axis=(0, 0, 1))
    C.shade_smooth(g)
    C.assign(g, rock())
    C.export("cave", "cave_floor")


def ceiling():
    C.reset()
    g = C.add_grid(24, 24, CELL, name="Ceiling")
    fade = edge_fade(CELL / 2, CELL / 2)
    me = g.data
    rnd = random.Random(5)
    drips = [(rnd.uniform(-6, 6), rnd.uniform(-6, 6), rnd.uniform(1.0, 2.6)) for _ in range(7)]
    for v in me.vertices:
        d = 0.0
        for dx, dy, h in drips:
            r = math.hypot(v.co.x - dx, v.co.y - dy)
            d += h * math.exp(-(r / 1.2) ** 2)
        v.co.z -= d * fade(v.co)
    me.update()
    C.displace(g, 0.7, 0.3, 8, fade_fn=fade, axis=(0, 0, 1))
    # face downward
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.flip_normals()
    bpy.ops.object.mode_set(mode="OBJECT")
    C.shade_smooth(g)
    C.assign(g, rock())
    C.export("cave", "cave_ceiling")


def wall():
    C.reset()
    g = C.add_grid(24, 16, CELL, name="Wall")
    me = g.data
    # grid is in XY; squash Y to wall height, then stand it up (normal +Z -> -Y)
    for v in me.vertices:
        v.co.y = (v.co.y / (CELL / 2)) * (WALL_H / 2)
    fade = edge_fade(CELL / 2, WALL_H / 2)
    C.displace(g, 1.3, 0.22, 11, fade_fn=fade, axis=(0, 0, 1))
    C.displace(g, 0.35, 0.9, 12, fade_fn=fade, axis=(0, 0, 1))
    for v in me.vertices:
        # bulge inward in the middle so the corridor feels round
        v.co.z += 1.2 * math.cos(v.co.y / (WALL_H / 2) * math.pi / 2) * fade(v.co)
    me.update()
    g.rotation_euler = (math.pi / 2, 0, 0)
    g.location = (0, 0, WALL_H / 2)
    C.apply_transforms(g)
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
    C.shade_smooth(g)
    C.assign(g, rock())
    C.export("cave", "cave_wall")


def pillar():
    C.reset()
    o = C.add_cyl(r=1.6, depth=WALL_H, verts=10, loc=(0, 0, WALL_H / 2), name="Pillar")
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.subdivide(number_cuts=6)
    bpy.ops.object.mode_set(mode="OBJECT")
    C.displace(o, 0.5, 0.5, 21)
    C.shade_smooth(o)
    C.assign(o, rock())
    C.export("cave", "cave_pillar")


def stalactites():
    C.reset()
    rnd = random.Random(9)
    parts = []
    for _ in range(9):
        h = rnd.uniform(1.0, 3.2)
        parts.append(C.add_cyl(r=rnd.uniform(0.2, 0.45), depth=h, verts=6, r2=0.02,
                               loc=(rnd.uniform(-2, 2), rnd.uniform(-2, 2), -h / 2), rot=(math.pi, 0, 0)))
    o = C.join(parts, "Stalactites")
    C.assign(o, rock())
    C.export("cave", "cave_stalactites")


def crystals():
    C.reset()
    rnd = random.Random(14)
    parts = []
    for _ in range(7):
        h = rnd.uniform(0.6, 2.0)
        a = rnd.uniform(0, math.tau)
        d = rnd.uniform(0, 0.6)
        parts.append(C.add_cyl(r=rnd.uniform(0.1, 0.25), depth=h, verts=6, r2=0.01, loc=(math.cos(a) * d, math.sin(a) * d, h * 0.4),
                               rot=(rnd.uniform(-0.5, 0.5), rnd.uniform(-0.5, 0.5), 0)))
    o = C.join(parts, "Crystals")
    C.shade_flat(o)
    C.assign(o, C.material("Glow", (0.7, 0.85, 1.0), rough=0.2, emit=(0.6, 0.8, 1.0), emit_strength=3.0))
    C.export("cave", "cave_crystals")


if __name__ == "__main__":
    floor()
    ceiling()
    wall()
    pillar()
    stalactites()
    crystals()
