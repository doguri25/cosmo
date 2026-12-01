"""v4.3 #22: the face tiles carry no pale marks at the lip corners or under the jaw (they read as white
spots on every face up close). Measured on the baked atlas (game/assets/textures/citizens/faces_*.png):

  * the mouth's corners (city_faces.json mouth_corners: the kit's modiolus): within 4 % of the tile (the
    mouth's line left out), the normal's mean tilt (a knob's rim, which the key light turns white)
  * under the jaw and down the neck (FaceUV v 0.05 .. 0.18, the part of the tile the shader still shows
    there): how much paler than the chin's band above it, column by column (the bake's lines under the jaw
    and the throat's arch; the jaw's shade is darker, which is fine)
"""
import pathlib
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import filmface_clean as FC  # noqa: E402

TEX = pathlib.Path(__file__).resolve().parents[2] / "game" / "assets" / "textures" / "citizens"
SPEC = pathlib.Path(__file__).resolve().parents[2] / "game" / "data" / "city_faces.json"
TILE, GRID = 384, (5, 2)
CORNER_TILT_MAX = 11.0     # degrees: the normal's mean tilt round a mouth corner (a knob's rim: 12 .. 17)
NECK_STRAY_MAX = 0.05      # paler than the chin's band under the jaw


def tiles(tex=TEX):
    A = np.asarray(Image.open(tex / "faces_albedo.png").convert("RGBA"), np.float32)[::-1] / 255.0
    N = np.asarray(Image.open(tex / "faces_normal.png").convert("RGB"), np.float32)[::-1] / 255.0
    A[..., :3] = FC._srgb_to_lin(A[..., :3])
    for k in range(GRID[0] * GRID[1]):
        tx, ty = k % GRID[0], k // GRID[0]
        r0 = (GRID[1] - 1 - ty) * TILE
        yield k, A[r0:r0 + TILE, tx * TILE:(tx + 1) * TILE], N[r0:r0 + TILE, tx * TILE:(tx + 1) * TILE]


def corner_marks(k, a, n):
    out = []
    yy, xx = np.mgrid[0:TILE, 0:TILE]
    v3 = n * 2 - 1
    ang = np.degrees(np.arccos(np.clip(v3[..., 2] / np.maximum(np.linalg.norm(v3, axis=-1), 1e-6), -1, 1)))
    for cy, cx in FC.corners_px(SPEC, k, TILE):
        # the disc round the knob, without the mouth's line running into it (rows within 4 px of it)
        w = (np.hypot(yy - cy, xx - cx) < 0.04 * TILE) & (np.abs(yy - cy) > 4)
        out.append(float(ang[w].mean()))
    return out


def neck_stray(a):
    v = (np.arange(TILE) + 0.5) / TILE
    u = (np.arange(TILE) + 0.5) / TILE
    lum = (a[..., :3] @ np.array([0.3, 0.59, 0.11], np.float32)) * a[..., 3]
    band = lum[(v >= 0.21) & (v < 0.26)].mean(axis=0)
    rows = (v >= 0.05) & (v < 0.18)
    cols = (u > 0.25) & (u < 0.75)
    return float((lum[rows][:, cols] - band[cols][None]).max())   # paler than the chin (darker is the jaw's shade)


def measure(tex=TEX):
    res = []
    for k, a, n in tiles(tex):
        cm = corner_marks(k, a, n)
        res.append((k, cm, neck_stray(a)))
    return res


def test_no_pale_marks_at_the_lip_corners_or_under_the_jaw():
    bad = []
    for k, cm, ns in measure():
        for tilt in cm:
            if tilt > CORNER_TILT_MAX:
                bad.append(f"tile {k}: a knob at a mouth corner ({tilt:.1f} deg)")
        if ns > NECK_STRAY_MAX:
            bad.append(f"tile {k}: under the jaw {ns:.3f} off the chin")
    assert not bad, "; ".join(bad)


if __name__ == "__main__":
    for k, cm, ns in measure(pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else TEX):
        print(k, " ".join(f"corner {t:.1f} deg" for t in cm), f"neck {ns:.3f}")
