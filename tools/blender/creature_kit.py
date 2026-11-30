"""creature_kit — reusable Blender helpers for the detailed creature models (spec v4.2 §6.1).

Used by gen_creatures.py (v1-v3 archetypes) and gen_v4_lyra.py (Lyra archetypes); new species (v4.2 T6)
build their archetypes with the same calls so every creature has the same quality.

A model is a set of named PARTS (one Blender object each, origin = pivot). Parts are made of PIECES:
smooth organic primitives (metaball blobs, lofted tubes, lathes, thick sheets, eyes, horns ...).
finish() then UV-packs every part into one atlas, bakes the procedural materials with Cycles
(albedo + tangent normal, one image each, shared by all materials), bakes ambient occlusion into the
vertex colours, and writes creature_<name>.glb plus a light creature_<name>_lod.glb (one merged Body,
wings kept apart so they still flap, no images: the game reuses the near model's textures).

    import creature_kit as K
    K.begin("creature_beetle", seed=3)
    K.mat("Skin", K.chitin(), rough=0.35)          # tinted with the species colour in the game
    K.mat("Glow", K.glow_veins(), glow=True)       # the emissive accent (species glow colour)
    K.mat("Dark", K.keratin((0.08, 0.06, 0.05)), rough=0.4)   # any other name keeps its baked colour
    body = K.Part("Body")
    body.blob([K.ellip((0, 0, 0.8), 0.7, (1, 1.5, 0.6)), K.ball((0, -1, 0.7), 0.4)], "Skin", res=0.03, tris=2000)
    leg = K.Part("Leg_0", pivot=hip)
    leg.limb([hip, knee, ankle, foot], [0.08, 0.06, 0.04, 0.02], "Dark", style="chitin")
    K.finish(tex=512, ground=True)

Conventions (as before): metres, +Z up, the creature looks along Blender -Y (Godot +Z), feet/base at
z = 0. Animated parts keep the names the game drives (game/scripts/creatures/creature.gd):
Leg_0..Leg_n swing about local X, Wing_L / Wing_R flap about the forward axis, Head turns about Z,
Pulse breathes (uniform scale about its origin).
Materials (the ModelLib.tinted rule, applied with textures by game/scripts/creatures/creature_look.gd):
names starting with "Skin" take the species colour (their baked albedo is a light, nearly grey pattern
that the colour multiplies: "Skin", "SkinWing", "SkinFin" ... may have different recipes), names starting
with "Glow" take the glow colour and emit (the atlas becomes the emission texture), every other name
keeps its baked colour. Every material is one more draw call per part: use few. Vertex colour = AO.
Fixed seeds: running a generator again writes the same files.

API (see each docstring)
  begin(name, seed)                 new model;  finish(tex=512|1024, ground, budget=8000, lod_tris=1400)
  mat(name, recipe, rough, glow, cavity, bump, alpha)                                material slot
  recipes  skin  scales  chitin  bark  gel  membrane  keratin  stone  glow_veins  eyeball
           compound_eye  petals  flat     (each returns recipe(g) -> (albedo, height); G = node builder)
  Part(name, pivot, uv=1.0, tris=None)  a named object; its piece methods add pieces, lod=False keeps
           a piece (spines, teeth, gills ...) out of the far model; Part.add(obj, lod=...) adds any object
  pieces   tube  lathe  ellipsoid  blob(ball / ellip / capsule / chain)  sheet  petal  membrane_wing
           eye  horn  limb(style "flesh" | "chitin")  block
  utils    groove (ribs / rings along a skeleton)  displace  decimate  tris  surface_points  on_surface
           mirror_x  xform  aim  catmull  resample  frames
The atlas PNGs are written beside the GLB (creature_<name>_albedo.png / _normal.png) with a VRAM-
compressed .import, and the GLB points at them by uri: import once in Godot and they are in place.
"""
import json
import math
import pathlib
import random
import struct
import time

import bpy
import bmesh  # (bpy must be imported first)
from mathutils import Euler, Matrix, Quaternion, Vector, noise

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "assets" / "models" / "creatures"
TAU = math.tau
LOD_TRIS = 1400            # game/tests/test_creature_models_v42.gd: the far model stays <= 1500
REPORT = []                # (name, near tris, lod tris, tex, parts) for the summary

_S = {}                    # the model being built: name, rng, materials, parts


# ================================================================== scene
def begin(name, seed=0):
    """Start a new model: empty scene, fresh material and part registries."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _S.clear()
    _S.update(name=name, rng=random.Random(seed), seed=seed, mats={}, recipes={}, parts=[], t0=time.time())
    return _S["rng"]


def rng():
    return _S["rng"]


def _link(ob):
    bpy.context.scene.collection.objects.link(ob)
    return ob


def V(p):
    return p.copy() if isinstance(p, Vector) else Vector(p)


# ================================================================== materials and bake recipes
def mat(name, recipe, rough=0.6, glow=False, cavity=0.55, bump=1.0, alpha=1.0):
    """Register a material slot. recipe(g) -> (albedo, height) builds the procedural look (see G);
    rough: the exported roughness; glow: emissive (names starting with "Glow" are glow in the game);
    cavity: how much the baked local AO darkens crevices; bump: normal-map strength;
    alpha < 1: a see-through material (jelly bells, slime), exported as alpha blend."""
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    _S["mats"][name] = m
    _S["recipes"][name] = dict(recipe=recipe, rough=rough, glow=glow or name.startswith("Glow"), cavity=cavity, bump=bump,
                               alpha=alpha)
    return m


def _mat(name):
    if name not in _S["mats"]:
        raise KeyError("material %s not registered with K.mat()" % name)
    return _S["mats"][name]


class G:
    """Tiny Cycles node-graph builder for bake recipes. Sockets or plain numbers are accepted
    everywhere; every op returns an output socket."""

    def __init__(self, m):
        m.use_nodes = True
        self.nt = m.node_tree
        for n in list(self.nt.nodes):
            self.nt.nodes.remove(n)
        self.out = self.new("ShaderNodeOutputMaterial")

    def new(self, kind, **props):
        n = self.nt.nodes.new(kind)
        for k, v in props.items():
            setattr(n, k, v)
        return n

    def _set(self, sock, v):
        if isinstance(v, bpy.types.NodeSocket):
            self.nt.links.new(v, sock)
        elif v is not None:
            try:
                sock.default_value = v
            except (TypeError, ValueError):
                if isinstance(v, (int, float)):
                    sock.default_value = (v, v, v, 1.0) if len(sock.default_value) == 4 else (v, v, v)
                elif len(v) == 3 and len(sock.default_value) == 4:
                    sock.default_value = (*v, 1.0)
                else:
                    raise

    @staticmethod
    def _inp(node, name, kind=None):
        for s in node.inputs:
            if s.name == name and s.enabled and (kind is None or s.type == kind):
                return s
        for s in node.inputs:
            if s.name == name:
                return s
        raise KeyError(name)

    @staticmethod
    def _outp(node, name, kind=None):
        names = (name, "Factor") if name == "Fac" else (name,)   # Blender 5 renamed Fac -> Factor
        for nm in names:
            for s in node.outputs:
                if s.name == nm and s.enabled and (kind is None or s.type == kind):
                    return s
        raise KeyError(name)

    # ---------------------------------------------------------- inputs
    def pos(self):
        """Creature-space rest position of the surface (attribute 'cpos', metres)."""
        return self._outp(self.new("ShaderNodeAttribute", attribute_name="cpos"), "Vector")

    def attr(self, name, out="Vector"):
        return self._outp(self.new("ShaderNodeAttribute", attribute_name=name), out)

    def normal(self):
        """Smooth surface normal in creature space (parts are not rotated at rest)."""
        return self._outp(self.new("ShaderNodeNewGeometry"), "Normal")

    def ao(self, dist=0.08, samples=12):
        n = self.new("ShaderNodeAmbientOcclusion", samples=samples, only_local=True)
        self._set(self._inp(n, "Distance"), dist)
        return self._outp(n, "AO")

    def value(self, v):
        n = self.new("ShaderNodeValue")
        n.outputs[0].default_value = v
        return n.outputs[0]

    def rgb(self, c):
        n = self.new("ShaderNodeRGB")
        n.outputs[0].default_value = (*c, 1.0)
        return n.outputs[0]

    # ---------------------------------------------------------- vector / math
    def vmul(self, v, s):
        n = self.new("ShaderNodeVectorMath", operation="MULTIPLY")
        self._set(n.inputs[0], v)
        self._set(n.inputs[1], s if not isinstance(s, (int, float)) else (s, s, s))
        return self._outp(n, "Vector")

    def vadd(self, a, b):
        n = self.new("ShaderNodeVectorMath", operation="ADD")
        self._set(n.inputs[0], a)
        self._set(n.inputs[1], b)
        return self._outp(n, "Vector")

    def xyz(self, v):
        n = self.new("ShaderNodeSeparateXYZ")
        self._set(n.inputs[0], v)
        return n.outputs[0], n.outputs[1], n.outputs[2]

    def math(self, op, a, b=0.0, c=0.0, clamp=False):
        n = self.new("ShaderNodeMath", operation=op, use_clamp=clamp)
        self._set(n.inputs[0], a)
        self._set(n.inputs[1], b)
        if len(n.inputs) > 2:
            self._set(n.inputs[2], c)
        return n.outputs[0]

    def add(self, a, b):
        return self.math("ADD", a, b)

    def mul(self, a, b):
        return self.math("MULTIPLY", a, b)

    def sub(self, a, b):
        return self.math("SUBTRACT", a, b)

    def maprange(self, x, a, b, c=0.0, d=1.0, clamp=True, smooth=False):
        n = self.new("ShaderNodeMapRange", clamp=clamp, interpolation_type="SMOOTHSTEP" if smooth else "LINEAR")
        self._set(self._inp(n, "Value", "VALUE"), x)
        self._set(self._inp(n, "From Min", "VALUE"), a)
        self._set(self._inp(n, "From Max", "VALUE"), b)
        self._set(self._inp(n, "To Min", "VALUE"), c)
        self._set(self._inp(n, "To Max", "VALUE"), d)
        return self._outp(n, "Result", "VALUE")

    def mix(self, fac, a, b):
        """Colour lerp a -> b."""
        n = self.new("ShaderNodeMix", data_type="RGBA", blend_type="MIX", clamp_factor=True)
        self._set(self._inp(n, "Factor", "VALUE"), fac)
        self._set(self._inp(n, "A", "RGBA"), a)
        self._set(self._inp(n, "B", "RGBA"), b)
        return self._outp(n, "Result", "RGBA")

    def cmul(self, a, b):
        n = self.new("ShaderNodeMix", data_type="RGBA", blend_type="MULTIPLY", clamp_factor=True)
        self._set(self._inp(n, "Factor", "VALUE"), 1.0)
        self._set(self._inp(n, "A", "RGBA"), a)
        self._set(self._inp(n, "B", "RGBA"), b)
        return self._outp(n, "Result", "RGBA")

    def grey(self, f):
        """A float as a grey colour."""
        n = self.new("ShaderNodeCombineColor")
        for i in range(3):
            self._set(n.inputs[i], f)
        return n.outputs[0]

    # ---------------------------------------------------------- textures
    def noise(self, v, scale=4.0, detail=4.0, rough=0.55, distortion=0.0, color=False):
        n = self.new("ShaderNodeTexNoise", noise_dimensions="3D")
        self._set(self._inp(n, "Vector"), v)
        self._set(self._inp(n, "Scale"), scale)
        self._set(self._inp(n, "Detail"), detail)
        self._set(self._inp(n, "Roughness"), rough)
        self._set(self._inp(n, "Distortion"), distortion)
        return self._outp(n, "Color" if color else "Fac")

    def voronoi(self, v, scale=10.0, feature="F1", rand=1.0, out="Distance", smooth=0.5):
        n = self.new("ShaderNodeTexVoronoi", voronoi_dimensions="3D", feature=feature)
        self._set(self._inp(n, "Vector"), v)
        self._set(self._inp(n, "Scale"), scale)
        self._set(self._inp(n, "Randomness"), rand)
        if feature == "SMOOTH_F1":
            self._set(self._inp(n, "Smoothness"), smooth)
        return self._outp(n, out)

    def wave(self, v, scale=5.0, kind="BANDS", axis="Z", distortion=0.0, detail=2.0, profile="SIN"):
        n = self.new("ShaderNodeTexWave", wave_type=kind, wave_profile=profile)
        if kind == "BANDS":
            n.bands_direction = axis
        else:
            n.rings_direction = axis
        self._set(self._inp(n, "Vector"), v)
        self._set(self._inp(n, "Scale"), scale)
        self._set(self._inp(n, "Distortion"), distortion)
        self._set(self._inp(n, "Detail"), detail)
        return self._outp(n, "Fac")

    def warp(self, v, amount=0.1, scale=2.0):
        """Domain warp: v + noise colour * amount."""
        c = self.noise(v, scale, 2.0, 0.5, color=True)
        c = self.vadd(c, (-0.5, -0.5, -0.5))
        return self.vadd(v, self.vmul(c, amount))


# ---------------------------------------------------------------- ready-made recipes
# Each factory returns recipe(g) -> (albedo colour, height). Skin recipes are light and nearly grey
# (the game multiplies them by the species colour); the others carry their own colour.
def _belly(g, back=0.62, belly=1.0, sharp=0.6):
    """Countershading: darker on top, lighter underneath (creature-space normal)."""
    nx, ny, nz = g.xyz(g.normal())
    return g.maprange(nz, sharp, -sharp, back, belly, smooth=True)


def skin(back=0.6, belly=1.0, mottle=0.35, mottle_scale=3.0, wrinkle=0.6, pores=0.4, scale=1.0, spots=0.0,
         spot_scale=6.0, stripes=0.0, stripe_scale=4.0, stripe_axis=(0, 1, 0)):
    """Leathery skin: countershading, mottling, optional spots / stripes, fine wrinkles and pores."""
    def r(g):
        p = g.vmul(g.pos(), 1.0 / scale)
        tone = _belly(g, back, belly)
        mot = g.noise(p, mottle_scale, 4.0, 0.6)
        tone = g.mul(tone, g.maprange(mot, 0.3, 0.7, 1.0 - mottle, 1.0))
        if spots > 0:
            d = g.voronoi(g.warp(p, 0.08, 3.0), spot_scale, "F1", 0.9)
            tone = g.mul(tone, g.maprange(d, 0.12, 0.22, 1.0 - spots, 1.0, smooth=True))
        if stripes > 0:
            ax = g.vmul(p, stripe_axis)
            x, y, z = g.xyz(g.warp(ax, 0.25, 2.0))
            s = g.math("SINE", g.mul(g.add(g.add(x, y), z), stripe_scale * TAU))
            tone = g.mul(tone, g.maprange(s, 0.2, 0.7, 1.0, 1.0 - stripes, smooth=True))
        wr = g.noise(g.vmul(p, (1.0, 1.0, 2.6)), 22.0, 6.0, 0.62, 0.3)
        po = g.voronoi(p, 90.0, "F1", 1.0)
        h = g.add(g.mul(wr, wrinkle), g.mul(g.maprange(po, 0.0, 0.25, -1.0, 0.0), pores * 0.5))
        h = g.add(h, g.mul(mot, 0.6))
        return g.grey(tone), h
    return r


def scales(size=0.035, back=0.58, belly=1.0, rim=0.35, mottle=0.3, spots=0.0, spot_scale=5.0, flat=False):
    """Reptile / fish scales: cells with darker gaps, slight per-scale variation, domed relief."""
    def r(g):
        p = g.pos()
        cell = 1.0 / size
        d = g.voronoi(p, cell, "DISTANCE_TO_EDGE", 0.85)
        f1c = g.voronoi(p, cell, "F1", 0.85, out="Color")
        x, _, _ = g.xyz(f1c)
        tone = _belly(g, back, belly)
        tone = g.mul(tone, g.maprange(x, 0.0, 1.0, 0.88, 1.06))
        tone = g.mul(tone, g.maprange(d, 0.0, 0.12, 1.0 - rim, 1.0))
        mot = g.noise(p, 2.5, 3.0, 0.5)
        tone = g.mul(tone, g.maprange(mot, 0.3, 0.7, 1.0 - mottle, 1.0))
        if spots > 0:
            sd = g.voronoi(g.warp(p, 0.06, 3.0), spot_scale, "F1", 0.9)
            tone = g.mul(tone, g.maprange(sd, 0.1, 0.2, 1.0 - spots, 1.0, smooth=True))
        dome = g.maprange(d, 0.0, 0.22 if not flat else 0.08, 0.0, 1.0, smooth=True)
        h = g.add(dome, g.mul(g.noise(p, 60.0, 3.0, 0.5), 0.15))
        return g.grey(tone), h
    return r


def chitin(back=0.55, belly=0.95, gloss_bands=0.18, band_scale=7.0, band_axis="Y", pits=0.5, mottle=0.2, plates=0.0,
           plate_scale=4.0, color=None, striae=0.0, striae_scale=28.0, striae_axis="X"):
    """Insect exoskeleton: smooth hard surface, faint growth bands, micro pits, optional plate seams
    and striae (fine parallel grooves, e.g. along wing cases: bands varying along striae_axis)."""
    def r(g):
        p = g.pos()
        tone = _belly(g, back, belly, 0.5)
        if gloss_bands > 0:
            w = g.wave(g.warp(p, 0.05, 2.0), band_scale, "BANDS", band_axis, 2.0, 2.0)
            tone = g.mul(tone, g.maprange(w, 0.0, 1.0, 1.0 - gloss_bands, 1.0))
        mot = g.noise(p, 3.5, 4.0, 0.55)
        tone = g.mul(tone, g.maprange(mot, 0.3, 0.7, 1.0 - mottle, 1.0))
        pit = g.voronoi(p, 70.0, "F1", 1.0)
        h = g.mul(g.maprange(pit, 0.0, 0.18, -pits, 0.0), 0.6)
        h = g.add(h, g.mul(g.noise(p, 14.0, 5.0, 0.5), 0.25))
        if striae > 0:
            s = g.wave(g.warp(p, 0.01, 3.0), striae_scale, "BANDS", striae_axis, 0.5, 1.0)
            groove = g.maprange(s, 0.0, 0.25, 1.0, 0.0)
            tone = g.mul(tone, g.maprange(groove, 0.0, 1.0, 1.0, 1.0 - striae * 0.5))
            h = g.sub(h, g.mul(groove, striae))
        if plates > 0:
            e = g.voronoi(p, plate_scale, "DISTANCE_TO_EDGE", 0.7)
            seam = g.maprange(e, 0.0, 0.035, 1.0, 0.0)
            tone = g.mul(tone, g.maprange(seam, 0.0, 1.0, 1.0, 1.0 - plates))
            h = g.sub(h, g.mul(seam, plates * 1.5))
        col = g.grey(tone) if color is None else g.cmul(g.grey(tone), g.rgb(color))
        return col, h
    return r


def bark(back=0.7, belly=0.95, fibre=0.7, axis=(1.0, 1.0, 0.18), ridges=0.5, ridge_scale=9.0, knots=0.3, color=None):
    """Fibrous plant tissue / bark: vertical fibres and ridges (axis squeezes the pattern along Z)."""
    def r(g):
        p = g.pos()
        q = g.vmul(g.warp(p, 0.06, 1.5), axis)
        fib = g.noise(q, 30.0, 6.0, 0.6, 0.2)
        rid = g.wave(q, ridge_scale, "BANDS", "X", 6.0, 3.0)
        rid2 = g.wave(q, ridge_scale * 0.73, "BANDS", "Y", 6.0, 3.0)
        rr = g.math("MAXIMUM", rid, rid2)
        tone = _belly(g, back, belly, 0.3)
        tone = g.mul(tone, g.maprange(fib, 0.3, 0.7, 1.0 - fibre * 0.35, 1.0))
        tone = g.mul(tone, g.maprange(rr, 0.0, 1.0, 1.0 - ridges * 0.3, 1.0))
        if knots > 0:
            k = g.voronoi(p, 3.0, "F1", 1.0)
            tone = g.mul(tone, g.maprange(k, 0.0, 0.12, 1.0 - knots, 1.0, smooth=True))
        h = g.add(g.mul(fib, fibre), g.mul(rr, ridges))
        col = g.grey(tone) if color is None else g.cmul(g.grey(tone), g.rgb(color))
        return col, h
    return r


def gel(base=0.9, veins=0.35, vein_scale=5.0, specks=0.25, depth=0.25):
    """Jelly / slime: a soft, light body with faint veins, specks and a little depth variation."""
    def r(g):
        p = g.pos()
        v = g.voronoi(g.warp(p, 0.12, 2.0), vein_scale, "DISTANCE_TO_EDGE", 1.0)
        vein = g.maprange(v, 0.0, 0.04, 1.0, 0.0)
        tone = g.maprange(g.noise(p, 2.0, 3.0, 0.5), 0.3, 0.7, base * (1.0 - depth), base)
        tone = g.mul(tone, g.maprange(vein, 0.0, 1.0, 1.0, 1.0 - veins))
        sp = g.voronoi(p, 40.0, "F1", 1.0)
        tone = g.mul(tone, g.maprange(sp, 0.0, 0.1, 1.0 - specks, 1.0))
        h = g.add(g.mul(vein, -0.4), g.mul(g.noise(p, 6.0, 3.0, 0.5), 0.3))
        return g.grey(tone), h
    return r


def membrane(base=0.85, veins=0.45, vein_scale=4.0, edge_axis=None, color=None):
    """Wing / fin / sail membrane: a vein network over a thin, lightly mottled skin."""
    def r(g):
        p = g.pos()
        e = g.voronoi(g.warp(p, 0.1, 2.5), vein_scale, "DISTANCE_TO_EDGE", 0.8)
        e2 = g.voronoi(g.warp(p, 0.05, 4.0), vein_scale * 3.1, "DISTANCE_TO_EDGE", 0.9)
        vein = g.math("MAXIMUM", g.maprange(e, 0.0, 0.035, 1.0, 0.0), g.mul(g.maprange(e2, 0.0, 0.02, 1.0, 0.0), 0.5))
        tone = g.maprange(g.noise(p, 3.0, 3.0, 0.5), 0.3, 0.7, base * 0.85, base)
        tone = g.mul(tone, g.maprange(vein, 0.0, 1.0, 1.0, 1.0 - veins))
        h = g.add(g.mul(vein, 0.8), g.mul(g.noise(p, 18.0, 3.0, 0.5), 0.15))
        col = g.grey(tone) if color is None else g.cmul(g.grey(tone), g.rgb(color))
        return col, h
    return r


def keratin(color=(0.1, 0.08, 0.07), tip=None, rings=0.25, ring_scale=40.0):
    """Keratin / claw / tooth: growth rings, a faint streak, optional lighter or darker tips."""
    def r(g):
        p = g.pos()
        w = g.wave(g.warp(p, 0.01, 8.0), ring_scale, "RINGS", "SPHERICAL", 3.0, 2.0)
        tone = g.maprange(w, 0.0, 1.0, 1.0 - rings, 1.0)
        streak = g.noise(g.vmul(p, (8.0, 8.0, 1.0)), 4.0, 3.0, 0.5)
        tone = g.mul(tone, g.maprange(streak, 0.3, 0.7, 0.85, 1.08))
        col = g.cmul(g.grey(tone), g.rgb(color))
        h = g.add(g.mul(w, 0.3), g.mul(streak, 0.3))
        return col, h
    return r


def stone(color=(0.55, 0.53, 0.5), cracks=0.6, lichen=0.0, lichen_col=(0.5, 0.58, 0.35), grain=0.5, scale=1.0):
    """Weathered carved stone: grain, cracks and chips, optional lichen patches."""
    def r(g):
        p = g.vmul(g.pos(), 1.0 / scale)
        gr = g.noise(p, 18.0, 6.0, 0.62)
        big = g.noise(p, 2.0, 4.0, 0.55)
        cr = g.voronoi(g.warp(p, 0.15, 3.0), 3.5, "DISTANCE_TO_EDGE", 1.0)
        crack = g.maprange(cr, 0.0, 0.025, 1.0, 0.0)
        tone = g.maprange(big, 0.3, 0.7, 0.78, 1.05)
        tone = g.mul(tone, g.maprange(gr, 0.3, 0.7, 1.0 - grain * 0.3, 1.0))
        tone = g.mul(tone, g.maprange(crack, 0.0, 1.0, 1.0, 1.0 - cracks * 0.7))
        col = g.cmul(g.grey(tone), g.rgb(color))
        if lichen > 0:
            ln = g.noise(p, 3.0, 5.0, 0.6)
            nx, ny, nz = g.xyz(g.normal())
            lm = g.mul(g.maprange(ln, 0.55, 0.62, 0.0, lichen), g.maprange(nz, -0.2, 0.6, 0.3, 1.0))
            col = g.mix(lm, col, g.rgb(lichen_col))
        h = g.sub(g.add(g.mul(gr, grain), g.mul(big, 0.4)), g.mul(crack, cracks * 1.5))
        return col, h
    return r


def glow_veins(base=0.75, veins=0.4, scale=6.0):
    """Glow parts: bright with a darker vein / cell pattern so the light has structure."""
    def r(g):
        p = g.pos()
        e = g.voronoi(g.warp(p, 0.08, 3.0), scale, "DISTANCE_TO_EDGE", 1.0)
        tone = g.maprange(e, 0.0, 0.1, base * (1.0 - veins), 1.0)
        tone = g.mul(tone, g.maprange(g.noise(p, 9.0, 3.0, 0.5), 0.3, 0.7, 0.85, 1.0))
        return g.grey(tone), g.mul(e, 2.0)
    return r


def eyeball(iris=(0.85, 0.6, 0.15), pupil="round", sclera=None, ring=0.15):
    """Eye ball with the attribute 'eloc' (local position, +Z = gaze): a coloured iris, a dark pupil
    (round or a vertical 'slit'), an optional sclera colour (else a dark glossy bead)."""
    def r(g):
        x, y, z = g.xyz(g.attr("eloc"))
        rad = g.math("SQRT", g.add(g.mul(x, x), g.mul(y, y)))
        if pupil == "slit":
            pr = g.math("SQRT", g.add(g.mul(g.mul(x, 3.2), g.mul(x, 3.2)), g.mul(g.mul(y, 0.75), g.mul(y, 0.75))))
        else:
            pr = rad
        front = g.maprange(z, 0.2, 0.5, 0.0, 1.0)
        fib = g.noise(g.vmul(g.attr("eloc"), (12.0, 12.0, 1.0)), 6.0, 4.0, 0.6)
        iris_c = g.cmul(g.rgb(iris), g.grey(g.maprange(fib, 0.3, 0.7, 0.55, 1.15)))
        iris_c = g.mix(g.maprange(rad, 0.42, 0.6, 0.0, 1.0), iris_c, g.rgb((0.03, 0.025, 0.02)))
        bg = g.rgb(sclera if sclera else (0.035, 0.03, 0.03))
        c = g.mix(g.mul(front, g.maprange(rad, 0.62, 0.7, 1.0, 0.0)), bg, iris_c)
        c = g.mix(g.mul(front, g.maprange(pr, 0.16, 0.2, 1.0, 0.0)), c, g.rgb((0.01, 0.01, 0.012)))
        h = g.mul(g.maprange(rad, 0.55, 0.7, 0.0, 1.0), -0.3)
        return c, h
    return r


def compound_eye(color=(0.06, 0.05, 0.05), sheen=(0.3, 0.22, 0.12), facets=160.0):
    """Insect compound eye: a dome of tiny facets with a warm sheen toward the middle."""
    def r(g):
        p = g.pos()
        d = g.voronoi(p, facets, "F1", 0.5)
        e = g.voronoi(p, facets, "DISTANCE_TO_EDGE", 0.5)
        x, y, z = g.xyz(g.attr("eloc"))
        sh = g.maprange(z, 0.3, 1.0, 0.0, 1.0)
        col = g.mix(sh, g.rgb(color), g.rgb(sheen))
        col = g.cmul(col, g.grey(g.maprange(e, 0.0, 0.12, 0.35, 1.0)))
        return col, g.maprange(d, 0.0, 0.5, 1.0, 0.0)
    return r


def petals(base=0.75, tip=1.0, veins=0.3, count=60.0, centre=(0.0, 0.0), radius=1.0, color=None, spots=0.0):
    """Flower petals around a vertical axis at centre: radial veins (atan2 of the position), a
    gradient from the heart (base) to the rim (tip), optional freckles."""
    def r(g):
        p = g.pos()
        x, y, z = g.xyz(p)
        dx = g.sub(x, centre[0])
        dy = g.sub(y, centre[1])
        ang = g.math("ARCTAN2", dy, dx)
        rad = g.math("SQRT", g.add(g.mul(dx, dx), g.mul(dy, dy)))
        n = g.noise(p, 8.0, 3.0, 0.5)
        v = g.math("SINE", g.add(g.mul(ang, count), g.mul(n, 3.0)))
        vein = g.maprange(v, 0.6, 1.0, 0.0, 1.0)
        tone = g.maprange(rad, 0.0, radius, base, tip, smooth=True)
        tone = g.mul(tone, g.maprange(vein, 0.0, 1.0, 1.0, 1.0 - veins))
        if spots > 0:
            sp = g.voronoi(p, 30.0, "F1", 1.0)
            tone = g.mul(tone, g.maprange(sp, 0.05, 0.12, 1.0 - spots, 1.0))
        h = g.add(g.mul(vein, 0.6), g.mul(g.noise(p, 25.0, 3.0, 0.5), 0.2))
        col = g.grey(tone) if color is None else g.cmul(g.grey(tone), g.rgb(color))
        return col, h
    return r


def flat(color=(0.5, 0.5, 0.5), noise_amt=0.1):
    def r(g):
        n = g.noise(g.pos(), 6.0, 3.0, 0.5)
        return g.cmul(g.grey(g.maprange(n, 0.3, 0.7, 1.0 - noise_amt, 1.0)), g.rgb(color)), g.mul(n, 0.2)
    return r


# ================================================================== mesh helpers
def _obj(verts, faces, material, name="piece", smooth=True, face_int=None):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    for k, vals in (face_int or {}).items():   # before validate(), which may drop degenerate faces
        me.attributes.new(k, "INT", "FACE").data.foreach_set("value", vals)
    me.validate(clean_customdata=False)
    me.materials.append(_mat(material))
    me.polygons.foreach_set("use_smooth", [smooth] * len(me.polygons))
    me.update()
    return _link(bpy.data.objects.new(name, me))


def _rings(rings, material, cap0=True, cap1=True, loop=False, smooth=True):
    """Skin rings (lists of points, counter-clockwise about the direction of travel; a 1-point
    ring is an apex). Faces point outward."""
    verts, faces, idx = [], [], []
    n = max(len(r) for r in rings)
    for r in rings:
        idx.append(list(range(len(verts), len(verts) + len(r))))
        verts.extend(Vector(p) for p in r)
    m = len(idx)
    for i in range(m if loop else m - 1):
        A, B = idx[i], idx[(i + 1) % m]
        if len(A) == 1 and len(B) == 1:
            continue
        for j in range(n):
            j1 = (j + 1) % n
            if len(A) == 1:
                faces.append((A[0], B[j1], B[j]))
            elif len(B) == 1:
                faces.append((A[j], A[j1], B[0]))
            else:
                faces.append((A[j], A[j1], B[j1], B[j]))
    if not loop:
        if cap0 and len(idx[0]) > 2:
            faces.append(tuple(reversed(idx[0])))
        if cap1 and len(idx[-1]) > 2:
            faces.append(tuple(idx[-1]))
    return _obj(verts, faces, material, smooth=smooth)


def catmull(ctrl, per=4):
    """Catmull-Rom through the control points; control point i lands on output index i*per."""
    P = [V(p) for p in ctrl]
    if len(P) < 2:
        return P
    out = []
    for i in range(len(P) - 1):
        p0, p1, p2, p3 = P[max(i - 1, 0)], P[i], P[i + 1], P[min(i + 2, len(P) - 1)]
        for k in range(per):
            t = k / per
            t2, t3 = t * t, t * t * t
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3))
    out.append(P[-1])
    return out


def resample(vals, m):
    """Linear resample of a list of numbers to m values."""
    if not isinstance(vals, (list, tuple)):
        return [vals] * m
    if len(vals) == 1:
        return [vals[0]] * m
    out = []
    for i in range(m):
        f = i / (m - 1) * (len(vals) - 1)
        k = min(int(f), len(vals) - 2)
        t = f - k
        t = t * t * (3 - 2 * t) * 0.5 + t * 0.5   # eased between control radii
        out.append(vals[k] * (1 - t) + vals[k + 1] * t)
    return out


def _perp(t):
    a = Vector((0, 0, 1)) if abs(t.z) < 0.9 else Vector((1, 0, 0))
    return t.cross(a).normalized()


def frames(pts, up=None):
    """Tangent / normal / binormal along a polyline (parallel transport or a fixed up hint)."""
    m = len(pts)
    out, N, prev = [], None, None
    for i in range(m):
        T = (pts[min(i + 1, m - 1)] - pts[max(i - 1, 0)])
        T = T.normalized() if T.length > 1e-9 else Vector((0, 0, 1))
        if up is not None:
            u = V(up)
            N = u - u.dot(T) * T
            N = N.normalized() if N.length > 1e-6 else _perp(T)
        elif N is None:
            N = _perp(T)
        else:
            N = prev.rotation_difference(T) @ N
            N = (N - N.dot(T) * T).normalized()
        prev = T
        out.append((T, N, T.cross(N)))
    return out


# ================================================================== pieces (each returns one object)
def tube(pts, radii, material, n=12, per=4, cap0="round", cap1="round", prof=None, sx=1.0, sy=1.0, up=None,
         twist=0.0, a0=0.0, smooth=True, cap_steps=3):
    """Smooth tapered tube through control points (Catmull-Rom, per samples per span).
    radii: one value or one per control point. prof(u, v) multiplies the radius (u around 0..1,
    v along 0..1): ribs, muscles, frills. cap: "round", "flat", "point" or None (open)."""
    P = catmull(pts, per) if per > 1 else [V(p) for p in pts]
    m = len(P)
    R = resample(radii if isinstance(radii, (list, tuple)) else [radii], m)
    F = frames(P, up)
    rings = []
    for i in range(m):
        T, N, B = F[i]
        r = R[i]
        if r <= 1e-6:
            rings.append([P[i]])
            continue
        v = i / (m - 1)
        ring = []
        for j in range(n):
            u = j / n
            a = a0 + u * TAU + twist * v
            k = prof(u, v) if prof else 1.0
            ring.append(P[i] + (N * math.cos(a) * sx + B * math.sin(a) * sy) * r * k)
        rings.append(ring)

    def cap_rings(i, sign):
        T, N, B = F[i]
        r = R[i]
        out = []
        steps = cap_steps
        for s in range(1, steps + 1):
            th = s / (steps + 1) * math.pi / 2
            rr = math.cos(th)
            ring = []
            for j in range(n):
                u = j / n
                a = a0 + u * TAU + twist * (i / (m - 1))
                k = prof(u, i / (m - 1)) if prof else 1.0
                ring.append(P[i] + T * sign * r * math.sin(th) * 0.9 + (N * math.cos(a) * sx + B * math.sin(a) * sy) * r * k * rr)
            out.append(ring)
        out.append([P[i] + T * sign * r * 0.9])
        return out

    if cap0 == "round" and len(rings[0]) > 1:
        rings = list(reversed(cap_rings(0, -1.0))) + rings
    if cap1 == "round" and len(rings[-1]) > 1:
        rings = rings + cap_rings(m - 1, 1.0)
    if cap0 == "point" and len(rings[0]) > 1:
        rings = [[P[0] - F[0][0] * R[0] * 0.5]] + rings
    if cap1 == "point" and len(rings[-1]) > 1:
        rings = rings + [[P[-1] + F[-1][0] * R[-1] * 1.5]]
    return _rings(rings, material, cap0=(cap0 == "flat"), cap1=(cap1 == "flat"), smooth=smooth)


def lathe(prof, material, n=24, per=3, M=None, k=None, cap=True, smooth=True):
    """Surface of revolution about +Z. prof = [(r, z), ...] bottom -> outside -> top (faces point
    outward), smoothed with Catmull-Rom (per). k(u, v) scales r (lobes, scallops)."""
    pts = catmull([Vector((r, 0.0, z)) for r, z in prof], per) if per > 1 else [Vector((r, 0, z)) for r, z in prof]
    m = len(pts)
    rings = []
    for i, p in enumerate(pts):
        r, z = p.x, p.z
        if r <= 1e-5:
            rings.append([Vector((0, 0, z))])
            continue
        ring = []
        for j in range(n):
            u = j / n
            kk = k(u, i / (m - 1)) if k else 1.0
            ring.append(Vector((math.cos(u * TAU) * r * kk, math.sin(u * TAU) * r * kk, z)))
        rings.append(ring)
    ob = _rings(rings, material, cap, cap, smooth=smooth)
    if M is not None:
        ob.data.transform(M)
    return ob


def ellipsoid(c, r, material, seg=20, rings=12, rot=(0, 0, 0), k=None):
    """Smooth ellipsoid; r = radius or (rx, ry, rz); rot = Euler or a Matrix."""
    prof = [(math.sin(math.pi * i / rings), -math.cos(math.pi * i / rings)) for i in range(rings + 1)]
    prof[0], prof[-1] = (0.0, -1.0), (0.0, 1.0)
    rr = r if isinstance(r, (list, tuple)) else (r, r, r)
    return lathe(prof, material, n=seg, per=1, M=xform(c, rot, rr), k=k)


def xform(c=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
    if not isinstance(scale, (list, tuple)):
        scale = (scale, scale, scale)
    if isinstance(rot, Matrix):
        R = rot.to_4x4()
    elif isinstance(rot, Quaternion):
        R = rot.to_matrix().to_4x4()
    else:
        R = Euler(rot).to_matrix().to_4x4()
    return Matrix.Translation(V(c)) @ R @ Matrix.Diagonal((*scale, 1.0))


def aim(d, up=(0, 0, 1)):
    """Rotation matrix whose +Z points along d (and +Y toward up)."""
    return V(d).normalized().to_track_quat("Z", "Y" if abs(V(d).normalized().dot(V(up))) < 0.99 else "X").to_matrix()


# ---------------------------------------------------------------- metaball blobs
def _mb_scale(k, thr=0.6):
    return math.sqrt(1.0 - (thr / k) ** (1.0 / 3.0))


def ball(c, r, k=3.0, neg=False):
    """Metaball sphere of surface radius r (k = stiffness: higher blends less)."""
    return dict(type="BALL", co=V(c), r=r, k=k, neg=neg)


def ellip(c, r, scale=(1, 1, 1), rot=(0, 0, 0), k=3.0, neg=False):
    """Metaball ellipsoid with surface semi-axes r*scale, rotated by rot (Euler or Matrix)."""
    return dict(type="ELLIPSOID", co=V(c), r=r, scale=scale, rot=rot, k=k, neg=neg)


def capsule(p0, p1, r, k=3.0, neg=False):
    """Metaball capsule from p0 to p1 with surface radius r."""
    p0, p1 = V(p0), V(p1)
    d = p1 - p0
    q = Vector((1, 0, 0)).rotation_difference(d.normalized()) if d.length > 1e-6 else Quaternion()
    return dict(type="CAPSULE", co=(p0 + p1) / 2, r=r, half=d.length / 2, rot=q, k=k, neg=neg)


def chain(pts, radii, k=3.0, per=2):
    """Capsules along a smoothed path (necks, tails, limbs blended into a body)."""
    P = catmull(pts, per)
    R = resample(radii if isinstance(radii, (list, tuple)) else [radii], len(P))
    return [capsule(P[i], P[i + 1], (R[i] + R[i + 1]) / 2, k) for i in range(len(P) - 1)]


def blob(elements, material, res=0.03, tris=None, thr=0.6, wobble=0.0, wobble_scale=4.0):
    """Union of metaball elements as one smooth mesh (muscle masses, bodies, heads, pods)."""
    mb = bpy.data.metaballs.new("blob")
    mb.resolution = res
    mb.render_resolution = res
    mb.threshold = thr
    ob = _link(bpy.data.objects.new("blob", mb))
    for e in elements:
        el = mb.elements.new(type=e["type"])
        el.co = e["co"]
        el.stiffness = e["k"]
        el.radius = e["r"] / _mb_scale(e["k"], thr)
        el.use_negative = e["neg"]
        if e["type"] == "ELLIPSOID":
            el.size_x, el.size_y, el.size_z = e["scale"]
            rot = e["rot"]
            el.rotation = rot.to_quaternion() if isinstance(rot, Matrix) else (rot if isinstance(rot, Quaternion) else Euler(rot).to_quaternion())
        elif e["type"] == "CAPSULE":
            el.size_x = max(e["half"], 1e-4)
            el.rotation = e["rot"]
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
    bpy.data.objects.remove(ob)
    bpy.data.metaballs.remove(mb)
    me.materials.clear()
    me.materials.append(_mat(material))
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    o = _link(bpy.data.objects.new("blob", me))
    if wobble > 0:
        displace(o, wobble, wobble_scale)
    if tris:
        decimate(o, tris)
    return o


# ---------------------------------------------------------------- sheets (petals, fins, wings, sails)
def sheet(fn, material, nu=12, nv=8, thick=0.02, smooth=True):
    """Thin closed solid around a parametric surface fn(u, v) -> point, u, v in 0..1.
    thick: a value or thick(u, v). The +side is du x dv. The rim of a thin sheet (< 6 cm) is
    tagged 'thinrim' and left out of the far model, so its two layers decimate like open surfaces."""
    grid = [[V(fn(i / nu, j / nv)) for j in range(nv + 1)] for i in range(nu + 1)]

    def nrm(i, j):
        a = grid[min(i + 1, nu)][j] - grid[max(i - 1, 0)][j]
        b = grid[i][min(j + 1, nv)] - grid[i][max(j - 1, 0)]
        c = a.cross(b)
        return c.normalized() if c.length > 1e-9 else Vector((0, 0, 1))
    verts, faces = [], []
    top, bot = {}, {}
    for i in range(nu + 1):
        for j in range(nv + 1):
            t = thick(i / nu, j / nv) if callable(thick) else thick
            n = nrm(i, j)
            top[i, j] = len(verts)
            verts.append(grid[i][j] + n * t * 0.5)
            bot[i, j] = len(verts)
            verts.append(grid[i][j] - n * t * 0.5)
    for i in range(nu):
        for j in range(nv):
            faces.append((top[i, j], top[i + 1, j], top[i + 1, j + 1], top[i, j + 1]))
            faces.append((bot[i, j], bot[i, j + 1], bot[i + 1, j + 1], bot[i + 1, j]))
    loop = [(i, 0) for i in range(nu)] + [(nu, j) for j in range(nv)] + [(i, nv) for i in range(nu, 0, -1)] + [(0, j) for j in range(nv, 0, -1)]
    nface = len(faces)
    for a, b in zip(loop, loop[1:] + loop[:1]):
        faces.append((top[b], top[a], bot[a], bot[b]))
    tmax = max(thick(i / nu, j / nv) for i in range(nu + 1) for j in range(nv + 1)) if callable(thick) else thick
    tags = {"thinrim": [0] * nface + [1] * (len(faces) - nface)} if tmax < 0.06 else None
    return _obj(verts, faces, material, smooth=smooth, face_int=tags)


def petal(base, direction, material, length=0.6, width=0.25, cup=0.08, curl=0.1, up=(0, 0, 1), thick=0.015,
          tip=0.8, nu=10, nv=6, notch=0.0):
    """A petal / leaf / frond: widest near the middle, cupped across, curled along its length.
    direction: the petal's axis; up: the side it curls toward."""
    d = V(direction).normalized()
    w = d.cross(V(up))
    w = w.normalized() if w.length > 1e-6 else _perp(d)
    n = w.cross(d).normalized()
    b = V(base)

    def f(u, v):
        s = v * 2 - 1
        half = width * math.sin(math.pi * min(1.0, u ** tip)) ** 0.8 * 0.5
        if notch > 0:
            half *= 1.0 - notch * max(0.0, u - 0.85) / 0.15 * (1 - abs(s))
        return b + d * length * u + w * s * half + n * (cup * s * s * (half / max(width * 0.5, 1e-6)) + curl * u * u)
    return sheet(f, material, nu, nv, lambda u, v: thick * (1.0 - 0.6 * u))


def block(c, size, material, rot=(0, 0, 0), bevel=0.04, segments=2, chip=0.0, seed=0):
    """Bevelled box (carved stone, plates); chip > 0 knocks the edges about with noise."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2]))
    if bevel > 0:
        bv = min(bevel, min(size) * 0.45)
        bmesh.ops.bevel(bm, geom=list(bm.edges) + list(bm.verts), offset=bv, offset_type="OFFSET", segments=segments,
                        profile=0.5, affect="EDGES", clamp_overlap=True)
    me = bpy.data.meshes.new("block")
    bm.to_mesh(me)
    bm.free()
    me.transform(xform(c, rot))
    me.materials.append(_mat(material))
    o = _link(bpy.data.objects.new("block", me))
    if chip > 0:
        bpy.context.view_layer.update()
        mod = o.modifiers.new("sub", "SUBSURF")
        mod.levels = 1
        mod.subdivision_type = "SIMPLE"
        dg = bpy.context.evaluated_depsgraph_get()
        new = bpy.data.meshes.new_from_object(o.evaluated_get(dg))
        o.modifiers.remove(mod)
        o.data = new
        o.data.materials.clear()
        o.data.materials.append(_mat(material))
        displace(o, chip, 6.0, seed)
    # flat-ish shading: smooth only across the bevels (auto smooth by angle is not exported per face)
    o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons))
    return o


# ---------------------------------------------------------------- composite pieces
def eye(c, r, gaze, material="Eye", seg=16, rings=10):
    """Glossy eye ball looking along gaze. Writes 'eloc' (local unit position, +Z = gaze) for the
    eye recipe's iris and pupil."""
    R = aim(gaze)
    o = ellipsoid((0, 0, 0), r, material, seg=seg, rings=rings)
    me = o.data
    at = me.attributes.new("eloc", "FLOAT_VECTOR", "POINT")
    r3 = r if isinstance(r, (list, tuple)) else (r, r, r)
    for i, v in enumerate(me.vertices):
        at.data[i].vector = Vector((v.co.x / r3[0], v.co.y / r3[1], v.co.z / r3[2]))
    me.transform(xform(c, R))
    me.update()
    return o


def horn(base, direction, length, r, material, bend=(0, 0, 0), n=10, per=4, cap0="round", twist=0.0):
    """Curved cone: claws, horns, spines, teeth. bend: sideways offset of the tip's path."""
    b = V(base)
    d = V(direction).normalized()
    tipp = b + d * length + V(bend)
    mid = b + d * length * 0.5 + V(bend) * 0.25
    return tube([b, mid, tipp], [r, r * 0.55, 0.0], material, n=n, per=per, cap0=cap0, cap1=None, twist=twist)


def limb(joints, radii, material, style="flesh", n=12, per=4, bulge=0.18, joint_mat=None):
    """A leg / arm through joints [hip, knee, ..., foot].
    style "flesh": one smooth tube with muscle bulges in each segment and slimmer joints;
    "chitin": separate hard segments slightly overlapping at the joints, each tapered, with a
    joint knob (joint_mat) — insect and crab legs."""
    J = [V(p) for p in joints]
    R = list(radii) if isinstance(radii, (list, tuple)) else [radii] * len(J)
    if style == "flesh":
        m = len(J) - 1

        def prof(u, v):
            seg = v * m
            f = seg - int(seg) if seg < m else 1.0
            return 1.0 + bulge * math.sin(math.pi * f) * (0.75 + 0.25 * math.cos(u * TAU))
        return [tube(J, R, material, n=n, per=per, prof=prof, cap0="round", cap1="round")]
    out = []
    for i in range(len(J) - 1):
        a, b = J[i], J[i + 1]
        d = b - a
        r0, r1 = R[i], R[i + 1]
        p0 = a - d.normalized() * r0 * 0.3
        p1 = b + d.normalized() * r1 * 0.2
        mid = (a + b) / 2
        out.append(tube([p0, mid, p1], [r0 * 0.92, max(r0, r1) * (1 + bulge * 0.6), r1 * 0.85], material, n=n, per=per,
                        cap0="round", cap1="round" if i < len(J) - 2 else "point", cap_steps=2))
        if joint_mat and 0 < i:
            out.append(ellipsoid(a, r0 * 0.95, joint_mat, seg=10, rings=6))
    return out


def membrane_wing(lead, trail, material, nu=14, nv=8, thick=0.025, billow=0.06, scallop=0.0, fingers=0):
    """Wing / fin membrane between a leading-edge curve and a trailing-edge curve (lists of
    points from root to tip, same length or resampled). scallop > 0 cuts arcs into the trailing
    edge between `fingers` finger tips (bat-like)."""
    L = catmull(lead, 3)
    T = catmull(trail, 3)

    def at(curve, u):
        f = u * (len(curve) - 1)
        k = min(int(f), len(curve) - 2)
        t = f - k
        return curve[k] * (1 - t) + curve[k + 1] * t

    def f(u, v):
        a, b = at(L, u), at(T, u)
        if scallop > 0 and fingers > 0:
            ph = (u * fingers) % 1.0
            b = a + (b - a) * (1.0 - scallop * math.sin(math.pi * ph) * min(1.0, u * 3))
        p = a + (b - a) * v
        n = (b - a).cross(at(L, min(1, u + 0.01)) - at(L, max(0, u - 0.01)))
        n = n.normalized() if n.length > 1e-9 else Vector((0, 0, 1))
        return p + n * billow * math.sin(math.pi * v) * math.sin(math.pi * u)
    return sheet(f, material, nu, nv, lambda u, v: thick * (1.0 - 0.7 * v) * (1.0 - 0.5 * u))


# ---------------------------------------------------------------- surface utilities
def displace(o, amp, scale=4.0, seed=None, axis=None):
    """Noise displacement along vertex normals (organic lumps), position based (seamless)."""
    seed = _S.get("seed", 0) if seed is None else seed
    me = o.data
    off = Vector((seed * 13.1, seed * 7.7, seed * 3.3))
    for v in me.vertices:
        p = v.co * scale + off
        nval = noise.noise(p) * 0.7 + noise.noise(p * 2.3) * 0.3
        d = V(axis) if axis else v.normal
        v.co += d * nval * amp
    me.update()
    return o


def groove(o, paths, count=12, amp=0.03, mode="ribs", period=0.1, falloff=None):
    """Carve ribs or rings into a mesh around skeleton paths (lists of points, creature space):
    mode "ribs": `count` ridges running along each path (cactus ribs, muscle bundles);
    mode "rings": ridges around the path every `period` metres (tube-worm growth rings, segments).
    Each vertex follows the nearest path segment; displacement is along the vertex normal.
    falloff(t) scales the amplitude along a path (t = 0..1)."""
    segs = []
    for path in paths:
        P = [V(p) for p in path]
        L = sum((P[i + 1] - P[i]).length for i in range(len(P) - 1))
        acc = 0.0
        for i in range(len(P) - 1):
            a, b = P[i], P[i + 1]
            d = b - a
            ln = d.length
            if ln < 1e-6:
                continue
            T = d / ln
            N = _perp(T)
            segs.append((a, T, ln, N, T.cross(N), acc, L))
            acc += ln
    me = o.data
    loc = o.location
    for v in me.vertices:
        p = v.co + loc
        best = None
        for a, T, ln, N, B, acc, L in segs:
            t = max(0.0, min(ln, (p - a).dot(T)))
            q = a + T * t
            dist = (p - q).length
            if best is None or dist < best[0]:
                best = (dist, p - q, N, B, acc + t, L)
        dist, r, N, B, along, L = best
        if mode == "ribs":
            ang = math.atan2(r.dot(B), r.dot(N))
            k = math.cos(ang * count)
        else:
            k = math.cos(along / period * TAU)
        f = falloff(along / max(L, 1e-6)) if falloff else 1.0
        v.co += v.normal * amp * k * f
    me.update()
    return o


def decimate(o, tris):
    """Collapse-decimate to about `tris` triangles (keeps UVs, attributes, materials)."""
    me = o.data
    me.calc_loop_triangles()
    cur = len(me.loop_triangles)
    if cur <= tris:
        return o
    mod = o.modifiers.new("dec", "DECIMATE")
    mod.ratio = tris / cur
    mod.use_collapse_triangulate = True
    dg = bpy.context.evaluated_depsgraph_get()
    new = bpy.data.meshes.new_from_object(o.evaluated_get(dg))
    o.modifiers.remove(mod)
    old = o.data
    o.data = new
    bpy.data.meshes.remove(old)
    new.polygons.foreach_set("use_smooth", [True] * len(new.polygons))
    return o


def tris(o):
    o.data.calc_loop_triangles()
    return len(o.data.loop_triangles)


def surface_points(o, count, seed=0, where=None):
    """Area-weighted random points on a mesh: [(position, normal)], where(pos, nrm) filters."""
    me = o.data
    me.calc_loop_triangles()
    tri = []
    acc = 0.0
    for t in me.loop_triangles:
        acc += t.area
        tri.append((acc, t))
    rnd = random.Random(seed)
    out = []
    tries = 0
    while len(out) < count and tries < count * 40:
        tries += 1
        x = rnd.random() * acc
        lo, hi = 0, len(tri) - 1
        while lo < hi:
            mid = (lo + hi) // 2
            if tri[mid][0] < x:
                lo = mid + 1
            else:
                hi = mid
        t = tri[lo][1]
        a, b = rnd.random(), rnd.random()
        if a + b > 1:
            a, b = 1 - a, 1 - b
        vs = [me.vertices[i].co for i in t.vertices]
        p = vs[0] + (vs[1] - vs[0]) * a + (vs[2] - vs[0]) * b
        p = p + o.location
        nrm = t.normal.copy()
        if where is None or where(p, nrm):
            out.append((p, nrm))
    return out


def on_surface(o, p, d):
    """First hit from p along d on object o (creature space), or None."""
    from mathutils.bvhtree import BVHTree
    bvh = BVHTree.FromObject(o, bpy.context.evaluated_depsgraph_get())
    hit = bvh.ray_cast(V(p) - o.location, V(d).normalized())
    if hit[0] is None:
        return None
    return hit[0] + o.location, hit[1]


# ================================================================== parts
class Part:
    """A named, separately animated object (its origin is the pivot). Pieces added to it are joined
    when the model is finished. uv: relative texel density of this part in the atlas."""

    def __init__(self, name, pivot=(0, 0, 0), uv=1.0, tris=None):
        self.name = name
        self.pivot = V(pivot)
        self.uv = uv
        self.tris = tris
        self.pieces = []
        self.obj = None
        _S["parts"].append(self)

    def add(self, *objs, lod=True):
        """Add pieces; lod=False leaves them out of the far model (spines, gills, teeth, stamens)."""
        flat = []
        for o in objs:
            if isinstance(o, (list, tuple)):
                flat.extend(o)
            elif o is not None:
                flat.append(o)
        for o in flat:
            if not lod:
                o["nolod"] = 1
            self.pieces.append(o)
        return objs[0] if len(objs) == 1 else objs

    def build(self):
        if self.obj is not None:
            return self.obj
        objs = [o for o in self.pieces if o is not None]
        for o in objs:
            at = o.data.attributes.new("nolod", "INT", "FACE")
            flag = int(o.get("nolod", 0))
            if flag:
                at.data.foreach_set("value", [flag] * len(o.data.polygons))
            if o.location.length > 0:
                o.data.transform(Matrix.Translation(o.location))
                o.location = (0, 0, 0)
        bpy.ops.object.select_all(action="DESELECT")
        for o in objs:
            o.select_set(True)
        bpy.context.view_layer.objects.active = objs[0]
        if len(objs) > 1:
            bpy.ops.object.join()
        o = bpy.context.view_layer.objects.active
        o.name = self.name
        o.data.name = self.name
        o.data.validate(clean_customdata=False)
        o.data.transform(Matrix.Translation(-self.pivot))
        o.location = self.pivot
        if self.tris:
            decimate(o, self.tris)
        self.obj = o
        return o


def _piece_method(fn):
    def m(self, *a, lod=True, **k):
        o = fn(*a, **k)
        self.add(o, lod=lod)
        return o
    m.__name__ = fn.__name__
    m.__doc__ = fn.__doc__
    return m


for _fn in (tube, lathe, ellipsoid, blob, sheet, petal, eye, horn, limb, membrane_wing, block):
    setattr(Part, _fn.__name__, _piece_method(_fn))


def mirror_x(objs):
    """Mirrored copies (x -> -x) of pieces, with corrected winding."""
    out = []
    for o in (objs if isinstance(objs, (list, tuple)) else [objs]):
        c = o.copy()
        c.data = o.data.copy()
        _link(c)
        c.data.transform(Matrix.Translation(o.location))
        c.location = (0, 0, 0)
        c.data.transform(Matrix.Diagonal((-1, 1, 1, 1)))
        bm = bmesh.new()
        bm.from_mesh(c.data)
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
        bm.to_mesh(c.data)
        bm.free()
        c.data.update()
        out.append(c)
    return out


# ================================================================== finish: UV atlas, bakes, export
def _select(objs, active=None):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = active or objs[0]


def _uv_atlas(parts):
    objs = [p.obj for p in parts]
    _select(objs)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(62), island_margin=0.004, area_weight=0.0, correct_aspect=True,
                             scale_to_bounds=False)
    bpy.ops.uv.average_islands_scale()
    bpy.ops.object.mode_set(mode="OBJECT")
    for p in parts:
        if abs(p.uv - 1.0) > 1e-3:
            s = math.sqrt(p.uv)
            uvd = p.obj.data.uv_layers.active.data
            for d in uvd:
                d.uv = d.uv * s
    _select(objs)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(margin=0.006, rotate=True, scale=True)
    bpy.ops.object.mode_set(mode="OBJECT")


def _bake_graphs(img):
    """Per material: the recipe graph, an Emission and a Principled/Bump end; returns switches."""
    ends = []
    for name, m in _S["mats"].items():
        rc = _S["recipes"][name]
        g = G(m)
        alb, h = rc["recipe"](g)
        if rc["cavity"] > 0:
            ao = g.ao(0.06, 12)
            alb = g.cmul(alb, g.grey(g.maprange(ao, 0.0, 1.0, 1.0 - rc["cavity"], 1.0)))
        em = g.new("ShaderNodeEmission")
        g._set(G._inp(em, "Color"), alb)
        bsdf = g.new("ShaderNodeBsdfPrincipled")
        bump = g.new("ShaderNodeBump")
        g._set(G._inp(bump, "Height"), h)
        g._set(G._inp(bump, "Strength"), min(1.0, 0.55 * rc["bump"]))
        g._set(G._inp(bump, "Distance"), 0.004)
        g.nt.links.new(G._outp(bump, "Normal"), G._inp(bsdf, "Normal"))
        tex = g.new("ShaderNodeTexImage")
        g.nt.nodes.active = tex
        ends.append(dict(g=g, em=em, bsdf=bsdf, tex=tex))
    return ends


def _bake(objs, size):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.seed = 0
    sc.render.bake.margin = max(4, size // 64)
    sc.render.bake.target = "IMAGE_TEXTURES"
    albedo = bpy.data.images.new("albedo", size, size, alpha=False)
    normal = bpy.data.images.new("normal", size, size, alpha=False)
    normal.colorspace_settings.name = "Non-Color"
    ends = _bake_graphs(albedo)
    _select(objs)
    t0 = time.time()
    for e in ends:
        e["tex"].image = albedo
        e["g"].nt.links.new(e["em"].outputs[0], e["g"].out.inputs["Surface"])
    sc.cycles.samples = 6
    bpy.ops.object.bake(type="EMIT", use_clear=True, margin=sc.render.bake.margin)
    t1 = time.time()
    for e in ends:
        e["tex"].image = normal
        e["g"].nt.links.new(e["bsdf"].outputs[0], e["g"].out.inputs["Surface"])
    sc.cycles.samples = 2
    bpy.ops.object.bake(type="NORMAL", normal_space="TANGENT", use_clear=True, margin=sc.render.bake.margin)
    print("    bake albedo %.1fs normal %.1fs (%d px)" % (t1 - t0, time.time() - t1, size))
    albedo.pack()
    normal.pack()
    return albedo, normal


def _vertex_ao(objs, ground, dist, lo=0.32):
    sc = bpy.context.scene
    sc.world = sc.world or bpy.data.worlds.new("bake_world")
    sc.world.light_settings.distance = dist
    plane = None
    if ground:
        me = bpy.data.meshes.new("ground")
        s = 50.0
        me.from_pydata([(-s, -s, -0.002), (s, -s, -0.002), (s, s, -0.002), (-s, s, -0.002)], [], [(0, 1, 2, 3)])
        plane = _link(bpy.data.objects.new("ground", me))
    for o in objs:
        ca = o.data.color_attributes.new("AO", "BYTE_COLOR", "POINT")
        o.data.color_attributes.active_color = ca
    sc.render.bake.target = "VERTEX_COLORS"
    sc.cycles.samples = 48
    _select(objs)
    bpy.ops.object.bake(type="AO", use_clear=True)
    sc.render.bake.target = "IMAGE_TEXTURES"
    for o in objs:
        ca = o.data.color_attributes["AO"]
        for d in ca.data:
            a = d.color[0]
            v = lo + (1.0 - lo) * (a ** 0.85)
            d.color = (v, v, v, 1.0)
    if plane:
        bpy.data.objects.remove(plane)


def _final_materials(albedo, normal):
    for name, m in _S["mats"].items():
        rc = _S["recipes"][name]
        g = G(m)
        bsdf = g.new("ShaderNodeBsdfPrincipled")
        g.nt.links.new(bsdf.outputs[0], g.out.inputs["Surface"])
        ta = g.new("ShaderNodeTexImage")
        ta.image = albedo
        g.nt.links.new(ta.outputs["Color"], G._inp(bsdf, "Base Color"))
        tn = g.new("ShaderNodeTexImage")
        tn.image = normal
        nm = g.new("ShaderNodeNormalMap")
        g.nt.links.new(tn.outputs["Color"], G._inp(nm, "Color"))
        g.nt.links.new(G._outp(nm, "Normal"), G._inp(bsdf, "Normal"))
        G._inp(bsdf, "Roughness").default_value = rc["rough"]
        G._inp(bsdf, "Metallic").default_value = 0.0
        if rc["glow"]:
            g.nt.links.new(ta.outputs["Color"], G._inp(bsdf, "Emission Color"))
            G._inp(bsdf, "Emission Strength").default_value = 1.0
        _alpha(m, bsdf, rc)


def _alpha(m, bsdf, rc):
    if rc["alpha"] < 1.0:
        G._inp(bsdf, "Alpha").default_value = rc["alpha"]
        try:
            m.surface_render_method = "BLENDED"
        except AttributeError:
            m.blend_method = "BLEND"


def _plain_materials():
    """LOD: the same material names without images (the game reuses the near model's textures)."""
    for name, m in _S["mats"].items():
        rc = _S["recipes"][name]
        g = G(m)
        bsdf = g.new("ShaderNodeBsdfPrincipled")
        g.nt.links.new(bsdf.outputs[0], g.out.inputs["Surface"])
        G._inp(bsdf, "Base Color").default_value = (1, 1, 1, 1)
        G._inp(bsdf, "Roughness").default_value = rc["rough"]
        if rc["glow"]:
            G._inp(bsdf, "Emission Color").default_value = (1, 1, 1, 1)
            G._inp(bsdf, "Emission Strength").default_value = 1.0
        _alpha(m, bsdf, rc)


def _triangulate(o):
    mod = o.modifiers.new("tri", "TRIANGULATE")
    mod.quad_method = "SHORTEST_DIAGONAL"
    dg = bpy.context.evaluated_depsgraph_get()
    new = bpy.data.meshes.new_from_object(o.evaluated_get(dg))
    o.modifiers.remove(mod)
    old = o.data
    o.data = new
    bpy.data.meshes.remove(old)
    new.validate(clean_customdata=False)


def _export(path, objs):
    _select(objs)
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_tangents=True, export_vertex_color="ACTIVE",
                              export_image_format="AUTO", export_materials="EXPORT", export_extras=False,
                              export_animations=False)
    externalize_images(path)


def externalize_images(path):
    """Move the GLB's embedded images out to <glb name>_<image name>.png beside it and point the glTF
    images at them by uri (Godot loads them as ordinary project textures; a new PNG gets a VRAM-
    compressed .import), so the repository holds each atlas once and the GLB only the geometry."""
    path = pathlib.Path(path)
    b = path.read_bytes()
    jl = struct.unpack("<I", b[12:16])[0]
    j = json.loads(b[20:20 + jl])
    if not j.get("images"):
        return
    bin_at = 20 + jl
    bl = struct.unpack("<I", b[bin_at:bin_at + 4])[0]
    blob = b[bin_at + 8:bin_at + 8 + bl]
    views = j["bufferViews"]
    drop = set()
    for im in j["images"]:
        if "bufferView" not in im:
            continue
        bv = views[im["bufferView"]]
        off = bv.get("byteOffset", 0)
        name = "%s_%s.png" % (path.stem, im.get("name", "image"))
        (path.parent / name).write_bytes(blob[off:off + bv["byteLength"]])
        imp = path.parent / (name + ".import")
        if not imp.exists():   # first import straight to VRAM compression (an existing file keeps its settings)
            imp.write_text('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=2\n'
                           'compress/normal_map=%d\nmipmaps/generate=true\n' % (1 if name.endswith("_normal.png") else 0))
        drop.add(im.pop("bufferView"))
        im.pop("mimeType", None)
        im["uri"] = name
    remap, out, new_views = {}, bytearray(), []
    for i, bv in enumerate(views):
        if i in drop:
            continue
        off = bv.get("byteOffset", 0)
        data = blob[off:off + bv["byteLength"]]
        while len(out) % 4:
            out.append(0)
        nb = dict(bv)
        nb["byteOffset"] = len(out)
        out += data
        remap[i] = len(new_views)
        new_views.append(nb)
    while len(out) % 4:
        out.append(0)
    j["bufferViews"] = new_views
    for acc in j.get("accessors", []):
        if "bufferView" in acc:
            acc["bufferView"] = remap[acc["bufferView"]]
    j["buffers"][0]["byteLength"] = len(out)
    js = json.dumps(j, separators=(",", ":")).encode()
    js += b" " * ((4 - len(js) % 4) % 4)
    glb = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(out))
    glb += struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(out), 0x004E4942) + bytes(out)
    path.write_bytes(glb)


def _cpos(objs):
    """Creature-space rest position as a point attribute (bake recipes read 'cpos')."""
    for o in objs:
        me = o.data
        at = me.attributes.get("cpos") or me.attributes.new("cpos", "FLOAT_VECTOR", "POINT")
        loc = o.location
        for i, v in enumerate(me.vertices):
            at.data[i].vector = v.co + loc


def finish(tex=512, ground=True, ao_dist=None, budget=8000, lod=True, lod_tris=LOD_TRIS, out=None):
    """Join the parts, UV-pack one atlas, bake albedo / normal / vertex AO, export the near and LOD
    models. Returns (near tris, lod tris)."""
    name = _S["name"]
    out = pathlib.Path(out) if out else OUT
    out.mkdir(parents=True, exist_ok=True)
    parts = _S["parts"]
    for p in parts:
        p.build()
    # drop materials nothing uses
    used = set()
    for p in parts:
        for s in p.obj.data.materials:
            used.add(s.name)
    for k in list(_S["mats"].keys()):
        if k not in used:
            del _S["mats"][k]
    objs = [p.obj for p in parts]
    _cpos(objs)
    for o in objs:
        _triangulate(o)
    near = sum(tris(o) for o in objs)
    if near > budget:
        raise RuntimeError("%s: %d triangles > budget %d" % (name, near, budget))
    _uv_atlas(parts)
    lo = [min(v.co[i] + o.location[i] for o in objs for v in o.data.vertices) for i in range(3)]
    hi = [max(v.co[i] + o.location[i] for o in objs for v in o.data.vertices) for i in range(3)]
    size = max(hi[i] - lo[i] for i in range(3))
    albedo, normal = _bake(objs, tex)
    _vertex_ao(objs, ground, ao_dist or max(0.25, size * 0.3))
    for o in objs:
        if "cpos" in o.data.attributes:
            o.data.attributes.remove(o.data.attributes["cpos"])
        if "eloc" in o.data.attributes:
            o.data.attributes.remove(o.data.attributes["eloc"])
    _final_materials(albedo, normal)
    path = out / (name + ".glb")
    _export(path, objs)
    names = ", ".join("%s(%d)" % (o.name, tris(o)) for o in objs)
    part_names = [o.name for o in objs]
    lod_n = 0
    if lod:
        lod_n = _export_lod(objs, out / (name + "_lod.glb"), lod_tris)
    print("[creature] %s: tris=%d lod=%d tex=%d  %.0fs  parts: %s" % (name, near, lod_n, tex, time.time() - _S["t0"], names))
    REPORT.append((name, near, lod_n, tex, part_names))
    return near, lod_n


def _export_lod(objs, path, target):
    """One merged Body (everything but the wings, which keep flapping) decimated to `target`."""
    for o in objs:
        _drop_nolod(o)
    wings = [o for o in objs if o.name.startswith("Wing_")]
    rest = [o for o in objs if not o.name.startswith("Wing_")]
    total = sum(tris(o) for o in objs)
    share = {o.name: max(60, int(target * tris(o) / total)) for o in wings}
    for o in rest:
        o.data.transform(Matrix.Translation(o.location))
        o.location = (0, 0, 0)
    _select(rest)
    if len(rest) > 1:
        bpy.ops.object.join()
    body = bpy.context.view_layer.objects.active
    body.name = "Body"
    body.data.validate(clean_customdata=False)
    for o in wings:
        decimate(o, share[o.name])
    decimate(body, max(200, target - sum(tris(o) for o in wings)))
    for o in [body] + wings:
        _triangulate(o)
    # thin sheets resist collapsing: drop the smallest islands until the budget holds
    _cull_islands(body, max(200, target - sum(tris(o) for o in wings)))
    for o in wings:
        _cull_islands(o, share[o.name] + 40)
    _plain_materials()
    allo = [body] + wings
    _export(path, allo)
    return sum(tris(o) for o in allo)


def _drop_nolod(o):
    """Far model: delete the faces of pieces added with lod=False and the rims of thin sheets."""
    vals = [0] * len(o.data.polygons)
    for name in ("nolod", "thinrim"):
        at = o.data.attributes.get(name)
        if at is None:
            continue
        v = [0] * len(o.data.polygons)
        at.data.foreach_get("value", v)
        vals = [a or b for a, b in zip(vals, v)]
    if not any(vals):
        return
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if vals[f.index]], context="FACES")
    bm.to_mesh(o.data)
    bm.free()
    o.data.update()


def _cull_islands(o, target):
    """Delete the smallest connected islands (by extent: long stems stay, warts go first) until the
    mesh has <= target triangles."""
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    if len(bm.faces) <= target:
        bm.free()
        return
    seen = set()
    islands = []
    for f in bm.faces:
        if f in seen:
            continue
        stack, isl = [f], []
        seen.add(f)
        while stack:
            g = stack.pop()
            isl.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h not in seen:
                        seen.add(h)
                        stack.append(h)
        lo = Vector((1e9, 1e9, 1e9))
        hi = Vector((-1e9, -1e9, -1e9))
        for x in isl:
            for v in x.verts:
                lo = Vector((min(lo.x, v.co.x), min(lo.y, v.co.y), min(lo.z, v.co.z)))
                hi = Vector((max(hi.x, v.co.x), max(hi.y, v.co.y), max(hi.z, v.co.z)))
        islands.append(((hi - lo).length, isl))
    islands.sort(key=lambda t: t[0])
    n = len(bm.faces)
    drop = []
    for area, isl in islands:
        if n <= target:
            break
        drop.extend(isl)
        n -= len(isl)
    bmesh.ops.delete(bm, geom=drop, context="FACES")
    bm.to_mesh(o.data)
    bm.free()
    o.data.update()


def summary():
    print("\nsummary")
    for name, near, lod, tex, objs in REPORT:
        print("  %-26s tris=%5d  lod=%5d  tex=%4d  %s" % (name, near, lod, tex, ", ".join(objs)))
