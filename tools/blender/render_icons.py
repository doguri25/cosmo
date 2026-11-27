"""Render item/tool icons with Cycles (spec v2 §4): 256x256, transparent background,
3-point studio light + a coloured rim light in the item's accent colour.
Run: /root/tools/bpyenv/bin/python tools/blender/render_icons.py [ids...]
Output: game/assets/icons/<id>.png  (tools are tool_<name>.png)
"""
import math
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import common as C  # noqa: E402

OUT = C.ROOT / "game" / "assets" / "icons"
SIZE = 256

# accent colours by damage channel / role of the item
ACCENT = {
    "heat": (1.0, 0.45, 0.12), "cold": (0.35, 0.7, 1.0), "radiation": (1.0, 0.85, 0.15), "acid": (0.55, 0.95, 0.2),
    "gas": (0.2, 0.9, 0.75), "electric": (0.7, 0.45, 1.0), "push": (0.22, 0.88, 0.97), "o2": (0.35, 0.75, 1.0),
    "scan": (0.2, 1.0, 0.6), "capture": (0.3, 0.8, 1.0), "laser": (1.0, 0.25, 0.35), "pod": (0.55, 0.8, 1.0), "warp": (0.75, 0.4, 1.0),
}


def mats(accent):
    body = C.material("Body", (0.78, 0.8, 0.84), rough=0.35, metal=0.6)
    dark = C.material("DarkMetal", (0.12, 0.13, 0.16), rough=0.4, metal=0.7)
    glow = C.material("Glow", accent, rough=0.2, emit=accent, emit_strength=6.0)
    paint = C.material("Paint", tuple(c * 0.8 for c in accent), rough=0.35, metal=0.3)
    return body, dark, glow, paint


def put(o, m):
    o.data.materials.clear()
    o.data.materials.append(m)
    return o


# ------------------------------------------------------------------ item builders
def o2_tank(a):
    b, d, g, p = mats(a)
    put(C.add_cyl(r=0.45, depth=1.5, verts=32, loc=(0, 0, 0)), p)
    put(C.add_uv_sphere(0.45, 32, 16, loc=(0, 0, 0.75), scale=(1, 1, 0.55)), p)
    put(C.add_uv_sphere(0.45, 32, 16, loc=(0, 0, -0.75), scale=(1, 1, 0.55)), p)
    put(C.add_cyl(r=0.12, depth=0.35, verts=16, loc=(0, 0, 1.1)), d)
    put(C.add_cyl(r=0.2, depth=0.08, verts=24, loc=(0, -0.42, 0.25), rot=(math.pi / 2, 0, 0)), g)
    for z in (-0.35, 0.45):
        put(C.add_cyl(r=0.47, depth=0.08, verts=32, loc=(0, 0, z)), d)


def chip(a):
    b, d, g, p = mats(a)
    put(C.add_cube((1.4, 1.4, 0.16)), d)
    put(C.add_cube((0.6, 0.6, 0.06), loc=(0, 0, 0.1)), g)
    gold = C.material("Gold", (1.0, 0.75, 0.3), rough=0.25, metal=1.0)
    for i in range(6):
        for s in (-1, 1):
            put(C.add_cube((0.08, 0.3, 0.04), loc=(-0.5 + i * 0.2, s * 0.85, -0.02)), gold)
            put(C.add_cube((0.3, 0.08, 0.04), loc=(s * 0.85, -0.5 + i * 0.2, -0.02)), gold)


def stasis(a):
    b, d, g, p = mats(a)
    put(C.add_uv_sphere(0.42, 32, 16), g)
    for rot in ((0, 0, 0), (math.pi / 2, 0, 0), (0, math.pi / 2, 0)):
        bpy.ops.mesh.primitive_torus_add(major_radius=0.75, minor_radius=0.06, major_segments=48, minor_segments=8, rotation=rot)
        put(C.active(), b)


def plasma(a):
    b, d, g, p = mats(a)
    put(C.add_cyl(r=0.32, depth=1.6, verts=24, rot=(0, math.pi / 2, 0)), d)
    for x in (-0.5, -0.15, 0.2, 0.55):
        bpy.ops.mesh.primitive_torus_add(major_radius=0.36, minor_radius=0.06, location=(x, 0, 0), rotation=(0, math.pi / 2, 0))
        put(C.active(), b)
    put(C.add_cyl(r=0.18, depth=0.4, verts=16, loc=(0.95, 0, 0), rot=(0, math.pi / 2, 0)), g)


def boots(a):
    b, d, g, p = mats(a)
    put(C.add_cube((0.7, 1.3, 0.35), loc=(0, 0.2, -0.45)), p)
    put(C.add_cyl(r=0.36, depth=1.0, verts=24, loc=(0, -0.1, 0.25)), b)
    for s in (-1, 1):
        put(C.add_cyl(r=0.12, depth=0.3, verts=16, r2=0.18, loc=(s * 0.25, -0.5, -0.65)), d)
        put(C.add_cyl(r=0.1, depth=0.05, verts=16, loc=(s * 0.25, -0.5, -0.82)), g)


def plate(a, emblem="hex"):
    b, d, g, p = mats(a)
    put(C.add_cyl(r=0.85, depth=0.18, verts=6, rot=(math.pi / 2, 0, 0)), p)
    put(C.add_cyl(r=0.92, depth=0.1, verts=6, loc=(0, 0.05, 0), rot=(math.pi / 2, 0, 0)), d)
    if emblem == "hex":
        put(C.add_cyl(r=0.35, depth=0.22, verts=6, rot=(math.pi / 2, 0, 0)), g)
    elif emblem == "trefoil":
        for k in range(3):
            ang = k * 2 * math.pi / 3 + math.pi / 2
            put(C.add_cyl(r=0.32, depth=0.22, verts=3, loc=(math.cos(ang) * 0.32, -0.02, math.sin(ang) * 0.32),
                          rot=(math.pi / 2, 0, ang + math.pi / 2)), g)
        put(C.add_cyl(r=0.1, depth=0.24, verts=16, rot=(math.pi / 2, 0, 0)), d)
    elif emblem == "bolt":
        pts = [(-0.15, 0.45), (0.12, 0.05), (-0.05, 0.05), (0.15, -0.45), (-0.12, -0.05), (0.05, -0.05)]
        for i in range(len(pts) - 1):
            a0, a1 = Vector((pts[i][0], 0, pts[i][1])), Vector((pts[i + 1][0], 0, pts[i + 1][1]))
            mid = (a0 + a1) / 2
            seg = a1 - a0
            o = C.add_cube((0.09, 0.2, seg.length / 2 + 0.05), loc=(mid.x, -0.06, mid.z), rot=(0, math.atan2(seg.x, seg.z), 0))
            put(o, g)


def heater(a):
    b, d, g, p = mats(a)
    put(C.add_cube((1.2, 0.5, 1.2)), d)
    for i in range(5):
        put(C.add_cyl(r=0.05, depth=1.0, verts=12, loc=(-0.4 + i * 0.2, -0.28, 0), rot=(0, 0, 0)), g)
    frost = C.material("Frost", (0.85, 0.95, 1.0), rough=0.2)
    put(C.add_cube((1.3, 0.55, 0.12), loc=(0, 0, 0.66)), frost)


def canister(a, drop=True):
    b, d, g, p = mats(a)
    put(C.add_cyl(r=0.42, depth=1.3, verts=32), p)
    put(C.add_cyl(r=0.2, depth=0.3, verts=16, loc=(0, 0, 0.8)), d)
    if drop:
        put(C.add_uv_sphere(0.22, 24, 12, loc=(0, -0.4, 0.0), scale=(1, 0.4, 1.3)), g)


def mask(a):
    b, d, g, p = mats(a)
    put(C.add_uv_sphere(0.6, 32, 16, scale=(1, 0.8, 0.9)), b)
    put(C.add_cube((0.8, 0.1, 0.3), loc=(0, -0.48, 0.18)), g)
    for s in (-1, 1):
        put(C.add_cyl(r=0.22, depth=0.35, verts=24, loc=(s * 0.45, -0.45, -0.3), rot=(math.pi / 2.4, 0, s * 0.4)), p)


def dome(a):
    b, d, g, p = mats(a)
    shell = C.material("Shell", a, rough=0.1, emit=a, emit_strength=1.2)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.9, segments=32, ring_count=16)
    o = C.active()
    for v in o.data.vertices:
        if v.co.z < 0:
            v.co.z = 0
    put(o, shell)
    put(C.add_cyl(r=1.0, depth=0.15, verts=32, loc=(0, 0, -0.05)), d)


def warp(a):
    b, d, g, p = mats(a)
    put(C.add_cyl(r=0.55, depth=1.0, verts=32, r2=0.3, rot=(0, math.pi / 2, 0)), b)
    for x in (-0.3, 0.05, 0.4):
        bpy.ops.mesh.primitive_torus_add(major_radius=0.5 - x * 0.2, minor_radius=0.05, location=(x, 0, 0), rotation=(0, math.pi / 2, 0))
        put(C.active(), g)
    put(C.add_cyl(r=0.28, depth=0.05, verts=24, loc=(0.52, 0, 0), rot=(0, math.pi / 2, 0)), g)


def radar(a):
    b, d, g, p = mats(a)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.9, segments=32, ring_count=16)
    o = C.active()
    for v in o.data.vertices:
        if v.co.z > -0.25:
            v.co.z = -0.25
    o.rotation_euler = (math.radians(-50), 0, 0)
    put(o, b)
    put(C.add_cyl(r=0.04, depth=0.9, verts=8, loc=(0, -0.35, 0.3), rot=(math.radians(-50), 0, 0)), d)
    put(C.add_uv_sphere(0.1, 16, 8, loc=(0, -0.62, 0.62)), g)
    put(C.add_cyl(r=0.1, depth=0.9, verts=12, loc=(0, 0.2, -0.75)), d)


def scanner(a):
    b, d, g, p = mats(a)
    put(C.add_cube((0.9, 0.3, 1.3)), b)
    put(C.add_cube((0.7, 0.05, 0.6), loc=(0, -0.17, 0.25)), g)
    put(C.add_cyl(r=0.04, depth=0.6, verts=8, loc=(0.3, 0, 0.9)), d)
    put(C.add_uv_sphere(0.07, 12, 8, loc=(0.3, 0, 1.2)), g)
    put(C.add_cube((0.5, 0.35, 0.5), loc=(0, 0.05, -0.85)), d)


def capture(a):
    b, d, g, p = mats(a)
    bpy.ops.mesh.primitive_torus_add(major_radius=0.55, minor_radius=0.1, major_segments=48, rotation=(math.pi / 2, 0, 0))
    put(C.active(), b)
    put(C.add_cyl(r=0.4, depth=0.05, verts=32, rot=(math.pi / 2, 0, 0)), g)
    for k in range(3):
        ang = k * 2 * math.pi / 3
        put(C.add_cyl(r=0.05, depth=0.7, verts=8, r2=0.01, loc=(math.cos(ang) * 0.55, -0.35, math.sin(ang) * 0.55), rot=(math.pi / 2, 0, 0)), d)
    put(C.add_cyl(r=0.18, depth=0.8, verts=16, loc=(0, 0.45, 0), rot=(math.pi / 2, 0, 0)), d)


def laser(a):
    b, d, g, p = mats(a)
    put(C.add_cube((1.4, 0.32, 0.45), loc=(0.1, 0, 0.15)), b)
    put(C.add_cube((0.35, 0.28, 0.8), loc=(-0.35, 0, -0.35), rot=(0, math.radians(-15), 0)), d)
    put(C.add_cyl(r=0.1, depth=0.6, verts=16, loc=(1.05, 0, 0.2), rot=(0, math.pi / 2, 0)), d)
    put(C.add_cyl(r=0.07, depth=0.05, verts=16, loc=(1.36, 0, 0.2), rot=(0, math.pi / 2, 0)), g)
    put(C.add_cube((0.8, 0.34, 0.06), loc=(0.15, 0, 0.42)), g)


def rocket_pack(a):
    """Backpack jetpack: twin tanks on a central spine, two flared nozzles with a small flame."""
    b, d, g, p = mats(a)
    flame = C.material("Flame", (1.0, 0.6, 0.2), rough=0.3, emit=(1.0, 0.42, 0.08), emit_strength=3.0)
    core = C.material("FlameCore", (1.0, 0.92, 0.6), rough=0.3, emit=(1.0, 0.8, 0.35), emit_strength=4.0)
    spine = C.add_cube((0.4, 0.46, 1.0), loc=(0, 0.1, 0.05))
    bev = spine.modifiers.new("bev", "BEVEL")
    bev.width, bev.segments = 0.06, 3
    put(spine, b)
    put(C.add_cube((0.16, 0.04, 0.46), loc=(0, -0.15, 0.18)), g)
    for s in (-1, 1):
        x = s * 0.38
        put(C.add_cyl(r=0.27, depth=1.05, verts=32, loc=(x, 0.05, 0.05)), p)
        put(C.add_uv_sphere(0.27, 32, 16, loc=(x, 0.05, 0.58), scale=(1, 1, 0.7)), b)
        for z in (-0.28, 0.3):
            put(C.add_cyl(r=0.285, depth=0.06, verts=32, loc=(x, 0.05, z)), d)
        put(C.add_cyl(r=0.22, r2=0.12, depth=0.3, verts=32, loc=(x, 0.05, -0.62)), d)
        put(C.add_cyl(r=0.17, depth=0.02, verts=32, loc=(x, 0.05, -0.775)), g)
        put(C.add_cyl(r=0.0, r2=0.15, depth=0.42, verts=24, loc=(x, 0.05, -0.99)), flame)
        put(C.add_cyl(r=0.0, r2=0.08, depth=0.26, verts=16, loc=(x, 0.05, -0.9)), core)
        fin = C.add_cube((0.04, 0.34, 0.36), loc=(s * 0.68, 0.05, -0.32), rot=(0.0, s * 0.35, 0.0))
        put(fin, p)
    put(C.add_cyl(r=0.035, depth=0.8, verts=12, loc=(0, 0.05, 0.72), rot=(0, math.pi / 2, 0)), d)
    for s in (-1, 1):
        put(C.add_cube((0.1, 0.05, 1.0), loc=(s * 0.16, 0.36, 0.05)), d)


ITEMS = {
    "o2_tank_2": (o2_tank, "o2"), "quantum_scan": (chip, "scan"), "stasis_amp": (stasis, "capture"), "plasma_core": (plasma, "laser"),
    "jet_boots": (boots, "push"), "heat_coat": (lambda a: plate(a, "hex"), "heat"), "cold_heater": (heater, "cold"),
    "rad_shield": (lambda a: plate(a, "trefoil"), "radiation"), "acid_seal": (canister, "acid"), "gas_filter": (mask, "gas"),
    "insulated_suit": (lambda a: plate(a, "bolt"), "electric"), "pod_shield": (dome, "pod"), "warp_mk2": (warp, "warp"),
    "exp_radar": (radar, "scan"), "rocket_suit": (rocket_pack, "push"),
    "tool_scanner": (scanner, "scan"), "tool_capture": (capture, "capture"), "tool_laser": (laser, "laser"),
}


def frame_and_light(accent):
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    mn = Vector((1e9, 1e9, 1e9))
    mx = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        for corner in o.bound_box:
            w = o.matrix_world @ Vector(corner)
            mn = Vector(map(min, mn, w))
            mx = Vector(map(max, mx, w))
    centre = (mn + mx) / 2
    radius = (mx - mn).length / 2
    for o in objs:
        o.location -= centre
    bpy.ops.object.camera_add(location=(2.4, -3.2, 1.9))
    cam = C.active()
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = radius * 2.25
    cam.rotation_mode = "QUATERNION"
    cam.rotation_quaternion = (Vector((0, 0, 0)) - cam.location).to_track_quat("-Z", "Y")
    bpy.context.scene.camera = cam
    for loc, energy, col in [((3, -3, 4), 600, (1, 0.97, 0.92)), ((-4, -2, 1), 250, (0.7, 0.8, 1.0)), ((0, 4, 2), 900, accent)]:
        bpy.ops.object.light_add(type="AREA", location=loc)
        lt = C.active()
        lt.data.energy = energy
        lt.data.color = col
        lt.data.size = 3.0
        lt.rotation_mode = "QUATERNION"
        lt.rotation_quaternion = (Vector((0, 0, 0)) - lt.location).to_track_quat("-Z", "Y")
    w = bpy.data.worlds.new("W")
    bpy.context.scene.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.05, 0.06, 0.09, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.6


def render(item_id):
    fn, key = ITEMS[item_id]
    accent = ACCENT[key]
    C.reset()
    fn(accent)
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            C.shade_smooth(o)
    frame_and_light(accent)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 48
    sc.cycles.use_denoising = True
    sc.render.resolution_x = SIZE
    sc.render.resolution_y = SIZE
    sc.render.film_transparent = True
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.view_settings.view_transform = "AgX"
    OUT.mkdir(parents=True, exist_ok=True)
    sc.render.filepath = str(OUT / f"{item_id}.png")
    bpy.ops.render.render(write_still=True)
    print("icon", item_id)


if __name__ == "__main__":
    for i in (sys.argv[1:] or list(ITEMS)):
        render(i)
