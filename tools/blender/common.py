"""Shared helpers for the headless Blender (bpy) asset scripts.

Run any generator with the bpy venv:
    /root/tools/bpyenv/bin/python tools/blender/gen_props.py
Every generator writes .glb files into game/assets/models/<group>/.
Conventions:
  * metres, +Z up in Blender (glTF exporter converts to +Y up for Godot)
  * material "Skin" = tintable base colour, "Glow" = emissive accent (Godot recolours both)
  * objects named Wing_L / Wing_R / Tail / Body are animated procedurally in Godot
"""
import math
import pathlib
import random

import bpy
import bmesh
from mathutils import Vector, noise

ROOT = pathlib.Path(__file__).resolve().parents[2]
MODELS = ROOT / "game" / "assets" / "models"


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def material(name, color=(0.8, 0.8, 0.8), rough=0.7, metal=0.0, emit=None, emit_strength=2.0):
    m = bpy.data.materials.get(name)
    if m is None:
        m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    if emit is not None:
        bsdf.inputs["Emission Color"].default_value = (*emit, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emit_strength
    return m


def assign(obj, mat):
    obj.data.materials.clear()
    obj.data.materials.append(mat)
    return obj


def active():
    return bpy.context.view_layer.objects.active


def add_uv_sphere(r=1.0, seg=16, rings=10, loc=(0, 0, 0), scale=(1, 1, 1), name=None):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r, segments=seg, ring_count=rings, location=loc)
    o = active()
    o.scale = scale
    if name:
        o.name = name
    return o


def add_ico(r=1.0, sub=2, loc=(0, 0, 0), scale=(1, 1, 1), name=None):
    bpy.ops.mesh.primitive_ico_sphere_add(radius=r, subdivisions=sub, location=loc)
    o = active()
    o.scale = scale
    if name:
        o.name = name
    return o


def add_cyl(r=1.0, depth=1.0, verts=8, loc=(0, 0, 0), rot=(0, 0, 0), r2=None, name=None):
    if r2 is None:
        bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc, rotation=rot)
    else:
        bpy.ops.mesh.primitive_cone_add(vertices=verts, radius1=r, radius2=r2, depth=depth, location=loc, rotation=rot)
    o = active()
    if name:
        o.name = name
    return o


def add_cube(size=(1, 1, 1), loc=(0, 0, 0), rot=(0, 0, 0), name=None):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
    o = active()
    o.scale = size
    if name:
        o.name = name
    return o


def add_grid(x=10, y=10, size=1.0, loc=(0, 0, 0), name=None):
    bpy.ops.mesh.primitive_grid_add(x_subdivisions=x, y_subdivisions=y, size=size, location=loc)
    o = active()
    if name:
        o.name = name
    return o


def displace(obj, strength=0.3, scale=1.0, seed=0, fade_fn=None, axis=None):
    """Noise displacement along vertex normals (or a fixed axis)."""
    me = obj.data
    me.calc_loop_triangles()
    off = Vector((seed * 13.1, seed * 7.7, seed * 3.3))
    for v in me.vertices:
        p = v.co * scale + off
        n = noise.noise(p) * 0.7 + noise.noise(p * 2.3) * 0.3
        f = fade_fn(v.co) if fade_fn else 1.0
        d = Vector(axis) if axis else v.normal
        v.co += d * n * strength * f
    me.update()


def apply_transforms(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)


def join(objs, name):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    o = active()
    o.name = name
    return o


def shade_flat(obj):
    for p in obj.data.polygons:
        p.use_smooth = False


def shade_smooth(obj):
    for p in obj.data.polygons:
        p.use_smooth = True


def decimate(obj, ratio):
    m = obj.modifiers.new("dec", "DECIMATE")
    m.ratio = ratio
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier="dec")


def tri_count():
    n = 0
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            o.data.calc_loop_triangles()
            n += len(o.data.loop_triangles)
    return n


def export(group, name):
    out = MODELS / group
    out.mkdir(parents=True, exist_ok=True)
    path = out / f"{name}.glb"
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True,
                              export_apply=True, export_yup=True)
    print(f"  {group}/{name}.glb  tris={tri_count()}")
    return path


def bend_points(n, length, amp, seed):
    rnd = random.Random(seed)
    pts = []
    for i in range(n + 1):
        t = i / n
        pts.append(Vector((math.sin(t * 2.4 + seed) * amp * t, math.cos(t * 1.7 + seed) * amp * t * 0.6, t * length)))
    return pts
