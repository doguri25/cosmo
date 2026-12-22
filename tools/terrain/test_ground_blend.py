"""Tests for the soft biome maps (spec v4.8 §G1). Run: python3 -m pytest tools/terrain -q"""
import pathlib

import numpy as np
from PIL import Image

import make_ground_blend as gb


def test_blend_is_soft_and_signed():
    biome = np.zeros((gb.N, gb.N), np.uint8)
    biome[:, 200:260] = 4        # a river
    biome[300:400, 400:] = 9     # a landing
    out = gb.blend(biome).astype(int)
    assert out.shape == (gb.M, gb.M, 4)
    assert out[50, 115, 0] == 255, "inside the river"
    assert out[175, 230, 0] == 1, "inside the landing"
    assert (out[50, :90, 0] == 128).all(), "neither elsewhere"
    assert (out[..., 1:] == 128).all(), "the other pairs are untouched"
    steps = np.abs(np.diff(out[50, :, 0]))
    assert steps.max() < 90, "a border takes more than one sample"


def test_the_files_match_the_biome_maps():
    names = sorted(p.name[: -len("_biome.bin")] for p in gb.ROOT.glob("*_biome.bin"))
    assert len(names) > 30
    for name in names:
        biome = np.frombuffer((gb.ROOT / f"{name}_biome.bin").read_bytes(), np.uint8).reshape(gb.N, gb.N)
        img = np.asarray(Image.open(gb.ROOT / f"{name}_blend.png"))
        assert (img == gb.blend(biome)).all(), f"{name}: run make_ground_blend.py after a bake"
