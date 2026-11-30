"""v4.1 trees (spec v4.1 §5): procedural alien trees, a fern bush and their textures.
Run: /root/tools/bpyenv/bin/python tools/blender/gen_v41_trees.py [textures|models|all]

Writes
  game/assets/textures/trees/bark_albedo.png, bark_normal.png    tileable bark (Cycles bake)
  game/assets/textures/trees/stalk_albedo.png, stalk_normal.png  tileable mushroom fibre (Cycles bake)
  game/assets/textures/trees/leaf_atlas.png                      leaf-cluster cards with alpha
  game/assets/models/props/alien_tree_jungle[_b|_c][_lod].glb
  game/assets/models/props/alien_tree_mushroom[_b][_lod].glb
  game/assets/models/props/fern_bush.glb

Every model has three mesh nodes (one surface each), which the game gives the tree_sway
shaders (props_scatter.gd):
  Bark   material "Bark" or "BarkStalk"  trunk, limbs, twigs, roots / mushroom stalk and cap
  Leaves material "Leaf"                 alpha-cut cards from leaf_atlas.png (gills, fronds)
  Glow   material "Glow"                 pods and spots, recoloured with the planet glow colour
Vertex colour: R = ambient occlusion, G = sway weight (0 at the trunk base .. 1 at the leaf
tips), B = per-branch phase / variation, A = how much the planet plant colour tints it.
Fixed seeds: running it again writes the same files.
"""
import math
import pathlib
import random
import struct
import sys
import zlib

import bpy
import addon_utils  # noqa: E402  (only importable once bpy is loaded)
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

ROOT = pathlib.Path(__file__).resolve().parents[2]
PROPS = ROOT / "game" / "assets" / "models" / "props"
TEX = ROOT / "game" / "assets" / "textures" / "trees"
UP = Vector((0.0, 0.0, 1.0))
GILL_GLOW = 0.55   # leaf vertex alpha below 1 glows (1 - alpha) with the planet glow colour

# ---------------------------------------------------------------- leaf atlas cells (pixels, top-left origin)
ATLAS = 1024
CELLS = {
	"broad": (0, 0, 512, 512, (0.5, 0.97)),        # x0, y0, x1, y1, attach point (fraction, y down)
	"ribbon": (512, 0, 1024, 512, (0.5, 0.03)),    # hanging: attached at the top
	"frond": (0, 512, 256, 1024, (0.5, 0.985)),
	"frond2": (256, 512, 512, 1024, (0.5, 0.985)),
	"gill": (512, 512, 768, 1024, (0.0, 0.0)),
	"vine": (768, 512, 1024, 1024, (0.5, 0.02)),
}


# ================================================================ PNG writer (deterministic, no PIL)
def write_png(path, arr):
	"""arr: HxWxC uint8 (C = 3 or 4), rows top to bottom."""
	arr = np.ascontiguousarray(arr, dtype=np.uint8)
	h, w, c = arr.shape
	raw = b"".join(b"\x00" + arr[y].tobytes() for y in range(h))

	def chunk(tag, data):
		return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

	color_type = 6 if c == 4 else 2
	png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, color_type, 0, 0, 0))
	png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
	path.parent.mkdir(parents=True, exist_ok=True)
	path.write_bytes(png)
	print("  wrote", path.relative_to(ROOT), arr.shape)


def to_u8(x):
	return np.clip(np.round(x * 255.0), 0, 255).astype(np.uint8)


def lin_to_srgb(x):
	x = np.clip(x, 0.0, 1.0)
	return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1 / 2.4) - 0.055)


# ================================================================ Cycles bakes of tileable 4D noise
def _cycles_scene():
	bpy.ops.wm.read_factory_settings(use_empty=True)
	addon_utils.enable("cycles", default_set=True)
	sc = bpy.context.scene
	sc.render.engine = "CYCLES"
	sc.cycles.device = "CPU"
	sc.cycles.samples = 1
	sc.cycles.seed = 0
	sc.render.bake.margin = 0
	bpy.ops.mesh.primitive_plane_add(size=2)
	return bpy.context.active_object


class Nodes:
	"""Tiny node-graph helper: tileable coordinates on a 4D torus (u, v wrap at 0..1)."""

	def __init__(self, mat):
		self.nt = mat.node_tree
		for n in list(self.nt.nodes):
			self.nt.nodes.remove(n)
		tc = self.nt.nodes.new("ShaderNodeTexCoord")
		sep = self.nt.nodes.new("ShaderNodeSeparateXYZ")
		self.nt.links.new(tc.outputs["UV"], sep.inputs[0])
		self.u = self.op("MULTIPLY", sep.outputs[0], math.tau)
		self.v = self.op("MULTIPLY", sep.outputs[1], math.tau)

	def op(self, kind, a, b=None):
		n = self.nt.nodes.new("ShaderNodeMath")
		n.operation = kind
		for i, x in enumerate([a, b]):
			if x is None:
				continue
			if isinstance(x, (int, float)):
				n.inputs[i].default_value = float(x)
			else:
				self.nt.links.new(x, n.inputs[i])
		return n.outputs[0]

	def torus(self, ru, rv, off=(0.0, 0.0, 0.0, 0.0)):
		"""4D point on a torus: ru radius around u, rv around v (bigger radius = more features)."""
		x = self.op("ADD", self.op("MULTIPLY", self.op("COSINE", self.u), ru), off[0])
		y = self.op("ADD", self.op("MULTIPLY", self.op("SINE", self.u), ru), off[1])
		z = self.op("ADD", self.op("MULTIPLY", self.op("COSINE", self.v), rv), off[2])
		w = self.op("ADD", self.op("MULTIPLY", self.op("SINE", self.v), rv), off[3])
		cmb = self.nt.nodes.new("ShaderNodeCombineXYZ")
		for i, s in enumerate([x, y, z]):
			self.nt.links.new(s, cmb.inputs[i])
		return cmb.outputs[0], w

	def noise(self, ru, rv, scale, detail=3.0, rough=0.5, distortion=0.0, off=(0, 0, 0, 0)):
		vec, w = self.torus(ru, rv, off)
		n = self.nt.nodes.new("ShaderNodeTexNoise")
		n.noise_dimensions = "4D"
		self.nt.links.new(vec, n.inputs["Vector"])
		self.nt.links.new(w, n.inputs["W"])
		n.inputs["Scale"].default_value = scale
		n.inputs["Detail"].default_value = detail
		n.inputs["Roughness"].default_value = rough
		n.inputs["Distortion"].default_value = distortion
		return n.outputs["Fac"]

	def voronoi(self, ru, rv, scale, feature="DISTANCE_TO_EDGE", off=(0, 0, 0, 0), randomness=1.0):
		vec, w = self.torus(ru, rv, off)
		n = self.nt.nodes.new("ShaderNodeTexVoronoi")
		n.voronoi_dimensions = "4D"
		n.feature = feature
		self.nt.links.new(vec, n.inputs["Vector"])
		self.nt.links.new(w, n.inputs["W"])
		n.inputs["Scale"].default_value = scale
		n.inputs["Randomness"].default_value = randomness
		return n.outputs["Distance"]

	def emit(self, value):
		em = self.nt.nodes.new("ShaderNodeEmission")
		self.nt.links.new(value, em.inputs["Color"])
		out = self.nt.nodes.new("ShaderNodeOutputMaterial")
		self.nt.links.new(em.outputs[0], out.inputs[0])


def bake_layer(builder, size):
	"""Bakes one scalar layer (builder(Nodes) -> socket) to a size x size float array (rows top-down)."""
	ob = _cycles_scene()
	mat = bpy.data.materials.new("bake")
	ob.data.materials.append(mat)
	nodes = Nodes(mat)
	nodes.emit(builder(nodes))
	img = bpy.data.images.new("bake", size, size, float_buffer=True)
	img.colorspace_settings.name = "Non-Color"
	tn = nodes.nt.nodes.new("ShaderNodeTexImage")
	tn.image = img
	nodes.nt.nodes.active = tn
	bpy.ops.object.bake(type="EMIT")
	a = np.empty(size * size * 4, np.float32)
	img.pixels.foreach_get(a)
	return a.reshape(size, size, 4)[::-1, :, 0].astype(np.float64)


def norm01(a, lo=1.0, hi=99.0):
	p0, p1 = np.percentile(a, lo), np.percentile(a, hi)
	return np.clip((a - p0) / max(p1 - p0, 1e-6), 0.0, 1.0)


def smooth(e0, e1, x):
	t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3 - 2 * t)


def normal_from_height(h, strength):
	"""Tangent-space normal map (OpenGL convention, +Y up) from a tileable height field."""
	dx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * 0.5
	dy = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * 0.5
	nx, ny, nz = -dx * strength, dy * strength, np.ones_like(h)
	ln = np.sqrt(nx * nx + ny * ny + nz * nz)
	return np.stack([nx / ln, ny / ln, nz / ln], axis=-1) * 0.5 + 0.5


def warp(a, wx, wy, amount):
	"""Domain warp of a tileable array by two tileable noise fields (-0.5..0.5), wrapping."""
	h, w = a.shape
	yy, xx = np.mgrid[0:h, 0:w]
	sx = (xx + (wx - 0.5) * amount * w).round().astype(int) % w
	sy = (yy + (wy - 0.5) * amount * h * 0.5).round().astype(int) % h
	return a[sy, sx]


def make_bark(size=1024):
	print("bark texture")
	# long vertical plates split by furrows (anisotropic 4D voronoi, warped), fibrous ridges on top
	plates = bake_layer(lambda n: n.voronoi(1.15, 0.16, 2.1, off=(3, 1, 2, 5), randomness=0.9), size)
	fibre = bake_layer(lambda n: n.noise(2.6, 0.09, 3.0, detail=8.0, rough=0.62, distortion=0.25), size)
	coarse = bake_layer(lambda n: n.noise(0.6, 0.3, 2.0, detail=3.0, rough=0.5, off=(7, 2, 9, 1)), size)
	grain = bake_layer(lambda n: n.noise(1.0, 0.6, 16.0, detail=3.0, rough=0.6, off=(5, 5, 1, 3)), size)
	wx = norm01(bake_layer(lambda n: n.noise(0.5, 0.35, 2.5, detail=2.0, off=(1, 9, 4, 4)), size))
	wy = norm01(bake_layer(lambda n: n.noise(0.5, 0.35, 2.5, detail=2.0, off=(8, 3, 6, 2)), size))
	plates = warp(norm01(plates, 0.0, 99.5), wx, wy, 0.06)
	fibre = norm01(fibre)
	fibre = 1.0 - np.abs(fibre * 2.0 - 1.0)               # ridged fibres: sharp crests
	coarse = norm01(coarse)
	grain = norm01(grain)
	groove = smooth(0.02, 0.2, plates)                     # 0 down in the furrows
	bulge = smooth(0.0, 0.55, plates)                      # plates are rounded
	height = 0.45 * bulge + 0.3 * groove * fibre + 0.15 * grain + 0.1 * coarse
	lichen_m = smooth(0.7, 0.85, coarse) * groove * smooth(0.4, 0.7, grain)
	deep = np.array([0.012, 0.009, 0.007])                 # linear colours
	mid = np.array([0.06, 0.046, 0.036])
	light = np.array([0.2, 0.165, 0.13])
	lichen = np.array([0.2, 0.23, 0.18])
	t = np.clip(0.55 * fibre * groove + 0.3 * coarse + 0.15 * grain, 0, 1)
	col = mid + (light - mid) * t[..., None]
	col = col * (0.85 + 0.3 * grain)[..., None]
	col = deep + (col - deep) * (groove ** 0.7)[..., None]
	col = col + (lichen - col) * (lichen_m * 0.6)[..., None]
	write_png(TEX / "bark_albedo.png", to_u8(lin_to_srgb(col)))
	write_png(TEX / "bark_normal.png", to_u8(normal_from_height(height, 14.0)))


def make_stalk(size=1024):
	print("stalk texture")
	fibre = bake_layer(lambda n: n.noise(3.2, 0.08, 3.0, detail=8.0, rough=0.65, distortion=0.15), size)
	strand = bake_layer(lambda n: n.noise(1.4, 0.1, 2.5, detail=4.0, rough=0.5, off=(9, 3, 3, 7)), size)
	bands = bake_layer(lambda n: n.noise(0.12, 0.9, 2.2, detail=3.0, rough=0.5, off=(4, 1, 6, 2)), size)
	speck = bake_layer(lambda n: n.voronoi(1.5, 0.7, 7.0, feature="F1", off=(2, 8, 3, 3)), size)
	fibre = norm01(fibre)
	fibre = 1.0 - np.abs(fibre * 2.0 - 1.0)
	strand = norm01(strand)
	bands = norm01(bands)
	speck = 1.0 - smooth(0.0, 0.1, norm01(speck, 0.0, 100.0))
	height = 0.5 * fibre + 0.35 * strand + 0.1 * bands - 0.3 * speck
	pale = np.array([0.66, 0.62, 0.53])
	deep = np.array([0.25, 0.22, 0.18])
	col = deep + (pale - deep) * np.clip(0.2 + 0.5 * fibre + 0.4 * strand, 0, 1)[..., None]
	col = col * (0.85 + 0.25 * bands)[..., None]
	col = col * (1.0 - 0.45 * speck)[..., None]
	write_png(TEX / "stalk_albedo.png", to_u8(lin_to_srgb(col)))
	write_png(TEX / "stalk_normal.png", to_u8(normal_from_height(height, 10.0)))


# ================================================================ leaf atlas (painted with numpy)
class Canvas:
	def __init__(self, size):
		self.col = np.zeros((size, size), np.float64)   # grey value (sRGB-ish, tinted in the game)
		self.a = np.zeros((size, size), np.float64)
		self.size = size

	def _box_blur(self, m, r):
		k = 2 * r + 1
		c = np.pad(m, r, mode="edge").cumsum(0)
		c = np.vstack([c[k - 1:k], c[k:] - c[:-k]]).cumsum(1)
		c = np.hstack([c[:, k - 1:k], c[:, k:] - c[:, :-k]])
		return c / (k * k)

	def paint(self, x0, y0, mask, value, shadow=0.38, shadow_r=7, shadow_off=(4, 6)):
		"""Composites a shape (mask/value arrays at x0,y0) over the canvas, darkening what lies below."""
		h, w = mask.shape
		ys, xs = slice(y0, y0 + h), slice(x0, x0 + w)
		if shadow > 0:
			pad = shadow_r * 2 + 8
			m = np.zeros((h + 2 * pad, w + 2 * pad))
			m[pad:pad + h, pad:pad + w] = mask
			sh = self._box_blur(m, shadow_r)
			sh = np.roll(np.roll(sh, shadow_off[1], 0), shadow_off[0], 1)
			yy0, xx0 = y0 - pad, x0 - pad
			cy0, cx0 = max(yy0, 0), max(xx0, 0)
			cy1, cx1 = min(yy0 + h + 2 * pad, self.size), min(xx0 + w + 2 * pad, self.size)
			sub = sh[cy0 - yy0:cy1 - yy0, cx0 - xx0:cx1 - xx0]
			self.col[cy0:cy1, cx0:cx1] *= 1.0 - shadow * sub
		a = self.a[ys, xs]
		self.col[ys, xs] = self.col[ys, xs] * (1 - mask) + value * mask
		self.a[ys, xs] = a + (1 - a) * mask


def curve_points(p0, p1, p2, n=48):
	t = np.linspace(0.0, 1.0, n)[:, None]
	return (1 - t) ** 2 * p0 + 2 * (1 - t) * t * p1 + t * t * p2


def blade(canvas, base, ctrl, tip, width, rng, kind="broad", shade=0.85, clip=None):
	"""Paints a leaf blade along a quadratic curve base -> tip. width: max half-width (px)."""
	base, ctrl, tip = np.array(base, float), np.array(ctrl, float), np.array(tip, float)
	pts = curve_points(base, ctrl, tip)
	pad = width * 1.4 + 4
	x0 = int(max(math.floor(pts[:, 0].min() - pad), 0))
	y0 = int(max(math.floor(pts[:, 1].min() - pad), 0))
	x1 = int(min(math.ceil(pts[:, 0].max() + pad), canvas.size))
	y1 = int(min(math.ceil(pts[:, 1].max() + pad), canvas.size))
	if clip is not None:
		x0, y0 = max(x0, clip[0]), max(y0, clip[1])
		x1, y1 = min(x1, clip[2]), min(y1, clip[3])
	if x1 <= x0 or y1 <= y0:
		return
	yy, xx = np.mgrid[y0:y1, x0:x1].astype(float)
	s, dist, side, end = polyline_field(pts, xx, yy)
	# half-width profile along the blade
	if kind == "broad":
		prof = np.sin(np.pi * np.clip(s, 0, 1) ** 0.75) ** 0.85 * (1 - 0.25 * s)
		prof *= 1 + 0.07 * np.sin(s * 9 * np.pi + (side > 0) * 1.7)          # scalloped edge
	elif kind == "ribbon":
		prof = np.clip(np.sin(np.pi * np.clip(s, 0, 1) ** 0.55), 0, 1) ** 0.6 * (1 - 0.55 * s)
	elif kind == "pinna":
		prof = np.sin(np.pi * np.clip(s, 0, 1) ** 0.85) ** 0.7
		prof *= 1 + 0.12 * np.sin(s * 14 * np.pi)
	else:
		prof = np.sin(np.pi * np.clip(s, 0, 1)) ** 0.5
	hw = np.maximum(width * prof, 0.6)
	q = dist / hw
	edge = np.clip((hw - dist) / 1.2 + 0.5, 0, 1)
	mask = edge * np.where(end, 0.0, 1.0)
	# veins: light midrib, lateral veins sweeping to the tip, darker margins, folded halves
	mid = np.clip(1.0 - dist / 1.6, 0, 1)
	lat_n = {"broad": 9, "ribbon": 22, "pinna": 5}.get(kind, 6)
	lat = np.abs(np.sin((s * lat_n - q * 0.55) * np.pi))
	lat = np.clip(1.0 - lat / 0.12, 0, 1) * (q < 0.92)
	val = shade * np.where(side > 0, 1.0, 0.86)
	val = val * (1.0 - 0.28 * smooth(0.55, 1.0, q))
	val = val + 0.14 * lat + 0.22 * mid
	val = val * (0.92 + 0.12 * s)
	val = val + rng.uniform(-0.03, 0.03)
	canvas.paint(x0, y0, mask, np.clip(val, 0, 1))


def stem(canvas, a, b, ctrl, w0, w1, value=0.45, clip=None):
	pts = curve_points(np.array(a, float), np.array(ctrl, float), np.array(b, float), 32)
	pad = w0 + 4
	x0 = int(max(pts[:, 0].min() - pad, 0))
	y0 = int(max(pts[:, 1].min() - pad, 0))
	x1 = int(min(pts[:, 0].max() + pad, canvas.size))
	y1 = int(min(pts[:, 1].max() + pad, canvas.size))
	if clip is not None:
		x0, y0 = max(x0, clip[0]), max(y0, clip[1])
		x1, y1 = min(x1, clip[2]), min(y1, clip[3])
	yy, xx = np.mgrid[y0:y1, x0:x1].astype(float)
	s, dist, _side, _end = polyline_field(pts, xx, yy)
	hw = w0 + (w1 - w0) * s
	mask = np.clip((hw - dist) / 1.0 + 0.5, 0, 1)
	canvas.paint(x0, y0, mask, value, shadow=0.2, shadow_r=3, shadow_off=(2, 3))


def polyline_field(pts, xx, yy):
	"""Per pixel: arc parameter s (0..1), distance and signed side to a polyline; end = beyond either end."""
	a = pts[:-1]
	ab = pts[1:] - a
	seg_len = np.linalg.norm(ab, axis=-1)
	cum = np.concatenate([[0.0], np.cumsum(seg_len)])
	P = np.stack([xx, yy], -1)[:, :, None, :]
	ap = P - a[None, None]
	t_raw = (ap * ab[None, None]).sum(-1) / np.maximum(seg_len ** 2, 1e-9)[None, None]
	t = np.clip(t_raw, 0.0, 1.0)
	proj = a[None, None] + ab[None, None] * t[..., None]
	d2 = ((P - proj) ** 2).sum(-1)
	k = d2.argmin(-1)
	tk = np.take_along_axis(t, k[..., None], -1)[..., 0]
	trk = np.take_along_axis(t_raw, k[..., None], -1)[..., 0]
	s = (cum[k] + tk * seg_len[k]) / cum[-1]
	dist = np.sqrt(np.take_along_axis(d2, k[..., None], -1)[..., 0])
	abk = ab[k]
	apk = np.stack([xx, yy], -1) - a[k]
	side = abk[..., 0] * apk[..., 1] - abk[..., 1] * apk[..., 0]
	end = ((k == 0) & (trk < 0)) | ((k == len(ab) - 1) & (trk > 1))
	return s, dist, side, end


def paint_broad(cv, rng):
	x0, y0, x1, y1, _ = CELLS["broad"]
	cx, by = (x0 + x1) / 2, y1 - 14
	clip = (x0 + 2, y0 + 2, x1 - 2, y1 - 2)
	# a branchlet spray: a main stem and two side stems with alternate leaves, tips first so
	# the lower leaves overlap the upper ones
	stems = [((cx, by + 10), (cx + 10, y0 + 250), (cx - 6, y0 + 95), 6.5, 2.0)]
	for sgn in (-1, 1):
		a = (cx + sgn * 4, by - 120)
		stems.append((a, (cx + sgn * 130, by - 220), (cx + sgn * 170, y0 + 165), 4.5, 1.5))
	leaves = []
	for (a, c, b, w0, w1) in stems:
		pts = curve_points(np.array(a, float), np.array(c, float), np.array(b, float), 40)
		n = 9
		for k in range(n):
			t = 0.18 + 0.8 * k / (n - 1)
			p = pts[int(t * 39)]
			q = pts[min(int(t * 39) + 2, 39)]
			tx, ty = (q - p) / max(np.linalg.norm(q - p), 1e-6)
			sgn = 1 if k % 2 else -1
			ang = math.atan2(tx, -ty) + sgn * rng.uniform(0.55, 0.95)
			ln = rng.uniform(105, 145) * (1.15 - 0.45 * t)
			tip = (p[0] + math.sin(ang) * ln, p[1] - math.cos(ang) * ln)
			bend = rng.uniform(-0.3, 0.3)
			ctrl = (p[0] + math.sin(ang + bend) * ln * 0.5, p[1] - math.cos(ang + bend) * ln * 0.5)
			leaves.append((t, (p[0], p[1]), ctrl, tip, ln * rng.uniform(0.2, 0.26)))
		leaves.append((1.05, tuple(pts[-4]), tuple(pts[-1] + (pts[-1] - pts[-6]) * 0.8), tuple(pts[-1] + (pts[-1] - pts[-6]) * 2.4), 30.0))
	for (a, c, b, w0, w1) in stems:
		stem(cv, a, b, c, w0, w1, 0.4, clip)
	leaves.sort(key=lambda l: -l[0])
	for t, b, c, tip, wdt in leaves:
		blade(cv, b, c, tip, wdt, rng, "broad", rng.uniform(0.7, 0.92), clip)


def paint_ribbon(cv, rng):
	x0, y0, x1, y1, _ = CELLS["ribbon"]
	cx, ty = (x0 + x1) / 2, y0 + 14
	clip = (x0 + 2, y0 + 2, x1 - 2, y1 - 2)
	for i in range(15):
		ang = -1.0 + 2.0 * (i + rng.uniform(-0.4, 0.4)) / 14.0
		spread = math.sin(ang) * rng.uniform(110, 200)
		ln = rng.uniform(330, 470)
		base = (cx + math.sin(ang) * 18, ty + 6)
		ctrl = (cx + spread * 1.2, ty + ln * 0.25)
		tip = (cx + spread * 0.75 + rng.uniform(-30, 30), min(ty + ln, y1 - 10))
		blade(cv, base, ctrl, tip, rng.uniform(15, 24), rng, "ribbon", rng.uniform(0.7, 0.9), clip)
	stem(cv, (cx, y0 + 4), (cx, ty + 20), (cx, ty + 10), 7.0, 5.0, 0.4, clip)


def paint_frond(cv, rng, cell, curl):
	x0, y0, x1, y1, _ = CELLS[cell]
	cx = (x0 + x1) / 2
	base, tip = (cx, y1 - 6), (cx + curl * 40, y0 + 16)
	clip = (x0 + 2, y0 + 2, x1 - 2, y1 - 2)
	rach = curve_points(np.array(base, float), np.array((cx - curl * 30, (y0 + y1) / 2), float), np.array(tip, float), 40)
	pairs = 17
	for i in range(pairs):
		t = 0.1 + 0.88 * i / (pairs - 1)
		p = rach[int(t * 39)]
		ln = 108 * math.sin(math.pi * min(1.0, t * 1.15) ** 0.8) * (1.05 - 0.5 * t) + 14
		for sgn in (-1, 1):
			ang = sgn * (1.05 - 0.25 * t) + rng.uniform(-0.06, 0.06)
			tipp = (p[0] + math.sin(ang) * ln, p[1] - math.cos(ang) * ln - 10)
			ctrl = (p[0] + math.sin(ang) * ln * 0.5, p[1] - math.cos(ang) * ln * 0.5 + 6)
			blade(cv, (p[0], p[1]), ctrl, tipp, 11.0 * (1.1 - 0.4 * t), rng, "pinna", rng.uniform(0.74, 0.9), clip)
	stem(cv, base, tip, (cx - curl * 30, (y0 + y1) / 2), 5.0, 1.5, 0.5, clip)


def paint_gill(cv, rng):
	x0, y0, x1, y1, _ = CELLS["gill"]
	w, h = x1 - x0, y1 - y0
	u = (np.arange(w) + 0.5) / w
	v = (np.arange(h) + 0.5) / h
	depth = np.sin(np.pi * u) ** 0.55 * 0.9 + 0.04 * np.sin(u * 37.0) + 0.03 * np.sin(u * 91.0 + 1.0)
	vv, dd = np.meshgrid(v, depth, indexing="ij")
	mask = np.clip((dd - vv) * h / 1.5 + 0.5, 0, 1)
	stri = 0.5 + 0.5 * np.sin(np.arange(w) * 0.9 + np.sin(np.arange(w) * 0.07) * 4)[None, :]
	val = 0.6 + 0.25 * (vv / np.maximum(dd, 0.05)) - 0.08 * stri
	edge = smooth(0.82, 1.0, vv / np.maximum(dd, 0.05))
	val = val + 0.15 * edge
	cv.paint(x0, y0, mask, np.clip(val, 0, 1), shadow=0.0)


def paint_vine(cv, rng):
	x0, y0, x1, y1, _ = CELLS["vine"]
	clip = (x0 + 2, y0 + 2, x1 - 2, y1 - 2)
	for i in range(5):
		sx = x0 + 40 + i * (x1 - x0 - 80) / 4 + rng.uniform(-8, 8)
		ln = rng.uniform(260, 480)
		sway = rng.uniform(-30, 30)
		a, c, b = (sx, y0 + 6), (sx + sway, y0 + ln * 0.5), (sx + sway * 0.4, y0 + ln)
		stem(cv, a, b, c, 5.5, 3.0, 0.55, clip)
		pts = curve_points(np.array(a), np.array(c), np.array(b), 30)
		for j in range(3, 30, 2):
			p = pts[j]
			sgn = 1 if j % 4 < 2 else -1
			lf = rng.uniform(26, 38)
			blade(cv, p, (p[0] + sgn * lf * 0.6, p[1] + lf * 0.2), (p[0] + sgn * lf, p[1] + lf * 0.8), 10.0, rng, "pinna", 0.8, clip)


def make_atlas():
	print("leaf atlas")
	rng = random.Random(4101)
	cv = Canvas(ATLAS)
	paint_broad(cv, rng)
	paint_ribbon(cv, rng)
	paint_frond(cv, rng, "frond", 0.3)
	paint_frond(cv, rng, "frond2", -0.5)
	paint_gill(cv, rng)
	paint_vine(cv, rng)
	a = np.clip(cv.a, 0, 1)
	g = np.clip(cv.col, 0, 1)
	# bleed colour into the transparent area so mipmaps don't fringe dark
	acc, wsum = g * (a > 0.5), (a > 0.5).astype(float)
	fill = np.where(a > 0.5, g, 0.0)
	for r in (2, 4, 8, 16, 32, 64):
		bc = cv._box_blur(acc, r)
		bw = cv._box_blur(wsum, r)
		est = np.where(bw > 1e-4, bc / np.maximum(bw, 1e-4), 0.0)
		fill = np.where((a <= 0.5) & (fill == 0.0), est, fill)
	g = np.where(a > 0.5, g, np.where(fill > 0, fill, 0.6))
	rgb = np.stack([g, g, g * 0.97], -1)
	write_png(TEX / "leaf_atlas.png", np.concatenate([to_u8(rgb), to_u8(a)[..., None]], -1))


def cell_uv(name, fu, fv):
	"""Atlas cell fraction (fu across, fv down from the cell top) -> Blender UV (origin bottom-left)."""
	x0, y0, x1, y1, _ = CELLS[name]
	x = x0 + (x1 - x0) * fu
	y = y0 + (y1 - y0) * fv
	return (x / ATLAS, 1.0 - y / ATLAS)


# ================================================================ geometry
class Part:
	"""One surface: vertices, faces with per-corner UVs, vertex colours, optional custom normals."""

	def __init__(self):
		self.v = []
		self.col = []
		self.nrm = []
		self.faces = []
		self.uvs = []
		self.leafy = []   # per face: counts as a partial occluder for the AO rays

	def vert(self, co, col, nrm=None):
		self.v.append(Vector(co))
		self.col.append(list(col))
		self.nrm.append(nrm)
		return len(self.v) - 1

	def face(self, idx, uv, leafy=False):
		self.faces.append(tuple(idx))
		self.uvs.append(tuple(uv))
		self.leafy.append(leafy)

	def tris(self):
		n = 0
		for f in self.faces:
			n += len(f) - 2
		return n


class Model:
	def __init__(self, bark_mat="Bark"):
		self.bark, self.leaf, self.glow = Part(), Part(), Part()
		self.bark_mat = bark_mat

	def tris(self):
		return self.bark.tris() + self.leaf.tris() + self.glow.tris()


class Curve:
	"""Centre line sampled finely; at(t) interpolates position and tangent for t in 0..1."""

	def __init__(self, pts):
		self.p = [Vector(p) for p in pts]
		self.s = [0.0]
		for i in range(1, len(self.p)):
			self.s.append(self.s[-1] + (self.p[i] - self.p[i - 1]).length)
		self.length = self.s[-1]

	def at(self, t):
		t = min(max(t, 0.0), 1.0)
		target = t * self.length
		lo, hi = 0, len(self.s) - 1
		while hi - lo > 1:
			mid = (lo + hi) // 2
			if self.s[mid] <= target:
				lo = mid
			else:
				hi = mid
		seg = max(self.s[hi] - self.s[lo], 1e-9)
		f = (target - self.s[lo]) / seg
		pos = self.p[lo].lerp(self.p[hi], f)
		tan = (self.p[hi] - self.p[lo]).normalized()
		return pos, tan


def rand_unit(rng):
	v = Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1)))
	return v.normalized() if v.length > 1e-6 else Vector((1, 0, 0))


def grow(p0, d0, length, rng, n=24, bias=(0.0, 0.0), wiggle=0.0, wfreq=1.0):
	"""Grows a centre line from p0 along d0. bias = (start, end) pull toward +Z (negative droops)."""
	ph = [rng.uniform(0, math.tau) for _ in range(6)]
	pts = [Vector(p0)]
	d = Vector(d0).normalized()
	step = length / n
	side = d.orthogonal().normalized()
	side2 = d.cross(side).normalized()
	for i in range(n):
		t = (i + 0.5) / n
		b = bias[0] + (bias[1] - bias[0]) * t
		w = (math.sin(t * wfreq * 5.1 + ph[0]) + 0.5 * math.sin(t * wfreq * 11.3 + ph[1])) * side
		w += (math.sin(t * wfreq * 4.3 + ph[2]) + 0.5 * math.sin(t * wfreq * 9.7 + ph[3])) * side2
		d = (d + UP * b * step + w * wiggle * step).normalized()
		pts.append(pts[-1] + d * step)
	return Curve(pts)


class Branch:
	def __init__(self, curve, r0, r1, level, sway0, sway_gain, phase, tint, taper=1.0, rfunc=None, ground=False):
		self.curve, self.r0, self.r1, self.level = curve, r0, r1, level
		self.sway0, self.sway_gain, self.phase, self.tint = sway0, sway_gain, phase, tint
		self.taper, self.rfunc, self.ground = taper, rfunc, ground

	def radius(self, t):
		return self.r1 + (self.r0 - self.r1) * (1.0 - t) ** self.taper

	def sway(self, t):
		return min(1.0, self.sway0 + self.sway_gain * t ** 1.3)


class Skeleton:
	def __init__(self):
		self.branches = []
		self.clusters = []     # dict(pos, dir, size, cell, sway, phase, crown, kind)
		self.pods = []         # dict(pos, dir, size, sway, phase)
		self.extra = []        # callables(model, lod) adding special geometry


def frame_rings(curve, ts):
	"""Rotation-minimising frames at the curve parameters ts: [(pos, tan, normal, binormal)]."""
	out = []
	pos, tan = curve.at(ts[0])
	nrm = tan.orthogonal().normalized()
	prev = tan
	for t in ts:
		pos, tan = curve.at(t)
		q = prev.rotation_difference(tan)
		nrm = (q @ nrm)
		nrm = (nrm - tan * nrm.dot(tan)).normalized()
		out.append((pos, tan, nrm, tan.cross(nrm).normalized()))
		prev = tan
	return out


def build_tube(part, br, sides, rings, tex_m=1.6, uv_rep=None, tip_close=True, ts=None):
	"""Tapered tube with UV seam sharing; u wraps uv_rep times around, v follows the arc length."""
	if ts is None:
		ts = [i / rings for i in range(rings + 1)]
	frames = frame_rings(br.curve, ts)
	if uv_rep is None:
		uv_rep = max(1, round(2 * math.pi * br.r0 / tex_m))
	vscale = uv_rep / max(2 * math.pi * br.r0, 0.05)
	ring_idx = []
	for t, (pos, tan, nrm, bnm) in zip(ts, frames):
		r = br.radius(t)
		row = []
		for j in range(sides):
			a = math.tau * j / sides
			dvec = nrm * math.cos(a) + bnm * math.sin(a)
			rr = r * (br.rfunc(t, a, pos) if br.rfunc else 1.0)
			row.append(part.vert(pos + dvec * rr, (1.0, br.sway(t), br.phase, br.tint)))
		ring_idx.append(row)
	for i in range(len(ts) - 1):
		v0 = ts[i] * br.curve.length * vscale
		v1 = ts[i + 1] * br.curve.length * vscale
		for j in range(sides):
			j1 = (j + 1) % sides
			u0 = uv_rep * j / sides
			u1 = uv_rep * (j + 1) / sides
			part.face((ring_idx[i][j], ring_idx[i][j1], ring_idx[i + 1][j1], ring_idx[i + 1][j]),
					  ((u0, v0), (u1, v0), (u1, v1), (u0, v1)))
	if tip_close:
		pos, tan = br.curve.at(1.0)
		tipv = part.vert(pos + tan * max(br.radius(1.0), 0.01) * 1.5, (1.0, br.sway(1.0), br.phase, br.tint))
		vt = br.curve.length * vscale + 0.1
		last = ring_idx[-1]
		for j in range(sides):
			j1 = (j + 1) % sides
			part.face((last[j], last[j1], tipv), ((uv_rep * j / sides, vt - 0.1), (uv_rep * (j + 1) / sides, vt - 0.1), (uv_rep * (j + 0.5) / sides, vt)))


def build_card(part, c, lod, grid=None):
	"""A leaf-cluster card: attached at c['pos'], growing along c['dir'], bent and cupped."""
	cell = CELLS[c["cell"]]
	au, av = cell[4]
	w, h = c["size"]
	d = c["dir"].normalized()
	s = c["side"] - d * c["side"].dot(d)
	s = s.normalized() if s.length > 1e-4 else d.orthogonal().normalized()
	n = s.cross(d).normalized()
	cols = 1
	rows = 1 if lod else 2
	if grid:
		cols, rows = grid
	idx = []
	for r in range(rows + 1):
		fv = r / rows                          # 0 at the cell top
		row = []
		for k in range(cols + 1):
			fu = k / cols
			along = (av - fv) if av > 0.5 else (fv - av)   # distance from the attach point, 0..1
			across = fu - au
			p = c["pos"] + d * along * h + s * across * w
			p += n * (c.get("cup", 0.12) * (abs(across) * 2) ** 2 * w * 0.5)
			p += -UP * (c.get("droop", 0.15) * along * along * h)
			sway = min(1.0, c["sway"] + 0.25 * along)
			cen = c["crown"]
			sph = (p - cen)
			sph = sph.normalized() if sph.length > 1e-4 else UP
			face_n = n if n.dot(sph) >= 0 else -n
			nn = (sph * 0.7 + face_n * 0.3 + UP * 0.15).normalized()
			row.append(part.vert(p, (1.0, sway, c["phase"], 1.0), nn))
		idx.append(row)
	for r in range(rows):
		for k in range(cols):
			uv = [cell_uv(c["cell"], (k + dk) / cols, (r + dr) / rows) for dk, dr in ((0, 0), (1, 0), (1, 1), (0, 1))]
			part.face((idx[r][k], idx[r][k + 1], idx[r + 1][k + 1], idx[r + 1][k]), uv, leafy=True)


def build_pod(part, stalk_part, p, lod):
	"""A glowing pod hanging on a short stalk (teardrop)."""
	d = p["dir"].normalized()
	L, R = p["size"]
	segs, rings = (5, 3) if lod else (6, 4)
	base = p["pos"] + d * p.get("hang", 0.25)
	if not lod and stalk_part is not None:
		br = Branch(Curve([p["pos"], base]), 0.035, 0.03, 3, p["sway"], 0.05, p["phase"], 0.2)
		build_tube(stalk_part, br, 3, 1, tip_close=False)
	ax = d.orthogonal().normalized()
	ay = d.cross(ax).normalized()
	top = part.vert(base, (1.0, p["sway"], p["phase"], 1.0))
	rows = []
	for i in range(1, rings):
		t = i / rings
		rr = R * math.sin(math.pi * t) ** 0.8 * (0.6 + 0.4 * t)
		row = []
		for j in range(segs):
			a = math.tau * j / segs
			row.append(part.vert(base + d * (t * L) + (ax * math.cos(a) + ay * math.sin(a)) * rr, (1.0, min(1, p["sway"] + 0.05 * t), p["phase"], 1.0)))
		rows.append(row)
	bot = part.vert(base + d * L, (1.0, min(1, p["sway"] + 0.06), p["phase"], 1.0))
	for j in range(segs):
		j1 = (j + 1) % segs
		part.face((top, rows[0][j1], rows[0][j]), ((0.5, 1), (0.5, 0.9), (0.5, 0.9)))
		for i in range(len(rows) - 1):
			part.face((rows[i][j], rows[i][j1], rows[i + 1][j1], rows[i + 1][j]), ((0, 0), (1, 0), (1, 1), (0, 1)))
		part.face((rows[-1][j], rows[-1][j1], bot), ((0.5, 0.1), (0.5, 0.1), (0.5, 0)))


def spot(part, center, normal, r, sway, phase, segs=7):
	"""A low glowing dome (cap spots)."""
	n = normal.normalized()
	ax = n.orthogonal().normalized()
	ay = n.cross(ax).normalized()
	c = part.vert(center + n * r * 0.35, (1.0, sway, phase, 1.0))
	ring = [part.vert(center + (ax * math.cos(math.tau * j / segs) + ay * math.sin(math.tau * j / segs)) * r - n * r * 0.1,
					  (1.0, sway, phase, 1.0)) for j in range(segs)]
	for j in range(segs):
		part.face((c, ring[j], ring[(j + 1) % segs]), ((0.5, 0.5), (0, 0), (1, 0)))


# ---------------------------------------------------------------- tree skeletons
def flare_fn(r_lobes, h0, amp, base_amp=0.35, z0=0.0, bumps=0.05, seed=0):
	"""Root flare: buttress lobes near the ground fading with height (h0 m)."""
	brng = random.Random(seed)
	ph = [brng.uniform(0, math.tau) for _ in range(4)]

	def f(t, a, pos):
		z = max(pos.z - z0, 0.0)
		fl = math.exp(-z / h0)
		lob = 0.0
		for (la, lw, lp) in r_lobes:
			c = math.cos(a - la)
			if c > 0:
				lob += lw * c ** lp
		bump = 1.0 + bumps * (math.sin(a * 3 + pos.z * 1.7 + ph[0]) * 0.6 + math.sin(a * 7 + pos.z * 3.1 + ph[1]) * 0.4)
		return (1.0 + amp * fl * (base_amp + lob)) * bump
	return f


def add_twigs(sk, parent, rng, count, t_range, length, angle, radius_ratio, cell, card, sway_gain=0.35,
			  droop=-0.15, crown=None, extra_clusters=1, level=2, card_tilt=0.35, pods=0, pod_size=(0.45, 0.15), pod_p=0.15):
	twigs = []
	az0 = rng.uniform(0, math.tau)
	for i in range(count):
		t = t_range[0] + (t_range[1] - t_range[0]) * (i + rng.uniform(0.1, 0.9)) / count
		pos, tan = parent.curve.at(t)
		az = az0 + i * 2.39996 + rng.uniform(-0.3, 0.3)
		perp = tan.orthogonal().normalized()
		perp = Matrix.Rotation(az, 3, tan) @ perp
		ang = math.radians(rng.uniform(*angle))
		d = (tan * math.cos(ang) + perp * math.sin(ang)).normalized()
		d = (d + UP * 0.25).normalized()
		ln = rng.uniform(*length) * (1.0 - 0.3 * t)
		cv = grow(pos, d, ln, rng, n=6, bias=(0.1, droop), wiggle=0.25)
		r0 = max(parent.radius(t) * radius_ratio, 0.025)
		br = Branch(cv, r0, 0.012, level, parent.sway(t), sway_gain, (parent.phase + rng.uniform(0, 0.15)) % 1.0, parent.tint, 0.9)
		sk.branches.append(br)
		twigs.append(br)
		cen = crown if crown is not None else pos
		# leaf clusters at the tip and along the twig
		spots = [1.0] + [rng.uniform(0.45, 0.85) for _ in range(extra_clusters)]
		for ct in spots:
			cp, ctan = cv.at(ct)
			cdir = (ctan + UP * rng.uniform(0.1, 0.6)).normalized()
			for k in range(2):
				side = Matrix.Rotation(k * math.pi / 2 + rng.uniform(-0.4, 0.4), 3, cdir) @ cdir.orthogonal().normalized()
				if k == 0:   # first card lies flatter (seen from below), second stands up
					side = (side - UP * side.dot(UP)).normalized() if abs(side.z) < 0.99 else side
					cd = (cdir - UP * card_tilt).normalized()
				else:
					cd = cdir
				sz = rng.uniform(0.8, 1.15) * (0.75 + 0.25 * ct)
				sk.clusters.append({"pos": cp - cd * 0.05, "dir": cd, "side": side, "size": (card[0] * sz, card[1] * sz),
									"cell": cell if isinstance(cell, str) else rng.choice(cell), "sway": br.sway(ct),
									"phase": (br.phase + rng.uniform(0, 0.08)) % 1.0, "crown": cen, "cup": rng.uniform(0.05, 0.2),
									"droop": rng.uniform(0.05, 0.25), "pair": k, "tip": ct})
		pt = rng.uniform(0.15, 0.4)
		for _ in range(pods if rng.random() < pod_p else 0):
			pp, _t = cv.at(pt + rng.uniform(-0.06, 0.06))
			sk.pods.append({"pos": pp, "dir": (-UP + rand_unit(rng) * 0.25).normalized(),
							"size": (pod_size[0] * rng.uniform(0.8, 1.2), pod_size[1] * rng.uniform(0.85, 1.15)),
							"sway": br.sway(0.3), "phase": br.phase, "hang": rng.uniform(0.15, 0.4)})
	return twigs


def jungle_a(rng):
	"""Tall emergent: a slender S-curved trunk with root flare, an umbrella crown on arching limbs."""
	sk = Skeleton()
	H = 15.5
	lobes = [(rng.uniform(0, math.tau), rng.uniform(0.6, 1.0), 6) for _ in range(5)]
	trunk_c = grow((0, 0, -0.7), (rng.uniform(-0.05, 0.05), rng.uniform(-0.05, 0.05), 1), H, rng, n=40,
				   bias=(0.0, 0.0), wiggle=0.05, wfreq=0.8)
	trunk = Branch(trunk_c, 0.62, 0.16, 0, 0.0, 0.28, rng.random(), 0.15, 1.15,
				   flare_fn(lobes, 0.9, 1.3, 0.25, z0=0.0, seed=11))
	sk.branches.append(trunk)
	sk.trunk = trunk
	crown = Vector((trunk_c.p[-1].x, trunk_c.p[-1].y, H - 2.4))
	limbs = []
	n_limbs = 8
	az0 = rng.uniform(0, math.tau)
	for i in range(n_limbs):
		t = 0.56 + 0.38 * i / (n_limbs - 1) + rng.uniform(-0.02, 0.02)
		pos, tan = trunk_c.at(t)
		az = az0 + i * 2.39996
		out = Vector((math.cos(az), math.sin(az), 0))
		elev = math.radians(rng.uniform(30, 48) + 18 * (1 - i / n_limbs))
		d = (UP * math.cos(elev) + out * math.sin(elev)).normalized()
		ln = rng.uniform(3.6, 4.8) * (1.15 - 0.45 * i / n_limbs)
		cv = grow(pos, d, ln, rng, n=12, bias=(-0.05, 0.12), wiggle=0.18)
		br = Branch(cv, trunk.radius(t) * 0.62, 0.05, 1, trunk.sway(t), 0.42, rng.random(), 0.15, 1.0)
		sk.branches.append(br)
		limbs.append(br)
	# the leader continues past the last limb
	for br in limbs + [trunk]:
		is_trunk = br is trunk
		add_twigs(sk, br, rng, 4 if is_trunk else 7, (0.88, 1.0) if is_trunk else (0.3, 1.0), (1.3, 2.0), (35, 70),
				  0.55, "broad", (3.3, 3.3), sway_gain=0.3, crown=crown, extra_clusters=2, pods=2)
	return sk


def jungle_b(rng):
	"""Spreading: a short thick trunk forking into wide arching limbs with flat layered sprays."""
	sk = Skeleton()
	lobes = [(rng.uniform(0, math.tau), rng.uniform(0.5, 0.9), 5) for _ in range(6)]
	trunk_c = grow((0, 0, -0.7), (0.03, -0.02, 1), 5.6, rng, n=20, wiggle=0.06)
	trunk = Branch(trunk_c, 0.78, 0.48, 0, 0.0, 0.12, rng.random(), 0.15, 1.0, flare_fn(lobes, 0.8, 1.2, 0.3, seed=12))
	sk.branches.append(trunk)
	sk.trunk = trunk
	az0 = rng.uniform(0, math.tau)
	n_limbs = 4
	for i in range(n_limbs):
		pos, tan = trunk_c.at(0.9 + 0.025 * i)
		az = az0 + i * math.tau / n_limbs + rng.uniform(-0.3, 0.3)
		out = Vector((math.cos(az), math.sin(az), 0))
		elev = math.radians(rng.uniform(28, 42))
		d = (UP * math.cos(elev) + out * math.sin(elev)).normalized()
		ln = rng.uniform(4.6, 5.6)
		cv = grow(pos, d, ln, rng, n=14, bias=(-0.08, 0.06), wiggle=0.15)
		limb = Branch(cv, 0.36, 0.06, 1, trunk.sway(1.0), 0.4, rng.random(), 0.15, 1.0)
		sk.branches.append(limb)
		tip, _t = cv.at(1.0)
		crown = Vector((tip.x * 0.7, tip.y * 0.7, tip.z - 0.4))
		# secondary limbs that spread the crown into flat tiers
		subs = []
		for k in range(3):
			t = 0.45 + 0.2 * k + rng.uniform(-0.05, 0.05)
			p, tn = cv.at(t)
			perp = Matrix.Rotation(rng.uniform(-1.6, 1.6), 3, tn) @ Vector((-out.y, out.x, 0))
			dd = (tn * 0.5 + perp * 0.8 + UP * 0.1).normalized()
			sc = grow(p, dd, rng.uniform(2.0, 2.8), rng, n=8, bias=(0.0, 0.1), wiggle=0.2)
			sub = Branch(sc, limb.radius(t) * 0.6, 0.03, 1, limb.sway(t), 0.3, (limb.phase + 0.1) % 1, 0.15, 1.0)
			sk.branches.append(sub)
			subs.append(sub)
		for br in [limb] + subs:
			add_twigs(sk, br, rng, 4 if br is limb else 3, (0.45, 1.0), (1.3, 2.0), (40, 75), 0.6,
					  "broad", (3.1, 2.9), sway_gain=0.3, crown=crown, extra_clusters=2, level=2, card_tilt=0.75,
					  pods=2, pod_p=0.1)
	return sk


def jungle_c(rng):
	"""Leaning: tall plank buttresses, a trunk that leans and curves back up, drooping ribbon sprays and vines."""
	sk = Skeleton()
	lobes = [(i * math.tau / 5 + rng.uniform(-0.25, 0.25), rng.uniform(1.4, 2.2), 14) for i in range(5)]
	lean = Vector((0.24, 0.05, 1)).normalized()
	trunk_c = grow((0, 0, -0.7), lean, 13.0, rng, n=40, bias=(0.0, 0.045), wiggle=0.05)
	trunk = Branch(trunk_c, 0.5, 0.15, 0, 0.0, 0.3, rng.random(), 0.15, 1.1,
				   flare_fn(lobes, 1.7, 1.25, 0.15, seed=13, bumps=0.06))
	sk.branches.append(trunk)
	sk.trunk = trunk
	top, _t = trunk_c.at(1.0)
	crown = Vector((top.x, top.y, top.z - 2.0))
	az0 = rng.uniform(0, math.tau)
	limbs = []
	for i in range(6):
		t = 0.55 + 0.4 * i / 5 + rng.uniform(-0.02, 0.02)
		pos, tan = trunk_c.at(t)
		az = az0 + i * 2.39996
		out = Vector((math.cos(az), math.sin(az), 0))
		d = (UP * 0.75 + out * 0.8).normalized()
		cv = grow(pos, d, rng.uniform(3.8, 5.2), rng, n=12, bias=(0.05, -0.35), wiggle=0.15)
		br = Branch(cv, trunk.radius(t) * 0.6, 0.04, 1, trunk.sway(t), 0.45, rng.random(), 0.15, 1.0)
		sk.branches.append(br)
		limbs.append(br)
		# hanging vines along the limb
		for _v in range(2):
			vp, _vt = cv.at(rng.uniform(0.35, 0.9))
			side = Vector((math.cos(az + 1.57), math.sin(az + 1.57), 0))
			sz = rng.uniform(0.8, 1.2)
			sk.clusters.append({"pos": vp, "dir": -UP, "side": side, "size": (1.3 * sz, 3.4 * sz), "cell": "vine",
								"sway": br.sway(0.7), "phase": br.phase, "crown": vp + UP * 2.0, "cup": 0.1, "droop": 0.0,
								"pair": 0, "tip": 1.0, "vine": True})
	for br in limbs + [trunk]:
		is_trunk = br is trunk
		twigs = add_twigs(sk, br, rng, 4 if is_trunk else 6, (0.88, 1.0) if is_trunk else (0.3, 1.0), (1.3, 2.1), (35, 70),
						  0.55, ["ribbon", "ribbon", "broad"], (2.7, 3.2), sway_gain=0.35, crown=crown,
						  extra_clusters=2, droop=-0.4, pods=2, pod_size=(0.5, 0.17), pod_p=0.22)
	# hanging ribbon sprays: attach at the top of the card
	for c in sk.clusters:
		if c["cell"] == "ribbon":
			c["dir"] = (-UP * 0.85 + c["dir"] * 0.35).normalized()
			c["droop"] = 0.0
	return sk


# ---------------------------------------------------------------- mesh from skeleton
def mesh_tree(sk, lod, bark_mat="Bark"):
	m = Model(bark_mat)
	for br in sk.branches:
		if lod and br.level >= 2:
			continue
		if br.level == 0:
			sides = 8 if lod else 12
			n = 10 if lod else 30
			ts = [((i / n) ** 1.45) for i in range(n + 1)]   # denser rings near the flared base
			build_tube(m.bark, br, sides, n, ts=ts, tex_m=1.5)
		elif br.level == 1:
			rings = max(3, min(10, round(br.curve.length / 0.55)))
			sides = 7 if br.r0 > 0.2 else 5
			build_tube(m.bark, br, 4 if lod else sides, max(2, rings // 3) if lod else rings, tex_m=1.4)
		else:
			build_tube(m.bark, br, 3, 3, tex_m=1.2, uv_rep=1)
	clusters = sk.clusters
	if lod:
		# far fewer, bigger flat cards: keep the first card of every other cluster, scaled up
		keep = []
		for i, c in enumerate(clusters):
			if c.get("vine"):
				if i % 2 == 0:
					keep.append(dict(c))
				continue
			if c["pair"] == 0 and (i // 2) % 2 == 0:
				cc = dict(c)
				cc["size"] = (c["size"][0] * 1.4, c["size"][1] * 1.4)
				cc["pos"] = c["pos"] - c["dir"] * c["size"][1] * 0.2
				keep.append(cc)
				c2 = dict(cc)
				c2["side"] = Matrix.Rotation(math.pi / 2, 3, c["dir"]) @ c["side"]
				keep.append(c2)
		clusters = keep
	for c in clusters:
		build_card(m.leaf, c, lod, grid=(1, 3) if c.get("vine") and not lod else None)
	for i, p in enumerate(sk.pods):
		if lod and i % 2:
			continue   # half the pods far away
		build_pod(m.glow, None if lod else m.bark, p, lod)
	for fn in sk.extra:
		fn(m, lod)
	return m


# ---------------------------------------------------------------- mushrooms
def mushroom_cap(m, rng, base, axis, R, H, lod, phase, sway, gills=56, bell=0.0, spots=18, seed=0):
	"""Cap shell (plant-tinted), gill cards underneath (leaf atlas), glowing spots on top."""
	axis = axis.normalized()
	ax = axis.orthogonal().normalized()
	ay = axis.cross(ax).normalized()
	segs = (12 if R > 2 else 8) if lod else (28 if R > 3 else (20 if R > 2 else 14))
	rings = 3 if lod else (8 if R > 3 else 6)
	lob = [rng.uniform(0, math.tau) for _ in range(3)]

	def rim_r(a):
		return R * (1.0 + 0.05 * math.sin(a * 5 + lob[0]) + 0.03 * math.sin(a * 9 + lob[1]))

	def top_h(f, a):
		# f: 0 centre .. 1 rim; dome with a curled-down rim and a bell option
		dome = (1.0 - f ** 2) ** (0.7 + bell)
		curl = -0.35 * H * smooth_s(0.75, 1.0, f)
		return H * dome + curl + 0.04 * H * math.sin(a * 7 + f * 5 + lob[2])

	def under_h(f, a):
		return top_h(1.0, a) * f + (-0.05 * H) * (1 - f) + 0.25 * H * (1 - f) * f

	col_top = lambda f: (1.0, sway, phase, 1.0)  # noqa: E731
	# top shell
	ring_ids = []
	centre = m.bark.vert(base + axis * top_h(0, 0), (1.0, sway, phase, 1.0))
	for i in range(1, rings + 1):
		f = i / rings
		row = []
		for j in range(segs):
			a = math.tau * j / segs
			r = rim_r(a) * f
			p = base + axis * top_h(f, a) + (ax * math.cos(a) + ay * math.sin(a)) * r
			row.append(m.bark.vert(p, col_top(f)))
		ring_ids.append(row)
	# underside back toward the stalk
	under_ids = []
	for i in range(rings - 1, -1, -1):
		f = 0.18 + 0.82 * i / rings
		row = []
		for j in range(segs):
			a = math.tau * j / segs
			r = rim_r(a) * f * (0.96 if i == rings - 1 else 1.0)
			p = base + axis * under_h(f, a) + (ax * math.cos(a) + ay * math.sin(a)) * r
			row.append(m.bark.vert(p, (1.0, sway, phase, 0.85)))
		under_ids.append(row)
	uvs = lambda j, i: ((j / segs) * 2.0, i * 0.1)  # noqa: E731  (broad, soft radial fibrils)
	for j in range(segs):
		j1 = (j + 1) % segs
		m.bark.face((centre, ring_ids[0][j], ring_ids[0][j1]), (uvs(j + 0.5, 0), uvs(j, 1), uvs(j + 1, 1)))
	allrows = ring_ids + under_ids
	for i in range(len(allrows) - 1):
		for j in range(segs):
			j1 = (j + 1) % segs
			m.bark.face((allrows[i][j], allrows[i + 1][j], allrows[i + 1][j1], allrows[i][j1]),
						(uvs(j, i + 1), uvs(j, i + 2), uvs(j + 1, i + 2), uvs(j + 1, i + 1)))
	# gills: radial alpha-cut cards between the underside and the free edge
	n_g = gills // 3 if lod else gills
	f_in = 0.2
	for g in range(n_g):
		a = math.tau * (g + rng.uniform(-0.2, 0.2)) / n_g
		dirr = ax * math.cos(a) + ay * math.sin(a)
		depth = H * rng.uniform(0.28, 0.34)
		segs_g = 1 if lod else 3
		top_row, bot_row = [], []
		for k in range(segs_g + 1):
			f = f_in + (0.97 - f_in) * k / segs_g
			r = rim_r(a) * f
			p_top = base + axis * (under_h(f, a) + 0.03) + dirr * r
			top_row.append(m.leaf.vert(p_top, (1.0, sway, phase, GILL_GLOW), (-axis + dirr * 0.3).normalized()))
			bot_row.append(m.leaf.vert(p_top - axis * depth, (1.0, sway, phase, GILL_GLOW), (-axis + dirr * 0.3).normalized()))
		for k in range(segs_g):
			fu0, fu1 = k / segs_g, (k + 1) / segs_g
			m.leaf.face((top_row[k], top_row[k + 1], bot_row[k + 1], bot_row[k]),
						(cell_uv("gill", fu0, 0.0), cell_uv("gill", fu1, 0.0), cell_uv("gill", fu1, 1.0), cell_uv("gill", fu0, 1.0)),
						leafy=True)
	# glowing spots on the top, and a few nubs under the rim
	n_s = spots // 2 if lod else spots
	for k in range(n_s):
		f = math.sqrt(rng.uniform(0.04, 0.8))
		a = rng.uniform(0, math.tau)
		r = rim_r(a) * f
		p = base + axis * top_h(f, a) + (ax * math.cos(a) + ay * math.sin(a)) * r
		eps = 0.02
		p2 = base + axis * top_h(f + eps, a) + (ax * math.cos(a) + ay * math.sin(a)) * rim_r(a) * (f + eps)
		p3 = base + axis * top_h(f, a + eps) + (ax * math.cos(a + eps) + ay * math.sin(a + eps)) * r
		nrm = (p2 - p).cross(p3 - p).normalized()
		if nrm.dot(axis) < 0:
			nrm = -nrm
		spot(m.glow, p, nrm, R * rng.uniform(0.04, 0.09) * (1.2 - 0.5 * f), sway, phase, 5 if lod else 7)
	if not lod:
		for k in range(10):
			a = math.tau * (k + rng.uniform(-0.3, 0.3)) / 10
			f = 0.94
			p = base + axis * (under_h(f, a) - 0.05) + (ax * math.cos(a) + ay * math.sin(a)) * rim_r(a) * f
			spot(m.glow, p, -axis, R * 0.035, sway, phase, 5)


def smooth_s(e0, e1, x):
	t = min(max((x - e0) / (e1 - e0), 0.0), 1.0)
	return t * t * (3 - 2 * t)


def mushroom_stalk(m, rng, base, d, length, r0, r1, lod, phase, sway_top, bulb=1.1, bend=(0.0, 0.0), seed=0):
	cv = grow(base, d, length, rng, n=24, bias=bend, wiggle=0.06)
	br = Branch(cv, r0, r1, 0, 0.0, sway_top, phase, 0.3, 0.8,
				flare_fn([(rng.uniform(0, math.tau), 0.35, 3) for _ in range(4)], 0.55, bulb, 0.5, z0=0.0, bumps=0.035, seed=seed))
	n = 8 if lod else 22
	sides = (8 if r0 > 0.4 else 6) if lod else (14 if r0 > 0.4 else 10)
	build_tube(m.bark, br, sides, n, ts=[(i / n) ** 1.3 for i in range(n + 1)], tex_m=1.1, tip_close=False)
	return cv, br


def skirt(m, cv, t, r_in, r_out, drop, phase, sway, lod):
	"""A frilled ring (annulus) hanging from the stalk, two layers so it's closed."""
	pos, tan = cv.at(t)
	ax = tan.orthogonal().normalized()
	ay = tan.cross(ax).normalized()
	segs = 10 if lod else 22
	inner, outer, inner2 = [], [], []
	for j in range(segs):
		a = math.tau * j / segs
		dv = ax * math.cos(a) + ay * math.sin(a)
		wav = 1.0 + 0.12 * math.sin(a * 6)
		inner.append(m.bark.vert(pos + dv * r_in, (0.8, sway, phase, 0.55)))
		outer.append(m.bark.vert(pos + dv * r_out * wav - tan * drop * (1.0 + 0.3 * math.sin(a * 6 + 1)), (1.0, sway, phase, 0.55)))
		inner2.append(m.bark.vert(pos + dv * r_in - tan * drop * 0.35, (0.6, sway, phase, 0.55)))
	for j in range(segs):
		j1 = (j + 1) % segs
		u0, u1 = j / segs * 3, (j + 1) / segs * 3
		m.bark.face((inner[j], outer[j], outer[j1], inner[j1]), ((u0, 0), (u0, 0.4), (u1, 0.4), (u1, 0)))
		m.bark.face((inner2[j1], outer[j1], outer[j], inner2[j]), ((u1, 0.6), (u1, 0.4), (u0, 0.4), (u0, 0.6)))


def mushroom_a(lod):
	rng = random.Random(7301)
	m = Model("BarkStalk")
	ph = rng.random()
	cv, br = mushroom_stalk(m, rng, Vector((0, 0, -0.6)), Vector((0.04, 0.02, 1)), 7.6, 0.52, 0.36, lod, ph, 0.32, seed=31)
	top, tan = cv.at(1.0)
	skirt(m, cv, 0.72, 0.4, 0.95, 0.55, ph, br.sway(0.72), lod)
	mushroom_cap(m, rng, top - tan * 0.25, tan, 3.5, 1.45, lod, ph, br.sway(1.0), gills=60, spots=20)
	# a cluster of glowing beads on the stalk
	if True:
		for k in range(4 if lod else 9):
			t = rng.uniform(0.12, 0.5)
			p, tn = cv.at(t)
			a = rng.uniform(0, math.tau)
			dv = (tn.orthogonal().normalized())
			dv = Matrix.Rotation(a, 3, tn) @ dv
			spot(m.glow, p + dv * br.radius(t) * 0.95, dv, rng.uniform(0.05, 0.09), br.sway(t), ph, 5)
	return m


def mushroom_b(lod):
	"""Three stalks from one base: a tall bell cap and two smaller flat caps leaning out."""
	rng = random.Random(7302)
	m = Model("BarkStalk")
	specs = [((0.0, 0.0), Vector((0.02, 0.0, 1)), 8.4, 0.42, 0.3, 2.5, 1.9, 0.9, 42),
			 ((0.45, 0.25), Vector((0.42, 0.25, 1)), 5.3, 0.3, 0.22, 1.7, 0.8, 0.0, 30),
			 ((-0.35, 0.35), Vector((-0.35, 0.5, 1)), 3.6, 0.24, 0.18, 1.25, 0.6, 0.0, 22)]
	for i, (off, d, L, r0, r1, R, H, bell, gills) in enumerate(specs):
		ph = rng.random()
		cv, br = mushroom_stalk(m, rng, Vector((off[0], off[1], -0.5)), d, L, r0, r1, lod, ph, 0.3 + 0.1 * i,
								bulb=0.9, bend=(0.0, 0.15), seed=40 + i)
		top, tan = cv.at(1.0)
		mushroom_cap(m, rng, top - tan * 0.2, tan, R, H, lod, ph, br.sway(1.0), gills=gills, bell=bell, spots=12 if i == 0 else 7)
		if i == 0:
			skirt(m, cv, 0.66, 0.32, 0.7, 0.45, ph, br.sway(0.66), lod)
	return m


# ---------------------------------------------------------------- fern bush
def fern(lod):
	rng = random.Random(8101)
	m = Model("Bark")
	n_fr = 9 if lod else 15
	for i in range(n_fr):
		az = i * 2.39996 + rng.uniform(-0.2, 0.2)
		out = Vector((math.cos(az), math.sin(az), 0))
		elev = math.radians(rng.uniform(12, 50))
		d = (UP * math.cos(elev) + out * math.sin(elev)).normalized()
		L = rng.uniform(1.3, 1.9)
		cv = grow(Vector((out.x * 0.05, out.y * 0.05, -0.05)), d, L, rng, n=10, bias=(0.25, -1.0), wiggle=0.1)
		ph = rng.random()
		br = Branch(cv, 0.028, 0.008, 2, 0.05, 0.85, ph, 0.25, 1.0)
		if not lod:   # the stipe below the frond (the frond card paints the rachis)
			stipe = Branch(Curve([cv.at(k / 6 * 0.3)[0] for k in range(7)]), 0.028, 0.018, 2, 0.05, 0.25, ph, 0.25, 1.0)
			build_tube(m.bark, stipe, 3, 2, tex_m=0.5, uv_rep=1)
		cell = "frond" if i % 3 else "frond2"
		segs = 3 if lod else 6
		width = rng.uniform(0.6, 0.85)
		side = d.cross(UP).normalized() if abs(d.z) < 0.99 else Vector((1, 0, 0))
		rows = []
		for k in range(segs + 1):
			t = 0.12 + 0.88 * k / segs
			p, tn = cv.at(t)
			sd = (side - tn * side.dot(tn)).normalized()
			nrm = tn.cross(sd).normalized()
			if nrm.z < 0:
				nrm = -nrm
			sway = br.sway(t)
			fv = 1.0 - k / segs
			cupv = 0.08 * width
			row = []
			for fu, off in ((0.0, -0.5), (0.5, 0.0), (1.0, 0.5)):
				q = p + sd * off * width + nrm * (cupv if off == 0 else -cupv * 0.2)
				nn = (nrm * 0.8 + (q - Vector((0, 0, 0.3))).normalized() * 0.4).normalized()
				row.append((m.leaf.vert(q, (1.0, sway, ph, 1.0), nn), cell_uv(cell, fu, 0.015 + 0.97 * fv)))
			rows.append(row)
		for k in range(segs):
			for c in range(2):
				a, b = rows[k][c], rows[k][c + 1]
				cc, dd = rows[k + 1][c + 1], rows[k + 1][c]
				m.leaf.face((a[0], b[0], cc[0], dd[0]), (a[1], b[1], cc[1], dd[1]), leafy=True)
	# young fronds: curled fiddleheads with glowing tips
	for k in range(2 if lod else 4):
		az = rng.uniform(0, math.tau)
		out = Vector((math.cos(az), math.sin(az), 0))
		pts = []
		for s in range(12):
			t = s / 11
			ang = t * 4.2
			rad = 0.22 * (1 - t * 0.75)
			pts.append(Vector((0, 0, 0)) + out * (0.08 + math.sin(ang) * rad) + UP * (0.15 + 0.45 * t + (1 - math.cos(ang)) * rad * 0.5))
		br = Branch(Curve(pts), 0.022, 0.01, 2, 0.05, 0.5, rng.random(), 0.3, 1.0)
		if not lod:
			build_tube(m.bark, br, 3, 6, tex_m=0.5, uv_rep=1, tip_close=False)
		tip, _t = br.curve.at(1.0)
		build_pod(m.glow, None, {"pos": tip, "dir": rand_unit(rng), "size": (0.09, 0.05), "sway": br.sway(1.0), "phase": br.phase, "hang": 0.0}, True)
	return m


# ================================================================ ambient occlusion, export
def compute_ao(m, rays=14, max_d=3.5, leaf_occ=0.5, strength=0.8):
	parts = [m.bark, m.leaf, m.glow]
	verts, polys, kinds = [], [], []
	for pi, part in enumerate(parts):
		base = len(verts)
		verts += [tuple(v) for v in part.v]
		for f, leafy in zip(part.faces, part.leafy):
			polys.append([base + i for i in f])
			kinds.append(leafy)
	g0 = len(verts)
	verts += [(-60, -60, -0.02), (60, -60, -0.02), (60, 60, -0.02), (-60, 60, -0.02)]
	polys.append([g0, g0 + 1, g0 + 2, g0 + 3])
	kinds.append(False)
	bvh = BVHTree.FromPolygons(verts, polys, all_triangles=False)
	rng = random.Random(99)
	dirs = []
	for i in range(rays):                       # fixed cosine-weighted hemisphere set (+Z)
		u1 = (i + 0.5) / rays
		u2 = (i * 0.618034) % 1.0
		r = math.sqrt(u1)
		th = math.tau * u2
		dirs.append(Vector((r * math.cos(th), r * math.sin(th), math.sqrt(max(0.0, 1 - u1)))))
	for part in parts:
		nrms = vertex_normals(part)
		for vi, (co, n) in enumerate(zip(part.v, nrms)):
			rot = Vector((0, 0, 1)).rotation_difference(n)
			occ = 0.0
			o = co + n * 0.03
			for d in dirs:
				hit = bvh.ray_cast(o, rot @ d, max_d)
				if hit[0] is not None:
					fall = 1.0 - (hit[3] / max_d) * 0.5
					occ += (leaf_occ if kinds[hit[2]] else 1.0) * fall
			ao = 1.0 - strength * occ / rays
			if part is m.bark:
				ao *= 0.7 + 0.3 * smooth_s(-0.2, 1.4, co.z)
			part.col[vi][0] = max(0.08, min(1.0, ao))


def vertex_normals(part):
	acc = [Vector((0, 0, 0)) for _ in part.v]
	for f in part.faces:
		a, b, c = part.v[f[0]], part.v[f[1]], part.v[f[2]]
		fn = (b - a).cross(c - a)
		for i in f:
			acc[i] += fn
	out = []
	for i, n in enumerate(acc):
		if part.nrm[i] is not None:
			out.append(Vector(part.nrm[i]).normalized())
		else:
			out.append(n.normalized() if n.length > 1e-9 else Vector((0, 0, 1)))
	return out


def to_object(part, name, mat):
	me = bpy.data.meshes.new(name)
	me.from_pydata([tuple(v) for v in part.v], [], [list(f) for f in part.faces])
	uvl = me.uv_layers.new(name="UVMap")
	flat = []
	for uv in part.uvs:
		for c in uv:
			flat += [c[0], c[1]]
	uvl.data.foreach_set("uv", flat)
	ca = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
	cflat = []
	for c in part.col:
		cflat += [float(x) for x in c]
	ca.data.foreach_set("color", cflat)
	me.color_attributes.active_color = ca
	for p in me.polygons:
		p.use_smooth = True
	if any(n is not None for n in part.nrm):
		auto = vertex_normals(part)
		me.normals_split_custom_set_from_vertices([tuple(n) for n in auto])
	me.update()
	ob = bpy.data.objects.new(name, me)
	bpy.context.scene.collection.objects.link(ob)
	ob.data.materials.append(mat)
	return ob


def material(name, color, rough=0.8, emit=None):
	m = bpy.data.materials.new(name)
	m.use_nodes = True
	bsdf = m.node_tree.nodes["Principled BSDF"]
	bsdf.inputs["Base Color"].default_value = (*color, 1.0)
	bsdf.inputs["Roughness"].default_value = rough
	if emit is not None:
		bsdf.inputs["Emission Color"].default_value = (*emit, 1.0)
		bsdf.inputs["Emission Strength"].default_value = 2.0
	return m


def export(m, name, ao_dist=3.5):
	compute_ao(m, max_d=ao_dist)
	bpy.ops.wm.read_factory_settings(use_empty=True)
	bark = material(m.bark_mat, (0.35, 0.27, 0.2) if m.bark_mat == "Bark" else (0.78, 0.74, 0.66), 0.95)
	leaf = material("Leaf", (0.3, 0.6, 0.35), 0.8)
	glow = material("Glow", (0.6, 0.9, 1.0), 0.35, (0.6, 0.9, 1.0))
	to_object(m.bark, "Bark", bark)
	if m.leaf.faces:
		to_object(m.leaf, "Leaves", leaf)
	if m.glow.faces:
		to_object(m.glow, "Glow", glow)
	PROPS.mkdir(parents=True, exist_ok=True)
	path = PROPS / f"{name}.glb"
	bpy.ops.object.select_all(action="SELECT")
	bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True, export_apply=True,
							  export_yup=True, export_vertex_color="ACTIVE", export_normals=True,
							  export_image_format="NONE", export_tangents=False)
	h, r = extent(m)
	print(f"  props/{name}.glb  tris={m.tris()} (bark {m.bark.tris()}, leaf {m.leaf.tris()}, glow {m.glow.tris()})"
		  f"  height {h:.1f} m, radius {r:.1f} m")


def extent(m):
	"""(height of the top, crown radius) of a model."""
	pts = m.bark.v + m.leaf.v + m.glow.v
	return max(p.z for p in pts), max(math.hypot(p.x, p.y) for p in pts)


def scale_model(m, k):
	for part in (m.bark, m.leaf, m.glow):
		part.v = [v * k for v in part.v]


# heights of the old models' tops (gen_props.py, v1..v4): the scatter scale ranges and the
# collider radii in props_scatter.gd were tuned for them
HEIGHTS = {"alien_tree_jungle": 16.0, "alien_tree_jungle_b": 13.5, "alien_tree_jungle_c": 15.0,
		   "alien_tree_mushroom": 8.5, "alien_tree_mushroom_b": 8.8}


def make_models():
	for name, fn, seed in (("alien_tree_jungle", jungle_a, 5101), ("alien_tree_jungle_b", jungle_b, 5202),
						   ("alien_tree_jungle_c", jungle_c, 5303)):
		near = mesh_tree(fn(random.Random(seed)), False)
		far = mesh_tree(fn(random.Random(seed)), True)   # same seed: the LOD has the same skeleton
		k = HEIGHTS[name] / extent(near)[0]
		for m, suffix in ((near, ""), (far, "_lod")):
			scale_model(m, k)
			export(m, name + suffix)
	for name, fn in (("alien_tree_mushroom", mushroom_a), ("alien_tree_mushroom_b", mushroom_b)):
		near, far = fn(False), fn(True)
		k = HEIGHTS[name] / extent(near)[0]
		for m, suffix in ((near, ""), (far, "_lod")):
			scale_model(m, k)
			export(m, name + suffix, 2.6)
	export(fern(False), "fern_bush", 0.8)


if __name__ == "__main__":
	what = sys.argv[-1] if len(sys.argv) > 1 and sys.argv[-1] in ("textures", "models", "all") else "all"
	if what in ("textures", "all"):
		make_bark()
		make_stalk()
		make_atlas()
	if what in ("models", "all"):
		make_models()
