"""Tests for the automatic escape ramps (v4.1 M4). Run: python3 -m pytest -q tools/terrain"""
import json
import math

import numpy as np
import pytest

import auto_ramps as ar
import bake_planets as bp
import make_layout
import make_regions


def shipped(name):
    h = np.frombuffer((bp.OUT / f"{name}_h.bin").read_bytes(), dtype="<f2").astype(np.float32).reshape(bp.N, bp.N)
    b = np.frombuffer((bp.OUT / f"{name}_biome.bin").read_bytes(), dtype=np.uint8).reshape(bp.N, bp.N)
    return h, b


def test_layouts_carry_the_stored_ramps():
    stored = ar.stored()
    assert stored, "auto_ramps.json lists the maps that needed ramps"
    world = json.loads(make_layout.OUT.read_text(encoding="utf-8"))
    assert world == json.loads(json.dumps(make_layout.build(), ensure_ascii=False)), "world_layout.json is current"
    for name, ramps in stored.items():
        L = ar.layout_of(name)
        assert L["ramps"][-len(ramps):] == ramps, name


@pytest.mark.parametrize("name", sorted(ar.stored()))
def test_ramps_are_short_gentle_and_dry(name):
    """Each ramp climbs at most GRADE (ICE_GRADE on icy worlds) over MIN_LEN..MAX_LEN and keeps off
    rivers, lakes and seas (a foot in the shallows aside)."""
    pid, _ = ar.split(name)
    L = ar.layout_of(name, {})
    grade = ar.ICE_GRADE if pid in ar.ICE else ar.GRADE
    acc = []
    for rp in ar.stored()[name]:
        h, b = ar.bake_map(name, dict(L, ramps=L.get("ramps", []) + acc))
        ln = math.hypot(rp["b"][0] - rp["a"][0], rp["b"][1] - rp["a"][1])
        assert ar.MIN_LEN <= ln <= ar.MAX_LEN, (name, rp, ln)
        rise = abs(bp.height_at(h, *rp["b"]) - bp.height_at(h, *rp["a"]))
        assert rise / ln <= grade + 0.01, (name, rp, rise / ln)
        assert ar._corridor_dry(h, b, float(L["water_level"]), tuple(rp["a"]), tuple(rp["b"])), (name, rp)
        acc.append(rp)


def test_no_map_keeps_a_trap_over_the_limit():
    """The port of the game's judge (test_minors_v41.gd) on the shipped maps."""
    for name in ar.all_maps():
        L = ar.layout_of(name)
        h, b = shipped(name)
        _, _, _, sizes, _, _ = ar.judge(name, h, b, L["landing"], float(L["water_level"]))
        assert sizes.max() * ar.STEP * ar.STEP <= ar.LIMIT_M2, name


def test_judge_finds_a_walled_pit():
    """A pit 20 m deep with sheer walls around a flat floor, the landing outside it: the floor
    is a trap, and a ramp from the finder lets you out."""
    X, Z = bp.grid()
    d = np.hypot(X - 200.0, Z - 200.0)
    h = np.where(d < 30.0, -20.0, np.where(d < 34.0, -20.0 + (d - 30.0) * 5.0, 0.0)).astype(np.float32) + 5.0
    b = np.zeros((bp.N, bp.N), dtype=np.uint8)
    tr, ok, _, sizes, _, _ = ar.judge("aether", h, b, [0.0, 0.0], -20.0)
    assert sizes.max() * 36 > 1000, "the floor of the pit is trapped"
    rp = ar.next_ramp("aether", h, b, {"landing": [0.0, 0.0], "water_level": -20.0})
    assert rp is not None
    X, Z = bp.grid()
    h2 = bp.ramp(h.astype(np.float64), X, Z, rp["a"], rp["b"], rp["w"]).astype(np.float32)
    _, _, _, sizes2, _, _ = ar.judge("aether", h2, b, [0.0, 0.0], -20.0)
    assert sizes2.max() * 36 < sizes.max() * 36 / 4, "the ramp frees most of it"
