"""Render the 6 intro still shots with Cycles (spec §4.8).
Run: /root/tools/bpyenv/bin/python tools/blender/render_intro.py [shot_numbers...]
Output: game/assets/intro/shot{n}_bg.png (+ shot{n}_fg.png with transparent background for
parallax layers). Godot animates these stills (slow zoom/pan, captions) in scenes/intro.tscn.
"""
import math
import pathlib
import random
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import common as C  # noqa: E402

OUT = C.ROOT / "game" / "assets" / "intro"
TP = C.ROOT / "game" / "assets" / "thirdparty"
W, H = 1600, 900
SAMPLES = 40


# ------------------------------------------------------------------ scene helpers
def setup_render():
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = SAMPLES
    sc.cycles.use_denoising = True
    sc.render.resolution_x = W
    sc.render.resolution_y = H
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.look = "AgX - Medium High Contrast"
    return sc


def world_space(stars=1.0, nebula=(0.05, 0.02, 0.12), band=0.0):
    w = bpy.data.worlds.new("Space")
    bpy.context.scene.world = w
    w.use_nodes = True
    nt = w.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputWorld")
    bg = nt.nodes.new("ShaderNodeBackground")
    coord = nt.nodes.new("ShaderNodeTexCoord")
    # stars: high-frequency voronoi thresholded
    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.inputs["Scale"].default_value = 260.0
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.0
    ramp.color_ramp.elements[0].color = (1, 1, 1, 1)
    ramp.color_ramp.elements[1].position = 0.07
    ramp.color_ramp.elements[1].color = (0, 0, 0, 1)
    nt.links.new(coord.outputs["Generated"], vor.inputs["Vector"])
    nt.links.new(vor.outputs["Distance"], ramp.inputs["Fac"])
    # nebula: noise tinted
    noi = nt.nodes.new("ShaderNodeTexNoise")
    noi.inputs["Scale"].default_value = 2.5
    noi.inputs["Detail"].default_value = 8.0
    nt.links.new(coord.outputs["Generated"], noi.inputs["Vector"])
    neb = nt.nodes.new("ShaderNodeMixRGB")
    neb.blend_type = "MULTIPLY"
    neb.inputs["Fac"].default_value = 1.0
    neb.inputs["Color2"].default_value = (nebula[0] * 0.35, nebula[1] * 0.35, nebula[2] * 0.35, 1)
    nt.links.new(noi.outputs["Fac"], neb.inputs["Color1"])
    add = nt.nodes.new("ShaderNodeMixRGB")
    add.blend_type = "ADD"
    add.inputs["Fac"].default_value = stars
    nt.links.new(neb.outputs["Color"], add.inputs["Color1"])
    nt.links.new(ramp.outputs["Color"], add.inputs["Color2"])
    nt.links.new(add.outputs["Color"], bg.inputs["Color"])
    bg.inputs["Strength"].default_value = 1.0
    nt.links.new(bg.outputs["Background"], out.inputs["Surface"])
    return w


def camera(loc, look, lens=35):
    bpy.ops.object.camera_add(location=loc)
    cam = C.active()
    cam.data.lens = lens
    d = Vector(look) - Vector(loc)
    cam.rotation_mode = "QUATERNION"
    cam.rotation_quaternion = d.to_track_quat("-Z", "Y")
    bpy.context.scene.camera = cam
    return cam


def sun(rot, energy=3.0, color=(1, 1, 1)):
    bpy.ops.object.light_add(type="SUN", rotation=rot)
    s = C.active()
    s.data.energy = energy
    s.data.color = color
    return s


def point(loc, energy, color, radius=0.5):
    bpy.ops.object.light_add(type="POINT", location=loc)
    p = C.active()
    p.data.energy = energy
    p.data.color = color
    p.data.shadow_soft_size = radius
    return p


def emissive(name, color, strength):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return m


def planet_mat(name, c1, c2, scale=3.0, emit=None, emit_strength=0.0, rough=0.7):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    noi = nt.nodes.new("ShaderNodeTexNoise")
    noi.inputs["Scale"].default_value = scale
    noi.inputs["Detail"].default_value = 10.0
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].color = (*c1, 1)
    ramp.color_ramp.elements[1].color = (*c2, 1)
    ramp.color_ramp.elements[0].position = 0.42
    ramp.color_ramp.elements[1].position = 0.6
    nt.links.new(noi.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = rough
    if emit:
        bsdf.inputs["Emission Color"].default_value = (*emit, 1)
        bsdf.inputs["Emission Strength"].default_value = emit_strength
        nt.links.new(ramp.outputs["Color"], bsdf.inputs["Emission Color"])
    return m


def atmosphere(obj, color, strength=0.7):
    """Thin emissive shell for a planet rim glow."""
    bpy.ops.mesh.primitive_uv_sphere_add(radius=obj.dimensions.x * 0.515, segments=64, ring_count=32, location=obj.location)
    a = C.active()
    m = bpy.data.materials.new("Atmo")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.12
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    em.inputs["Strength"].default_value = strength
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(lw.outputs["Facing"], mix.inputs["Fac"])
    nt.links.new(tr.outputs["BSDF"], mix.inputs[1])
    nt.links.new(em.outputs["Emission"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    a.data.materials.append(m)
    C.shade_smooth(a)
    return a


def import_glb(path, loc=(0, 0, 0), rot=(0, 0, 0), scale=1.0):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(path))
    objs = [o for o in bpy.data.objects if o not in before]
    roots = [o for o in objs if o.parent is None]
    for r in roots:
        r.location = loc
        r.rotation_euler = rot
        r.scale = (scale, scale, scale)
    return objs


def terrain(size, sub, amp, scale, seed, color, rough=0.9, loc=(0, 0, 0)):
    g = C.add_grid(sub, sub, size, loc=loc, name="Ground")
    C.displace(g, amp, scale, seed, axis=(0, 0, 1))
    C.shade_smooth(g)
    m = C.material("Ground", color, rough=rough)
    C.assign(g, m)
    return g


def render(shot, fg_objs=()):
    sc = setup_render()
    OUT.mkdir(parents=True, exist_ok=True)
    fg_objs = list(fg_objs)
    if fg_objs:
        for o in fg_objs:
            o.hide_render = True
    sc.render.film_transparent = False
    sc.render.filepath = str(OUT / f"shot{shot}_bg.png")
    bpy.ops.render.render(write_still=True)
    print("rendered", sc.render.filepath)
    if fg_objs:
        keep = set(fg_objs)
        hidden = []
        for o in bpy.context.scene.objects:
            if o.type in ("MESH", "CURVE", "EMPTY") and o not in keep and o.hide_render is False:
                o.hide_render = True
                hidden.append(o)
        for o in fg_objs:
            o.hide_render = False
        sc.render.film_transparent = True
        sc.render.filepath = str(OUT / f"shot{shot}_fg.png")
        bpy.ops.render.render(write_still=True)
        print("rendered", sc.render.filepath)


# ------------------------------------------------------------------ shots
def shot1():
    """2094: radio telescopes catch the signal under the Milky Way."""
    C.reset()
    world_space(stars=1.4, nebula=(0.06, 0.03, 0.14))
    terrain(400, 80, 6.0, 0.02, 1, (0.05, 0.06, 0.08), loc=(0, 0, -2))
    fg = []
    for i, x in enumerate([-14, 2, 18]):
        dish_parts = []
        mast = C.add_cyl(r=0.35, depth=7, verts=10, loc=(x, 22 + i * 6, 2.5))
        bpy.ops.mesh.primitive_uv_sphere_add(radius=5.5, segments=32, ring_count=16, location=(x, 22 + i * 6, 8.0))
        dish = C.active()
        for v in dish.data.vertices:
            if v.co.z > -1.5:
                v.co.z = -1.5 + (v.co.z + 1.5) * 0.0
        dish.rotation_euler = (math.radians(-35), 0, math.radians(10 - i * 8))
        feed = C.add_cyl(r=0.08, depth=5, verts=6, loc=(x, 22 + i * 6 - 1.0, 10.0), rot=(math.radians(55), 0, 0))
        dish_parts += [mast, dish, feed]
        o = C.join(dish_parts, f"Dish{i}")
        C.assign(o, C.material("Metal", (0.75, 0.78, 0.82), rough=0.35, metal=0.8))
        fg.append(o)
    # the signal: a faint beam of light descending from the sky
    beam = C.add_cyl(r=0.6, depth=120, verts=16, loc=(4, 60, 60), rot=(math.radians(-25), 0, 0))
    beam.data.materials.append(emissive("Beam", (0.4, 0.9, 1.0), 3.0))
    sun((math.radians(60), 0, math.radians(30)), energy=0.15, color=(0.6, 0.7, 1.0))
    point((2, 18, 3), 200, (0.3, 0.8, 1.0), 2.0)
    camera((0, -18, 3.5), (2, 30, 12), lens=28)
    render(1, fg)


def shot2():
    """The Architects: a glowing monolith deep in a cave."""
    C.reset()
    world_space(stars=0.0, nebula=(0.0, 0.0, 0.0))
    bpy.ops.mesh.primitive_uv_sphere_add(radius=30, segments=48, ring_count=24, location=(0, 0, 8))
    cave = C.active()
    C.displace(cave, 3.0, 0.12, 4)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.flip_normals()
    bpy.ops.object.mode_set(mode="OBJECT")
    C.shade_smooth(cave)
    C.assign(cave, C.material("Rock", (0.18, 0.16, 0.2), rough=0.95))
    floor = terrain(60, 40, 0.6, 0.3, 2, (0.12, 0.11, 0.13), loc=(0, 0, 0))
    mono = C.add_cube((2.4, 0.9, 8.0), loc=(0, 6, 4.0), name="Monolith")
    C.assign(mono, C.material("Obsidian", (0.03, 0.03, 0.05), rough=0.25, metal=0.4))
    glyph = emissive("Glyph", (0.75, 0.55, 1.0), 12.0)
    for k in range(7):
        g = C.add_cube((1.6, 0.06, 0.12), loc=(0, 5.52, 1.3 + k * 0.95))
        g.data.materials.append(glyph)
    rnd = random.Random(3)
    cr_mat = emissive("Crystal", (0.55, 0.4, 1.0), 6.0)
    for k in range(14):
        a = rnd.uniform(0, math.tau)
        d = rnd.uniform(6, 16)
        c = C.add_cyl(r=rnd.uniform(0.15, 0.4), depth=rnd.uniform(0.8, 2.6), verts=6, r2=0.02,
                      loc=(math.cos(a) * d, 6 + math.sin(a) * d, 0.6), rot=(rnd.uniform(-0.4, 0.4), rnd.uniform(-0.4, 0.4), 0))
        c.data.materials.append(cr_mat)
    point((-8, -4, 6), 150, (0.4, 0.5, 0.9), 2.0)
    point((0, 3, 3), 400, (0.7, 0.5, 1.0), 1.0)
    point((0, 6, 20), 800, (0.8, 0.9, 1.0), 3.0)
    camera((0, -14, 3.2), (0, 6, 4.5), lens=32)
    render(2)


def shot3():
    """Five planets the signal pointed at."""
    C.reset()
    world_space(stars=1.0, nebula=(0.03, 0.05, 0.12))
    specs = [
        ("Aether", (0.02, 0.25, 0.35), (0.15, 0.6, 0.6), None, 0, (0.3, 0.9, 1.0)),
        ("Verdant", (0.03, 0.22, 0.08), (0.2, 0.55, 0.25), None, 0, (0.5, 1.0, 0.6)),
        ("Solaris", (0.55, 0.3, 0.12), (0.85, 0.6, 0.3), None, 0, (1.0, 0.7, 0.3)),
        ("Pyro", (0.06, 0.02, 0.02), (1.0, 0.3, 0.05), (1.0, 0.3, 0.05), 3.0, (1.0, 0.4, 0.2)),
        ("Glacies", (0.6, 0.72, 0.85), (0.92, 0.96, 1.0), None, 0, (0.7, 0.85, 1.0)),
    ]
    for i, (name, c1, c2, emit, es, atmo) in enumerate(specs):
        x = (i - 2) * 9.0
        z = math.sin(i * 0.9) * 1.5
        r = 3.0 + (0.6 if name in ("Pyro", "Verdant") else 0.0) - (0.5 if name == "Glacies" else 0.0)
        bpy.ops.mesh.primitive_uv_sphere_add(radius=r, segments=64, ring_count=32, location=(x, 0, z))
        p = C.active()
        p.name = name
        C.shade_smooth(p)
        p.data.materials.append(planet_mat(name, c1, c2, 2.5 + i * 0.4, emit, es))
        atmosphere(p, atmo, 0.6)
    sun((math.radians(-10), math.radians(-60), 0), energy=5.0, color=(1.0, 0.95, 0.85))
    camera((0, -58, 3), (0, 0, 0), lens=40)
    render(3)


def shot4():
    """2149: the Arcadia departs from Nova Terra."""
    C.reset()
    world_space(stars=1.0, nebula=(0.02, 0.03, 0.08))
    bpy.ops.mesh.primitive_uv_sphere_add(radius=120, segments=128, ring_count=64, location=(0, 60, -128))
    pl = C.active()
    C.shade_smooth(pl)
    pl.data.materials.append(planet_mat("NovaTerra", (0.02, 0.1, 0.28), (0.12, 0.38, 0.2), 5.0, None, 0, 0.5))
    atmosphere(pl, (0.35, 0.7, 1.0), 1.2)
    ship = import_glb(TP / "cruiser_core.glb", loc=(2, 8, 2), rot=(math.radians(8), math.radians(-6), math.radians(200)), scale=0.9)
    glow = point((2, 18, 2), 300, (0.4, 0.8, 1.0), 1.0)
    point((-6, -2, 6), 2500, (1.0, 0.95, 0.9), 3.0)
    point((8, 4, 8), 1200, (0.6, 0.8, 1.0), 3.0)
    sun((math.radians(-20), math.radians(50), math.radians(-30)), energy=4.5, color=(1.0, 0.96, 0.9))
    camera((-7, -8, 3.5), (2, 9, 1), lens=35)
    render(4, [o for o in ship if o.type == "MESH"])


def shot5():
    """The explorer looks across a dangerous river toward the cave."""
    C.reset()
    world_space(stars=0.6, nebula=(0.05, 0.08, 0.12))
    w = bpy.context.scene.world
    terrain(300, 120, 5.0, 0.03, 5, (0.12, 0.2, 0.2), loc=(0, 60, -1))
    # river: emissive winding strip
    pts = [Vector((-60 + i * 6, 40 + math.sin(i * 0.35) * 10, -0.6)) for i in range(21)]
    segs = []
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        mid = (a + b) / 2
        d = b - a
        s = C.add_cube((d.length * 0.62, 5.0, 0.2), loc=mid, rot=(0, 0, math.atan2(d.y, d.x)))
        segs.append(s)
    river = C.join(segs, "River")
    river.data.materials.append(emissive("Lava", (1.0, 0.35, 0.08), 6.0))
    # cave hill + arch
    hill = C.add_uv_sphere(1.0, 48, 24, loc=(18, 95, -2), scale=(30, 22, 18))
    C.apply_transforms(hill)
    C.displace(hill, 2.0, 0.08, 7)
    C.assign(hill, C.material("Rock", (0.15, 0.14, 0.17), rough=0.95))
    mouth = C.add_cube((8, 2, 9), loc=(18, 74, 3.5))
    mouth.data.materials.append(emissive("Void", (0.0, 0.0, 0.0), 0.0))
    arch_glow = point((18, 70, 6), 900, (0.6, 0.45, 1.0), 2.0)
    fg = import_glb(TP / "astronaut_standing.glb", loc=(-3, 2, 0), rot=(0, 0, math.radians(160)), scale=1.0)
    rock = C.add_ico(1.0, 2, loc=(-1.5, 3.5, -0.4), scale=(3.5, 2.6, 1.6), name="FgRock")
    C.apply_transforms(rock)
    C.displace(rock, 0.4, 0.8, 3)
    C.assign(rock, C.material("Rock", (0.15, 0.14, 0.17), rough=0.95))
    point((-3, 0, 3), 60, (0.8, 0.9, 1.0), 0.5)
    sun((math.radians(70), 0, math.radians(-40)), energy=1.0, color=(0.8, 0.7, 1.0))
    point((18, 80, 22), 3000, (0.5, 0.45, 0.8), 6.0)
    camera((-6, -6, 2.4), (8, 60, 4), lens=30)
    render(5, [o for o in fg if o.type == "MESH"] + [rock])


def shot6():
    """Architect-0: the homeworld waiting at the end."""
    C.reset()
    world_space(stars=1.2, nebula=(0.1, 0.03, 0.16))
    bpy.ops.mesh.primitive_uv_sphere_add(radius=14, segments=96, ring_count=48, location=(10, 40, -2))
    pl = C.active()
    C.shade_smooth(pl)
    pl.data.materials.append(planet_mat("Architect", (0.08, 0.03, 0.18), (0.45, 0.22, 0.85), 4.0, (0.6, 0.3, 1.0), 0.35))
    atmosphere(pl, (0.75, 0.5, 1.0), 1.4)
    bpy.ops.mesh.primitive_torus_add(major_radius=22, minor_radius=0.16, major_segments=128, minor_segments=8, location=(10, 40, -2),
                                     rotation=(math.radians(75), 0, math.radians(20)))
    ring = C.active()
    ring.data.materials.append(emissive("Ring", (0.7, 0.45, 1.0), 2.5))
    sun((math.radians(-10), math.radians(70), 0), energy=3.0, color=(1.0, 0.9, 0.8))
    camera((-14, -20, 2), (4, 40, 0), lens=40)
    render(6)


if __name__ == "__main__":
    shots = [int(a) for a in sys.argv[1:]] or [1, 2, 3, 4, 5, 6]
    for s in shots:
        globals()[f"shot{s}"]()
