"""Textbook-illustration kit for the v4.5 science pictures (spec 2026-12-05-exolens-v4.5-design.md §3).

Used by gen_v45_illustrations.py. Every picture is a small Blender scene built from primitives and
rendered headless with Cycles (low samples, OpenImageDenoise) at 1024 x 640:
  * a bright, friendly palette (PAL, written as sRGB), soft key + fill light and a flat ambient;
  * clean outlines drawn in screen space: a second, one-sample render gives every object a flat id
    colour at 2x size, numpy marks the pixels next to a different id (a thicker line against the
    backdrop than between parts) and the box-filtered mask is laid over the picture;
  * arrows are curved tubes with cone heads, cutaway blocks (slab) show what is under the ground;
  * the label points: anchor(key, location) is projected with world_to_camera_view into
    <id>.json = {"size": [1024, 640], "anchors": {key: [x, y]}}, 0..1 from the top-left.
No text is ever baked into a picture: the game draws the labels in the words of the chosen level.
Fixed seeds: the same pictures on every run.
"""
import json
import math
import pathlib
import random
import tempfile
import warnings

import bmesh
import bpy
import numpy as np
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Matrix, Vector

warnings.filterwarnings("ignore", category=DeprecationWarning)

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "assets" / "illustrations"
W, H = 1024, 640
SS = 2                      # the id pass renders at SS x the size (anti-aliased lines after the box filter)
LINE = "#2C2440"            # outline colour: a soft plum-navy rather than black
LINE_IN, LINE_OUT = 2.4, 3.4   # outline widths in output pixels: between parts, against the backdrop
EDGE, APART = 0.04, 0.08    # label points stay this far inside the frame and this far from each other
QUALITY = 88                # JPEG quality

# The palette (sRGB). Semantic arrow colours: water blue, heat red/orange, light yellow, air cyan,
# carbon dioxide grey, food/energy orange, life green.
PAL = {
    "sky_top": "#8CCFFF", "sky_bottom": "#EAF7FF", "paper": "#FFF8EC",
    "space_top": "#1A2150", "space_bottom": "#33479A",
    "grass": "#7DCB5A", "grass_dark": "#4FA64A", "leaf": "#5CC25A", "leaf_dark": "#2F9A4C",
    "soil": "#B8824F", "soil_dark": "#8C5C35", "sand": "#F3D58E", "sand_dark": "#E0B568",
    "rock": "#B3A595", "rock_dark": "#7D7168", "stone": "#9AA3AE",
    "water": "#3FA9F5", "water_deep": "#1F6CCF", "water_light": "#8ED8FA",
    "snow": "#FFFFFF", "ice": "#C4F0FF",
    "sun": "#FFD23F", "sun_core": "#FFF4B8", "fire": "#FF7A1A", "flame": "#FFB21F",
    "lava": "#FF5A1F", "magma": "#FF3D24",
    "cloud": "#FFFFFF", "cloud_rain": "#A4B2C4",
    "wood": "#A86E3C", "wood_dark": "#7A4A26", "white": "#FFFFFF", "dark": "#2C2440",
    "blue": "#2F80ED", "red": "#EB5757", "orange": "#F2994A", "green": "#27AE60",
    "purple": "#9B51E0", "yellow": "#F7C948", "cyan": "#38C8E8", "grey": "#8C95A3", "pink": "#FF8FB1",
}


def col(c):
    """A palette name, '#rrggbb' or an sRGB tuple -> the sRGB tuple."""
    if isinstance(c, str):
        c = PAL.get(c, c).lstrip("#")
        return tuple(int(c[i:i + 2], 16) / 255.0 for i in (0, 2, 4))
    return tuple(c[:3])


def lin(c):
    """sRGB (any form col() takes) -> linear RGB, what Blender's colour sockets want."""
    return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in col(c))


def mix_col(a, b, t):
    a, b = col(a), col(b)
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


class _State:
    anchors = {}
    seed = 0
    rnd = random.Random(0)


ST = _State()


# ---------------------------------------------------------------- scene, camera, light, backdrop

def new_scene(seed, samples=24, threads=4):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ST.anchors = {}
    ST.seed = seed
    ST.rnd = random.Random(seed)
    _mats.clear()
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    c = sc.cycles
    c.device = "CPU"
    c.samples = samples
    c.seed = seed
    c.use_adaptive_sampling = True
    c.adaptive_threshold = 0.02
    c.use_denoising = True
    c.denoiser = "OPENIMAGEDENOISE"
    c.denoising_input_passes = "RGB_ALBEDO_NORMAL"
    c.max_bounces = 6
    c.diffuse_bounces = 2
    c.glossy_bounces = 2
    c.transmission_bounces = 4
    c.transparent_max_bounces = 16
    c.caustics_reflective = False
    c.caustics_refractive = False
    c.blur_glossy = 1.0
    sc.render.threads_mode = "FIXED"
    sc.render.threads = threads
    sc.render.resolution_x = W
    sc.render.resolution_y = H
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.view_settings.exposure = 0.0
    return sc


def camera(loc, target, lens=50.0, ortho=None):
    """A camera at loc looking at target; ortho = the width it sees (orthographic)."""
    sc = bpy.context.scene
    cd = bpy.data.cameras.new("Cam")
    if ortho:
        cd.type = "ORTHO"
        cd.ortho_scale = ortho
    else:
        cd.lens = lens
    cd.sensor_fit = "HORIZONTAL"
    cd.clip_start = 0.05
    cd.clip_end = 1000.0
    co = bpy.data.objects.new("Cam", cd)
    sc.collection.objects.link(co)
    co.location = Vector(loc)
    co.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    sc.camera = co
    bpy.context.view_layer.update()
    return co


def _dir(elev, azim):
    """Unit vector toward a light: elev above the ground, azim from the camera side (-Y), + to the right."""
    e, a = math.radians(elev), math.radians(azim)
    return Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))


def sun_lamp(elev, azim, strength, soft=6.0, shadow=True, color="#FFFFFF", name="Sun"):
    ld = bpy.data.lights.new(name, "SUN")
    ld.energy = strength
    ld.angle = math.radians(soft)
    ld.color = lin(color)
    if hasattr(ld, "use_shadow"):
        ld.use_shadow = shadow
    lo = bpy.data.objects.new(name, ld)
    bpy.context.scene.collection.objects.link(lo)
    lo.rotation_euler = Vector((0, 0, 1)).rotation_difference(_dir(elev, azim)).to_euler()
    return lo


def point_lamp(loc, power, radius=0.2, color="#FFFFFF", shadow=True, constant=False, name="Point"):
    """A point light. constant: no fall-off with distance (a star lighting near and far planets alike;
    `power` is then the strength of the light's emission)."""
    ld = bpy.data.lights.new(name, "POINT")
    ld.energy = power
    ld.shadow_soft_size = radius
    ld.color = lin(color)
    if hasattr(ld, "use_shadow"):
        ld.use_shadow = shadow
    if constant:
        ld.use_nodes = True
        nt = ld.node_tree
        em = next(n for n in nt.nodes if n.type == "EMISSION")
        lf = nt.nodes.new("ShaderNodeLightFalloff")
        lf.inputs["Strength"].default_value = power
        nt.links.new(lf.outputs["Constant"], em.inputs["Strength"])
        ld.energy = 1.0
    lo = bpy.data.objects.new(name, ld)
    bpy.context.scene.collection.objects.link(lo)
    lo.location = Vector(loc)
    return lo


def lights(elev=50, azim=-35, key=2.3, fill=0.5, soft=8.0, key_color="#FFF6E8", fill_color="#DDEBFF"):
    """The textbook light: a soft warm key from the upper left front and a cool shadowless fill."""
    k = sun_lamp(elev, azim, key, soft=soft, color=key_color, name="Key")
    f = sun_lamp(28, azim + 150, fill, soft=20, shadow=False, color=fill_color, name="Fill")
    return k, f


def backdrop(top="sky_top", bottom="sky_bottom", ambient="#F4F8FF", strength=0.6, stars=0.0,
             glow=None, mid=None):
    """What the camera sees behind everything (a vertical screen-space gradient, optional stars and a
    soft round glow) and, for every other ray, a flat ambient light.
    glow = ((x, y) in 0..1 from the bottom-left, radius, colour, amount); mid = (position, colour)."""
    sc = bpy.context.scene
    w = bpy.data.worlds.new("Backdrop")
    sc.world = w
    w.use_nodes = True
    nt = w.node_tree
    nt.nodes.clear()
    L = nt.links.new
    out = nt.nodes.new("ShaderNodeOutputWorld")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    L(tc.outputs["Window"], sep.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].color = (*lin(bottom), 1)
    ramp.color_ramp.elements[1].color = (*lin(top), 1)
    if mid:
        e = ramp.color_ramp.elements.new(mid[0])
        e.color = (*lin(mid[1]), 1)
    L(sep.outputs["Y"], ramp.inputs["Fac"])
    color = ramp.outputs["Color"]
    if glow:
        (gx, gy), gr, gc, ga = glow
        # distance from the glow centre in screen units (x stretched to the aspect)
        comb = nt.nodes.new("ShaderNodeCombineXYZ")
        mx = nt.nodes.new("ShaderNodeMath")
        mx.operation = "MULTIPLY"
        mx.inputs[1].default_value = W / H
        L(sep.outputs["X"], mx.inputs[0])
        L(mx.outputs[0], comb.inputs["X"])
        L(sep.outputs["Y"], comb.inputs["Y"])
        dist = nt.nodes.new("ShaderNodeVectorMath")
        dist.operation = "DISTANCE"
        L(comb.outputs[0], dist.inputs[0])
        dist.inputs[1].default_value = (gx * W / H, gy, 0)
        mr = nt.nodes.new("ShaderNodeMapRange")
        mr.inputs["From Min"].default_value = 0.0
        mr.inputs["From Max"].default_value = gr
        mr.inputs["To Min"].default_value = ga
        mr.inputs["To Max"].default_value = 0.0
        mr.interpolation_type = "SMOOTHSTEP"
        L(dist.outputs["Value"], mr.inputs["Value"])
        mg = nt.nodes.new("ShaderNodeMix")
        mg.data_type = "RGBA"
        L(mr.outputs["Result"], mg.inputs["Factor"])
        L(color, mg.inputs["A"])
        mg.inputs["B"].default_value = (*lin(gc), 1)
        color = mg.outputs["Result"]
    if stars > 0.0:
        comb = nt.nodes.new("ShaderNodeCombineXYZ")
        mx = nt.nodes.new("ShaderNodeMath")
        mx.operation = "MULTIPLY"
        mx.inputs[1].default_value = W / H
        L(sep.outputs["X"], mx.inputs[0])
        L(mx.outputs[0], comb.inputs["X"])
        L(sep.outputs["Y"], comb.inputs["Y"])
        vor = nt.nodes.new("ShaderNodeTexVoronoi")
        vor.inputs["Scale"].default_value = 38.0
        L(comb.outputs[0], vor.inputs["Vector"])
        sepc = nt.nodes.new("ShaderNodeSeparateColor")
        L(vor.outputs["Color"], sepc.inputs[0])
        keep = nt.nodes.new("ShaderNodeMath")
        keep.operation = "GREATER_THAN"
        keep.inputs[1].default_value = 1.0 - stars
        L(sepc.outputs["Red"], keep.inputs[0])
        dot = nt.nodes.new("ShaderNodeMath")
        dot.operation = "LESS_THAN"
        L(vor.outputs["Distance"], dot.inputs[0])
        dot.inputs[1].default_value = 0.075
        both = nt.nodes.new("ShaderNodeMath")
        both.operation = "MULTIPLY"
        L(keep.outputs[0], both.inputs[0])
        L(dot.outputs[0], both.inputs[1])
        ms = nt.nodes.new("ShaderNodeMix")
        ms.data_type = "RGBA"
        L(both.outputs[0], ms.inputs["Factor"])
        L(color, ms.inputs["A"])
        ms.inputs["B"].default_value = (*lin("#FFF8DC"), 1)
        color = ms.outputs["Result"]
    cam_bg = nt.nodes.new("ShaderNodeBackground")
    L(color, cam_bg.inputs["Color"])
    amb = nt.nodes.new("ShaderNodeBackground")
    amb.inputs["Color"].default_value = (*lin(ambient), 1)
    amb.inputs["Strength"].default_value = strength
    lp = nt.nodes.new("ShaderNodeLightPath")
    mix = nt.nodes.new("ShaderNodeMixShader")
    L(lp.outputs["Is Camera Ray"], mix.inputs["Fac"])
    L(amb.outputs[0], mix.inputs[1])
    L(cam_bg.outputs[0], mix.inputs[2])
    L(mix.outputs[0], out.inputs["Surface"])
    return w


# ---------------------------------------------------------------- materials

_mats = {}


def mat(color, rough=0.6, spec=0.3, emit=0.0, alpha=1.0, metal=0.0, coat=0.0):
    """A soft illustration material (Principled). emit > 0 adds the same colour as light."""
    key = (col(color), rough, spec, emit, alpha, metal, coat)
    if key in _mats:
        return _mats[key]
    m = bpy.data.materials.new("M%d" % len(_mats))
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*lin(color), 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    b.inputs["Specular IOR Level"].default_value = spec
    if coat:
        b.inputs["Coat Weight"].default_value = coat
    if emit:
        b.inputs["Emission Color"].default_value = (*lin(color), 1)
        b.inputs["Emission Strength"].default_value = emit
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
    _mats[key] = m
    return m


def glow(color, strength=1.0):
    """Unlit colour: an emission shader (the sun's disc, flames, glowing spots, light beams)."""
    key = ("glow", col(color), strength)
    if key in _mats:
        return _mats[key]
    m = bpy.data.materials.new("G%d" % len(_mats))
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    e = nt.nodes.new("ShaderNodeEmission")
    e.inputs["Color"].default_value = (*lin(color), 1)
    e.inputs["Strength"].default_value = strength
    o = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(e.outputs[0], o.inputs["Surface"])
    _mats[key] = m
    return m


def halo_mat(color, opacity=0.6, power=2.0, strength=1.0):
    """A round soft glow for a camera-facing disc: transparent at the rim, `color` at the centre."""
    key = ("halo", col(color), opacity, power, strength)
    if key in _mats:
        return _mats[key]
    m = bpy.data.materials.new("H%d" % len(_mats))
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    L = nt.links.new
    tc = nt.nodes.new("ShaderNodeTexCoord")
    d = nt.nodes.new("ShaderNodeVectorMath")
    d.operation = "LENGTH"
    L(tc.outputs["Object"], d.inputs[0])
    f = nt.nodes.new("ShaderNodeMapRange")
    f.inputs["From Min"].default_value = 0.0
    f.inputs["From Max"].default_value = 1.0
    f.inputs["To Min"].default_value = 1.0
    f.inputs["To Max"].default_value = 0.0
    L(d.outputs["Value"], f.inputs["Value"])
    pw = nt.nodes.new("ShaderNodeMath")
    pw.operation = "POWER"
    pw.inputs[1].default_value = power
    pw.use_clamp = True
    L(f.outputs["Result"], pw.inputs[0])
    op = nt.nodes.new("ShaderNodeMath")
    op.operation = "MULTIPLY"
    op.inputs[1].default_value = opacity
    L(pw.outputs[0], op.inputs[0])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    e = nt.nodes.new("ShaderNodeEmission")
    e.inputs["Color"].default_value = (*lin(color), 1)
    e.inputs["Strength"].default_value = strength
    mx = nt.nodes.new("ShaderNodeMixShader")
    L(op.outputs[0], mx.inputs["Fac"])
    L(tr.outputs[0], mx.inputs[1])
    L(e.outputs[0], mx.inputs[2])
    o = nt.nodes.new("ShaderNodeOutputMaterial")
    L(mx.outputs[0], o.inputs["Surface"])
    _mats[key] = m
    return m


def stripes_mat(colors, axis="Z", scale=1.0, rough=0.6, warp=0.0):
    """Bands along an object axis (a gas giant, a sandstone): `colors` repeat through the object's
    local coordinate (-1..1 covers one cycle at scale 1). warp > 0 wobbles the bands."""
    key = ("stripes", tuple(col(c) for c in colors), axis, scale, rough, warp)
    if key in _mats:
        return _mats[key]
    m = bpy.data.materials.new("S%d" % len(_mats))
    m.use_nodes = True
    nt = m.node_tree
    L = nt.links.new
    b = nt.nodes["Principled BSDF"]
    b.inputs["Roughness"].default_value = rough
    b.inputs["Specular IOR Level"].default_value = 0.25
    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    L(tc.outputs["Object"], sep.inputs[0])
    val = sep.outputs[axis]
    if warp:
        noi = nt.nodes.new("ShaderNodeTexNoise")
        noi.inputs["Scale"].default_value = 2.0
        L(tc.outputs["Object"], noi.inputs["Vector"])
        sub = nt.nodes.new("ShaderNodeMath")
        sub.operation = "MULTIPLY_ADD"
        sub.inputs[1].default_value = warp
        L(noi.outputs["Fac"], sub.inputs[0])
        L(val, sub.inputs[2])
        val = sub.outputs[0]
    sc_ = nt.nodes.new("ShaderNodeMath")
    sc_.operation = "MULTIPLY"
    sc_.inputs[1].default_value = scale * 0.5
    L(val, sc_.inputs[0])
    fr = nt.nodes.new("ShaderNodeMath")
    fr.operation = "FRACT"
    L(sc_.outputs[0], fr.inputs[0])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    n = len(colors)
    els[0].position = 0.0
    els[0].color = (*lin(colors[0]), 1)
    els[1].position = 1.0 / n
    els[1].color = (*lin(colors[1 % n]), 1)
    for i in range(2, n):
        e = els.new(i / n)
        e.color = (*lin(colors[i]), 1)
    L(fr.outputs[0], ramp.inputs["Fac"])
    L(ramp.outputs["Color"], b.inputs["Base Color"])
    _mats[key] = m
    return m


def phase_mat(light_dir, lit="#FFF6D6", dark="#3A4470", soft=0.08):
    """A moon lit from light_dir (object space) by the material itself, so moons side by side can
    show different phases under one light."""
    key = ("phase", tuple(round(x, 4) for x in light_dir), col(lit), col(dark), soft)
    if key in _mats:
        return _mats[key]
    m = bpy.data.materials.new("P%d" % len(_mats))
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    L = nt.links.new
    tc = nt.nodes.new("ShaderNodeTexCoord")
    nrm = nt.nodes.new("ShaderNodeVectorMath")
    nrm.operation = "NORMALIZE"
    L(tc.outputs["Object"], nrm.inputs[0])
    dt = nt.nodes.new("ShaderNodeVectorMath")
    dt.operation = "DOT_PRODUCT"
    L(nrm.outputs[0], dt.inputs[0])
    dt.inputs[1].default_value = Vector(light_dir).normalized()
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.inputs["From Min"].default_value = -soft
    mr.inputs["From Max"].default_value = soft
    mr.interpolation_type = "SMOOTHSTEP"
    L(dt.outputs["Value"], mr.inputs["Value"])
    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "RGBA"
    L(mr.outputs["Result"], mx.inputs["Factor"])
    mx.inputs["A"].default_value = (*lin(dark), 1)
    mx.inputs["B"].default_value = (*lin(lit), 1)
    # a little shape: darker towards the rim (the camera-facing normal), like a soft sphere
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.35
    rim = nt.nodes.new("ShaderNodeMix")
    rim.data_type = "RGBA"
    rim.blend_type = "MULTIPLY"
    L(lw.outputs["Facing"], rim.inputs["Factor"])
    L(mx.outputs["Result"], rim.inputs["A"])
    rim.inputs["B"].default_value = (0.55, 0.55, 0.6, 1)
    e = nt.nodes.new("ShaderNodeEmission")
    L(rim.outputs["Result"], e.inputs["Color"])
    o = nt.nodes.new("ShaderNodeOutputMaterial")
    L(e.outputs[0], o.inputs["Surface"])
    _mats[key] = m
    return m


def ramp_mat(stops, axis="Z", rough=0.8, spec=0.2, constant=False, emit=0.0):
    """Colour by an object-space coordinate: stops = [(coordinate, colour), ...] in object units
    (terrain that turns from sand to grass to rock to snow, water that darkens with depth)."""
    key = ("ramp", tuple((p, col(c)) for p, c in stops), axis, rough, spec, constant, emit)
    if key in _mats:
        return _mats[key]
    m = bpy.data.materials.new("R%d" % len(_mats))
    m.use_nodes = True
    nt = m.node_tree
    L = nt.links.new
    b = nt.nodes["Principled BSDF"]
    b.inputs["Roughness"].default_value = rough
    b.inputs["Specular IOR Level"].default_value = spec
    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    L(tc.outputs["Object"], sep.inputs[0])
    lo, hi = stops[0][0], stops[-1][0]
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.inputs["From Min"].default_value = lo
    mr.inputs["From Max"].default_value = hi
    L(sep.outputs[axis], mr.inputs["Value"])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    if constant:
        ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (*lin(stops[0][1]), 1)
    els[1].position = 1.0
    els[1].color = (*lin(stops[-1][1]), 1)
    for p, c in stops[1:-1]:
        e = els.new((p - lo) / (hi - lo))
        e.color = (*lin(c), 1)
    L(mr.outputs["Result"], ramp.inputs["Fac"])
    L(ramp.outputs["Color"], b.inputs["Base Color"])
    if emit:
        L(ramp.outputs["Color"], b.inputs["Emission Color"])
        b.inputs["Emission Strength"].default_value = emit
    _mats[key] = m
    return m


def patch_mat(base, patch, scale=2.0, cut=0.5, rough=0.6, spec=0.3, detail=3.0, seed=0.0):
    """Two colours in noise patches (continents on a planet, moss on a rock, camouflage)."""
    key = ("patch", col(base), col(patch), scale, cut, rough, spec, detail, seed)
    if key in _mats:
        return _mats[key]
    m = bpy.data.materials.new("N%d" % len(_mats))
    m.use_nodes = True
    nt = m.node_tree
    L = nt.links.new
    b = nt.nodes["Principled BSDF"]
    b.inputs["Roughness"].default_value = rough
    b.inputs["Specular IOR Level"].default_value = spec
    tc = nt.nodes.new("ShaderNodeTexCoord")
    noi = nt.nodes.new("ShaderNodeTexNoise")
    noi.noise_dimensions = "4D"
    noi.inputs["W"].default_value = seed
    noi.inputs["Scale"].default_value = scale
    noi.inputs["Detail"].default_value = detail
    L(tc.outputs["Object"], noi.inputs["Vector"])
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    els = ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (*lin(base), 1)
    els[1].position = cut
    els[1].color = (*lin(patch), 1)
    L(noi.outputs["Fac"], ramp.inputs["Fac"])
    L(ramp.outputs["Color"], b.inputs["Base Color"])
    _mats[key] = m
    return m


def _m(m):
    """A material or anything mat() takes."""
    return m if isinstance(m, bpy.types.Material) else mat(m)


# ---------------------------------------------------------------- objects

def _active():
    return bpy.context.view_layer.objects.active


def _finish(o, m, smooth=True, name=None):
    if m is not None and hasattr(o.data, "materials"):
        o.data.materials.clear()
        o.data.materials.append(_m(m))
    if smooth and o.type == "MESH":
        o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons))
    if name:
        o.name = name
    return o


def no_line(*objs):
    """Leave these out of the outline pass (glows, beams, soft things)."""
    for o in objs:
        o["outline"] = 0
    return objs[0] if len(objs) == 1 else objs


def see_through(*objs):
    """Outlined, but the lines of what is inside are drawn too (glass)."""
    for o in objs:
        o["see_through"] = 1
    return objs[0] if len(objs) == 1 else objs


def sphere(loc, r, m, scale=(1, 1, 1), seg=40, rings=20, rot=(0, 0, 0), smooth=True, name=None):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r, segments=seg, ring_count=rings, location=loc, rotation=rot)
    o = _active()
    o.scale = scale
    return _finish(o, m, smooth, name)


def ico(loc, r, m, sub=2, scale=(1, 1, 1), rot=(0, 0, 0), smooth=False, name=None):
    bpy.ops.mesh.primitive_ico_sphere_add(radius=r, subdivisions=sub, location=loc, rotation=rot)
    o = _active()
    o.scale = scale
    return _finish(o, m, smooth, name)


def cyl(loc, r, depth, m, rot=(0, 0, 0), verts=40, r2=None, smooth=True, name=None):
    if r2 is None:
        bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc, rotation=rot)
    else:
        bpy.ops.mesh.primitive_cone_add(vertices=verts, radius1=r, radius2=r2, depth=depth, location=loc, rotation=rot)
    o = _active()
    o = _finish(o, m, smooth, name)
    if smooth:
        _sharp_caps(o)
    return o


def _sharp_caps(o):
    """Flat caps on a smooth cylinder: the cap faces flat and their rims sharp."""
    me = o.data
    for p in me.polygons:
        if abs(p.normal.z) > 0.99 or len(p.vertices) > 4:
            p.use_smooth = False
    bm = bmesh.new()
    bm.from_mesh(me)
    for e in bm.edges:
        if len(e.link_faces) == 2:
            n0, n1 = e.link_faces[0].normal, e.link_faces[1].normal
            if n0.dot(n1) < 0.5:
                e.smooth = False
    bm.to_mesh(me)
    bm.free()


def box(loc, size, m, rot=(0, 0, 0), bevel=0.0, name=None):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
    o = _active()
    o.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel:
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.bevel(bm, geom=bm.edges[:] + bm.verts[:], offset=bevel, segments=3, affect="EDGES")
        bm.to_mesh(o.data)
        bm.free()
        return _finish(o, m, True, name)
    return _finish(o, m, False, name)


def torus(loc, R, r, m, rot=(0, 0, 0), seg=64, minor=16, name=None):
    bpy.ops.mesh.primitive_torus_add(major_radius=R, minor_radius=r, major_segments=seg, minor_segments=minor,
                                     location=loc, rotation=rot)
    return _finish(_active(), m, True, name)


def disc(loc, r, m, rot=(0, 0, 0), verts=64, name=None):
    bpy.ops.mesh.primitive_circle_add(vertices=verts, radius=r, fill_type="NGON", location=loc, rotation=rot)
    return _finish(_active(), m, False, name)


def apply(o):
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    return o


def to_mesh(o):
    """A curve (tube) as a mesh, so it can be joined with other parts."""
    if o.type == "MESH":
        return o
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    bpy.ops.object.convert(target="MESH")
    o = _active()
    o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons))
    return o


def join(objs, name="Part"):
    objs = [to_mesh(o) for o in objs if o is not None]
    if len(objs) == 1:
        objs[0].name = name
        return objs[0]
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    o = _active()
    o.name = name
    return o


def group(objs, loc=(0, 0, 0), rot_z=0.0, scale=1.0, rot=None, name="Group"):
    """Parent parts built at the origin to an empty, then place the empty."""
    e = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(e)
    for o in objs:
        if o is not None:
            o.parent = e
    e.location = Vector(loc)
    e.rotation_euler = rot if rot is not None else (0, 0, rot_z)
    e.scale = (scale, scale, scale) if not isinstance(scale, (tuple, list)) else scale
    bpy.context.view_layer.update()
    return e


def light_from(point, objs, strength=3.0, soft=2.0, color="#FFF6E8"):
    """Light `objs` (and nothing else) with a sun lamp shining from `point` toward them: a star that
    lights its near and far planets alike, each from its own direction (Cycles light linking)."""
    objs = [o for o in objs if o is not None]
    bpy.context.view_layer.update()
    c = sum((o.matrix_world.translation for o in objs), Vector()) / len(objs)
    d = (Vector(point) - c).normalized()
    coll = bpy.data.collections.new("LitBy")
    bpy.context.scene.collection.children.link(coll)
    for o in objs:
        coll.objects.link(o)
        for ch in o.children_recursive:
            coll.objects.link(ch)
    ld = bpy.data.lights.new("StarLight", "SUN")
    ld.energy = strength
    ld.angle = math.radians(soft)
    ld.color = lin(color)
    lo = bpy.data.objects.new("StarLight", ld)
    bpy.context.scene.collection.objects.link(lo)
    lo.rotation_euler = Vector((0, 0, 1)).rotation_difference(d).to_euler()
    lo.light_linking.receiver_collection = coll
    # only these objects cast this light's shadows: a far planet on the same line does not eclipse it
    lo.light_linking.blocker_collection = coll
    return lo


def world_point(group_empty, local):
    """A point given in a group's local frame, in world space (for anchors on a placed model)."""
    bpy.context.view_layer.update()
    return group_empty.matrix_world @ Vector(local)


def mesh_from(verts, faces, m, name="Mesh", smooth=True):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    me.update()
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    return _finish(o, m, smooth)


def slab(x0, x1, y0, y1, top, bot, m, nx=64, ny=8, name="Slab", smooth_top=True):
    """A closed block between two height functions (or constants) over a rectangle: the cutaway
    piece of ground, a rock layer, a body of water. Its walls are flat and their rims sharp."""
    tf = top if callable(top) else (lambda x, y, c=top: c)
    bf = bot if callable(bot) else (lambda x, y, c=bot: c)
    bm = bmesh.new()
    T, B = {}, {}
    for i in range(nx + 1):
        x = x0 + (x1 - x0) * i / nx
        for j in range(ny + 1):
            y = y0 + (y1 - y0) * j / ny
            zb = bf(x, y)
            zt = max(tf(x, y), zb + 1e-3)
            T[i, j] = bm.verts.new((x, y, zt))
            B[i, j] = bm.verts.new((x, y, zb))
    top_faces, side = [], []
    for i in range(nx):
        for j in range(ny):
            top_faces.append(bm.faces.new((T[i, j], T[i + 1, j], T[i + 1, j + 1], T[i, j + 1])))
            side.append(bm.faces.new((B[i, j], B[i, j + 1], B[i + 1, j + 1], B[i + 1, j])))
    for i in range(nx):
        side.append(bm.faces.new((B[i, 0], B[i + 1, 0], T[i + 1, 0], T[i, 0])))
        side.append(bm.faces.new((B[i, ny], T[i, ny], T[i + 1, ny], B[i + 1, ny])))
    for j in range(ny):
        side.append(bm.faces.new((B[0, j], T[0, j], T[0, j + 1], B[0, j + 1])))
        side.append(bm.faces.new((B[nx, j], B[nx, j + 1], T[nx, j + 1], T[nx, j])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    for f in top_faces:
        f.smooth = smooth_top
    for f in side:
        f.smooth = False
    for e in bm.edges:
        lf = e.link_faces
        if len(lf) == 2 and (lf[0] in side) != (lf[1] in side):
            e.smooth = False
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    o.data.materials.append(_m(m))
    return o


def ribbon(pts, width, m, surface=None, lift=0.03, thick=0.04, per=10, name="Ribbon"):
    """A flat band along a path lying on a surface (a river on the land): pts are (x, y[, z]);
    surface(x, y) gives the ground height."""
    P = catmull([Vector((p[0], p[1], p[2] if len(p) > 2 else 0.0)) for p in pts], per)
    verts, faces = [], []
    for i, p in enumerate(P):
        a = P[max(0, i - 1)]
        b = P[min(len(P) - 1, i + 1)]
        t = Vector((b.x - a.x, b.y - a.y, 0)).normalized()
        n = Vector((-t.y, t.x, 0))
        w = width * (0.55 + 0.45 * i / (len(P) - 1))   # widens downstream
        for s in (-1, 1):
            q = p + n * (w * 0.5 * s)
            z = surface(q.x, q.y) + lift if surface else q.z
            verts.append(Vector((q.x, q.y, z)))
    for i in range(len(P) - 1):
        faces.append((2 * i, 2 * i + 2, 2 * i + 3, 2 * i + 1))   # counter-clockwise from above: normal up
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    me.update()
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    _finish(o, m, True)
    sol = o.modifiers.new("thick", "SOLIDIFY")
    sol.thickness = thick
    sol.offset = -1.0
    return o


def blob(loc, r, m, seed=0, amount=0.25, scale=(1, 1, 1), sub=3, smooth=False, freq=1.6, name="Blob"):
    """A lumpy rock-like shape: an ico sphere pushed by noise."""
    from mathutils import noise
    o = ico(loc, r, m, sub=sub, scale=scale, smooth=smooth, name=name)
    off = Vector((seed * 3.1, seed * 1.7, seed * 2.3))
    for v in o.data.vertices:
        n = noise.noise(v.co * freq / r + off)
        v.co *= 1.0 + amount * n
    o.data.update()
    return o


# ---------------------------------------------------------------- paths, tubes, arrows

def catmull(pts, per=12):
    """A smooth path through the points (Catmull-Rom), per samples between two points."""
    P = [Vector(p) for p in pts]
    if len(P) < 3:
        out = []
        for i in range(per * (len(P) - 1) + 1):
            t = i / per
            k = min(int(t), len(P) - 2)
            out.append(P[k].lerp(P[k + 1], t - k))
        return out
    ext = [P[0] * 2 - P[1]] + P + [P[-1] * 2 - P[-2]]
    out = []
    for k in range(1, len(ext) - 2):
        p0, p1, p2, p3 = ext[k - 1], ext[k], ext[k + 1], ext[k + 2]
        for s in range(per):
            t = s / per
            t2, t3 = t * t, t * t * t
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
                              + (-p0 + 3 * p1 - 3 * p2 + p3) * t3))
    out.append(P[-1])
    return out


def arc_pts(center, radius, a0, a1, n=48, plane="XZ", ry=None):
    """Points on a circular (or elliptic, ry) arc in a plane through center; angles in degrees."""
    c = Vector(center)
    ry = radius if ry is None else ry
    pts = []
    for i in range(n + 1):
        a = math.radians(a0 + (a1 - a0) * i / n)
        u, v = math.cos(a) * radius, math.sin(a) * ry
        if plane == "XZ":
            pts.append(c + Vector((u, 0, v)))
        elif plane == "XY":
            pts.append(c + Vector((u, v, 0)))
        else:
            pts.append(c + Vector((0, u, v)))
    return pts


def wavy(p0, p1, amp, waves, n=80, side=(0, 0, 1)):
    """Points from p0 to p1 wobbling sideways (heat, radiation, a smell): `waves` full periods."""
    a, b = Vector(p0), Vector(p1)
    d = (b - a)
    s = Vector(side)
    s = (s - d.normalized() * s.dot(d.normalized())).normalized()
    pts = []
    for i in range(n + 1):
        t = i / n
        env = math.sin(math.pi * min(1.0, t * 1.2)) if t < 0.85 else math.sin(math.pi * 0.85 * 1.2) * (1 - t) / 0.15
        pts.append(a + d * t + s * amp * math.sin(t * waves * 2 * math.pi) * max(env, 0.0))
    return pts


def zigzag(p0, p1, n, amp, seed=0, side=(1, 0, 0)):
    """A lightning-bolt path from p0 to p1."""
    r = random.Random(seed)
    a, b = Vector(p0), Vector(p1)
    d = b - a
    s = Vector(side)
    s = (s - d.normalized() * s.dot(d.normalized())).normalized()
    pts = [a]
    for i in range(1, n):
        sign = 1 if i % 2 else -1
        pts.append(a + d * (i / n) + s * amp * sign * (0.6 + 0.4 * r.random()))
    pts.append(b)
    return pts


def _length(P):
    return sum((P[i + 1] - P[i]).length for i in range(len(P) - 1))


def _cut(P, length):
    """The polyline P up to arc length `length`."""
    out = [P[0]]
    acc = 0.0
    for i in range(len(P) - 1):
        seg = (P[i + 1] - P[i]).length
        if acc + seg >= length:
            t = (length - acc) / seg if seg else 0
            out.append(P[i].lerp(P[i + 1], t))
            return out
        acc += seg
        out.append(P[i + 1])
    return out


def tube(pts, r, m, smooth=True, caps=True, per=10, name="Tube", taper=None):
    """A round tube through the points (a curve with a bevel). smooth: a Catmull-Rom path."""
    P = catmull(pts, per) if smooth and len(pts) > 2 else [Vector(p) for p in pts]
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = r
    cu.bevel_resolution = 4
    cu.use_fill_caps = caps
    cu.twist_mode = "MINIMUM"
    sp = cu.splines.new("POLY")
    sp.points.add(len(P) - 1)
    for p, q in zip(sp.points, P):
        p.co = (q.x, q.y, q.z, 1.0)
    sp.use_smooth = True
    if taper:
        for i, p in enumerate(sp.points):
            t = i / max(1, len(P) - 1)
            p.radius = taper(t)
    o = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(o)
    o.data.materials.append(_m(m))
    return o


def _cone_between(base, tip, r, m, name="Head"):
    d = Vector(tip) - Vector(base)
    c = (Vector(base) + Vector(tip)) * 0.5
    bpy.ops.mesh.primitive_cone_add(vertices=32, radius1=r, radius2=0.0, depth=d.length, location=c)
    o = _active()
    o.rotation_euler = Vector((0, 0, 1)).rotation_difference(d.normalized()).to_euler()
    return _finish(o, m, True, name)


def arrow(pts, r, m, head=None, head_r=None, smooth=True, both=False, per=10, name="Arrow"):
    """A process arrow: a curved tube through pts with a cone head at the end (both: at the start
    too). Returns the joined object (one outline)."""
    P = catmull(pts, per) if smooth and len(pts) > 2 else [Vector(p) for p in pts]
    if not smooth and len(P) == 2:
        P = [P[0].lerp(P[1], i / 20) for i in range(21)]
    hl = head if head else r * 4.2
    hr = head_r if head_r else r * 2.4
    total = _length(P)
    shaft = _cut(P, total - hl * 0.9)
    parts = []
    if both:
        rev = list(reversed(shaft))
        shaft = list(reversed(_cut(rev, _length(rev) - hl * 0.9)))
        b0 = _cut(P, hl)[-1]
        parts.append(_cone_between(b0, P[0], hr, m))
    t = tube(shaft, r, m, smooth=False, name=name)
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = t
    t.select_set(True)
    bpy.ops.object.convert(target="MESH")
    t = _active()
    _finish(t, None, True)
    base = _cut(P, total - hl)[-1]
    parts.append(_cone_between(base, P[-1], hr, m))
    return join([t] + parts, name)


# ---------------------------------------------------------------- things that recur

def halo(loc, r, color, opacity=0.6, power=2.0, strength=1.0):
    """A soft glow disc facing the camera."""
    o = disc(loc, 1.0, halo_mat(color, opacity, power, strength), verts=64, name="Halo")
    cam = bpy.context.scene.camera
    if cam.data.type == "ORTHO":
        o.rotation_euler = cam.rotation_euler
    else:
        o.rotation_euler = (cam.location - Vector(loc)).to_track_quat("Z", "Y").to_euler()
    o.scale = (r, r, r)
    o.visible_shadow = False
    o.visible_diffuse = False
    return no_line(o)


def sun_disc(loc, r, color="sun", rays=12, ray_len=0.45, ray_color="yellow", glow_r=2.4, face_cam=True):
    """A friendly sun: a glowing ball, short rays around it and a soft halo."""
    s = sphere(loc, r, glow(color, 1.0), name="SunBall")
    s.visible_shadow = False
    parts = [s]
    if rays:
        cam = bpy.context.scene.camera
        z = (cam.location - Vector(loc)).normalized() if cam.data.type != "ORTHO" else \
            (cam.rotation_euler.to_matrix() @ Vector((0, 0, 1)))
        x = z.cross(Vector((0, 0, 1)))
        if x.length < 1e-3:
            x = Vector((1, 0, 0))
        x.normalize()
        y = z.cross(x).normalized()
        for i in range(rays):
            a = 2 * math.pi * i / rays
            d = x * math.cos(a) + y * math.sin(a)
            p0 = Vector(loc) + d * r * 1.25
            p1 = Vector(loc) + d * r * (1.25 + ray_len)
            c = capsule(p0, p1, r * 0.09, glow(ray_color, 1.0), name="SunRay")
            c.visible_shadow = False
            parts.append(c)
        rj = join(parts[1:], "SunRays")
        parts = [s, rj]
    if glow_r:
        parts.append(halo(loc, r * glow_r, color, opacity=0.55, power=2.2))
    return parts


def capsule(p0, p1, r, m, name="Capsule"):
    a, b = Vector(p0), Vector(p1)
    d = b - a
    c = cyl((a + b) * 0.5, r, max(d.length, 1e-4), m, verts=24)
    c.rotation_euler = Vector((0, 0, 1)).rotation_difference(d.normalized()).to_euler()
    for o in (c,):
        o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons))
    s0 = sphere(a, r, m, seg=24, rings=12)
    s1 = sphere(b, r, m, seg=24, rings=12)
    return join([c, s0, s1], name)


def cloud(loc, size, color="cloud", seed=0, puffs=6, flat=0.62, m=None):
    """A puffy cloud: overlapping balls joined into one shape (one outline)."""
    r = random.Random(seed)
    parts = []
    for i in range(puffs):
        t = (i / (puffs - 1)) * 2 - 1 if puffs > 1 else 0
        x = t * size * 0.95
        z = (1 - t * t) * size * 0.32 + r.uniform(-0.05, 0.08) * size
        rr = size * (0.42 + 0.22 * (1 - t * t) + r.uniform(-0.05, 0.06))
        parts.append(sphere((loc[0] + x, loc[1] + r.uniform(-0.15, 0.15) * size, loc[2] + z), rr,
                            m or mat(color, rough=0.9, spec=0.1), scale=(1.0, 0.8, flat + 0.25)))
    parts.append(sphere((loc[0], loc[1], loc[2] - size * 0.08), size * 1.05, m or mat(color, rough=0.9, spec=0.1),
                        scale=(1.25, 0.65, 0.32)))
    return join(parts, "Cloud")


def drops(points, r, color="water", name="Drops"):
    """Raindrops (teardrops pointing up) at the given points, joined into one object."""
    parts = []
    m = mat(color, rough=0.25, spec=0.5)
    for p in points:
        p = Vector(p)
        s = sphere(p, r, m, seg=20, rings=10)
        c = cyl(p + Vector((0, 0, r * 1.0)), r * 0.98, r * 2.0, m, verts=20, r2=0.0)
        parts.append(join([s, c], "Drop"))
    return join(parts, name)


def tree(loc, h=2.0, crown="leaf", trunk="wood", kind="round", seed=0, r=None):
    """A storybook tree: a tapered trunk and a crown of balls (round), stacked cones (pine) or a
    flat-topped umbrella (savanna)."""
    rr = random.Random(seed)
    x, y, z = loc
    r = r or h * 0.32
    t = cyl((x, y, z + h * 0.3), h * 0.07, h * 0.6, mat(trunk, rough=0.8), r2=h * 0.045, verts=16)
    parts = []
    cm = mat(crown, rough=0.75, spec=0.2)
    if kind == "pine":
        for i in range(3):
            parts.append(cyl((x, y, z + h * (0.45 + i * 0.2)), r * (1.0 - i * 0.25), h * 0.38, cm, r2=0.0, verts=24))
    elif kind == "umbrella":
        parts.append(sphere((x, y, z + h * 0.85), r * 1.3, cm, scale=(1, 1, 0.45)))
    else:
        cz = z + h * 0.62 + r * 0.6
        parts.append(sphere((x, y, cz), r, cm))
        for i in range(5):
            a = 2 * math.pi * i / 5 + rr.uniform(-0.3, 0.3)
            parts.append(sphere((x + math.cos(a) * r * 0.62, y + math.sin(a) * r * 0.45, cz + rr.uniform(-0.25, 0.2) * r),
                                r * rr.uniform(0.62, 0.78), cm))
    return [t, join(parts, "Crown")]


def leaf(base, direction, length, width, m, up=(0, 0, 1), droop=0.15, cup=0.25, n=14, name="Leaf"):
    """A pointed leaf blade from `base` toward `direction`, cupped and drooping a little."""
    d = Vector(direction).normalized()
    u = Vector(up)
    side = d.cross(u)
    if side.length < 1e-4:
        side = d.cross(Vector((0, 1, 0)))
    side.normalize()
    nrm = side.cross(d).normalized()
    verts, faces = [], []
    cols = 5
    for i in range(n + 1):
        t = i / n
        w = width * (math.sin(math.pi * (t ** 0.75))) ** 0.9
        for j in range(cols):
            s = (j / (cols - 1)) * 2 - 1
            p = Vector(base) + d * (length * t) + side * (w * s) \
                + nrm * (cup * w * s * s - droop * length * t * t)
            verts.append(p)
    for i in range(n):
        for j in range(cols - 1):
            a = i * cols + j
            faces.append((a, a + 1, a + cols + 1, a + cols))
    o = mesh_from(verts, faces, m, name)
    sol = o.modifiers.new("thick", "SOLIDIFY")
    sol.thickness = width * 0.12
    sol.offset = 0.0
    return o


def plant(loc, h, stem="leaf_dark", leaf_color="leaf", leaves=4, flower=None, seed=0, lean=0.0, leaf_len=None):
    """A friendly plant: a bending stem with pointed leaves on alternate sides, an optional bud."""
    rr = random.Random(seed)
    x, y, z = loc
    pts = [Vector((x + lean * h * (t ** 2), y, z + h * t)) for t in (0, 0.33, 0.66, 1.0)]
    parts = [tube(pts, h * 0.03, mat(stem, rough=0.7), name="Stem")]
    lm = mat(leaf_color, rough=0.6, spec=0.25)
    L = leaf_len or h * 0.42
    for i in range(leaves):
        t = 0.28 + 0.62 * i / max(1, leaves - 1)
        p = catmull(pts, 8)[int(t * (len(catmull(pts, 8)) - 1))]
        a = (i % 2) * math.pi + rr.uniform(-0.35, 0.35) + 0.5
        d = Vector((math.cos(a), math.sin(a) * 0.55, 0.55 - 0.25 * t))
        parts.append(leaf(p, d, L * (1.05 - 0.35 * t), L * 0.3, lm))
    if flower:
        top = pts[-1]
        parts.append(sphere(top + Vector((0, 0, h * 0.04)), h * 0.09, mat(flower, rough=0.5)))
        for i in range(6):
            a = 2 * math.pi * i / 6
            parts.append(sphere(top + Vector((math.cos(a) * h * 0.1, math.sin(a) * h * 0.1, h * 0.02)), h * 0.065,
                                mat(flower, rough=0.5), scale=(1, 1, 0.5)))
    return parts


def eye(center, r, look, m_white=None, pupil="#1E1A2E"):
    """A cartoon eye: a white ball, a dark pupil looking along `look`, a tiny highlight."""
    c = Vector(center)
    lk = Vector(look).normalized()
    w = sphere(c, r, m_white or mat("white", rough=0.3, spec=0.4), seg=24, rings=12, name="EyeWhite")
    p = sphere(c + lk * r * 0.55, r * 0.6, mat(pupil, rough=0.2, spec=0.6), seg=24, rings=12, name="Pupil")
    hl = sphere(c + lk * r * 0.95 + Vector((0.3, -0.2, 0.45)) * r * 0.5, r * 0.18, glow("white", 1.0), seg=12, rings=6)
    no_line(hl)
    return [w, join([p], "Pupil"), hl]


def critter(color, legs=4, size=1.0, body=(0.62, 0.42, 0.42), head=0.36, leg_len=0.26, ears=None,
            ear_color=None, tail=None, wings=None, wing_color=None, antennae=False, spots=None,
            belly=None, horns=None, eye_size=1.0, snout=False, fluffy=False):
    """A cute original creature built at the origin facing +X, feet at z=0.
    Returns (parts, info) — info holds local points for anchors: 'body', 'head', 'top', 'tail', 'wing'."""
    bz = leg_len + body[2] * 0.85
    cm = color if isinstance(color, bpy.types.Material) else mat(color, rough=0.65, spec=0.25)
    hx = body[0] * 0.78
    hz = bz + body[2] * 0.62
    parts_b = []
    if fluffy:
        rr = random.Random(int(size * 100) + legs)
        core = sphere((0, 0, bz), 1.0, cm, scale=body)
        parts_b.append(core)
        for i in range(46):
            th = rr.uniform(0, 2 * math.pi)
            ph = math.acos(rr.uniform(-0.6, 1.0))
            dv = Vector((math.sin(ph) * math.cos(th), math.sin(ph) * math.sin(th), math.cos(ph)))
            p = Vector((dv.x * body[0], dv.y * body[1], dv.z * body[2])) * 0.92 + Vector((0, 0, bz))
            parts_b.append(sphere(p, min(body) * 0.33, cm, seg=16, rings=8))
    else:
        parts_b.append(sphere((0, 0, bz), 1.0, cm, scale=body))
    parts_b.append(sphere((hx, 0, hz), head, cm))
    if snout:
        parts_b.append(sphere((hx + head * 0.85, 0, hz - head * 0.18), head * 0.48, cm, scale=(1.2, 0.9, 0.8)))
    # legs
    n = legs
    xs = {0: [], 2: [0.0], 4: [-body[0] * 0.5, body[0] * 0.5], 6: [-body[0] * 0.55, 0.0, body[0] * 0.55]}[n]
    for lx in xs:
        for s in (-1, 1):
            top = (lx, s * body[1] * 0.55, bz - body[2] * 0.4)
            foot = (lx + 0.03, s * body[1] * 0.6, 0.07)
            parts_b.append(capsule(top, foot, 0.075 * (1.0 if n <= 4 else 0.7), cm))
            parts_b.append(sphere((foot[0] + 0.05, foot[1], 0.06), 0.1 * (1.0 if n <= 4 else 0.7), cm,
                                  scale=(1.35, 1.0, 0.6)))
    ec = mat(ear_color, rough=0.65) if ear_color else cm
    if ears == "round":
        for s in (-1, 1):
            parts_b.append(sphere((hx - head * 0.25, s * head * 0.62, hz + head * 0.78), head * 0.38, ec, scale=(0.6, 1, 1)))
    elif ears == "point":
        for s in (-1, 1):
            parts_b.append(cyl((hx - head * 0.15, s * head * 0.52, hz + head * 0.95), head * 0.3, head * 0.75, ec,
                               r2=0.0, rot=(-s * 0.35, -0.15, 0), verts=24))
    elif ears == "long":
        for s in (-1, 1):
            parts_b.append(sphere((hx - head * 0.35, s * head * 0.5, hz + head * 1.35), head * 0.3, ec,
                                  scale=(0.7, 0.55, 2.2), rot=(-s * 0.25, -0.25, 0)))
    elif ears == "big":
        for s in (-1, 1):
            parts_b.append(sphere((hx - head * 0.25, s * head * 0.95, hz + head * 0.85), head * 0.62, ec,
                                  scale=(0.35, 1, 1.25), rot=(-s * 0.55, 0, 0)))
    if horns:
        for s in (-1, 1):
            parts_b.append(cyl((hx + head * 0.05, s * head * 0.35, hz + head * 0.95), head * 0.12, head * 0.5,
                               mat(horns, rough=0.5), r2=0.02, rot=(-s * 0.3, 0.3, 0), verts=16))
    tail_tip = Vector((-body[0], 0, bz))
    if tail:
        tp = [(-body[0] * 0.9, 0, bz), (-body[0] - 0.25, 0, bz + 0.08), (-body[0] - 0.45, 0, bz + 0.3)]
        if tail == "long":
            tp = [(-body[0] * 0.9, 0, bz), (-body[0] - 0.35, 0, bz - 0.05), (-body[0] - 0.7, 0, bz + 0.25), (-body[0] - 0.8, 0, bz + 0.55)]
        parts_b.append(tube(tp, 0.07, cm, name="Tail"))
        parts_b.append(sphere(tp[-1], 0.11, cm))
        tail_tip = Vector(tp[-1])
    if antennae:
        for s in (-1, 1):
            a = [(hx, s * head * 0.3, hz + head * 0.8), (hx + 0.1, s * head * 0.45, hz + head * 1.5), (hx + 0.25, s * head * 0.55, hz + head * 1.75)]
            parts_b.append(tube(a, 0.025, mat("dark"), name="Ant"))
            parts_b.append(sphere(a[-1], 0.06, mat(antennae if isinstance(antennae, str) else "yellow")))
    body_o = join(parts_b, "Body")
    parts = [body_o]
    if belly:
        parts.append(sphere((body[0] * 0.25, -body[1] * 0.1, bz - body[2] * 0.25), 1.0, mat(belly, rough=0.7),
                            scale=(body[0] * 0.7, body[1] * 0.85, body[2] * 0.7)))
    if spots:
        rr = random.Random(7)
        sp = []
        for i in range(7):
            th = rr.uniform(-2.6, 2.6)
            ph = rr.uniform(0.25, 1.2)
            p = Vector((body[0] * math.cos(th) * math.sin(ph) * 0.6, -abs(body[1] * math.sin(th) * math.sin(ph)) - 0.02,
                        bz + body[2] * math.cos(ph) * 0.9))
            p = Vector((p.x, -math.sqrt(max(0.0, 1 - (p.x / body[0]) ** 2 - ((p.z - bz) / body[2]) ** 2)) * body[1] * 0.98, p.z))
            sp.append(sphere(p, 0.09, mat(spots, rough=0.7), scale=(1, 0.35, 1)))
        parts.append(join(sp, "Spots"))
    wing_pt = Vector((0, 0, bz + body[2]))
    if wings:
        wm = mat(wing_color or "white", rough=0.5, spec=0.3)
        ws = []
        for s in (-1, 1):
            if wings == "bird":
                ws.append(sphere((-0.05, s * (body[1] + 0.12), bz + body[2] * 0.55), 1.0, wm,
                                 scale=(0.45, 0.42, 0.09), rot=(s * 0.9, 0.25, 0)))
            else:   # "bug": a pair of big round wings each side
                ws.append(sphere((-0.05, s * (body[1] + 0.45), bz + body[2] * 0.9), 1.0, wm,
                                 scale=(0.42, 0.55, 0.05), rot=(s * 0.55, 0.1, 0)))
                ws.append(sphere((-0.35, s * (body[1] + 0.3), bz + body[2] * 0.4), 1.0, wm,
                                 scale=(0.3, 0.38, 0.05), rot=(s * 0.45, 0.2, 0)))
        parts.extend(ws)
        wing_pt = Vector((-0.05, -(body[1] + 0.35), bz + body[2] * 1.0))
    # eyes on the head, toward the front (+X) on both sides; they look forward and at the camera (-Y)
    for s in (-1, 1):
        c = Vector((hx, 0, hz)) + Vector((0.75, 0.62 * s, 0.28)).normalized() * head * 0.78
        parts.extend(eye(c, head * 0.3 * eye_size, Vector((1.0, 0.55 * s - 0.8, 0.1))))
    info = {"body": Vector((0, -body[1], bz)), "head": Vector((hx + head * 0.3, -head * 0.8, hz)),
            "top": Vector((0, 0, bz + body[2])), "tail": tail_tip, "wing": wing_pt, "feet": Vector((0, 0, 0.05)),
            "height": hz + head}
    return parts, info


def fish(color, size=1.0, fin_color=None, gills=True, length=0.75, height=0.38, lure=None, glow_spots=None):
    """A friendly original fish built at the origin facing +X. Returns (parts, info)."""
    cm = mat(color, rough=0.45, spec=0.35)
    fm = mat(fin_color or color, rough=0.5)
    parts = [sphere((0, 0, 0), 1.0, cm, scale=(length, height * 0.62, height))]
    # tail fin: two flattened lobes
    t = []
    for s in (-1, 1):
        t.append(sphere((-length - 0.22, 0, s * 0.16), 1.0, fm, scale=(0.28, 0.05, 0.14), rot=(0, s * 0.55, 0)))
    tail = join(t, "TailFin")
    dorsal = sphere((-0.05, 0, height * 0.92), 1.0, fm, scale=(0.32, 0.04, 0.2), rot=(0, 0.3, 0))
    pect = sphere((length * 0.15, -height * 0.66, -height * 0.25), 1.0, fm, scale=(0.22, 0.05, 0.11), rot=(0.5, 0.45, 0))
    parts += [tail, dorsal, pect]
    ec = Vector((length * 0.62, -height * 0.45, height * 0.22))
    parts += eye(ec, height * 0.24, Vector((0.6, -1.0, 0.1)))
    gill_pt = Vector((length * 0.32, -height * 0.6, 0.0))
    if gills:
        g = []
        for i in range(3):
            xc = length * 0.4 - i * 0.075
            pts = []
            for k in range(17):
                th = math.radians(-50 + 100 * k / 16)
                x = xc + 0.07 * (math.cos(th) - 1.0)
                z = height * 0.55 * math.sin(th)
                y = -height * 0.62 * math.sqrt(max(0.02, 1 - (x / length) ** 2 - (z / height) ** 2)) - 0.012
                pts.append(Vector((x, y, z)))
            g.append(tube(pts, 0.02, mat("#C0392B", rough=0.5), smooth=False, name="Gill"))
        parts.append(join(g, "Gills"))
    if lure:
        stalk = [(length * 0.55, 0, height * 0.75), (length * 0.85, 0, height * 1.45), (length * 1.25, 0, height * 1.35)]
        parts.append(tube(stalk, 0.025, cm, name="Stalk"))
        bulb = sphere(stalk[-1], 0.1, glow(lure, 1.0), name="Lure")
        parts.append(bulb)
        parts.append(halo(stalk[-1], 0.55, lure, opacity=0.5))
    if glow_spots:
        sp = []
        for i in range(5):
            x = length * (0.35 - i * 0.2)
            z = -height * 0.35
            yy = -height * 0.62 * math.sqrt(max(0.05, 1 - (x / length) ** 2 - (z / height) ** 2))
            sp.append(sphere((x, yy - 0.01, z), 0.045, glow(glow_spots, 1.0), seg=12, rings=6))
        parts.append(no_line(join(sp, "GlowSpots")))
    info = {"body": Vector((0, -height * 0.62, 0)), "gills": gill_pt, "tail": Vector((-length - 0.3, 0, 0)),
            "fin": Vector((length * 0.15, -height * 0.72, -height * 0.3)), "eye": ec}
    return parts, info


def explorer(suit="#F4F6FA", accent="#FF8A3D", visor="#2D6CDF", pose="stand"):
    """The game's explorer as a cute spacesuit figure built at the origin facing -Y (the camera).
    Returns (parts, info)."""
    sm = mat(suit, rough=0.55, spec=0.3)
    am = mat(accent, rough=0.55)
    parts = []
    legs = []
    for s in (-1, 1):
        legs.append(capsule((s * 0.13, 0, 0.12), (s * 0.13, 0, 0.5), 0.1, sm))
        legs.append(sphere((s * 0.13, -0.04, 0.08), 0.12, am, scale=(1, 1.3, 0.7)))
    torso = sphere((0, 0, 0.78), 0.3, sm, scale=(1.0, 0.8, 1.05))
    belt = torus((0, 0, 0.6), 0.27, 0.045, am, rot=(0, 0, 0))
    pack = box((0, 0.27, 0.82), (0.42, 0.2, 0.46), am, bevel=0.06)
    arms = []
    for s in (-1, 1):
        hand = (s * 0.42, -0.05, 0.55) if pose == "stand" else (s * 0.45, -0.1, 1.0 if s > 0 else 0.55)
        arms.append(capsule((s * 0.3, 0, 0.92), hand, 0.085, sm))
        arms.append(sphere(hand, 0.1, am))
    helmet = sphere((0, 0, 1.28), 0.3, sm)
    vis = sphere((0, -0.12, 1.29), 0.24, mat(visor, rough=0.08, spec=0.9, coat=0.5), scale=(1.0, 0.75, 0.82))
    shine = sphere((-0.08, -0.31, 1.36), 0.045, glow("white", 1.0), scale=(1.4, 0.5, 0.8))
    no_line(shine)
    parts += [join(legs + [torso] + arms, "Suit"), belt, pack, helmet, vis, shine]
    info = {"body": Vector((0, -0.25, 0.8)), "head": Vector((0, -0.3, 1.3)), "top": Vector((0, 0, 1.6)),
            "pack": Vector((0, 0.35, 0.82)), "height": 1.58}
    return parts, info


def crystals(loc, color, n=5, h=1.0, r=0.18, seed=0, spread=0.35, tilt=0.45, emit=0.0, sides=6):
    """A cluster of pointed prisms (quartz, sulfur, the Aether crystal pillars)."""
    rr = random.Random(seed)
    m = mat(color, rough=0.25, spec=0.6, emit=emit, coat=0.3)
    parts = []
    for i in range(n):
        a = 2 * math.pi * i / n + rr.uniform(-0.3, 0.3)
        hh = h * (1.0 if i == 0 else rr.uniform(0.45, 0.8))
        rad = r * (1.0 if i == 0 else rr.uniform(0.55, 0.85))
        d = Vector((math.cos(a) * spread * (0 if i == 0 else 1), math.sin(a) * spread * (0 if i == 0 else 1), 0))
        tl = 0 if i == 0 else tilt
        bpy.ops.mesh.primitive_cylinder_add(vertices=sides, radius=rad, depth=hh, location=(0, 0, hh / 2))
        body = _active()
        bpy.ops.mesh.primitive_cone_add(vertices=sides, radius1=rad, radius2=0.0, depth=rad * 1.6,
                                        location=(0, 0, hh + rad * 0.8))
        tip = _active()
        c = join([body, tip], "Crystal")
        c.data.materials.clear()
        c.data.materials.append(m)
        # the joined origin is the prism's middle: move it to the base so the crystal stands on loc
        c.data.transform(Matrix.Translation(c.location))
        c.location = Vector(loc) + d
        c.rotation_euler = (math.sin(a) * -tl, math.cos(a) * tl, rr.uniform(0, 1))
        parts.append(c)
    return parts


def molecule(loc, atoms, name="Molecule"):
    """Balls stuck together: atoms = [(offset, radius, colour)]."""
    parts = [sphere(Vector(loc) + Vector(o), r, mat(c, rough=0.35, spec=0.5), seg=28, rings=14) for o, r, c in atoms]
    return join(parts, name)


def co2(loc, s=0.22, rot=0.0):
    o = Vector((math.cos(rot), 0, math.sin(rot))) * s * 1.45
    return molecule(loc, [((0, 0, 0), s, "#4A4A55"), (o, s * 0.85, "red"), (-o, s * 0.85, "red")], "CO2")


def o2(loc, s=0.22, rot=0.4):
    o = Vector((math.cos(rot), 0, math.sin(rot))) * s * 0.75
    return molecule(loc, [(o, s, "red"), (-o, s, "red")], "O2")


def h2o(loc, s=0.22):
    return molecule(loc, [((0, 0, 0), s, "red"), ((s * 0.9, -0.05, s * 0.6), s * 0.6, "white"),
                          ((-s * 0.9, -0.05, s * 0.6), s * 0.6, "white")], "H2O")


def mushroom(loc, h=0.5, cap="#E25A4F", stem="#FFF1DC", dots=True):
    x, y, z = loc
    st = cyl((x, y, z + h * 0.35), h * 0.14, h * 0.7, mat(stem, rough=0.7), r2=h * 0.11, verts=24)
    cp = sphere((x, y, z + h * 0.72), h * 0.42, mat(cap, rough=0.5), scale=(1, 1, 0.6))
    parts = [st, cp]
    if dots:
        d = []
        for i in range(5):
            a = 2 * math.pi * i / 5 + 0.4
            d.append(sphere((x + math.cos(a) * h * 0.25, y + math.sin(a) * h * 0.25 - h * 0.05, z + h * 0.88), h * 0.06,
                            mat("white"), scale=(1, 1, 0.5)))
        parts.append(join(d, "Dots"))
    return parts


def tile(loc, r, top="grass", side="soil", h=0.4, verts=72):
    """A round board-game ground tile: a coloured top and an earth rim."""
    x, y, z = loc
    base = cyl((x, y, z - h / 2), r, h, mat(side, rough=0.85), verts=verts)
    lid = cyl((x, y, z + 0.03), r * 1.0, 0.06, mat(top, rough=0.8), verts=verts)
    return [base, lid]


# ---------------------------------------------------------------- label points

def anchor(key, loc):
    """The point the label `key` points at (a world location)."""
    ST.anchors[key] = Vector(loc)


def anchor_points():
    """{key: (x, y)} in 0..1 from the top-left."""
    sc = bpy.context.scene
    bpy.context.view_layer.update()
    out = {}
    for k, p in ST.anchors.items():
        v = world_to_camera_view(sc, sc.camera, p)
        out[k] = (round(v.x, 4), round(1.0 - v.y, 4))
    return out


def check_anchors(pts, keys=None):
    """Problems with the label points: a missing key, a point near the edge, two points too close."""
    bad = []
    if keys is not None:
        for k in keys:
            if k not in pts:
                bad.append("missing anchor " + k)
        for k in pts:
            if k not in keys:
                bad.append("extra anchor " + k)
    for k, (x, y) in pts.items():
        if not (EDGE <= x <= 1 - EDGE and EDGE <= y <= 1 - EDGE):
            bad.append("%s at (%.3f, %.3f) is outside %.2f..%.2f" % (k, x, y, EDGE, 1 - EDGE))
    ks = list(pts)
    for i in range(len(ks)):
        for j in range(i + 1, len(ks)):
            a, b = pts[ks[i]], pts[ks[j]]
            d = math.hypot(a[0] - b[0], a[1] - b[1])
            if d < APART:
                bad.append("%s and %s are %.3f apart" % (ks[i], ks[j], d))
    return bad


# ---------------------------------------------------------------- render, outlines, save

def _scratch():
    p = pathlib.Path(tempfile.gettempdir()) / "illustration_kit"
    p.mkdir(parents=True, exist_ok=True)
    return p


def _read(path):
    im = bpy.data.images.load(str(path), check_existing=False)
    w, h = im.size
    a = np.empty(w * h * 4, np.float32)
    im.pixels.foreach_get(a)
    bpy.data.images.remove(im)
    return a.reshape(h, w, 4)   # row 0 is the bottom row


def write_jpeg(rgb, path, quality=QUALITY):
    """Save an (h, w, 3) sRGB array (row 0 = bottom) as a JPEG."""
    h, w = rgb.shape[:2]
    im = bpy.data.images.new("Out", w, h, alpha=False)
    px = np.ones((h, w, 4), np.float32)
    px[..., :3] = np.clip(rgb, 0, 1)
    im.pixels.foreach_set(px.ravel())
    im.pixels[0] = im.pixels[0]   # make sure the buffer holds data
    sc = bpy.context.scene
    vs = sc.view_settings
    keep = (vs.view_transform, vs.look, vs.exposure, vs.gamma)
    vs.view_transform, vs.look, vs.exposure, vs.gamma = "Standard", "None", 0.0, 1.0   # the values as they are
    st = sc.render.image_settings
    st.file_format = "JPEG"
    st.color_mode = "RGB"
    st.quality = quality
    pathlib.Path(path).parent.mkdir(parents=True, exist_ok=True)
    im.save_render(str(path), scene=sc)
    vs.view_transform, vs.look, vs.exposure, vs.gamma = keep
    bpy.data.images.remove(im)
    strip_jpeg_metadata(path)


def strip_jpeg_metadata(path):
    """Drop the APP1..APP15 segments Blender writes (its own tag and an ICC profile). Godot's JPEG
    loader refuses a file with the ICC profile ("Error loading image"); the pixels do not change."""
    b = pathlib.Path(path).read_bytes()
    assert b[:2] == b"\xff\xd8", path
    out = bytearray(b[:2])
    i = 2
    while True:
        m = b[i + 1]
        if m == 0xDA:                     # start of scan: the rest is image data
            out += b[i:]
            break
        n = int.from_bytes(b[i + 2:i + 4], "big")
        if not 0xE1 <= m <= 0xEF:         # keep JFIF (APP0), tables and the frame header
            out += b[i:i + 2 + n]
        i += 2 + n
    pathlib.Path(path).write_bytes(bytes(out))


def _id_render(path, hide):
    """One sample per pixel at SS x size: every outlined object a flat colour of its own."""
    sc = bpy.context.scene
    vl = bpy.context.view_layer
    keep = dict(samples=sc.cycles.samples, adapt=sc.cycles.use_adaptive_sampling, den=sc.cycles.use_denoising,
                bounces=sc.cycles.max_bounces, ft=sc.cycles.pixel_filter_type, fw=sc.cycles.filter_width,
                world=sc.world, rx=sc.render.resolution_x, ry=sc.render.resolution_y)
    om = bpy.data.materials.get("IdPass")
    if om is None:
        om = bpy.data.materials.new("IdPass")
        om.use_nodes = True
        nt = om.node_tree
        nt.nodes.clear()
        oi = nt.nodes.new("ShaderNodeObjectInfo")
        e = nt.nodes.new("ShaderNodeEmission")
        nt.links.new(oi.outputs["Color"], e.inputs["Color"])
        o = nt.nodes.new("ShaderNodeOutputMaterial")
        nt.links.new(e.outputs[0], o.inputs["Surface"])
    blk = bpy.data.worlds.get("IdWorld") or bpy.data.worlds.new("IdWorld")
    blk.use_nodes = True
    blk.node_tree.nodes["Background"].inputs[0].default_value = (0, 0, 0, 1)
    sc.world = blk
    vl.material_override = om
    hidden = []
    i = 0
    for o in sc.objects:
        if o.type not in ("MESH", "CURVE", "SURFACE", "META", "FONT"):
            continue
        if o.get("outline", 1) == 0 or o in hide:
            if not o.hide_render:
                o.hide_render = True
                hidden.append(o)
            continue
        i += 1
        o.color = ((i % 8) / 7.0, ((i // 8) % 8) / 7.0, ((i // 64) % 8) / 7.0 + (1 / 7.0 if i % 512 == 0 else 0), 1)
    c = sc.cycles
    c.samples = 1
    c.use_adaptive_sampling = False
    c.use_denoising = False
    c.max_bounces = 0
    c.pixel_filter_type = "BOX"
    c.filter_width = 0.01
    sc.render.resolution_x = W * SS
    sc.render.resolution_y = H * SS
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.render.image_settings.color_depth = "8"
    dither = sc.render.dither_intensity
    sc.render.dither_intensity = 0.0   # exact id colours
    bpy.ops.render.render()
    bpy.data.images["Render Result"].save_render(str(path), scene=sc)
    sc.render.dither_intensity = dither
    for o in hidden:
        o.hide_render = False
    vl.material_override = None
    sc.world = keep["world"]
    c.samples, c.use_adaptive_sampling, c.use_denoising = keep["samples"], keep["adapt"], keep["den"]
    c.max_bounces, c.pixel_filter_type, c.filter_width = keep["bounces"], keep["ft"], keep["fw"]
    sc.render.resolution_x, sc.render.resolution_y = keep["rx"], keep["ry"]
    a = _read(path)
    q = np.round(a[..., :3] * 255).astype(np.int32)
    return q[..., 0] * 65536 + q[..., 1] * 256 + q[..., 2]


def _edges(ids, r_in, r_out):
    """Pixels within r_in of a different id, or within r_out of the backdrop (id 0) across an edge."""
    R = int(math.ceil(r_out))
    p = np.pad(ids, R, mode="edge")
    h, w = ids.shape
    m = np.zeros((h, w), bool)
    bg = ids == 0
    for dy in range(-R, R + 1):
        for dx in range(-R, R + 1):
            d2 = dx * dx + dy * dy
            if d2 == 0 or d2 > r_out * r_out:
                continue
            sh = p[R + dy:R + dy + h, R + dx:R + dx + w]
            diff = sh != ids
            if d2 <= r_in * r_in:
                m |= diff
            else:
                m |= diff & (bg | (sh == 0))
    return m


def render(pid, out_dir=OUT, preview=False, keys=None):
    """Render the current scene as <out_dir>/<pid>.jpg with outlines, and <pid>.json with the label
    points. preview: half size, few samples (layout checks; the points are the same)."""
    sc = bpy.context.scene
    tmp = _scratch()
    if preview:
        sc.cycles.samples = 6
        sc.render.resolution_percentage = 50
    pts = anchor_points()
    bad = check_anchors(pts, keys)
    for b in bad:
        print("  ANCHOR PROBLEM %s: %s" % (pid, b))
    bpy.ops.render.render()
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.render.image_settings.color_depth = "8"
    beauty_p = tmp / ("%s_beauty.png" % pid)
    bpy.data.images["Render Result"].save_render(str(beauty_p), scene=sc)
    beauty = _read(beauty_p)[..., :3]
    pct = sc.render.resolution_percentage
    sc.render.resolution_percentage = 100
    ids = _id_render(tmp / ("%s_id.png" % pid), set())
    glass = [o for o in sc.objects if o.get("see_through", 0)]
    k = 1.0
    mask = _edges(ids, LINE_IN * k, LINE_OUT * k)
    if glass:
        ids2 = _id_render(tmp / ("%s_id2.png" % pid), set(glass))
        mask |= _edges(ids2, LINE_IN * k, LINE_OUT * k)
    sc.render.resolution_percentage = pct
    a = mask.reshape(H, SS, W, SS).mean(axis=(1, 3)).astype(np.float32)
    if beauty.shape[0] != H:   # preview: bring the lines down to the beauty's size
        f = H // beauty.shape[0]
        a = a.reshape(beauty.shape[0], f, beauty.shape[1], f).mean(axis=(1, 3))
    a = a[..., None]
    rgb = beauty * (1.0 - a) + np.array(col(LINE), np.float32) * a
    out_dir = pathlib.Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    write_jpeg(rgb, out_dir / ("%s.jpg" % pid))
    data = {"size": [W, H], "anchors": {k2: [v[0], v[1]] for k2, v in pts.items()}}
    (out_dir / ("%s.json" % pid)).write_text(json.dumps(data, indent=1) + "\n")
    return bad
