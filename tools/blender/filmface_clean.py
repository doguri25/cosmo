"""Two bake defects taken out of a face tile (v4.3 #22), numpy only (filmfaces.bake_tiles runs it on
every tile it bakes; `python3 tools/blender/filmface_clean.py` runs it on the atlas in the repository).

  * the mouth's corners: the kit's modiolus bakes as a small round knob that the key light turns into a
    white spot; round each corner (filmfaces.mouth_corners_fuv, recorded in city_faces.json) the
    occlusion and the normal become their blurred values
  * under the jaw and down the neck (FaceUV v < 0.21): the game grid turns under the jaw where the sculpt
    does not (bright and dark lines, the throat's arch); there the colour and occlusion become the column
    means of the chin's band just above (0.21 <= v < 0.26), fading in, so a beard's stubble carries on
    under the jaw instead of a pale band; the normal goes flat (the shader flattens it there too)

Arrays are in Blender's row order (row 0 = the bottom = FaceUV v 0, the neck); albedo linear.

The clean is not idempotent (each pass blurs the corners again and darkens the throat's occlusion once
more), so the stand-alone run on the atlas (clean_atlas, v4.4) measures every tile first (tile_marks,
the measure test_film_face_tiles.py asserts) and leaves a tile that is already clean untouched, pixel
for pixel; bake_tiles cleans every tile it bakes (a fresh bake always has the knobs and the lines).
"""
import numpy as np

CORNER_R = 0.04        # the cleaned disc round a mouth corner (of the tile's size)
NECK_V = 0.21          # below this the tile is the chin's band carried down
BAND_V = 0.26
CORNER_TILT_MAX = 11.0     # degrees: the normal's mean tilt round a mouth corner (a knob's rim: 12 .. 17)
NECK_STRAY_MAX = 0.05      # paler than the chin's band under the jaw


def _smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def _blur(x, sigma):
    r = max(1, int(3 * sigma))
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2)
    k /= k.sum()
    pad = [(r, r), (r, r)] + [(0, 0)] * (x.ndim - 2)
    y = np.pad(x, pad, mode="edge")
    y = sum(k[i] * y[i:i + x.shape[0]] for i in range(len(k)))
    y = sum(k[i] * y[:, i:i + x.shape[1]] for i in range(len(k)))
    return y


def clean_tile(a, n, corners):
    """a (T, T, 4): linear albedo ratio + occlusion; n (T, T, 3): the normal map 0..1; corners: (row, col)
    of the mouth's corners in the tile. Returns new arrays."""
    a = a.astype(np.float32).copy()
    n = n.astype(np.float32).copy()
    T = a.shape[0]
    yy, xx = np.mgrid[0:T, 0:T].astype(np.float32)
    # the mouth's corners
    ab = _blur(a[..., 3], 6.0)
    nb = _blur(n, 6.0)
    for cy, cx in corners:
        d = np.hypot(yy - cy, xx - cx) / (CORNER_R * T)
        w = _smooth(1.0, 0.55, d)   # the knob replaced, its surroundings blended
        a[..., 3] = a[..., 3] + (ab - a[..., 3]) * w
        n = n + (nb - n) * w[..., None]
    # under the jaw and the neck
    v = (np.arange(T) + 0.5) / T
    band = (v >= NECK_V) & (v < BAND_V)
    cm = _blur(a[band].mean(axis=0)[None], 3.0)[0]          # (T, 4) per column
    t = _smooth(NECK_V, NECK_V - 0.03, v)[:, None, None]       # 0 at the chin's band, 1 a little lower
    a = a + (cm[None] - a) * t
    # the jaw's shade on the top of the throat (lit from above it is never as bright as the chin): the
    # bake's own occlusion there was lost with the lines under the jaw
    a[..., 3] *= (1.0 - 0.3 * _smooth(NECK_V, NECK_V - 0.05, v) * _smooth(0.04, 0.12, v))[:, None]
    flat = np.array([0.5, 0.5, 1.0], np.float32)
    n = n + (flat - n) * t
    return a, n


# ------------------------------------------------------------------ the measure
def corner_tilts(n, corners):
    """The normal's mean tilt (degrees) in the disc round each mouth corner (within 4 % of the tile), the
    mouth's line left out (rows within 4 px of the corner): a knob's rim, which the key light turns white."""
    T = n.shape[0]
    yy, xx = np.mgrid[0:T, 0:T]
    v3 = n * 2 - 1
    ang = np.degrees(np.arccos(np.clip(v3[..., 2] / np.maximum(np.linalg.norm(v3, axis=-1), 1e-6), -1, 1)))
    out = []
    for cy, cx in corners:
        w = (np.hypot(yy - cy, xx - cx) < CORNER_R * T) & (np.abs(yy - cy) > 4)
        out.append(float(ang[w].mean()))
    return out


def neck_stray(a):
    """How much paler than the chin's band (0.21 <= v < 0.26) the tile is under the jaw and down the neck
    (FaceUV v 0.05 .. 0.18, the middle half of the columns: the part the shader still shows), the most of
    any pixel; darker is the jaw's shade and fine."""
    v = (np.arange(a.shape[0]) + 0.5) / a.shape[0]
    u = (np.arange(a.shape[1]) + 0.5) / a.shape[1]
    lum = (a[..., :3] @ np.array([0.3, 0.59, 0.11], np.float32)) * a[..., 3]
    band = lum[(v >= NECK_V) & (v < BAND_V)].mean(axis=0)
    rows = (v >= 0.05) & (v < 0.18)
    cols = (u > 0.25) & (u < 0.75)
    return float((lum[rows][:, cols] - band[cols][None]).max())


def tile_marks(a, n, corners):
    """(the corners' tilts, the neck's stray) of a tile; a and n as clean_tile takes them."""
    return corner_tilts(n, corners), neck_stray(a)


def is_clean(a, n, corners):
    """True when a tile shows neither mark (the thresholds test_film_face_tiles.py asserts)."""
    tilts, stray = tile_marks(a, n, corners)
    return all(t <= CORNER_TILT_MAX for t in tilts) and stray <= NECK_STRAY_MAX


# ------------------------------------------------------------------ the atlas in the repository
def _srgb_to_lin(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _lin_to_srgb(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055)


def corners_px(spec_json, k, tile=384):
    """The mouth's corners of tile k as (row from the bottom, col), from city_faces.json."""
    import json
    d = json.loads(spec_json.read_text())
    return [(c[1] * tile, c[0] * tile) for c in d["mouth_corners"][str(k)]]


def clean_atlas(tex_dir, spec_json, tile=384, grid=(5, 2)):
    """Runs clean_tile on every tile of faces_albedo.png / faces_normal.png in tex_dir (in place) that still
    shows a mark (is_clean); a clean tile keeps its pixels exactly, and with no tile to clean the files are
    not written at all. Returns the indices of the tiles cleaned."""
    from PIL import Image
    pa, pn = tex_dir / "faces_albedo.png", tex_dir / "faces_normal.png"
    A8 = np.asarray(Image.open(pa).convert("RGBA"))[::-1].copy()      # Blender's row order
    N8 = np.asarray(Image.open(pn).convert("RGB"))[::-1].copy()
    A = A8.astype(np.float32) / 255.0
    N = N8.astype(np.float32) / 255.0
    A[..., :3] = _srgb_to_lin(A[..., :3])
    done = []
    for ty in range(grid[1]):
        for tx in range(grid[0]):
            k = ty * grid[0] + tx
            r0 = (grid[1] - 1 - ty) * tile
            sl = (slice(r0, r0 + tile), slice(tx * tile, (tx + 1) * tile))
            corners = corners_px(spec_json, k, tile)
            if is_clean(A[sl], N[sl], corners):
                continue
            a, n = clean_tile(A[sl], N[sl], corners)
            a[..., :3] = _lin_to_srgb(a[..., :3])
            A8[sl] = (np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8)
            N8[sl] = (np.clip(n, 0, 1) * 255 + 0.5).astype(np.uint8)
            done.append(k)
    if done:
        Image.fromarray(np.ascontiguousarray(A8[::-1]), "RGBA").save(pa)
        Image.fromarray(np.ascontiguousarray(N8[::-1]), "RGB").save(pn)
    return done


if __name__ == "__main__":
    import pathlib
    root = pathlib.Path(__file__).resolve().parents[2] / "game"
    done = clean_atlas(root / "assets" / "textures" / "citizens", root / "data" / "city_faces.json")
    print("cleaned the face tiles %s" % done if done else "the face tiles are clean already: nothing written")
