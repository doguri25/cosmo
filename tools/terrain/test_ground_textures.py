"""Tests for the ground material textures (spec v3.2 §2.1). Run: python3 -m pytest tools/terrain -q"""
import pathlib

import numpy as np
import pytest

import make_ground_textures as mg

ROOT = pathlib.Path(__file__).resolve().parents[2]
PNG = ROOT / "game" / "assets" / "terrain" / "ground_materials.png"
SMALL = 256


@pytest.fixture(scope="module")
def small():
    return {name: mg.make_material(name, SMALL) for name in mg.MATERIALS}


def _seam_z(a):
    """How unusual the jump across the wrap seam is compared with the jumps between interior
    neighbour columns (rows): z-score of the seam's mean |difference|, for columns and rows.
    A seamless tile scores like any interior pair (|z| ~ 1); a hard seam scores far higher."""
    a = a.astype(np.float64)
    out = []
    for ax in (1, 0):
        inner = np.abs(np.diff(a, axis=ax)).mean(axis=1 - ax)
        seam = np.abs(np.take(a, -1, axis=ax) - np.take(a, 0, axis=ax)).mean()
        out.append((seam - inner.mean()) / max(inner.std(), 1e-9))
    return out


def _hard_seam(a):
    """The same tile with its right half shifted: a hard seam in the middle (test of the test)."""
    b = a.copy()
    b[:, b.shape[1] // 2:] = np.roll(b[:, b.shape[1] // 2:], b.shape[0] // 3, axis=0)
    return np.roll(b, -b.shape[1] // 2, axis=1)


def test_five_materials_in_fixed_layer_order():
    assert mg.MATERIALS == ["sand", "soil", "gravel", "rock", "snow"]
    assert mg.layer("dust") == mg.layer("sand") == 0
    assert mg.layer("moss") == mg.layer("soil") == 1
    assert mg.layer("ice") == mg.layer("snow") == 4


@pytest.mark.parametrize("name", mg.MATERIALS)
def test_material_channels_are_seamless(small, name):
    m = small[name]
    for key in ("height", "albedo", "nx", "ny"):
        a = m[key]
        assert a.shape == (SMALL, SMALL), (name, key)
        zx, zy = _seam_z(a)
        assert zx < 4.0 and zy < 4.0, (name, key, zx, zy)


@pytest.mark.parametrize("name", mg.MATERIALS)
def test_material_ranges_and_detail(small, name):
    m = small[name]
    assert 0.0 <= m["height"].min() and m["height"].max() <= 1.0
    assert m["height"].std() > 0.08, "height has relief"
    assert 0.0 < m["albedo"].min() and m["albedo"].max() <= 1.0
    assert 0.38 < m["albedo"].mean() < 0.62, "albedo modulation centred on 0.5 (x2 in the shader = 1.0)"
    assert m["albedo"].std() > 0.03, "albedo has variation"
    n = np.sqrt(m["nx"] ** 2 + m["ny"] ** 2)
    assert n.max() < 1.0 and n.mean() > 0.04, "normals tilt but stay in the upper hemisphere"


def test_normals_follow_the_height_slope(small):
    m = small["gravel"]
    h = m["height"]
    dhdx = np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)
    # a surface rising toward +u tilts its normal toward -u
    assert np.corrcoef(dhdx.ravel(), m["nx"].ravel())[0, 1] < -0.8


def test_deterministic():
    a = mg.make_material("rock", 64)
    b = mg.make_material("rock", 64)
    assert np.array_equal(a["height"], b["height"]) and np.array_equal(a["albedo"], b["albedo"])


def test_seam_check_catches_a_hard_seam(small):
    for name in ("sand", "rock"):
        assert _seam_z(_hard_seam(small[name]["height"]))[0] > 6.0, name


def test_materials_look_different(small):
    # each material has its own character: low correlation of heights between materials
    names = mg.MATERIALS
    for i in range(len(names)):
        for j in range(i + 1, len(names)):
            c = np.corrcoef(small[names[i]]["height"].ravel(), small[names[j]]["height"].ravel())[0, 1]
            assert abs(c) < 0.5, (names[i], names[j], c)


def test_pack_and_png_roundtrip(tmp_path):
    mats = [mg.make_material(name, 32) for name in mg.MATERIALS]
    rgba = mg.pack(mats)
    assert rgba.shape == (32 * 5, 32, 4) and rgba.dtype == np.uint8
    assert rgba[..., 3].min() >= mg.ALPHA_MIN, "albedo never 0 (lossless WebP would drop RGB under alpha 0)"
    p = tmp_path / "g.png"
    mg.write_png(p, rgba)
    back = mg.read_png(p)
    assert np.array_equal(back, rgba)


def test_committed_texture_is_a_seamless_1024_array():
    assert PNG.exists(), "run: python3 tools/terrain/make_ground_textures.py"
    rgba = mg.read_png(PNG)
    assert rgba.shape == (mg.SIZE * len(mg.MATERIALS), mg.SIZE, 4)
    assert mg.SIZE >= 1024
    assert rgba[..., 3].min() >= mg.ALPHA_MIN
    for k in range(len(mg.MATERIALS)):
        tile = rgba[k * mg.SIZE:(k + 1) * mg.SIZE]
        for c in range(4):
            zx, zy = _seam_z(tile[..., c])
            assert zx < 4.0 and zy < 4.0, (mg.MATERIALS[k], c, zx, zy)
    imp = PNG.with_suffix(".png.import").read_text()
    assert 'importer="2d_array_texture"' in imp and "slices/vertical=5" in imp and "mipmaps/generate=true" in imp
    assert "compress/mode=0" in imp, "lossless: same data on every browser (no VRAM format dependence)"


def test_committed_texture_matches_the_generator():
    """The committed PNG is what the generator makes (one layer regenerated at full size;
    small tolerance for floating-point differences between numpy builds)."""
    rgba = mg.read_png(PNG)
    k = mg.layer("gravel")
    want = mg.pack([mg.make_material("gravel", mg.SIZE)])
    got = rgba[k * mg.SIZE:(k + 1) * mg.SIZE]
    diff = np.abs(want.astype(np.int16) - got.astype(np.int16))
    assert diff.mean() < 0.5 and np.percentile(diff, 99.9) <= 2, "regenerate: python3 tools/terrain/make_ground_textures.py"


def test_low_quality_array_is_the_full_one_halved():
    """v3.2 review: phones get a 512 px array (the full one box-filtered), imported the same way."""
    low = PNG.with_name("ground_materials_low.png")
    assert low.exists(), "run: python3 tools/terrain/make_ground_textures.py --low-only"
    got = mg.read_png(low)
    assert got.shape == (mg.LOW_SIZE * len(mg.MATERIALS), mg.LOW_SIZE, 4)
    assert np.array_equal(got, mg.downsample(mg.read_png(PNG), mg.SIZE // mg.LOW_SIZE))
    for k in range(len(mg.MATERIALS)):
        tile = got[k * mg.LOW_SIZE:(k + 1) * mg.LOW_SIZE]
        for c in range(4):
            zx, zy = _seam_z(tile[..., c])
            assert zx < 4.0 and zy < 4.0, (mg.MATERIALS[k], c, zx, zy)
    imp = low.with_suffix(".png.import").read_text()
    assert 'importer="2d_array_texture"' in imp and "slices/vertical=5" in imp and "compress/mode=0" in imp
