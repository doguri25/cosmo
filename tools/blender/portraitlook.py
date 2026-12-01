"""Shading, eyes, the studio and the photographic finish for the v4.2 portraits (spec v4.2 §2).

Skin: random-walk subsurface with the scattering radius and colour set by region (deeper and redder in
the ears, alae and lids, shallower over bone), pores as real displacement (adaptive subdivision),
peach fuzz (sheen), an oily T-zone (lower roughness, a thin coat), mottling, freckles, moles, faint
veins, age lines (crow's feet, forehead, lips, neck) and lip texture.
Eyes: a concave iris with fibres, crypts, a collarette and a limbal ring under a refracting cornea
(transparent to shadow rays so the iris is lit), a wet sclera with faint veins, a pink caruncle and a
tear line along the lower lid; slit pupils for the fox.
Hair: principled hair whose melanin changes from the root to the tip, with per-strand variation.
Cloth: woven twill / canvas and knit stitches; leather, metal, plastic.
Studio: an 85 mm lens at f/2.8, a large softbox key, a bounce fill, a hair light, accent rims, AgX.
Finish: the render (1024 px, 16 bit) is filtered down to 512 px (Lanczos-3, in linear light, on
premultiplied colour) with a very faint lateral chromatic aberration and film grain on the colour
only, so the alpha stays clean. Used by gen_v42_portraits.py.
"""
import math
import struct
import zlib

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

    def vmath(self, op, a, b=None, scale=None):
        n = self.node("ShaderNodeVectorMath", _operation=op)
        self.set(n, 0, a)
        if b is not None:
            self.set(n, 1, b)
        if scale is not None:
            self.set(n, "Scale", scale)
        return n.outputs[1] if op in ("DOT_PRODUCT", "LENGTH", "DISTANCE") else n.outputs[0]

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

    def output(self, shader, displacement=None):
        self.link(shader, self.out.inputs["Surface"])
        if displacement is not None:
            self.link(displacement, self.out.inputs["Displacement"])

    def coords(self, kind="Object"):
        return self.node("ShaderNodeTexCoord").outputs[kind]

    def xyz(self, v):
        sep = self.node("ShaderNodeSeparateXYZ")
        self.link(v, sep.inputs[0])
        return sep.outputs[0], sep.outputs[1], sep.outputs[2]

    def combine(self, x, y, z):
        n = self.node("ShaderNodeCombineXYZ")
        self.set(n, "X", x)
        self.set(n, "Y", y)
        self.set(n, "Z", z)
        return n.outputs[0]

    def noise(self, vec, scale, detail=2.0, rough=0.5, w=None, dist=0.0):
        n = self.node("ShaderNodeTexNoise", Scale=scale, Detail=detail, Roughness=rough, Distortion=dist)
        if w is not None:
            n.noise_dimensions = "4D"
            n.inputs["W"].default_value = w
        self.set(n, "Vector", vec)
        return n.outputs["Fac"]

    def voronoi(self, vec, scale, rand=1.0, feature="F1", out="Distance"):
        n = self.node("ShaderNodeTexVoronoi", Scale=scale, Randomness=rand)
        n.feature = feature
        self.set(n, "Vector", vec)
        return n.outputs[out]

    def sstep(self, a, b, x):
        """smoothstep from a to b (a < b or a > b)."""
        t = self.math("DIVIDE", self.math("SUBTRACT", x, a), b - a)
        t = self.math("MAXIMUM", self.math("MINIMUM", t, 1.0), 0.0)
        return self.math("MULTIPLY", self.math("MULTIPLY", t, t), self.math("SUBTRACT", 3.0, self.math("MULTIPLY", t, 2.0)))

    def lines(self, coord, freq, width=0.12, warp=None, warp_amt=0.0):
        """Thin dark lines: 1 near the crests of sin(coord * freq [+ warp]), 0 elsewhere."""
        ph = self.math("MULTIPLY", coord, freq)
        if warp is not None:
            ph = self.math("MULTIPLY_ADD", warp, warp_amt, ph)
        s = self.math("ABSOLUTE", self.math("SINE", ph))
        return self.sstep(1.0 - width, 1.0, s)


def srgb(c):
    """An sRGB colour (0..1) to linear."""
    return tuple(x ** 2.2 for x in c)


def lerp3(a, b, t):
    return tuple(x + (y - x) * t for x, y in zip(a, b))


# ================================================================== skin
def skin_material(name, tone, lip=None, stubble=0.0, stubble_col=(0.035, 0.03, 0.028), age=0.3, freckles=0.0, seed=0,
                  blush=1.0, fem=0.0, moles=0.4, oily=0.5, fuzz=0.25, grease=None, sss=1.0, pore=1.0, displace=True, flush=0.0,
                  lashline=0.0):
    """Skin. The base colour follows the per-vertex masks of Head.regions with mottling, freckles,
    moles and faint veins; the scattering radius is deeper and redder where the skin is thin (ears,
    alae, lids); pores and age lines are displacement (and bump); the T-zone is shinier; peach fuzz is
    a soft sheen. grease = (strength, centre, radius) for a smudge. flush > 0 (T11b, the women) adds a
    gentle natural rosiness over the cheek apex from the head's "flush" mask (no make-up); lashline > 0
    darkens the upper lid margin where the lashes root (the head's "lashline" mask)."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    tone = tuple(tone)
    lipc = tuple(lip) if lip else (tone[0] * 0.70, tone[1] * 0.46, tone[2] * 0.48)
    obj = t.coords("Object")
    ox, oy, oz = t.xyz(obj)
    ax = t.math("ABSOLUTE", ox)
    mobj = t.combine(ax, oy, oz)                   # mirrored coordinates (symmetric line patterns)
    # ---- colour
    n1 = t.noise(obj, 38.0, 5.0, 0.6, w=seed * 1.7)
    base = t.mix(1.0, tone, t.ramp(n1, [(0.30, (0.88, 0.86, 0.90)), (0.70, (1.06, 1.02, 0.97))]), "MULTIPLY")
    n_b = t.noise(obj, 120.0, 3.0, 0.5, w=seed * 2.3 + 5)   # blotchy redness (capillaries)
    base = t.mix(t.math("MULTIPLY", t.sstep(0.55, 0.75, n_b), 0.22), base, (tone[0] * 0.96, tone[1] * 0.70, tone[2] * 0.68))
    if freckles > 0:
        fv = t.voronoi(obj, 520.0, 1.0)
        fmask = t.math("MULTIPLY", t.sstep(0.45, 0.62, t.noise(obj, 30.0, 2.0, 0.5, w=seed + 9)), freckles)
        fmask = t.math("MULTIPLY", fmask, t.math("ADD", t.attr("red"), t.math("MULTIPLY", t.attr("tzone"), 0.6)))
        fr = t.math("MULTIPLY", t.sstep(0.22, 0.10, fv), fmask)
        base = t.mix(t.math("MINIMUM", t.math("MULTIPLY", fr, 0.75), 0.7), base, (tone[0] * 0.62, tone[1] * 0.42, tone[2] * 0.30))
    if moles > 0:
        mv = t.voronoi(obj, 55.0, 1.0)
        mm = t.math("MULTIPLY", t.sstep(0.035, 0.018, mv), t.sstep(0.80, 0.86, t.noise(obj, 9.0, 1.0, 0.5, w=seed + 3)))
        base = t.mix(t.math("MULTIPLY", mm, moles), base, (tone[0] * 0.42, tone[1] * 0.30, tone[2] * 0.24))
        # tiny reddish blemishes
        bv = t.voronoi(obj, 260.0, 1.0)
        bl = t.math("MULTIPLY", t.sstep(0.10, 0.04, bv), t.sstep(0.68, 0.74, t.noise(obj, 22.0, 1.0, 0.5, w=seed + 11)))
        base = t.mix(t.math("MULTIPLY", bl, 0.35), base, (tone[0] * 0.95, tone[1] * 0.60, tone[2] * 0.58))
    base = t.mix(t.math("MULTIPLY", t.attr("red"), 0.85 * blush), base, (tone[0] * 1.0, tone[1] * 0.60, tone[2] * 0.58))
    if flush > 0:
        fl = t.math("MULTIPLY", t.attr("flush"), t.math("MULTIPLY_ADD", t.noise(obj, 60.0, 2.0, 0.5, w=seed + 41), 0.5, 0.75))
        base = t.mix(t.math("MINIMUM", t.math("MULTIPLY", fl, flush), 0.8), base, (tone[0] * 1.0, tone[1] * 0.66, tone[2] * 0.64))
    base = t.mix(t.math("MULTIPLY", t.attr("under"), 0.40), base, (tone[0] * 0.74, tone[1] * 0.60, tone[2] * 0.66))
    if lashline > 0:
        base = t.mix(t.math("MULTIPLY", t.attr("lashline"), lashline), base, (0.035, 0.025, 0.022))
    base = t.mix(t.math("MULTIPLY", t.attr("lid"), 0.30), base, (tone[0] * 0.86, tone[1] * 0.66, tone[2] * 0.66))
    # faint veins: temples, lids
    vn = t.math("ABSOLUTE", t.math("SUBTRACT", t.noise(obj, 160.0, 3.0, 0.5, w=seed + 21, dist=0.6), 0.5))
    vein = t.math("MULTIPLY", t.sstep(0.03, 0.0, vn), t.attr("vein"))
    base = t.mix(t.math("MULTIPLY", vein, 0.22), base, (tone[0] * 0.70, tone[1] * 0.72, tone[2] * 0.95))
    if grease:
        g_s, g_c, g_r = grease
        gd = t.math("DIVIDE", t.vmath("DISTANCE", obj, tuple(g_c)), g_r)
        gm = t.math("MULTIPLY", t.sstep(1.0, 0.3, t.math("ADD", gd, t.math("MULTIPLY", t.noise(obj, 90.0, 3.0, 0.6), 0.6))), g_s)
        base = t.mix(gm, base, (0.05, 0.045, 0.04))
    if stubble > 0:
        sv = t.voronoi(obj, 2600.0, 1.0)
        dots = t.sstep(0.32, 0.2, sv)
        f = t.math("MULTIPLY", t.attr("beard"), t.math("ADD", 0.45, t.math("MULTIPLY", dots, 0.55)))
        base = t.mix(t.math("MULTIPLY", f, stubble), base, stubble_col)
    lipm = t.attr("lip")
    # lips: vertical lines, a darker border, a slightly lighter centre
    lipv = t.lines(ox, 2400.0, 0.25, warp=t.noise(obj, 300.0, 2.0), warp_amt=2.0)
    lipcol = t.mix(t.math("MULTIPLY", lipv, 0.25), lipc, (lipc[0] * 0.75, lipc[1] * 0.7, lipc[2] * 0.72))
    base = t.mix(t.math("MULTIPLY", lipm, 0.88), base, lipcol)
    n2 = t.noise(obj, 420.0, 3.0)
    base = t.mix(1.0, base, t.ramp(n2, [(0.35, (0.95, 0.94, 0.95)), (0.65, (1.03, 1.02, 1.01))]), "MULTIPLY")
    # ---- pores: cells ~0.35 mm, denser and finer round the nose, larger on the cheeks
    pv = t.voronoi(obj, 2100.0, 0.9)
    pv2 = t.voronoi(obj, 4200.0, 0.9)
    pores = t.math("POWER", t.math("MINIMUM", t.math("MULTIPLY", pv, 1.7), 1.0), 0.5)
    pores2 = t.math("POWER", t.math("MINIMUM", t.math("MULTIPLY", pv2, 1.7), 1.0), 0.5)
    pr = t.math("MULTIPLY_ADD", t.attr("tzone"), 0.5, 0.5)
    pmix = t.math("ADD", t.math("MULTIPLY", pores, pr), t.math("MULTIPLY", pores2, t.math("SUBTRACT", 1.0, pr)))
    base = t.mix(t.math("MULTIPLY", t.math("SUBTRACT", 1.0, pmix), 0.30), base, (tone[0] * 0.82, tone[1] * 0.72, tone[2] * 0.70))
    # ---- age lines
    broken = t.sstep(0.38, 0.62, t.noise(obj, 45.0, 2.0, 0.5, w=seed + 31))       # lines come and go along their length
    lines_h = t.math("MULTIPLY", t.lines(t.math("MULTIPLY_ADD", t.noise(obj, 25.0, 2.0), 0.004, oz), 1250.0, 0.16), t.attr("fore"))
    lines_h = t.math("MULTIPLY", lines_h, broken)
    cx = t.math("SUBTRACT", ax, 0.0505)
    cz = t.math("SUBTRACT", oz, 0.001)
    ang = t.math("ARCTAN2", cz, cx)
    crow = t.math("MULTIPLY", t.lines(ang, 9.0, 0.18, warp=t.noise(mobj, 60.0, 2.0), warp_amt=2.5), t.attr("crow"))
    neckl = t.math("MULTIPLY", t.lines(t.math("MULTIPLY_ADD", t.noise(obj, 20.0, 2.0), 0.006, oz), 380.0, 0.10), t.attr("neck"))
    fine = t.math("MULTIPLY", t.lines(t.math("ADD", ox, t.math("MULTIPLY", oz, 0.6)), 1800.0, 0.08,
                                     warp=t.noise(obj, 80.0, 3.0), warp_amt=6.0), t.math("ADD", t.attr("under"), t.attr("crow")))
    wr = t.math("ADD", t.math("ADD", lines_h, crow), t.math("ADD", t.math("MULTIPLY", neckl, 0.6), t.math("MULTIPLY", fine, 0.5)))
    wr = t.math("MULTIPLY", wr, 0.06 + 0.94 * age ** 1.5)
    base = t.mix(t.math("MULTIPLY", wr, 0.18), base, (tone[0] * 0.78, tone[1] * 0.66, tone[2] * 0.64))
    # ---- roughness: oily T-zone, drier cheeks, glossy lips
    rough = t.math("MULTIPLY_ADD", t.math("SUBTRACT", n1, 0.5), 0.18, 0.43)
    rough = t.math("MULTIPLY_ADD", t.math("SUBTRACT", n2, 0.5), 0.12, rough)
    rough = t.math("MULTIPLY_ADD", t.attr("tzone"), -0.14 * oily, rough)
    rough = t.math("MULTIPLY_ADD", lipm, -0.18, rough)
    rough = t.math("MULTIPLY_ADD", t.math("SUBTRACT", 1.0, pmix), 0.14, rough)
    rough = t.math("MULTIPLY_ADD", t.attr("beard"), 0.08 * stubble, rough)
    # ---- height: pores, the skin's micro-relief grid (~1.5 mm cells), wrinkles, lip lines, fine relief
    micro = t.noise(obj, 1500.0, 2.0)
    grid = t.voronoi(obj, 650.0, 1.0, feature="DISTANCE_TO_EDGE")
    hgt = t.math("MULTIPLY", pmix, 0.9 * pore)
    hgt = t.math("MULTIPLY_ADD", t.sstep(0.0, 0.10, grid), 0.35, hgt)
    hgt = t.math("MULTIPLY_ADD", micro, 0.25, hgt)
    hgt = t.math("MULTIPLY_ADD", wr, -1.6, hgt)
    hgt = t.math("MULTIPLY_ADD", t.math("MULTIPLY", lipv, lipm), -0.8, hgt)
    disp = None
    if displace:
        dn = t.node("ShaderNodeDisplacement", Midlevel=0.5, Scale=0.00007)
        t.set(dn, "Height", hgt)
        disp = dn.outputs[0]
        m.displacement_method = "BOTH"
    bump = t.node("ShaderNodeBump", Strength=0.32, Distance=0.00025)
    t.set(bump, "Height", hgt)
    b = t.bsdf(Base_Color=base, Roughness=rough, Normal=bump.outputs["Normal"])
    b.subsurface_method = "RANDOM_WALK_SKIN"
    b.inputs["Subsurface Weight"].default_value = 1.0
    thin = t.attr("thin")
    rad = t.mix(thin, (1.0, 0.40, 0.22), (1.35, 0.42, 0.20))
    rad = t.mix(t.math("MULTIPLY", t.attr("tzone"), 0.5), rad, (0.75, 0.34, 0.2))
    t.link(rad, b.inputs["Subsurface Radius"])
    t.link(t.math("MULTIPLY_ADD", thin, 0.0012 * sss, 0.0024 * sss), b.inputs["Subsurface Scale"])
    b.inputs["Subsurface IOR"].default_value = 1.4
    b.inputs["Subsurface Anisotropy"].default_value = 0.8
    b.inputs["Specular IOR Level"].default_value = 0.6
    b.inputs["IOR"].default_value = 1.4
    # oily sheen and peach fuzz
    t.link(t.math("ADD", t.math("MULTIPLY", t.attr("tzone"), 0.35 * oily), t.math("MULTIPLY", lipm, 0.35)), b.inputs["Coat Weight"])
    b.inputs["Coat Roughness"].default_value = 0.22
    b.inputs["Coat IOR"].default_value = 1.38
    b.inputs["Sheen Weight"].default_value = fuzz
    b.inputs["Sheen Roughness"].default_value = 0.35
    b.inputs["Sheen Tint"].default_value = (*lerp3(tone, (1, 1, 1), 0.6), 1.0)
    t.output(b, disp)
    return m


# ================================================================== generic PBR materials
def fabric(name, col, rough=0.85, sheen=0.5, weave=900.0, fuzz=0.25, pattern=None, kind="plain", col2=None):
    """Cloth with a real weave: plain (crossed threads), twill (diagonal ribs), canvas (coarse),
    felt (no weave, fibres) or knit (V stitches in columns, as on a jumper or a scarf); thread-to-thread
    colour variation, sheen and fibre fuzz. pattern: optional (col2, scale, axis) stripes."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    obj = t.coords("Object")
    ox, oy, oz = t.xyz(obj)
    col = tuple(col)
    nz = t.noise(obj, 40.0, 4.0)
    # threads: u along x+y (round the body), v along z
    u = t.math("ADD", ox, t.math("MULTIPLY", oy, 0.7))
    v = oz
    if kind == "twill":
        a = t.math("ADD", u, v)
        th1 = t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", a, weave)))
        th2 = t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", v, weave * 2.2)))
        wv = t.math("MAXIMUM", t.math("POWER", th1, 0.6), t.math("MULTIPLY", th2, 0.35))
    elif kind == "felt":
        wv = t.noise(obj, weave, 6.0, 0.8)
    elif kind == "ripstop":   # a fine plain weave with a raised grid every ~5 mm
        th1 = t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", u, weave)))
        th2 = t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", v, weave)))
        gu = t.sstep(0.93, 1.0, t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", u, 620.0))))
        gv = t.sstep(0.93, 1.0, t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", v, 620.0))))
        wv = t.math("MAXIMUM", t.math("MULTIPLY", t.math("ADD", th1, th2), 0.35), t.math("MAXIMUM", gu, gv))
    else:
        th1 = t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", u, weave)))
        th2 = t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", v, weave)))
        chk = t.math("GREATER_THAN", t.math("SINE", t.math("MULTIPLY", u, weave * 0.5)), t.math("SINE", t.math("MULTIPLY", v, weave * 0.5)))
        wv = t.math("ADD", t.math("MULTIPLY", th1, chk), t.math("MULTIPLY", th2, t.math("SUBTRACT", 1.0, chk)))
        wv = t.math("POWER", wv, 0.7)
        if kind == "canvas":
            wv = t.math("MULTIPLY_ADD", t.noise(obj, weave * 0.25, 2.0), 0.4, wv)
    tv = t.noise(t.combine(t.math("MULTIPLY", u, weave * 0.5), v, oy), 1.0, 1.0)    # thread-to-thread colour
    c = t.mix(1.0, col, t.ramp(nz, [(0.3, (0.90, 0.90, 0.90)), (0.7, (1.05, 1.05, 1.05))]), "MULTIPLY")
    c = t.mix(1.0, c, t.ramp(tv, [(0.3, (0.92, 0.92, 0.92)), (0.7, (1.04, 1.04, 1.04))]), "MULTIPLY")
    c = t.mix(1.0, c, t.ramp(wv, [(0.0, (0.86, 0.86, 0.86)), (1.0, (1.03, 1.03, 1.03))]), "MULTIPLY")
    if pattern:
        col2, sc_, axis = pattern
        st = t.node("ShaderNodeTexWave", _wave_type="BANDS", _bands_direction=axis, _wave_profile="SIN", Scale=sc_)
        t.set(st, "Vector", obj)
        c2 = t.mix(1.0, tuple(col2), t.ramp(tv, [(0.3, (0.90, 0.90, 0.90)), (0.7, (1.05, 1.05, 1.05))]), "MULTIPLY")
        c = t.mix(t.sstep(0.56, 0.68, st.outputs["Fac"]), c, c2)
    fz = t.noise(obj, 2200.0, 3.0)
    bump = t.node("ShaderNodeBump", Strength=0.22, Distance=0.0004)
    t.set(bump, "Height", t.math("MULTIPLY_ADD", fz, fuzz * 0.6, t.math("MULTIPLY_ADD", nz, fuzz * 0.3, wv)))
    b = t.bsdf(Base_Color=c, Roughness=t.math("MULTIPLY_ADD", wv, -0.08, rough), Normal=bump.outputs["Normal"])
    b.inputs["Sheen Weight"].default_value = sheen
    b.inputs["Sheen Roughness"].default_value = 0.45
    b.inputs["Specular IOR Level"].default_value = 0.35
    t.output(b)
    return m


def knit(name, col, rough=0.9, stitch=0.0045, sheen=0.7, col2=None, rib=False):
    """Knitted wool on a surface carrying a (ku, kv) attribute (ku round the knit's length, kv across
    it, metres): rows of V stitches (each a pair of slanted loops), fuzzy fibres, sheen. The loops are
    also displacement, so silhouettes show the stitches."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    ku = t.attr("ku")
    kv = t.attr("kv")
    obj = t.coords("Object")
    # stitch grid: columns along kv (width stitch), rows along ku (height 0.8 stitch)
    cu = t.math("DIVIDE", kv, stitch)
    cv = t.math("DIVIDE", ku, stitch * 0.8)
    fu = t.math("FRACT", cu)
    fv = t.math("FRACT", cv)
    # a V: two loops leaning left / right in each half of the column
    side = t.math("SUBTRACT", fu, 0.5)
    lean = t.math("MULTIPLY", t.math("ABSOLUTE", side), 1.0)
    dv = t.math("SUBTRACT", fv, t.math("MULTIPLY_ADD", lean, 0.9, 0.05))
    dv = t.math("SUBTRACT", dv, t.math("FLOOR", dv))
    loop = t.math("MULTIPLY", t.math("SINE", t.math("MULTIPLY", dv, math.pi)), 1.0)
    edge = t.math("SINE", t.math("MULTIPLY", t.math("ABSOLUTE", side), math.pi * 2.0))
    edge = t.math("ABSOLUTE", edge)
    h = t.math("MULTIPLY", t.math("POWER", loop, 0.7), t.math("POWER", edge, 0.5))
    if rib:
        h = t.math("MULTIPLY", h, t.math("MULTIPLY_ADD", t.math("ABSOLUTE", t.math("SINE", t.math("MULTIPLY", cu, math.pi * 0.5))), 0.5, 0.5))
    fuzzn = t.noise(obj, 1800.0, 4.0, 0.7)
    fib = t.noise(t.combine(t.math("MULTIPLY", cu, 9.0), t.math("MULTIPLY", cv, 2.0), 0.0), 1.0, 3.0)
    col = tuple(col)
    tint = t.noise(obj, 30.0, 2.0)
    c = t.mix(1.0, col, t.ramp(h, [(0.0, (0.55, 0.55, 0.55)), (0.6, (0.95, 0.95, 0.95)), (1.0, (1.06, 1.06, 1.06))]), "MULTIPLY")
    c = t.mix(1.0, c, t.ramp(fib, [(0.3, (0.9, 0.9, 0.9)), (0.7, (1.05, 1.05, 1.05))]), "MULTIPLY")
    c = t.mix(1.0, c, t.ramp(tint, [(0.3, (0.94, 0.94, 0.94)), (0.7, (1.04, 1.04, 1.04))]), "MULTIPLY")
    hh = t.math("MULTIPLY_ADD", fuzzn, 0.15, t.math("MULTIPLY_ADD", fib, 0.12, h))
    dn = t.node("ShaderNodeDisplacement", Midlevel=0.4, Scale=stitch * 0.28)
    t.set(dn, "Height", hh)
    m.displacement_method = "BOTH"
    bump = t.node("ShaderNodeBump", Strength=0.5, Distance=stitch * 0.15)
    t.set(bump, "Height", hh)
    b = t.bsdf(Base_Color=c, Roughness=rough, Normal=bump.outputs["Normal"])
    b.inputs["Sheen Weight"].default_value = sheen
    b.inputs["Sheen Roughness"].default_value = 0.5
    b.inputs["Specular IOR Level"].default_value = 0.3
    b.inputs["Subsurface Weight"].default_value = 0.15
    b.inputs["Subsurface Scale"].default_value = 0.002
    t.output(b, dn.outputs[0])
    return m


def pbr(name, col, rough=0.5, metal=0.0, bump=0.15, scale=300.0, scratches=0.0, emit=None, emit_strength=0.0, coat=0.0,
        transmission=0.0, ior=1.45, alpha=1.0, grain=0.0):
    """Leather, metal, plastic, stone: noise roughness variation, an optional micro bump, scratches and
    (grain > 0) a leather grain of fine cells."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    obj = t.coords("Object")
    nz = t.node("ShaderNodeTexNoise", Scale=scale, Detail=6.0, Roughness=0.6)
    t.set(nz, "Vector", obj)
    r = t.math("MULTIPLY_ADD", t.math("SUBTRACT", nz.outputs["Fac"], 0.5), 0.25 * max(rough, 0.2), rough)
    col = tuple(col)
    c = t.mix(1.0, col, t.ramp(nz.outputs["Fac"], [(0.35, (0.9, 0.9, 0.9)), (0.65, (1.05, 1.05, 1.05))]), "MULTIPLY")
    h = nz.outputs["Fac"]
    if grain > 0:
        gv = t.voronoi(obj, scale * 6.0, 1.0, feature="DISTANCE_TO_EDGE")
        gr = t.sstep(0.0, 0.08, gv)
        h = t.math("MULTIPLY_ADD", gr, grain, h)
        c = t.mix(t.math("MULTIPLY", t.math("SUBTRACT", 1.0, gr), 0.3 * grain), c, tuple(x * 0.6 for x in col))
        r = t.math("MULTIPLY_ADD", gr, -0.06 * grain, r)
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
    """Clear glass, transparent to shadow rays (lenses, the cornea, water films)."""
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


def coated_lens(name, tint=(1, 1, 1), refl=0.35, rough=0.02):
    """A thin, anti-reflection coated lens or visor: mostly see-through (tinted), a faint reflection
    that grows toward grazing angles; transparent to shadow rays."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    tr = t.node("ShaderNodeBsdfTransparent")
    t.set(tr, "Color", tuple(tint))
    gl = t.node("ShaderNodeBsdfGlossy", Roughness=rough)
    lw = t.node("ShaderNodeLayerWeight", Blend=0.12)
    mx = t.node("ShaderNodeMixShader")
    t.link(t.math("MULTIPLY_ADD", lw.outputs["Fresnel"], refl, 0.01), mx.inputs[0])
    t.link(tr.outputs[0], mx.inputs[1])
    t.link(gl.outputs[0], mx.inputs[2])
    lp = t.node("ShaderNodeLightPath")
    tr2 = t.node("ShaderNodeBsdfTransparent")
    t.set(tr2, "Color", tuple(tint))
    mx2 = t.node("ShaderNodeMixShader")
    t.link(lp.outputs["Is Shadow Ray"], mx2.inputs[0])
    t.link(mx.outputs[0], mx2.inputs[1])
    t.link(tr2.outputs[0], mx2.inputs[2])
    t.output(mx2)
    return m


# ================================================================== hair shader
def hair_material(name, melanin=0.5, redness=0.4, tint=None, rough=0.32, grey=0.0, direct=None, attr_color=None,
                  random_color=0.12, tip_light=0.18, root_dark=0.08):
    """Principled hair (Chiang). melanin / redness (lighter toward the tips by tip_light, darker at the
    root by root_dark), or a direct colour (direct=(r,g,b)), or a per-curve colour attribute
    (attr_color="color"). grey mixes in white fibres."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    h = t.node("ShaderNodeBsdfHairPrincipled")
    h.model = "CHIANG"
    info = t.node("ShaderNodeHairInfo")
    icp = info.outputs["Intercept"]
    if attr_color or direct:
        h.parametrization = "COLOR"
        base = t.attr(attr_color, "Color") if attr_color else tuple(direct)
        dark = t.mix(1.0, base, (1 - root_dark * 2,) * 3, "MULTIPLY")
        light = t.mix(1.0, base, (1 + tip_light,) * 3, "MULTIPLY")
        col = t.mix(t.sstep(0.0, 0.25, icp), dark, base)
        col = t.mix(t.sstep(0.55, 1.0, icp), col, light)
        t.link(col, h.inputs["Color"])
    else:
        h.parametrization = "MELANIN"
        mel = t.math("MULTIPLY", melanin, t.math("SUBTRACT", 1.0 + root_dark, t.math("MULTIPLY", t.sstep(0.05, 1.0, icp), tip_light + root_dark)))
        t.link(t.math("MINIMUM", mel, 1.0), h.inputs["Melanin"])
        h.inputs["Melanin Redness"].default_value = redness
        if tint:
            h.inputs["Tint"].default_value = (*tint, 1.0)
        h.inputs["Random Color"].default_value = random_color
    h.inputs["Roughness"].default_value = rough
    h.inputs["Radial Roughness"].default_value = 0.38
    h.inputs["Coat"].default_value = 0.12
    h.inputs["Random Roughness"].default_value = 0.25
    shader = h
    if grey > 0:
        g = t.node("ShaderNodeBsdfHairPrincipled")
        g.parametrization = "MELANIN"
        g.inputs["Melanin"].default_value = 0.03
        g.inputs["Roughness"].default_value = rough + 0.05
        g.inputs["Random Color"].default_value = 0.2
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


def eye_materials(iris_col, seed=0, name="Eye", glow_iris=None, slit=0.0, pupil=0.34, sclera=(0.80, 0.76, 0.72), iris_size=0.0060):
    """Sclera and iris on one surface (painted by distance from the visual axis), and the cornea.
    slit > 0 narrows the pupil horizontally (a fox's vertical slit)."""
    m = bpy.data.materials.new(name)
    t = NT(m)
    obj = t.coords("Object")
    x, y, z = t.xyz(obj)
    r = t.math("SQRT", t.math("MULTIPLY_ADD", x, x, t.math("MULTIPLY", z, z)))
    front = t.math("LESS_THAN", y, 0.0)
    rr = t.math("DIVIDE", r, iris_size)
    ang = t.math("ARCTAN2", z, x)
    fv = t.combine(t.math("MULTIPLY", t.math("SINE", ang), 4.0), t.math("MULTIPLY", t.math("COSINE", ang), 4.0),
                   t.math("MULTIPLY_ADD", rr, 1.2, float(seed)))
    fn = t.noise(fv, 3.0, 8.0, 0.7)
    streak = t.noise(t.combine(t.math("MULTIPLY", ang, 18.0), t.math("MULTIPLY", rr, 0.8), float(seed)), 1.0, 3.0)
    crypt = t.voronoi(t.combine(t.math("MULTIPLY", ang, 3.0), t.math("MULTIPLY", rr, 2.5), float(seed)), 2.0, 1.0)
    ic = tuple(iris_col)
    light = tuple(min(1.0, c * 2.0 + 0.05) for c in ic)
    dark = tuple(c * 0.3 for c in ic)
    fib = t.ramp(t.math("MULTIPLY_ADD", streak, 0.5, t.math("MULTIPLY", fn, 0.5)), [(0.3, dark), (0.5, ic), (0.68, light)])
    iris = t.mix(t.math("MULTIPLY", t.sstep(0.25, 0.08, crypt), 0.5), fib, dark)                         # crypts
    # the collarette: a lighter, ragged ring round the pupil zone
    coll = t.math("MULTIPLY_ADD", t.noise(fv, 2.0, 2.0), 0.15, 0.48)
    iris = t.mix(t.math("MULTIPLY", t.sstep(0.09, 0.0, t.math("ABSOLUTE", t.math("SUBTRACT", rr, coll))), 0.45), iris, light)
    # the limbal ring: a soft dark band at the iris edge
    limb = t.sstep(0.80, 0.98, rr)
    iris = t.mix(t.math("MULTIPLY", limb, 0.85), iris, (0.010, 0.009, 0.008))
    if slit > 0:
        rp = t.math("SQRT", t.math("MULTIPLY_ADD", t.math("MULTIPLY", x, 1.0 / (1.0 - slit)), t.math("MULTIPLY", x, 1.0 / (1.0 - slit)),
                                   t.math("MULTIPLY", z, z)))
        rrp = t.math("DIVIDE", rp, iris_size)
    else:
        rrp = rr
    pup = t.sstep(pupil + 0.015, pupil - 0.015, rrp)
    iris = t.mix(pup, iris, (0.002, 0.002, 0.002))
    # sclera: off-white, pinker toward the corners, with faint veins out at the periphery
    side = t.sstep(-0.006, 0.004, y)
    scl = t.mix(side, sclera, (sclera[0] * 0.95, sclera[1] * 0.72, sclera[2] * 0.68))
    vn = t.math("ABSOLUTE", t.math("SUBTRACT", t.noise(obj, 700.0, 4.0, 0.55, dist=0.8, w=seed + 2), 0.5))
    vmask = t.math("MULTIPLY", t.sstep(0.025, 0.0, vn), t.sstep(0.0085, 0.0115, r))
    scl = t.mix(t.math("MULTIPLY", vmask, 0.55), scl, (0.55, 0.12, 0.10))
    in_iris = t.math("MULTIPLY", front, t.sstep(1.03, 0.99, rr))
    col = t.mix(in_iris, scl, iris)
    b = t.bsdf(Base_Color=col, Roughness=0.35)
    b.inputs["Subsurface Weight"].default_value = 0.25
    b.inputs["Subsurface Scale"].default_value = 0.0012
    # a wet film over the sclera (the cornea covers the iris)
    t.link(t.math("SUBTRACT", 1.0, in_iris), b.inputs["Coat Weight"])
    b.inputs["Coat Roughness"].default_value = 0.04
    b.inputs["Coat IOR"].default_value = 1.34
    if glow_iris:
        b.inputs["Emission Color"].default_value = (*glow_iris, 1.0)
        t.link(t.math("MULTIPLY", in_iris, t.math("SUBTRACT", 1.0, pup)), b.inputs["Emission Strength"])
    t.output(b)
    c = glass(name + "Cornea", (1, 1, 1), 0.0, 1.376)
    return m, c


def make_eye(name, center, look_at, R, iris_col, seed=0, glow_iris=None, slit=0.0, pupil=0.34, iris_r=0.0062, iris_size=0.0060):
    """An eyeball (sclera with a recessed iris) and a cornea cap, turned to look at look_at."""
    verts, faces = _sphere(R, 72, 48)
    rad = np.sqrt(verts[:, 0] ** 2 + verts[:, 2] ** 2)
    lim = iris_r
    inside = (verts[:, 1] < 0) & (rad < lim)
    yplane = -(R - 0.0027) - 0.0007 * (1 - (rad / lim) ** 2)
    verts[inside, 1] = np.maximum(verts[inside, 1], yplane[inside])
    m_eye, m_cor = eye_materials(iris_col, seed, name + "Mat", glow_iris, slit=slit, pupil=pupil, iris_size=iris_size)
    eye = make_mesh(name, verts, faces, m_eye)
    Rc, cy = 0.0078, -(R - 0.0062)
    cv, cf = _sphere(Rc, 56, 28)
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


def eye_wet(head, side, tone, rng=None):
    """The wet details round one eye (side 1 left, -1 right): the tear meniscus along the lower lid
    margin (a thin water tube between the lid and the eyeball), a fainter one under the upper lid, and
    the pink caruncle in the inner corner."""
    from portraitkit import tube
    e, R = head.eye, head.R_eye
    f = head.fissure
    water = glass("TearFilm", (1.0, 1.0, 1.0), 0.0, 1.336)
    x0, x1 = f["inner"][0], f["outer"][0]
    out = []
    for upper, r_t in ((False, 0.00032), (True, 0.00018)):
        c, r = (head.cu, head.ru) if upper else (head.cl, head.rl)
        xs = np.linspace(x0 * 0.80, x1 * 0.96, 40)
        zs = c[1] + np.sqrt(np.maximum(r * r - (xs - c[0]) ** 2, 0)) * (1 if upper else -1)
        zs = zs + (-0.00035 if upper else 0.00030)
        dy2 = (R + 0.00012) ** 2 - xs ** 2 - zs ** 2
        ys = e[1] - np.sqrt(np.maximum(dy2, 1e-8))
        pts = np.column_stack([(e[0] + xs) * side, ys, e[2] + zs])
        rad = r_t * np.sin(np.linspace(0.15, math.pi - 0.15, 40)) ** 0.5
        out.append(tube(f"Tear{'U' if upper else 'L'}{side}", pts, rad, water, n=8))
    # caruncle
    cm = bpy.data.materials.new("Caruncle")
    t = NT(cm)
    nz = t.noise(t.coords("Object"), 3000.0, 3.0)
    col = t.mix(1.0, (tone[0] * 0.95, tone[1] * 0.45, tone[2] * 0.45),
                t.ramp(nz, [(0.3, (0.85, 0.85, 0.85)), (0.7, (1.1, 1.05, 1.05))]), "MULTIPLY")
    b = t.bsdf(Base_Color=col, Roughness=0.3)
    b.inputs["Subsurface Weight"].default_value = 0.6
    b.inputs["Subsurface Scale"].default_value = 0.001
    b.inputs["Coat Weight"].default_value = 1.0
    b.inputs["Coat Roughness"].default_value = 0.05
    t.output(b)
    xi, zi = f["inner"][0] + 0.0021, f["inner"][1] + 0.0002
    yi = e[1] - math.sqrt(max((R + 0.0002) ** 2 - xi ** 2 - zi ** 2, 1e-8))
    bpy.ops.mesh.primitive_uv_sphere_add(radius=1.0, segments=24, ring_count=12,
                                         location=((e[0] + xi) * side, yi + 0.0002, e[2] + zi))
    ob = bpy.context.active_object
    ob.name = f"Caruncle{side}"
    ob.scale = (0.0021, 0.0011, 0.0017)
    ob.data.materials.append(cm)
    bpy.ops.object.shade_smooth()
    out.append(ob)
    return out


# ================================================================== studio
def studio(target, accent, dist=1.15, lens=85, fstop=2.8, res=1024, samples=96, cam_height=0.02, yaw=0.0, key=1.0,
           rim=1.0, threads=3, exposure=-0.25, look="AgX - Medium High Contrast", hair_light=1.0, fill=1.0):
    """A portrait studio: an 85 mm lens at f/2.8; a large rectangular softbox key high on the
    character's right; a broad bounce fill on the other side and a weaker one low in front (a
    clamshell reflector); a hair light from behind and above; two narrow accent strips behind (the
    character's colour); a dim grey surround. Transparent film, AgX."""
    sc = bpy.context.scene
    tgt = Vector(target)
    cd = bpy.data.cameras.new("Cam")
    cd.lens = lens
    cd.sensor_width = 36
    cd.dof.use_dof = True
    cd.dof.aperture_fstop = fstop
    cd.dof.aperture_blades = 9
    cd.dof.aperture_ratio = 1.0
    cd.clip_start = 0.05
    cam = bpy.data.objects.new("Cam", cd)
    sc.collection.objects.link(cam)
    a = math.radians(yaw)
    cam.location = tgt + Vector((-math.sin(a) * dist, -math.cos(a) * dist, cam_height))
    cam.rotation_mode = "QUATERNION"
    cam.rotation_quaternion = (tgt - cam.location).to_track_quat("-Z", "Y")
    sc.camera = cam

    def area(nm, direction, d, energy, col, sx, sy=None, spread=180.0):
        ld = bpy.data.lights.new(nm, "AREA")
        ld.energy = energy
        ld.color = col
        ld.shape = "RECTANGLE"
        ld.size = sx
        ld.size_y = sy or sx
        ld.spread = math.radians(spread)
        ob = bpy.data.objects.new(nm, ld)
        sc.collection.objects.link(ob)
        ob.location = tgt + Vector(direction).normalized() * d
        ob.rotation_mode = "QUATERNION"
        ob.rotation_quaternion = (tgt - ob.location).to_track_quat("-Z", "Y")
        return ob

    area("Key", (-0.78, -0.62, 0.50), 1.45, 38.0 * key, (1.0, 0.975, 0.95), 0.95, 1.25)
    area("Fill", (0.95, -0.55, 0.02), 1.7, 4.5 * key * fill, (0.97, 0.98, 1.0), 1.8, 1.8)
    area("Clamshell", (0.05, -0.85, -0.55), 1.3, 2.0 * key * fill, (1.0, 0.96, 0.92), 1.2, 0.5)
    area("HairLight", (0.30, 0.75, 0.95), 1.15, 12.0 * key * hair_light, (1.0, 0.98, 0.95), 0.35, 0.6, spread=90.0)
    area("RimL", (-0.60, 1.0, 0.30), 1.2, 4.5 * rim, accent, 0.16, 0.9, spread=40.0)
    area("RimR", (0.45, 1.0, 0.30), 1.2, 1.2 * rim, accent, 0.16, 0.9, spread=30.0)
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
    rmp.color_ramp.elements[0].color = (0.06, 0.06, 0.065, 1)
    rmp.color_ramp.elements[1].color = (0.24, 0.24, 0.25, 1)
    links.new(rmp.outputs[0], bg.inputs[0])
    bg.inputs[1].default_value = 0.22
    c = sc.cycles
    sc.render.engine = "CYCLES"
    c.device = "CPU"
    c.samples = samples
    c.seed = 7
    c.use_adaptive_sampling = True
    c.adaptive_threshold = 0.012
    c.use_denoising = True
    c.denoiser = "OPENIMAGEDENOISE"
    c.denoising_input_passes = "RGB_ALBEDO_NORMAL"
    c.max_bounces = 12
    c.diffuse_bounces = 4
    c.glossy_bounces = 4
    c.transmission_bounces = 12
    c.transparent_max_bounces = 32
    c.caustics_reflective = False
    c.caustics_refractive = False
    c.blur_glossy = 0.5
    c.dicing_rate = 1.0
    c.max_subdivisions = 5
    c.use_auto_tile = True
    c.tile_size = 512
    c.dicing_camera = cam
    sc.render.threads_mode = "FIXED"
    sc.render.threads = threads
    sc.render.resolution_x = res
    sc.render.resolution_y = res
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = True
    sc.render.filter_size = 1.5
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.image_settings.color_depth = "16"
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.exposure = exposure
    try:
        sc.view_settings.look = look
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


# ================================================================== the photographic finish
def _lanczos_down(img, f=2, a=3):
    """Downsamples (H, W, C) by the integer factor f with a separable Lanczos-a filter."""
    taps = np.arange(-a * f + 1, a * f + 1)            # sample offsets round the output centre
    x = (taps - (f - 1) / 2) / f
    k = np.sinc(x) * np.sinc(x / a)
    k /= k.sum()

    def axis_down(arr, ax):
        n = arr.shape[ax]
        pad = [(0, 0)] * arr.ndim
        pad[ax] = (a * f, a * f)
        p = np.pad(arr, pad, mode="edge")
        out = 0.0
        m = n // f
        for w, t in zip(k, taps):
            idx = np.arange(m) * f + t + a * f
            out = out + w * np.take(p, idx, axis=ax)
        return out
    return axis_down(axis_down(img, 0), 1)


def _srgb_to_lin(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _lin_to_srgb(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055)


def _shift(ch, s):
    """Samples ch (H, W) at radially scaled coordinates (1 + s) round the centre, bilinear."""
    H, W = ch.shape
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float64)
    cy, cx = (H - 1) / 2, (W - 1) / 2
    sy = cy + (yy - cy) / (1 + s)
    sx = cx + (xx - cx) / (1 + s)
    x0 = np.clip(np.floor(sx).astype(int), 0, W - 2)
    y0 = np.clip(np.floor(sy).astype(int), 0, H - 2)
    fx = np.clip(sx - x0, 0, 1)
    fy = np.clip(sy - y0, 0, 1)
    return (ch[y0, x0] * (1 - fx) * (1 - fy) + ch[y0, x0 + 1] * fx * (1 - fy) + ch[y0 + 1, x0] * (1 - fx) * fy
            + ch[y0 + 1, x0 + 1] * fx * fy)


def write_png(path, rgba8):
    """A plain RGBA 8-bit PNG (Paeth-filtered rows, zlib level 9): deterministic."""
    H, W, _ = rgba8.shape
    a = rgba8.astype(np.int16)
    left = np.zeros_like(a)
    left[:, 1:] = a[:, :-1]
    up = np.zeros_like(a)
    up[1:] = a[:-1]
    ul = np.zeros_like(a)
    ul[1:, 1:] = a[:-1, :-1]
    p = left + up - ul
    pa, pb, pc = np.abs(p - left), np.abs(p - up), np.abs(p - ul)
    pred = np.where((pa <= pb) & (pa <= pc), left, np.where(pb <= pc, up, ul))
    filt = ((a - pred) % 256).astype(np.uint8)
    raw = np.concatenate([np.full((H, 1), 4, dtype=np.uint8), filt.reshape(H, W * 4)], axis=1).tobytes()

    def chunk(kind, data):
        c = struct.pack(">I", len(data)) + kind + data
        return c + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 6, 0, 0, 0)) \
        + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def finish(src, out, size=512, grain=0.008, ca=0.0009, seed=0):
    """The photographic finish: reads the 16-bit render src (display-referred, straight alpha),
    filters it down to size x size (Lanczos-3 in linear light on premultiplied colour), adds a faint
    lateral chromatic aberration (red out, blue in, by ca of the radius, only where the bust is fully
    opaque) and fine luminance grain on the colour, and writes an 8-bit RGBA PNG. The alpha is only
    filtered, never shifted or grained, so the background stays clean."""
    im = bpy.data.images.load(str(src))
    im.colorspace_settings.name = "Non-Color"
    im.alpha_mode = "STRAIGHT"
    W, H = im.size
    px = np.empty(W * H * 4, dtype=np.float32)
    im.pixels.foreach_get(px)
    bpy.data.images.remove(im)
    img = px.reshape(H, W, 4)[::-1].astype(np.float64)
    a = img[:, :, 3:4]
    lin = _srgb_to_lin(img[:, :, :3]) * a
    if ca > 0:
        # only inside: where the alpha (eroded by 3 px) is solid
        e = img[:, :, 3].copy()
        for _ in range(3):
            e = np.minimum.reduce([e, np.roll(e, 1, 0), np.roll(e, -1, 0), np.roll(e, 1, 1), np.roll(e, -1, 1)])
        wgt = np.clip((e - 0.97) / 0.03, 0, 1)
        r_ = _shift(lin[:, :, 0], ca)
        b_ = _shift(lin[:, :, 2], -ca)
        lin[:, :, 0] = lin[:, :, 0] * (1 - wgt) + r_ * wgt
        lin[:, :, 2] = lin[:, :, 2] * (1 - wgt) + b_ * wgt
    f = max(1, W // size)
    pre = np.concatenate([lin, a], axis=2)
    small = _lanczos_down(pre, f) if f > 1 else pre
    al = np.clip(small[:, :, 3], 0.0, 1.0)
    rgb = np.clip(small[:, :, :3], 0.0, None) / np.maximum(al, 1e-6)[:, :, None]
    rgb = np.where(al[:, :, None] > 1e-4, rgb, 0.0)
    disp = _lin_to_srgb(rgb)
    if grain > 0:
        rng = np.random.default_rng(seed)
        n = rng.normal(0.0, 1.0, disp.shape[:2])
        n = n * 0.75 + 0.25 * (np.roll(n, 1, 0) + np.roll(n, 1, 1)) * 0.5     # a touch of grain clumping
        lum = disp.mean(axis=2)
        amp = grain * (0.35 + 1.3 * lum * (1 - lum))                              # strongest in the mid-tones
        chroma = rng.normal(0.0, 0.25, disp.shape)
        disp = disp + (n * amp)[:, :, None] * (1.0 + chroma)
    disp = np.clip(disp, 0.0, 1.0)
    out8 = np.empty(disp.shape[:2] + (4,), dtype=np.uint8)
    out8[:, :, :3] = np.round(disp * 255.0).astype(np.uint8)
    out8[:, :, 3] = np.round(al * 255.0).astype(np.uint8)
    out8[out8[:, :, 3] == 0, :3] = 0
    write_png(str(out), out8)
