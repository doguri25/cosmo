"""v4.8 §G1: the soft biome map the terrain shader reads (game/assets/terrain/<map>_blend.png).

Usage: python3 tools/terrain/make_ground_blend.py [map ...]        (after a terrain bake)

<map>_biome.bin holds one biome number per 3 m: read directly, every border was a hard edge. Here each
biome the ground shader tints gets a weight, blurred over a few metres, on a 6 m grid, so one linearly
filtered read gives soft borders (and no `if` per biome). Eight biomes fit in four channels as opposite
pairs that never touch: 0.5 = neither, 1 = the first, 0 = the second.
    R river / landing    G beach / high ground    B crater / hazard zone    A day side / night side
The biome.bin stays the truth for the game (footsteps, spawns); this is only its look.
"""
from __future__ import annotations

import pathlib
import sys

import numpy as np
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[2] / "game/assets/terrain"
N = 513
M = 257   # one sample per 6 m, on every second height sample
# biome numbers: HeightField.BIOME_* (heightfield.gd)
PAIRS = ((4, 9), (1, 6), (7, 10), (11, 12))   # the pairing with the fewest shared borders over all maps
SIGMA = 1.3   # cells of 3 m
LEVELS = 12   # weight steps: the filter smooths them, and the files are half the size


def _blur(a: np.ndarray, sigma: float) -> np.ndarray:
    r = int(np.ceil(sigma * 3))
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2)
    k /= k.sum()
    for axis in (0, 1):
        pad = [(0, 0), (0, 0)]
        pad[axis] = (r, r)
        p = np.pad(a, pad, mode="edge")
        a = np.apply_along_axis(lambda v: np.convolve(v, k, mode="valid"), axis, p)
    return a


def blend(biome: np.ndarray) -> np.ndarray:
    """biome (513, 513) uint8 -> (257, 257, 4) uint8 (see the module text)."""
    out = np.zeros((M, M, 4), np.uint8)
    for c, (a, b) in enumerate(PAIRS):
        d = (biome == a).astype(np.float64) - (biome == b).astype(np.float64)
        if d.any():
            d = _blur(d, SIGMA)
        d = np.round(d[::2, ::2] * LEVELS) / LEVELS
        out[..., c] = np.clip(np.round(128.0 + 127.0 * d), 1, 255)
    return out


def main(maps: list) -> None:
    names = maps or sorted(p.name[: -len("_biome.bin")] for p in ROOT.glob("*_biome.bin"))
    total = 0
    for name in names:
        biome = np.frombuffer((ROOT / f"{name}_biome.bin").read_bytes(), np.uint8).reshape(N, N)
        path = ROOT / f"{name}_blend.png"
        Image.fromarray(blend(biome), "RGBA").save(path, optimize=True)
        total += path.stat().st_size
    print(f"{len(names)} maps, {total / 1024:.0f} KB")


if __name__ == "__main__":
    main(sys.argv[1:])
