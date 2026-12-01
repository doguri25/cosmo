"""Render the web app (PWA) icons: a lit planet inside the cyan "lens" ring of EXO-LENS, with a
rose glint, on the deep-space colour of the game UI (#0B0F1A; tokens in game/scripts/ui/ui_style.gd).

Run: /root/tools/bpyenv/bin/python tools/blender/render_app_icon.py [--fast]
Output (web/pwa/icons/, copied into build/web by tools/web/finish_web.py):
  icon-192.png, icon-512.png   rounded tile with transparent corners ("any" icons)
  icon-maskable-512.png        full bleed; the planet and ring stay inside the central 80 % circle
  apple-touch-icon.png         180 px, full bleed and opaque (iOS rounds the corners itself)
  favicon-32.png               rounded tile
One Cycles render at 1024 px, then bloom, the tile mask and downscaling in numpy (area average).
"""
import math
import pathlib
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import common as C  # noqa: E402

OUT = C.ROOT / "web" / "pwa" / "icons"
FAST = "--fast" in sys.argv
SIZE = 512 if FAST else 1024
CYAN = (0.22, 0.88, 0.97)
ROSE = (0.96, 0.25, 0.37)


def srgb(c):
    return tuple(((v + 0.055) / 1.055) ** 2.4 if v > 0.04045 else v / 12.92 for v in c)


def node(nt, kind, loc=(0, 0), **inputs):
    n = nt.nodes.new(kind)
    n.location = loc
    for k, v in inputs.items():
        n.inputs[k].default_value = v
    return n


def emission_mat(name, color, strength):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = node(nt, "ShaderNodeOutputMaterial", (300, 0))
    em = node(nt, "ShaderNodeEmission", (0, 0), Color=(*srgb(color), 1), Strength=strength)
    nt.links.new(em.outputs[0], out.inputs[0])
    return m


def planet_mat():
    m = bpy.data.materials.new("Planet")
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    tc = node(nt, "ShaderNodeTexCoord", (-900, 0))
    noise = node(nt, "ShaderNodeTexNoise", (-700, 0), Scale=2.6, Detail=9.0, Roughness=0.58)
    nt.links.new(tc.outputs["Object"], noise.inputs["Vector"])
    ramp = node(nt, "ShaderNodeValToRGB", (-450, 0))
    stops = [(0.0, (0.03, 0.12, 0.28)), (0.47, (0.07, 0.36, 0.58)), (0.5, (0.85, 0.80, 0.62)),
             (0.53, (0.10, 0.55, 0.52)), (0.64, (0.25, 0.45, 0.28)), (0.74, (0.55, 0.50, 0.44)), (0.8, (0.95, 0.97, 1.0))]
    els = ramp.color_ramp.elements
    while len(els) < len(stops):
        els.new(0.5)
    for e, (pos, col) in zip(els, stops):
        e.position = pos
        e.color = (*srgb(col), 1)
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    bump = node(nt, "ShaderNodeBump", (-200, -250), Strength=0.25)
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    bsdf.inputs["Roughness"].default_value = 0.55
    return m


def atmosphere_mat():
    m = bpy.data.materials.new("Atmosphere")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = node(nt, "ShaderNodeOutputMaterial", (500, 0))
    lw = node(nt, "ShaderNodeLayerWeight", (-400, 0), Blend=0.22)
    pw = node(nt, "ShaderNodeMath", (-200, 0))
    pw.operation = "POWER"
    pw.inputs[1].default_value = 3.2
    nt.links.new(lw.outputs["Facing"], pw.inputs[0])
    em = node(nt, "ShaderNodeEmission", (0, -150), Color=(*srgb(CYAN), 1), Strength=2.2)
    tr = node(nt, "ShaderNodeBsdfTransparent", (0, 100))
    mix = node(nt, "ShaderNodeMixShader", (250, 0))
    nt.links.new(pw.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs[0])
    return m


def background_mat():
    """Radial deep-space gradient, faint rose and cyan nebula, star specks."""
    m = bpy.data.materials.new("Space")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = node(nt, "ShaderNodeOutputMaterial", (900, 0))
    tc = node(nt, "ShaderNodeTexCoord", (-1100, 0))
    grad = node(nt, "ShaderNodeTexGradient", (-850, 200))
    grad.gradient_type = "SPHERICAL"
    mapping = node(nt, "ShaderNodeMapping", (-1000, 200))
    mapping.inputs["Location"].default_value = (0.0, 0.0, 0)
    mapping.inputs["Scale"].default_value = (0.9, 0.9, 1)
    nt.links.new(tc.outputs["Object"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs[0], grad.inputs["Vector"])
    base = node(nt, "ShaderNodeValToRGB", (-600, 200))
    base.color_ramp.elements[0].color = (*srgb((0.043, 0.059, 0.102)), 1)    # #0B0F1A
    base.color_ramp.elements[1].color = (*srgb((0.10, 0.11, 0.24)), 1)
    nt.links.new(grad.outputs["Fac"], base.inputs["Fac"])
    neb = node(nt, "ShaderNodeTexNoise", (-850, -100), Scale=1.6, Detail=6.0, Roughness=0.62)
    nt.links.new(tc.outputs["Object"], neb.inputs["Vector"])
    neb_ramp = node(nt, "ShaderNodeValToRGB", (-600, -100))
    neb_ramp.color_ramp.elements[0].position = 0.45
    neb_ramp.color_ramp.elements[0].color = (0, 0, 0, 1)
    neb_ramp.color_ramp.elements[1].position = 0.78
    neb_ramp.color_ramp.elements[1].color = (*srgb((0.30, 0.07, 0.16)), 1)
    nt.links.new(neb.outputs["Fac"], neb_ramp.inputs["Fac"])
    add = node(nt, "ShaderNodeMix", (-300, 100))
    add.data_type = "RGBA"
    add.blend_type = "ADD"
    add.inputs["Factor"].default_value = 0.6
    nt.links.new(base.outputs["Color"], add.inputs["A"])
    nt.links.new(neb_ramp.outputs["Color"], add.inputs["B"])
    vor = node(nt, "ShaderNodeTexVoronoi", (-850, -400), Scale=38.0, Randomness=1.0)
    nt.links.new(tc.outputs["Object"], vor.inputs["Vector"])
    star = node(nt, "ShaderNodeMath", (-600, -400))
    star.operation = "LESS_THAN"
    star.inputs[1].default_value = 0.035
    nt.links.new(vor.outputs["Distance"], star.inputs[0])
    star_col = node(nt, "ShaderNodeMix", (-100, -100))
    star_col.data_type = "RGBA"
    star_col.blend_type = "ADD"
    nt.links.new(star.outputs[0], star_col.inputs["Factor"])
    nt.links.new(add.outputs[2], star_col.inputs["A"])
    star_col.inputs["B"].default_value = (0.9, 0.95, 1.0, 1)
    em = node(nt, "ShaderNodeEmission", (300, 0), Strength=1.0)
    nt.links.new(star_col.outputs[2], em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs[0])
    return m


def build_scene():
    C.reset()
    sc = bpy.context.scene
    # background card behind everything (the camera looks down -Z)
    bpy.ops.mesh.primitive_plane_add(size=2.0, location=(0, 0, -1.0))
    C.assign(C.active(), background_mat())
    # planet: lit from the upper left
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.25, segments=128, ring_count=64, location=(0, 0, 0))
    planet = C.active()
    planet.rotation_euler = (math.radians(20), math.radians(-25), math.radians(10))
    C.assign(planet, planet_mat())
    C.shade_smooth(planet)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.262, segments=128, ring_count=64, location=(0, 0, 0))
    atmo = C.active()
    C.assign(atmo, atmosphere_mat())
    C.shade_smooth(atmo)
    # the lens ring, tilted so its back half passes behind the planet
    bpy.ops.mesh.primitive_torus_add(major_radius=0.355, minor_radius=0.0085, major_segments=256, minor_segments=24)
    ring = C.active()
    ring.rotation_euler = (math.radians(74), math.radians(-16), 0)
    C.assign(ring, emission_mat("Ring", CYAN, 7.0))
    C.shade_smooth(ring)
    bpy.ops.mesh.primitive_torus_add(major_radius=0.385, minor_radius=0.0028, major_segments=256, minor_segments=12)
    ring2 = C.active()
    ring2.rotation_euler = ring.rotation_euler
    C.assign(ring2, emission_mat("RingFine", CYAN, 3.0))
    # rose glint where the ring crosses in front of the planet, lower right
    glint_at = ring.matrix_world @ Vector((0.355 * math.cos(math.radians(-55)), 0.355 * math.sin(math.radians(-55)), 0))
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.016, segments=32, ring_count=16, location=glint_at)
    C.assign(C.active(), emission_mat("Glint", ROSE, 9.0))
    # light
    bpy.ops.object.light_add(type="SUN", rotation=(math.radians(-38), math.radians(-70), 0))
    sun = C.active()
    sun.data.energy = 5.0
    sun.data.angle = math.radians(2)
    bpy.ops.object.light_add(type="SUN", rotation=(math.radians(40), math.radians(60), 0))
    rim = C.active()
    rim.data.energy = 0.9
    rim.data.color = srgb(ROSE)
    # orthographic camera, frame = [-0.5, 0.5]^2
    bpy.ops.object.camera_add(location=(0, 0, 5), rotation=(0, 0, 0))
    cam = C.active()
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = 1.0
    sc.camera = cam
    world = bpy.data.worlds.new("W")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0, 0, 0, 1)
    sc.world = world
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 24 if FAST else 96
    sc.cycles.use_denoising = True
    sc.render.resolution_x = SIZE
    sc.render.resolution_y = SIZE
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"


def render() -> np.ndarray:
    build_scene()
    tmp = pathlib.Path(tempfile.mkdtemp()) / "icon.png"
    bpy.context.scene.render.filepath = str(tmp)
    bpy.ops.render.render(write_still=True)
    img = bpy.data.images.load(str(tmp))
    px = np.array(img.pixels[:], dtype=np.float32).reshape(img.size[1], img.size[0], 4)[::-1, :, :3]
    return px


def blur(a: np.ndarray, r: int) -> np.ndarray:
    """Three box blurs (close to a gaussian), separable, edges clamped."""
    for _ in range(3):
        for axis in (0, 1):
            pad = [(0, 0)] * a.ndim
            pad[axis] = (r + 1, r)
            c = np.cumsum(np.pad(a, pad, mode="edge"), axis=axis)
            hi = np.take(c, np.arange(2 * r + 1, c.shape[axis]), axis=axis)
            lo = np.take(c, np.arange(0, c.shape[axis] - 2 * r - 1), axis=axis)
            a = (hi - lo) / (2 * r + 1)
    return a


def bloom(px: np.ndarray) -> np.ndarray:
    lum = px.max(axis=2, keepdims=True)
    bright = px * np.clip((lum - 0.62) / 0.38, 0, 1)
    s = px.shape[0] / 1024
    glow = 0.55 * blur(bright, max(1, int(6 * s))) + 0.35 * blur(bright, max(1, int(22 * s)))
    return np.clip(px + glow, 0, 1)


def area_resize(px: np.ndarray, n: int) -> np.ndarray:
    s = px.shape[0]
    w = np.zeros((n, s), dtype=np.float64)
    for i in range(n):
        a, b = i * s / n, (i + 1) * s / n
        for j in range(int(a), min(s, int(math.ceil(b)))):
            w[i, j] = min(b, j + 1) - max(a, j)
        w[i] /= w[i].sum()
    out = np.einsum("is,stc->itc", w, px)
    return np.einsum("jt,itc->ijc", w, out).astype(np.float32)


def rounded_alpha(n: int, radius: float = 0.2237) -> np.ndarray:
    """Anti-aliased rounded square (corner radius as a fraction of the size)."""
    r = radius * n
    c = (np.arange(n) + 0.5)
    x = np.minimum(c, n - c)[None, :]
    y = np.minimum(c, n - c)[:, None]
    dx = np.maximum(r - x, 0)
    dy = np.maximum(r - y, 0)
    d = np.sqrt(dx * dx + dy * dy) - r          # > 0 outside the rounded corner
    return np.clip(0.5 - d, 0, 1)[:, :, None].astype(np.float32)


def save(px: np.ndarray, alpha, path: pathlib.Path) -> None:
    n = px.shape[0]
    rgba = np.concatenate([px, alpha if alpha is not None else np.ones((n, n, 1), np.float32)], axis=2)
    img = bpy.data.images.new(path.stem, n, n, alpha=alpha is not None)
    img.pixels = rgba[::-1].ravel().tolist()
    img.filepath_raw = str(path)
    img.file_format = "PNG"
    img.save()
    print("wrote", path.relative_to(C.ROOT), f"{n}x{n}")


def main():
    master = bloom(render())
    OUT.mkdir(parents=True, exist_ok=True)
    save(area_resize(master, 180), None, OUT / "apple-touch-icon.png")
    save(area_resize(master, 512), None, OUT / "icon-maskable-512.png")
    for n, name in ((512, "icon-512.png"), (192, "icon-192.png"), (32, "favicon-32.png")):
        save(area_resize(master, n), rounded_alpha(n), OUT / name)


if __name__ == "__main__":
    main()
