"""Shading, eyes and the studio for the v4.2 portraits (spec v4.2 §2): skin with random-walk
subsurface scattering, pores and roughness variation; eyes with a refracting cornea (transparent to
shadow rays so the iris is lit) and procedural iris fibres; fabric, leather, metal; a 3-point studio
with a soft environment and depth of field. Used by gen_v42_portraits.py.
"""
import math

import bpy
import numpy as np
from mathutils import Vector

from portraitkit import make_mesh


# ================================================================== shader helpers
class NT:
    """A tiny node-tree builder for a material."""

    def __init__(self, mat):
        self.mat = mat
        mat.use_nodes = True
        self.t = mat.node_tree
        self.t.nodes.clear()
        self.out = self.t.nodes.new("ShaderNodeOutputMaterial")

    def node(self, kind, **inputs):
        n = self.t.nodes.new(kind)
        for k, v in inputs.items():
            if k.startswith("_"):
                setattr(n, k[1:], v)
            else:
                self.set(n, k, v)
        return n

    def set(self, n, key, v):
        try:
            sock = n.inputs[key]
        except (KeyError, IndexError):
            raise KeyError(f"{n.bl_idname} has no input {key!r}")
        if isinstance(v, (bpy.types.NodeSocket, bpy.types.Node)):
            self.link(v, sock)
        else:
            if isinstance(v, (tuple, list)) and len(v) == 3 and hasattr(sock.default_value, "__len__") \
                    and len(sock.default_value) == 4:
                v = (*v, 1.0)
            sock.default_value = v

    def link(self, a, b):
        if isinstance(a, bpy.types.Node):
            a = a.outputs[0]
        self.t.links.new(a, b)

    def math(self, op, a, b=None, c=None, clamp=False):
        n = self.node("ShaderNodeMath", _operation=op, _use_clamp=clamp)
        self.set(n, 0, a)
        if b is not None:
            self.set(n, 1, b)
        if c is not None:
            self.set(n, 2, c)
        return n.outputs[0]

    def mix(self, fac, a, b, blend="MIX"):
        n = self.node("ShaderNodeMix", _data_type="RGBA", _blend_type=blend)
        self.set(n, 0, fac)
        self.set(n, 6, a)
        self.set(n, 7, b)
        return n.outputs[2]

    def attr(self, name, out="Fac"):
        return self.node("ShaderNodeAttribute", _attribute_name=name).outputs[out]

    def ramp(self, fac, stops):
        n = self.node("ShaderNodeValToRGB")
        self.set(n, "Fac", fac)
        el = n.color_ramp.elements
        el[0].position, el[0].color = stops[0][0], (*stops[0][1], 1.0)
        el[1].position, el[1].color = stops[-1][0], (*stops[-1][1], 1.0)
        for pos, col in stops[1:-1]:
            e = el.new(pos)
            e.color = (*col, 1.0)
        return n.outputs["Color"]

    def bsdf(self, **kw):
        b = self.node("ShaderNodeBsdfPrincipled")
        for k, v in kw.items():
            self.set(b, k.replace("_", " "), v)
        return b

    def output(self, shader):
        self.link(shader, self.out.inputs["Surface"])

    def coords(self, kind="Object"):
        return self.node("ShaderNodeTexCoord").outputs[kind]


def srgb(c):
    """An sRGB colour (0..1) to linear."""
    return tuple(x ** 2.2 for x in c)


# ================================================================== skin
def skin_material(name, tone, lip=None, stubble=0.0, stubble_col=(0.035, 0.03, 0.028), age=0.3, freckles=0.0, seed=0,
                  blush=1.0):
    """Skin: random-walk subsurface; the base colour follows the per-vertex masks of Head.regions
    (lip, red, lid, under, beard) with mottling; pores and fine wrinkles in the bump; roughness varies."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    tone = tuple(tone)
    lipc = tuple(lip) if lip else (tone[0] * 0.72, tone[1] * 0.50, tone[2] * 0.52)
    obj = t.coords("Object")
    n1 = t.node("ShaderNodeTexNoise", _noise_dimensions="4D", Scale=55.0, Detail=5.0, Roughness=0.6, W=seed * 1.7)
    t.set(n1, "Vector", obj)
    blot = t.ramp(n1.outputs["Fac"], [(0.3, (0.86, 0.84, 0.88)), (0.72, (1.07, 1.02, 0.97))])
    base = t.mix(1.0, tone, blot, "MULTIPLY")
    if freckles > 0:
        fv = t.node("ShaderNodeTexVoronoi", Scale=700.0, Randomness=1.0)
        t.set(fv, "Vector", obj)
        fr = t.math("LESS_THAN", fv.outputs["Distance"], 0.16 * freckles)
        base = t.mix(t.math("MULTIPLY", fr, 0.45), base, (tone[0] * 0.66, tone[1] * 0.48, tone[2] * 0.36))
    base = t.mix(t.math("MULTIPLY", t.attr("red"), 0.8 * blush), base, (tone[0] * 0.97, tone[1] * 0.62, tone[2] * 0.60))
    base = t.mix(t.math("MULTIPLY", t.attr("under"), 0.35), base, (tone[0] * 0.72, tone[1] * 0.60, tone[2] * 0.64))
    base = t.mix(t.math("MULTIPLY", t.attr("lid"), 0.3), base, (tone[0] * 0.84, tone[1] * 0.66, tone[2] * 0.64))
    if stubble > 0:
        sv = t.node("ShaderNodeTexVoronoi", Scale=2800.0, Randomness=1.0)
        t.set(sv, "Vector", obj)
        dots = t.math("LESS_THAN", sv.outputs["Distance"], 0.33)
        f = t.math("MULTIPLY", t.attr("beard"), t.math("ADD", 0.4, t.math("MULTIPLY", dots, 0.6)))
        base = t.mix(t.math("MULTIPLY", f, stubble), base, stubble_col)
    lipm = t.attr("lip")
    base = t.mix(t.math("MULTIPLY", lipm, 0.85), base, lipc)
    n2 = t.node("ShaderNodeTexNoise", Scale=420.0, Detail=3.0)
    t.set(n2, "Vector", obj)
    base = t.mix(1.0, base, t.ramp(n2.outputs["Fac"], [(0.35, (0.95, 0.94, 0.95)), (0.65, (1.03, 1.02, 1.01))]), "MULTIPLY")
    rough = t.math("MULTIPLY_ADD", t.math("SUBTRACT", n1.outputs["Fac"], 0.5), 0.24, 0.39)
    rough = t.math("MULTIPLY_ADD", t.math("SUBTRACT", n2.outputs["Fac"], 0.5), 0.18, rough)
    rough = t.math("MULTIPLY_ADD", lipm, -0.17, rough)
    pv = t.node("ShaderNodeTexVoronoi", Scale=2300.0, Randomness=0.9)
    t.set(pv, "Vector", obj)
    pores = t.math("POWER", t.math("MINIMUM", t.math("MULTIPLY", pv.outputs["Distance"], 1.7), 1.0), 0.5)
    base = t.mix(t.math("MULTIPLY", t.math("SUBTRACT", 1.0, pores), 0.35), base, (tone[0] * 0.8, tone[1] * 0.7, tone[2] * 0.68))
    rough = t.math("MULTIPLY_ADD", t.math("SUBTRACT", 1.0, pores), 0.12, rough)
    mp = t.node("ShaderNodeMapping")
    t.set(mp, "Vector", obj)
    mp.inputs["Scale"].default_value = (1.0, 1.0, 6.0)
    wn = t.node("ShaderNodeTexNoise", Scale=160.0, Detail=3.0)
    t.set(wn, "Vector", mp.outputs["Vector"])
    hgt = t.math("MULTIPLY_ADD", wn.outputs["Fac"], 0.25 + 0.7 * age, t.math("MULTIPLY", pores, 0.6))
    bump = t.node("ShaderNodeBump", Strength=0.4, Distance=0.0003)
    t.set(bump, "Height", hgt)
    b = t.bsdf(Base_Color=base, Roughness=rough, Normal=bump.outputs["Normal"])
    b.subsurface_method = "RANDOM_WALK_SKIN"
    b.inputs["Subsurface Weight"].default_value = 0.75
    b.inputs["Subsurface Radius"].default_value = (1.0, 0.36, 0.2)
    b.inputs["Subsurface Scale"].default_value = 0.0019
    b.inputs["Specular IOR Level"].default_value = 0.55
    b.inputs["Coat Weight"].default_value = 0.0
    t.output(b)
    return m


# ================================================================== generic PBR materials
def fabric(name, col, rough=0.85, sheen=0.5, weave=900.0, fuzz=0.25, pattern=None):
    """Woven cloth: a weave bump (two crossed wave textures), sheen, faint colour variation.
    pattern: optional (col2, scale, axis) stripes."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    obj = t.coords("Object")
    w1 = t.node("ShaderNodeTexWave", _wave_type="BANDS", _bands_direction="X", Scale=weave, Distortion=0.0)
    w2 = t.node("ShaderNodeTexWave", _wave_type="BANDS", _bands_direction="Z", Scale=weave, Distortion=0.0)
    t.set(w1, "Vector", obj)
    t.set(w2, "Vector", obj)
    wv = t.math("MAXIMUM", w1.outputs["Fac"], w2.outputs["Fac"])
    nz = t.node("ShaderNodeTexNoise", Scale=40.0, Detail=4.0)
    t.set(nz, "Vector", obj)
    col = tuple(col)
    c = t.mix(1.0, col, t.ramp(nz.outputs["Fac"], [(0.3, (0.88, 0.88, 0.88)), (0.7, (1.06, 1.06, 1.06))]), "MULTIPLY")
    if pattern:
        col2, sc_, axis = pattern
        st = t.node("ShaderNodeTexWave", _wave_type="BANDS", _bands_direction=axis, _wave_profile="SIN", Scale=sc_)
        t.set(st, "Vector", obj)
        c = t.mix(t.math("GREATER_THAN", st.outputs["Fac"], 0.62), c, tuple(col2))
    bump = t.node("ShaderNodeBump", Strength=0.35, Distance=0.0004)
    t.set(bump, "Height", t.math("MULTIPLY_ADD", nz.outputs["Fac"], fuzz, wv))
    b = t.bsdf(Base_Color=c, Roughness=rough, Normal=bump.outputs["Normal"])
    b.inputs["Sheen Weight"].default_value = sheen
    b.inputs["Sheen Roughness"].default_value = 0.4
    b.inputs["Specular IOR Level"].default_value = 0.35
    t.output(b)
    return m


def pbr(name, col, rough=0.5, metal=0.0, bump=0.15, scale=300.0, scratches=0.0, emit=None, emit_strength=0.0, coat=0.0,
        transmission=0.0, ior=1.45, alpha=1.0):
    """Leather, metal, plastic, stone: noise roughness variation and an optional micro bump / scratches."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    obj = t.coords("Object")
    nz = t.node("ShaderNodeTexNoise", Scale=scale, Detail=6.0, Roughness=0.6)
    t.set(nz, "Vector", obj)
    r = t.math("MULTIPLY_ADD", t.math("SUBTRACT", nz.outputs["Fac"], 0.5), 0.25 * max(rough, 0.2), rough)
    col = tuple(col)
    c = t.mix(1.0, col, t.ramp(nz.outputs["Fac"], [(0.35, (0.9, 0.9, 0.9)), (0.65, (1.05, 1.05, 1.05))]), "MULTIPLY")
    h = nz.outputs["Fac"]
    if scratches > 0:
        mp = t.node("ShaderNodeMapping")
        t.set(mp, "Vector", obj)
        mp.inputs["Scale"].default_value = (1.0, 30.0, 1.0)
        sn = t.node("ShaderNodeTexNoise", Scale=scale * 0.5, Detail=2.0)
        t.set(sn, "Vector", mp.outputs["Vector"])
        sl = t.math("GREATER_THAN", sn.outputs["Fac"], 1.0 - 0.15 * scratches)
        r = t.math("MULTIPLY_ADD", sl, -0.2, r)
        h = t.math("MULTIPLY_ADD", sl, -0.5, h)
    bp = t.node("ShaderNodeBump", Strength=bump, Distance=0.0005)
    t.set(bp, "Height", h)
    b = t.bsdf(Base_Color=c, Roughness=r, Metallic=metal, Normal=bp.outputs["Normal"])
    if emit is not None:
        b.inputs["Emission Color"].default_value = (*emit, 1.0)
        b.inputs["Emission Strength"].default_value = emit_strength
    if coat:
        b.inputs["Coat Weight"].default_value = coat
    if transmission:
        b.inputs["Transmission Weight"].default_value = transmission
        b.inputs["IOR"].default_value = ior
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
    t.output(b)
    return m


def glow(name, col, strength=6.0):
    m = bpy.data.materials.new(name)
    t = NT(m)
    e = t.node("ShaderNodeEmission", Strength=strength)
    t.set(e, "Color", tuple(col))
    t.output(e)
    return m


def glass(name, tint=(1, 1, 1), rough=0.0, ior=1.5):
    m = bpy.data.materials.new(name)
    t = NT(m)
    g = t.node("ShaderNodeBsdfGlass", IOR=ior, Roughness=rough)
    t.set(g, "Color", tuple(tint))
    tr = t.node("ShaderNodeBsdfTransparent")
    t.set(tr, "Color", tuple(tint))
    lp = t.node("ShaderNodeLightPath")
    mx = t.node("ShaderNodeMixShader")
    t.link(lp.outputs["Is Shadow Ray"], mx.inputs[0])
    t.link(g.outputs[0], mx.inputs[1])
    t.link(tr.outputs[0], mx.inputs[2])
    t.output(mx)
    return m


# ================================================================== hair shader
def hair_material(name, melanin=0.5, redness=0.4, tint=None, rough=0.32, grey=0.0, direct=None, attr_color=None,
                  random_color=0.12):
    """Principled hair (Chiang). melanin / redness, or a direct colour (direct=(r,g,b)), or a per-curve
    colour attribute (attr_color="color"). grey mixes in white fibres."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    h = t.node("ShaderNodeBsdfHairPrincipled")
    h.model = "CHIANG"
    if attr_color or direct:
        h.parametrization = "COLOR"
        if attr_color:
            t.link(t.attr(attr_color, "Color"), h.inputs["Color"])
        else:
            h.inputs["Color"].default_value = (*direct, 1.0)
    else:
        h.parametrization = "MELANIN"
        h.inputs["Melanin"].default_value = melanin
        h.inputs["Melanin Redness"].default_value = redness
        if tint:
            h.inputs["Tint"].default_value = (*tint, 1.0)
        h.inputs["Random Color"].default_value = random_color
    h.inputs["Roughness"].default_value = rough
    h.inputs["Radial Roughness"].default_value = 0.35
    h.inputs["Coat"].default_value = 0.1
    h.inputs["Random Roughness"].default_value = 0.2
    shader = h
    if grey > 0:
        g = t.node("ShaderNodeBsdfHairPrincipled")
        g.parametrization = "MELANIN"
        g.inputs["Melanin"].default_value = 0.02
        g.inputs["Roughness"].default_value = rough
        info = t.node("ShaderNodeHairInfo")
        mx = t.node("ShaderNodeMixShader")
        t.link(t.math("LESS_THAN", info.outputs["Random"], grey), mx.inputs[0])
        t.link(h.outputs[0], mx.inputs[1])
        t.link(g.outputs[0], mx.inputs[2])
        shader = mx
    t.output(shader)
    return m


# ================================================================== eyes
def _sphere(R, seg=48, rings=32):
    verts, faces = [], []
    for i in range(rings + 1):
        th = math.pi * i / rings
        for j in range(seg):
            ph = 2 * math.pi * j / seg
            verts.append((R * math.sin(th) * math.cos(ph), -R * math.cos(th), R * math.sin(th) * math.sin(ph)))
    for i in range(rings):
        for j in range(seg):
            a, b = i * seg + j, i * seg + (j + 1) % seg
            faces.append((a, b, b + seg, a + seg))
    return np.array(verts, dtype=float), np.array(faces)


def eye_materials(iris_col, seed=0, name="Eye", glow_iris=None):
    """Sclera and iris on one surface (painted by distance from the visual axis), and the cornea."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    sep = t.node("ShaderNodeSeparateXYZ")
    t.link(t.coords("Object"), sep.inputs[0])
    x, y, z = sep.outputs[0], sep.outputs[1], sep.outputs[2]
    r = t.math("SQRT", t.math("MULTIPLY_ADD", x, x, t.math("MULTIPLY", z, z)))
    front = t.math("LESS_THAN", y, 0.0)
    rr = t.math("DIVIDE", r, 0.0060)
    ang = t.math("ARCTAN2", z, x)
    fv = t.node("ShaderNodeCombineXYZ")
    t.set(fv, "X", t.math("MULTIPLY", t.math("SINE", ang), 4.0))
    t.set(fv, "Y", t.math("MULTIPLY", t.math("COSINE", ang), 4.0))
    t.set(fv, "Z", t.math("MULTIPLY_ADD", rr, 1.2, float(seed)))
    fn = t.node("ShaderNodeTexNoise", Scale=3.0, Detail=8.0, Roughness=0.7)
    t.set(fn, "Vector", fv.outputs[0])
    mp = t.node("ShaderNodeCombineXYZ")
    t.set(mp, "X", t.math("MULTIPLY", ang, 14.0))
    t.set(mp, "Y", t.math("MULTIPLY", rr, 0.8))
    streak = t.node("ShaderNodeTexNoise", Scale=1.0, Detail=3.0)
    t.set(streak, "Vector", mp.outputs[0])
    ic = tuple(iris_col)
    light = tuple(min(1.0, c * 2.0 + 0.05) for c in ic)
    dark = tuple(c * 0.3 for c in ic)
    fib = t.ramp(t.math("MULTIPLY_ADD", streak.outputs["Fac"], 0.5, t.math("MULTIPLY", fn.outputs["Fac"], 0.5)),
                 [(0.3, dark), (0.5, ic), (0.68, light)])
    # a lighter collarette ring round the pupil
    iris = t.mix(t.math("MULTIPLY", t.math("GREATER_THAN", 0.12, t.math("ABSOLUTE", t.math("SUBTRACT", rr, 0.45))), 0.35), fib, light)
    limb = t.math("MULTIPLY", t.math("SUBTRACT", rr, 0.80), 5.0, clamp=True)
    iris = t.mix(limb, iris, (0.012, 0.010, 0.009))
    pupil = t.math("LESS_THAN", rr, 0.34)
    iris = t.mix(pupil, iris, (0.002, 0.002, 0.002))
    side = t.math("MULTIPLY", t.math("SUBTRACT", 1.0, t.math("LESS_THAN", y, -0.004)), 0.6)
    scl = t.mix(side, (0.74, 0.70, 0.66), (0.70, 0.50, 0.46))
    in_iris = t.math("MULTIPLY", front, t.math("LESS_THAN", rr, 1.02))
    col = t.mix(in_iris, scl, iris)
    b = t.bsdf(Base_Color=col, Roughness=0.4)
    b.inputs["Subsurface Weight"].default_value = 0.3
    b.inputs["Subsurface Scale"].default_value = 0.0015
    if glow_iris:
        b.inputs["Emission Color"].default_value = (*glow_iris, 1.0)
        t.link(t.math("MULTIPLY", in_iris, t.math("SUBTRACT", 1.0, pupil)), b.inputs["Emission Strength"])
    t.output(b)
    c = glass(name + "Cornea", (1, 1, 1), 0.0, 1.376)
    return m, c


def make_eye(name, center, look_at, R, iris_col, seed=0, glow_iris=None):
    """An eyeball (sclera with a recessed iris) and a cornea cap, turned to look at look_at."""
    verts, faces = _sphere(R, 64, 40)
    rad = np.sqrt(verts[:, 0] ** 2 + verts[:, 2] ** 2)
    lim = 0.0062
    inside = (verts[:, 1] < 0) & (rad < lim)
    yplane = -0.0091 - 0.0007 * (1 - (rad / lim) ** 2)
    verts[inside, 1] = np.maximum(verts[inside, 1], yplane[inside])
    m_eye, m_cor = eye_materials(iris_col, seed, name + "Mat", glow_iris)
    eye = make_mesh(name, verts, faces, m_eye)
    Rc, cy = 0.0078, -0.0056
    cv, cf = _sphere(Rc, 48, 24)
    cv[:, 1] += cy
    keep = np.linalg.norm(cv, axis=1) > R - 0.00025
    idx = -np.ones(len(cv), dtype=np.int64)
    idx[keep] = np.arange(keep.sum())
    cf = cf[keep[cf].all(axis=1)]
    cornea = make_mesh(name + "Cornea", cv[keep], idx[cf], m_cor)
    cornea.parent = eye
    c = Vector(center)
    d = (Vector(look_at) - c).normalized()
    eye.rotation_mode = "QUATERNION"
    eye.rotation_quaternion = (-d).to_track_quat("Y", "Z")
    eye.location = c
    return eye


# ================================================================== studio
def studio(target, accent, dist=1.05, lens=85, fstop=3.5, res=512, samples=160, cam_height=0.0, yaw=0.0, key=22.0,
           rim=16.0, threads=3):
    """Camera, key / fill / two accent rim lights, a top light, a soft grey environment, transparent film."""
    sc = bpy.context.scene
    tgt = Vector(target)
    cd = bpy.data.cameras.new("Cam")
    cd.lens = lens
    cd.sensor_width = 36
    cd.dof.use_dof = True
    cd.dof.aperture_fstop = fstop
    cd.clip_start = 0.05
    cam = bpy.data.objects.new("Cam", cd)
    sc.collection.objects.link(cam)
    a = math.radians(yaw)
    cam.location = tgt + Vector((-math.sin(a) * dist, -math.cos(a) * dist, cam_height))
    cam.rotation_mode = "QUATERNION"
    cam.rotation_quaternion = (tgt - cam.location).to_track_quat("-Z", "Y")
    sc.camera = cam

    def area(nm, direction, d, energy, col, size):
        ld = bpy.data.lights.new(nm, "AREA")
        ld.energy = energy
        ld.color = col
        ld.shape = "DISK"
        ld.size = size
        ob = bpy.data.objects.new(nm, ld)
        sc.collection.objects.link(ob)
        ob.location = tgt + Vector(direction).normalized() * d
        ob.rotation_mode = "QUATERNION"
        ob.rotation_quaternion = (tgt - ob.location).to_track_quat("-Z", "Y")
        return ob

    area("Key", (-0.72, -0.62, 0.58), 1.25, key, (1.0, 0.95, 0.88), 0.8)
    area("Fill", (0.95, -0.62, 0.05), 1.6, key * 0.16, (0.84, 0.9, 1.0), 1.6)
    area("RimL", (-0.62, 1.0, 0.38), 1.1, rim, accent, 0.45)
    area("RimR", (0.66, 1.0, 0.26), 1.1, rim * 0.8, accent, 0.45)
    area("Top", (0.0, 0.2, 1.0), 1.2, key * 0.14, (1.0, 0.98, 0.95), 0.8)
    w = bpy.data.worlds.new("Studio")
    sc.world = w
    w.use_nodes = True
    nodes, links = w.node_tree.nodes, w.node_tree.links
    bg = nodes["Background"]
    tcn = nodes.new("ShaderNodeTexCoord")
    sep = nodes.new("ShaderNodeSeparateXYZ")
    links.new(tcn.outputs["Generated"], sep.inputs[0])
    rmp = nodes.new("ShaderNodeValToRGB")
    links.new(sep.outputs[2], rmp.inputs[0])
    rmp.color_ramp.elements[0].color = (0.05, 0.055, 0.065, 1)
    rmp.color_ramp.elements[1].color = (0.30, 0.31, 0.34, 1)
    links.new(rmp.outputs[0], bg.inputs[0])
    bg.inputs[1].default_value = 0.5
    c = sc.cycles
    sc.render.engine = "CYCLES"
    c.device = "CPU"
    c.samples = samples
    c.use_adaptive_sampling = True
    c.adaptive_threshold = 0.015
    c.use_denoising = True
    c.denoiser = "OPENIMAGEDENOISE"
    c.max_bounces = 10
    c.transmission_bounces = 10
    c.transparent_max_bounces = 24
    c.caustics_reflective = False
    c.caustics_refractive = False
    c.blur_glossy = 0.5
    sc.render.threads_mode = "FIXED"
    sc.render.threads = threads
    sc.render.resolution_x = res
    sc.render.resolution_y = res
    sc.render.film_transparent = True
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.image_settings.color_depth = "8"
    sc.view_settings.view_transform = "AgX"
    try:
        sc.view_settings.look = "AgX - Medium High Contrast"
    except TypeError:
        pass
    sc.render.hair_type = "STRAND"
    sc.cycles_curves.shape = "THICK"
    return cam


def focus_on(cam, point):
    e = bpy.data.objects.new("Focus", None)
    bpy.context.scene.collection.objects.link(e)
    e.location = Vector(point)
    cam.data.dof.focus_object = e
    return e
