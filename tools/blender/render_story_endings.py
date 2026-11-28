"""Render the story-mode ending stills, two per role (spec v4 §9), with Cycles.
Run: /root/tools/bpyenv/bin/python tools/blender/render_story_endings.py [names...]
     (names like researcher_1; none = all twelve)
Output: game/assets/story/<role>_<1|2>.png (1280x720). Godot drifts and cross-fades them on the
ending screen (scripts/ui/story_ending.gd). Built from primitives, the project's own prop models
and the CC0 models in game/assets/thirdparty (see LICENSES.md there).
"""
import math
import pathlib
import random
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import os  # noqa: E402

import common as C  # noqa: E402
import render_intro as R  # noqa: E402

OUT = C.ROOT / "game" / "assets" / "story"
TP = C.ROOT / "game" / "assets" / "thirdparty"
PROPS = C.ROOT / "game" / "assets" / "models" / "props"
W, H = 1280, 720
SAMPLES = 32
EMIT = 0.3        # AgX turns strong emission flat white: every glow is scaled by this
PREVIEW = os.environ.get("STORY_PREVIEW", "")   # a folder: quick 640x360 drafts go there


def render(name):
    sc = R.setup_render()
    sc.cycles.samples = 8 if PREVIEW else SAMPLES
    sc.render.resolution_x = W // 2 if PREVIEW else W
    sc.render.resolution_y = H // 2 if PREVIEW else H
    sc.render.film_transparent = False
    sc.render.image_settings.color_mode = "RGB"
    out = pathlib.Path(PREVIEW) if PREVIEW else OUT
    out.mkdir(parents=True, exist_ok=True)
    sc.render.filepath = str(out / f"{name}.png")
    bpy.ops.render.render(write_still=True)
    print("rendered", sc.render.filepath)


def world_gradient(bottom, horizon, top, strength=1.0, stars=0.0):
    """Sky from the view direction's height: bottom -> horizon -> top, optional stars."""
    w = bpy.data.worlds.new("Sky")
    bpy.context.scene.world = w
    w.use_nodes = True
    nt = w.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputWorld")
    bg = nt.nodes.new("ShaderNodeBackground")
    coord = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(coord.outputs["Generated"], sep.inputs["Vector"])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = ramp.color_ramp.elements
    els[0].position = 0.0    # the view direction's z: below the horizon -> bottom colour
    els[0].color = (*bottom, 1)
    els[1].position = 0.6
    els[1].color = (*top, 1)
    mid = els.new(0.07)
    mid.color = (*horizon, 1)
    nt.links.new(sep.outputs["Z"], ramp.inputs["Fac"])
    col = ramp.outputs["Color"]
    if stars > 0.0:
        vor = nt.nodes.new("ShaderNodeTexVoronoi")
        vor.inputs["Scale"].default_value = 260.0
        sr = nt.nodes.new("ShaderNodeValToRGB")
        sr.color_ramp.elements[0].position = 0.0
        sr.color_ramp.elements[0].color = (1, 1, 1, 1)
        sr.color_ramp.elements[1].position = 0.06
        sr.color_ramp.elements[1].color = (0, 0, 0, 1)
        nt.links.new(coord.outputs["Generated"], vor.inputs["Vector"])
        nt.links.new(vor.outputs["Distance"], sr.inputs["Fac"])
        add = nt.nodes.new("ShaderNodeMixRGB")
        add.blend_type = "ADD"
        add.inputs["Fac"].default_value = stars
        nt.links.new(col, add.inputs["Color1"])
        nt.links.new(sr.outputs["Color"], add.inputs["Color2"])
        col = add.outputs["Color"]
    nt.links.new(col, bg.inputs["Color"])
    bg.inputs["Strength"].default_value = strength
    nt.links.new(bg.outputs["Background"], out.inputs["Surface"])


def glow(name, color, strength):
    return R.emissive(name, color, strength * EMIT)


def orb(loc, r, color, strength, seg=16):
    o = C.add_uv_sphere(r, seg, max(6, seg // 2), loc=loc)
    o.data.materials.append(glow("Orb", color, strength))
    return o


def figure(loc, rot_z=0.0, scale=1.0):
    objs = R.import_glb(TP / "astronaut_standing.glb", loc=loc, rot=(0, 0, rot_z), scale=scale)
    return objs


def ship(loc, rot, scale, engine=(0.4, 0.8, 1.0)):
    objs = R.import_glb(TP / "cruiser_core.glb", loc=loc, rot=rot, scale=scale)
    return objs


def prop(name, loc, rot_z=0.0, scale=1.0, tint=None):
    objs = R.import_glb(PROPS / f"{name}.glb", loc=loc, rot=(0, 0, rot_z), scale=scale)
    if tint:
        m = C.material(f"Tint_{name}", tint[0], rough=0.8, emit=tint[1], emit_strength=tint[2])
        for o in objs:
            if o.type == "MESH":
                o.data.materials.clear()
                o.data.materials.append(m)
    return objs


def planet(loc, r, c1, c2, atmo=None, emit=None):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r, segments=96, ring_count=48, location=loc)
    p = C.active()
    C.shade_smooth(p)
    p.data.materials.append(R.planet_mat("Planet", c1, c2, 4.0, emit, 0.3 if emit else 0.0))
    if atmo:
        R.atmosphere(p, atmo, 1.1)
    return p


def branch(start, direction, length, radius, depth, rng, parts, tips):
    end = start + direction * length
    mid = (start + end) / 2
    cyl = C.add_cyl(r=radius, depth=length, verts=8, loc=mid)
    cyl.rotation_mode = "QUATERNION"
    cyl.rotation_quaternion = direction.to_track_quat("Z", "Y")
    parts.append(cyl)
    if depth == 0:
        tips.append(end)
        return
    for _ in range(2 if depth > 2 else 3):
        d = (direction + Vector((rng.uniform(-0.8, 0.8), rng.uniform(-0.8, 0.8), rng.uniform(0.1, 0.6)))).normalized()
        branch(end, d, length * 0.72, radius * 0.62, depth - 1, rng, parts, tips)


# ------------------------------------------------------------------ the stills
def researcher_1():
    """The archive vault: a glowing tree of life with floating seed pods."""
    C.reset()
    R.world_space(stars=0.0, nebula=(0.0, 0.0, 0.0))
    bpy.ops.mesh.primitive_uv_sphere_add(radius=40, segments=48, ring_count=24, location=(0, 0, 10))
    vault = C.active()
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.flip_normals()
    bpy.ops.object.mode_set(mode="OBJECT")
    C.assign(vault, C.material("Vault", (0.08, 0.07, 0.12), rough=0.9))
    R.terrain(90, 40, 0.3, 0.2, 3, (0.07, 0.06, 0.09), loc=(0, 0, 0))
    rng = random.Random(7)
    parts, tips = [], []
    branch(Vector((0, 14, 0)), Vector((0, 0, 1)), 6.0, 0.7, 5, rng, parts, tips)
    tree = C.join(parts, "Tree")
    tree.data.materials.append(glow("TreeGlow", (0.25, 0.95, 0.75), 2.2))
    for t in tips:
        orb(t, 0.35, (0.9, 1.0, 0.6), 6.0, 12)
    for _ in range(40):
        p = Vector((rng.uniform(-16, 16), rng.uniform(4, 30), rng.uniform(1, 22)))
        orb(p, rng.uniform(0.12, 0.3), (0.6, 0.9, 1.0), 4.0, 10)
    altar = prop("core_altar", (0, 14, 0), 0.0, 1.6, ((0.2, 0.2, 0.25), (1.0, 0.85, 0.4), 1.5))
    figure((-2.5, 4.0, 0.0), math.radians(15), 1.0)
    R.point((0, 14, 12), 6000, (0.3, 1.0, 0.8), 8.0)
    R.point((-14, 26, 8), 3000, (0.5, 0.4, 1.0), 6.0)
    R.point((14, 26, 8), 3000, (0.3, 0.6, 1.0), 6.0)
    R.point((-4, 0, 3), 150, (0.8, 0.9, 1.0), 1.0)
    R.camera((-8, -12, 2.2), (0, 14, 8.5), lens=24)
    render("researcher_1")


def researcher_2():
    """Dawn on a green world: a young tree of light, seeds rising."""
    C.reset()
    world_gradient((0.05, 0.06, 0.08), (1.0, 0.62, 0.38), (0.12, 0.25, 0.55), 1.2, 0.3)
    R.terrain(300, 120, 4.0, 0.03, 11, (0.1, 0.28, 0.12), loc=(0, 60, -1))
    rng = random.Random(3)
    parts, tips = [], []
    branch(Vector((0, 10, -0.5)), Vector((0, 0, 1)), 2.2, 0.22, 4, rng, parts, tips)
    sap = C.join(parts, "Sapling")
    C.assign(sap, C.material("Bark", (0.25, 0.18, 0.1), rough=0.8, emit=(0.3, 0.9, 0.5), emit_strength=0.4))
    for t in tips:
        leaf = C.add_uv_sphere(0.5, 12, 8, loc=t, scale=(1.0, 0.6, 0.35))
        C.assign(leaf, C.material("Leaf", (0.2, 0.7, 0.3), rough=0.6, emit=(0.4, 1.0, 0.5), emit_strength=0.8))
    for i in range(30):
        orb((rng.uniform(-6, 6), 10 + rng.uniform(-4, 4), rng.uniform(1.5, 14)), rng.uniform(0.06, 0.16), (1.0, 0.95, 0.6), 8.0, 8)
    orb((40, 260, 6), 14, (1.0, 0.75, 0.45), 6.0, 32)   # the rising sun
    R.sun((math.radians(80), 0, math.radians(170)), energy=2.5, color=(1.0, 0.75, 0.55))
    figure((-2.2, 7.5, -0.6), math.radians(-35), 1.0)
    R.camera((-6, -4, 1.4), (1, 12, 3.5), lens=30)
    render("researcher_2")


def commercial_1():
    """A trade lane of light between two worlds, ships along it."""
    C.reset()
    R.world_space(stars=1.2, nebula=(0.08, 0.05, 0.02))
    planet((-38, 70, -12), 26, (0.1, 0.3, 0.45), (0.2, 0.5, 0.3), atmo=(0.4, 0.75, 1.0))
    planet((44, 120, 18), 14, (0.4, 0.25, 0.1), (0.75, 0.55, 0.3), atmo=(1.0, 0.7, 0.4))
    pts = [Vector((-30 + i * 3.6, 40 + i * 3.6, -4 + i * 1.0 + math.sin(i * 0.3) * 3)) for i in range(22)]
    segs = []
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        d = b - a
        s = C.add_cyl(r=0.25, depth=d.length, verts=8, loc=(a + b) / 2)
        s.rotation_mode = "QUATERNION"
        s.rotation_quaternion = d.normalized().to_track_quat("Z", "Y")
        segs.append(s)
    lane = C.join(segs, "Lane")
    lane.data.materials.append(glow("Lane", (1.0, 0.75, 0.3), 3.0))
    for k, i in enumerate([3, 8, 13, 18]):
        a, b = pts[i], pts[i + 1]
        d = (b - a).normalized()
        ship(a + Vector((0, 0, 1.2)), (0, 0, math.atan2(d.y, d.x) - math.pi / 2), 0.25 + 0.05 * k)
        orb(a + Vector((0, 0, 1.2)) - d * 1.5, 0.3, (0.4, 0.8, 1.0), 12.0, 8)
    R.sun((math.radians(-20), math.radians(40), 0), energy=4.0, color=(1.0, 0.92, 0.8))
    R.camera((-16, 18, 6), (6, 70, 2), lens=32)
    render("commercial_1")


def commercial_2():
    """Dusk at a market dock: lanterns, stalls, a ship at the pad."""
    C.reset()
    world_gradient((0.04, 0.04, 0.06), (0.9, 0.42, 0.3), (0.08, 0.1, 0.25), 1.0, 0.4)
    R.terrain(200, 60, 0.6, 0.05, 2, (0.12, 0.12, 0.13), loc=(0, 40, 0))
    ship((6, 26, 0.5), (0, 0, math.radians(30)), 0.9)
    for x in [-10, 14]:
        R.import_glb(TP / "dome_hab.glb", loc=(x, 34, 0), rot=(0, 0, 0), scale=1.4)
    rng = random.Random(5)
    for i in range(6):
        x = -9 + i * 3.2
        stall = C.add_cube((2.6, 1.8, 1.0), loc=(x, 8, 0.5))
        C.assign(stall, C.material("Stall", (0.25, 0.18, 0.12), rough=0.8))
        awning = C.add_cube((3.0, 2.2, 0.12), loc=(x, 8, 2.4), rot=(math.radians(8), 0, 0))
        col = [(0.9, 0.3, 0.3), (0.95, 0.7, 0.2), (0.3, 0.7, 0.9)][i % 3]
        C.assign(awning, C.material(f"Awning{i}", col, rough=0.7))
        R.point((x, 8, 1.8), 60, (1.0, 0.75, 0.45), 0.5)
    for i in range(36):   # strings of lanterns
        t = i / 35.0
        x = -12 + t * 24
        z = 4.2 - math.sin(t * math.pi * 3) ** 2 * 0.8
        orb((x, 9.5, z), 0.16, [(1.0, 0.6, 0.3), (1.0, 0.9, 0.5), (0.5, 0.9, 1.0)][i % 3], 10.0, 8)
    R.sun((math.radians(85), 0, math.radians(200)), energy=1.0, color=(1.0, 0.6, 0.4))
    R.camera((-2, -6, 2.4), (2, 18, 2.6), lens=28)
    render("commercial_2")


def explorer_1():
    """Footprints across a pale twilight plain, toward a beacon."""
    C.reset()
    world_gradient((0.04, 0.05, 0.09), (0.55, 0.45, 0.75), (0.05, 0.08, 0.2), 1.0, 0.9)
    g = R.terrain(300, 140, 0.25, 0.04, 9, (0.72, 0.78, 0.86), rough=0.6, loc=(0, 70, -0.1))
    mat = C.material("Print", (0.25, 0.3, 0.4), rough=0.9)
    for i in range(26):
        side = 1 if i % 2 else -1
        y = 2 + i * 1.9
        x = math.sin(i * 0.18) * 2.0 + side * 0.35
        fp = C.add_uv_sphere(1.0, 12, 6, loc=(x, y, 0.05), scale=(0.22, 0.42, 0.05))
        C.assign(fp, mat)
    R.import_glb(TP / "beacon.glb", loc=(2.5, 58, 0), rot=(0, 0, 0), scale=2.0)
    orb((2.5, 58, 6.5), 0.6, (0.4, 0.9, 1.0), 25.0, 16)
    R.point((2.5, 58, 7), 3000, (0.4, 0.9, 1.0), 2.0)
    figure((0.8, 24, 0), math.radians(10), 1.0)
    planet((-60, 260, 40), 22, (0.3, 0.25, 0.5), (0.6, 0.5, 0.8), atmo=(0.7, 0.6, 1.0))
    R.sun((math.radians(82), 0, math.radians(20)), energy=0.8, color=(0.7, 0.6, 1.0))
    R.camera((-0.6, -3, 1.5), (1.0, 16, 0.2), lens=28)
    render("explorer_1")


def explorer_2():
    """A small ship flies into a ring of light at the edge of a nebula."""
    C.reset()
    R.world_space(stars=1.4, nebula=(0.04, 0.08, 0.16))
    bpy.ops.mesh.primitive_torus_add(major_radius=16, minor_radius=0.5, major_segments=128, minor_segments=12, location=(6, 70, 6),
                                     rotation=(math.radians(80), 0, math.radians(15)))
    ring = C.active()
    ring.data.materials.append(glow("Gate", (0.5, 0.85, 1.0), 5.0))
    disk = C.add_cyl(r=15.5, depth=0.05, verts=96, loc=(6, 70, 6), rot=(math.radians(80), 0, math.radians(15)))
    disk.data.materials.append(glow("GateVeil", (0.2, 0.35, 0.8), 0.35))
    R.import_glb(TP / "crew_lander.glb", loc=(-1, 18, 1), rot=(math.radians(10), 0, math.radians(195)), scale=0.7)
    orb((-1.3, 15.8, 0.9), 0.4, (0.5, 0.9, 1.0), 14.0, 10)
    planet((-40, 120, -30), 30, (0.05, 0.12, 0.3), (0.2, 0.4, 0.7), atmo=(0.4, 0.7, 1.0))
    R.sun((math.radians(-10), math.radians(60), 0), energy=3.0, color=(0.9, 0.95, 1.0))
    R.camera((-8, -6, 2.5), (3, 50, 4), lens=34)
    render("explorer_2")


def engineer_1():
    """The old Arcadia in a scaffold dock, sparks flying."""
    C.reset()
    R.world_space(stars=0.8, nebula=(0.02, 0.03, 0.06))
    ship((0, 20, 2), (0, 0, math.radians(90)), 1.6)
    parts = []
    for x in range(-12, 14, 4):
        for z in [-2, 10]:
            parts.append(C.add_cyl(r=0.08, depth=16, verts=6, loc=(x, 20, z), rot=(math.radians(90), 0, 0)))
        for y in [12, 28]:
            parts.append(C.add_cyl(r=0.08, depth=12, verts=6, loc=(x, y, 4)))
    for z in [-2, 4, 10]:
        for y in [12, 28]:
            parts.append(C.add_cyl(r=0.08, depth=26, verts=6, loc=(0, y, z), rot=(0, math.radians(90), 0)))
    frame = C.join(parts, "Scaffold")
    C.assign(frame, C.material("Steel", (0.55, 0.55, 0.6), rough=0.4, metal=0.9))
    rng = random.Random(4)
    for _ in range(60):
        orb((rng.uniform(-2, 2) + 4, 12.5 + rng.uniform(-0.5, 0.5), rng.uniform(0.0, 4.0)), rng.uniform(0.03, 0.08), (1.0, 0.7, 0.3), 30.0, 6)
    R.point((4, 12, 2), 600, (1.0, 0.65, 0.3), 0.5)
    for x in [-10, 10]:
        R.point((x, 10, 10), 3000, (0.8, 0.9, 1.0), 2.0)
    planet((30, 90, -40), 40, (0.02, 0.1, 0.28), (0.12, 0.38, 0.2), atmo=(0.35, 0.7, 1.0))
    R.camera((-14, -6, 5), (2, 20, 3), lens=30)
    render("engineer_1")


def engineer_2():
    """The reborn Arcadia with glowing Architect engine rings, past a planet."""
    C.reset()
    R.world_space(stars=1.2, nebula=(0.06, 0.03, 0.12))
    planet((10, 80, -36), 42, (0.08, 0.03, 0.18), (0.45, 0.22, 0.85), atmo=(0.75, 0.5, 1.0))
    ship((0, 16, 2), (math.radians(6), 0, math.radians(120)), 1.1)
    axis = Vector((0.866, 0.5, 0.0))
    for k in range(4):
        c = Vector((0, 16, 2.4)) + axis * (7.6 + k * 1.6)
        bpy.ops.mesh.primitive_torus_add(major_radius=3.4 - k * 0.45, minor_radius=0.16, major_segments=64, minor_segments=8, location=c)
        ring = C.active()
        ring.rotation_mode = "QUATERNION"
        ring.rotation_quaternion = axis.to_track_quat("Z", "Y")
        ring.data.materials.append(glow(f"EngineRing{k}", (0.6, 0.5, 1.0), 8.0 - k * 1.5))
    orb(Vector((0, 16, 2.4)) + axis * 7.0, 1.4, (0.75, 0.65, 1.0), 10.0, 16)
    R.point(Vector((0, 16, 2.4)) + axis * 9.0, 4000, (0.6, 0.5, 1.0), 2.0)
    R.sun((math.radians(-10), math.radians(-50), 0), energy=4.0, color=(1.0, 0.95, 0.9))
    R.camera((-12, -8, 5), (3, 18, 1), lens=30)
    render("engineer_2")


def mercenary_1():
    """A guardian on a ridge; far off, a giant walker in the haze."""
    C.reset()
    world_gradient((0.06, 0.05, 0.08), (0.55, 0.42, 0.55), (0.12, 0.12, 0.25), 1.0, 0.2)
    R.terrain(400, 140, 6.0, 0.02, 21, (0.16, 0.12, 0.18), loc=(0, 120, -4))
    ridge = C.add_ico(1.0, 3, loc=(0, 4, -3), scale=(9, 5, 3.6))
    C.apply_transforms(ridge)
    C.displace(ridge, 0.8, 0.5, 2)
    C.assign(ridge, C.material("Ridge", (0.1, 0.08, 0.1), rough=0.95))
    haze = C.material("Haze", (0.5, 0.42, 0.55), rough=1.0, emit=(0.45, 0.38, 0.5), emit_strength=0.5)
    cx, cy, hz = 40, 320, 150
    body = C.add_uv_sphere(1.0, 24, 12, loc=(cx, cy, hz), scale=(26, 18, 14))
    C.assign(body, haze)
    for k in range(6):
        a = k / 6 * math.tau
        foot = Vector((cx + math.cos(a) * 70, cy + math.sin(a) * 40, -4))
        top = Vector((cx + math.cos(a) * 14, cy + math.sin(a) * 10, hz - 6))
        d = top - foot
        leg = C.add_cyl(r=1.6, depth=d.length, verts=8, loc=(foot + top) / 2)
        leg.rotation_mode = "QUATERNION"
        leg.rotation_quaternion = d.normalized().to_track_quat("Z", "Y")
        C.assign(leg, haze)
    for k in range(7):
        t = C.add_cyl(r=0.8, depth=70, verts=6, loc=(cx - 12 + k * 4, cy, hz - 40), rot=(math.radians(3 * k - 9), 0, 0))
        C.assign(t, haze)
    for k in range(3):
        orb((cx - 8 + k * 8, cy - 17, hz), 2.4, (1.0, 0.45, 0.55), 6.0, 12)
    figure((0.5, 4, 0.5), math.radians(15), 1.0)
    R.sun((math.radians(78), 0, math.radians(10)), energy=1.2, color=(1.0, 0.7, 0.6))
    R.camera((-3, -6, 2.0), (8, 60, 16), lens=26)
    render("mercenary_1")


def mercenary_2():
    """A convoy of lights over a sea at sunrise, a guardian ship above."""
    C.reset()
    world_gradient((0.05, 0.07, 0.1), (1.0, 0.6, 0.35), (0.1, 0.2, 0.45), 1.1, 0.2)
    sea = C.add_grid(80, 80, 600, loc=(0, 200, 0), name="Sea")
    C.displace(sea, 0.4, 0.4, 1, axis=(0, 0, 1))
    C.assign(sea, C.material("Sea", (0.02, 0.08, 0.14), rough=0.08, metal=0.2))
    orb((-30, 420, 6), 24, (1.0, 0.72, 0.45), 6.0, 32)
    for i in range(7):
        y = 14 + i * 9
        x = -4 + i * 1.6
        R.import_glb(TP / "crew_lander.glb", loc=(x, y, 5 + i * 0.3), rot=(0, 0, math.radians(15)), scale=0.45)
        orb((x, y - 1.2, 4.8 + i * 0.3), 0.25, (0.5, 0.9, 1.0), 16.0, 8)
    ship((6, 30, 14), (0, 0, math.radians(15)), 0.9)
    orb((6.4, 27.5, 14), 0.5, (1.0, 0.4, 0.5), 12.0, 10)
    R.sun((math.radians(86), 0, math.radians(195)), energy=2.0, color=(1.0, 0.7, 0.5))
    R.camera((-10, -8, 6), (2, 60, 6), lens=30)
    render("mercenary_2")


def archaeologist_1():
    """A cliff of glowing Architect glyphs, a scholar's lamp before it."""
    C.reset()
    world_gradient((0.05, 0.04, 0.05), (0.5, 0.3, 0.2), (0.1, 0.08, 0.16), 0.8, 0.3)
    R.terrain(200, 60, 0.6, 0.05, 6, (0.35, 0.28, 0.2), loc=(0, 30, 0))
    wall = C.add_cube((34, 3, 16), loc=(0, 22, 8))
    C.displace(wall, 0.3, 0.6, 3)
    C.assign(wall, C.material("Sandstone", (0.42, 0.32, 0.22), rough=0.9))
    rng = random.Random(6)
    gm = glow("Glyph", (1.0, 0.8, 0.4), 4.0)
    for row in range(6):
        for col in range(14):
            x = -14 + col * 2.1
            z = 3 + row * 2.0
            kind = rng.randrange(4)
            if kind == 0:
                bpy.ops.mesh.primitive_torus_add(major_radius=0.45, minor_radius=0.07, major_segments=24, minor_segments=6,
                                                 location=(x, 20.4, z), rotation=(math.radians(90), 0, 0))
                g = C.active()
            else:
                g = C.add_cube((0.14, 0.1, 0.5 + 0.3 * kind), loc=(x, 20.4, z), rot=(0, math.radians(rng.choice([0, 30, 60, 90])), 0))
            g.data.materials.append(gm)
    prop("obelisk_glyph", (-9, 12, 0), math.radians(20), 1.0)
    figure((2, 9, 0), math.radians(10), 1.0)
    orb((2.6, 9.2, 1.4), 0.15, (1.0, 0.9, 0.6), 40.0, 10)
    R.point((2.6, 9.2, 1.6), 300, (1.0, 0.85, 0.6), 0.3)
    R.point((0, 14, 10), 2500, (1.0, 0.8, 0.5), 6.0)
    R.camera((5, -6, 2.4), (-1, 20, 6), lens=28)
    render("archaeologist_1")


def archaeologist_2():
    """A beam of light from a ring of obelisks up into the stars: a reply."""
    C.reset()
    R.world_space(stars=1.5, nebula=(0.1, 0.03, 0.12))
    R.terrain(300, 100, 3.0, 0.03, 8, (0.12, 0.08, 0.14), loc=(0, 60, -1))
    for k in range(6):
        a = k / 6 * math.tau
        prop("obelisk_glyph", (math.cos(a) * 8, 30 + math.sin(a) * 8, -0.5), -a, 1.4)
    beam = C.add_cyl(r=1.0, depth=200, verts=24, loc=(0, 30, 100))
    beam.data.materials.append(glow("Beam", (0.7, 0.85, 1.0), 6.0))
    for k in range(3):
        bpy.ops.mesh.primitive_torus_add(major_radius=6 + k * 7, minor_radius=0.18, major_segments=96, minor_segments=8, location=(0, 30, 30 + k * 18))
        C.active().data.materials.append(glow(f"Wave{k}", (0.6, 0.8, 1.0), 4.0 - k))
    orb((0, 30, 1.5), 2.0, (0.8, 0.9, 1.0), 12.0, 24)
    figure((-3, 14, 0), math.radians(200), 1.0)
    R.point((0, 30, 4), 6000, (0.6, 0.8, 1.0), 3.0)
    R.camera((-10, -10, 2.0), (0, 30, 22), lens=24)
    render("archaeologist_2")


ALL = ["researcher_1", "researcher_2", "commercial_1", "commercial_2", "explorer_1", "explorer_2",
       "engineer_1", "engineer_2", "mercenary_1", "mercenary_2", "archaeologist_1", "archaeologist_2"]

if __name__ == "__main__":
    for n in (sys.argv[1:] or ALL):
        globals()[n]()
