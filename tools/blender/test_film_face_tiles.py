"""v4.3 #22: the face tiles carry no pale marks at the lip corners or under the jaw (they read as white
spots on every face up close). Measured on the baked atlas (game/assets/textures/citizens/faces_*.png):

  * the mouth's corners (city_faces.json mouth_corners: the kit's modiolus): within 4 % of the tile (the
    mouth's line left out), the normal's mean tilt (a knob's rim, which the key light turns white)
  * under the jaw and down the neck (FaceUV v 0.05 .. 0.18, the part of the tile the shader still shows
    there): how much paler than the chin's band above it, column by column (the bake's lines under the jaw
    and the throat's arch; the jaw's shade is darker, which is fine)

The measure is filmface_clean's own (tile_marks): its stand-alone run skips a tile that passes it (v4.4).
"""
import pathlib
import shutil
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import filmface_clean as FC  # noqa: E402

TEX = pathlib.Path(__file__).resolve().parents[2] / "game" / "assets" / "textures" / "citizens"
SPEC = pathlib.Path(__file__).resolve().parents[2] / "game" / "data" / "city_faces.json"
TILE, GRID = 384, (5, 2)
CORNER_TILT_MAX = FC.CORNER_TILT_MAX     # degrees: the normal's mean tilt round a mouth corner (a knob's rim: 12 .. 17)
NECK_STRAY_MAX = FC.NECK_STRAY_MAX       # paler than the chin's band under the jaw


def tiles(tex=TEX):
    A = np.asarray(Image.open(tex / "faces_albedo.png").convert("RGBA"), np.float32)[::-1] / 255.0
    N = np.asarray(Image.open(tex / "faces_normal.png").convert("RGB"), np.float32)[::-1] / 255.0
    A[..., :3] = FC._srgb_to_lin(A[..., :3])
    for k in range(GRID[0] * GRID[1]):
        tx, ty = k % GRID[0], k // GRID[0]
        r0 = (GRID[1] - 1 - ty) * TILE
        yield k, A[r0:r0 + TILE, tx * TILE:(tx + 1) * TILE], N[r0:r0 + TILE, tx * TILE:(tx + 1) * TILE]


def corner_marks(k, a, n):
    return FC.corner_tilts(n, FC.corners_px(SPEC, k, TILE))


def neck_stray(a):
    return FC.neck_stray(a)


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


def _pixels(tex):
    return [np.asarray(Image.open(tex / f)).copy() for f in ("faces_albedo.png", "faces_normal.png")]


def test_cleaning_the_clean_atlas_again_changes_nothing(tmp_path):
    """v4.4 (v4.3 minor #3): run on its own on the atlas in the repository (already cleaned when baked), the
    clean blurred the mouth's corners once more and darkened the throat again: it leaves clean tiles alone."""
    for f in ("faces_albedo.png", "faces_normal.png"):
        shutil.copy(TEX / f, tmp_path / f)
    before = _pixels(tmp_path)
    FC.clean_atlas(tmp_path, SPEC)
    after = _pixels(tmp_path)
    for name, b, a in zip(("albedo", "normal"), before, after):
        changed = int((b != a).any(axis=-1).sum())
        assert changed == 0, f"{name}: {changed} pixels changed by a second clean"


def test_a_tile_with_a_knob_is_still_cleaned(tmp_path):
    """The guard skips only clean tiles: a knob put back at a mouth corner of one tile is cleaned away, and
    every other tile keeps its pixels."""
    from PIL import Image
    for f in ("faces_albedo.png", "faces_normal.png"):
        shutil.copy(TEX / f, tmp_path / f)
    k = 3
    tx, ty = k % GRID[0], k // GRID[0]
    N = np.asarray(Image.open(tmp_path / "faces_normal.png").convert("RGB"), np.float32)[::-1] / 255.0
    r0 = (GRID[1] - 1 - ty) * TILE
    tile = N[r0:r0 + TILE, tx * TILE:(tx + 1) * TILE]
    yy, xx = np.mgrid[0:TILE, 0:TILE].astype(np.float32)
    for cy, cx in FC.corners_px(SPEC, k, TILE):   # a round knob (the kit's modiolus: 12 .. 17 deg) back on
        d = np.hypot(yy - cy, xx - cx)
        w = np.clip(1.0 - d / (0.03 * TILE), 0.0, 1.0)
        rim = np.sin(np.pi * w) * 0.35
        tile[..., 0] += (xx - cx) / np.maximum(d, 1e-3) * rim * 0.5
        tile[..., 1] += (yy - cy) / np.maximum(d, 1e-3) * rim * 0.5
    N[r0:r0 + TILE, tx * TILE:(tx + 1) * TILE] = np.clip(tile, 0, 1)
    Image.fromarray((N[::-1] * 255 + 0.5).astype(np.uint8), "RGB").save(tmp_path / "faces_normal.png")
    before = dict((kk, (a.copy(), n.copy())) for kk, a, n in tiles(tmp_path))
    assert max(corner_marks(k, *before[k])) > CORNER_TILT_MAX, "the knob shows before the clean"
    assert FC.clean_atlas(tmp_path, SPEC) == [k]
    for kk, a, n in tiles(tmp_path):
        if kk == k:
            assert max(corner_marks(kk, a, n)) <= CORNER_TILT_MAX, "the knob is cleaned away"
        else:
            assert np.array_equal(n, before[kk][1]) and np.array_equal(a, before[kk][0]), f"tile {kk} untouched"


if __name__ == "__main__":
    for k, cm, ns in measure(pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else TEX):
        print(k, " ".join(f"corner {t:.1f} deg" for t in cm), f"neck {ns:.3f}")
