"""python3 -m pytest tools/blender/test_cover_scalp.py: no bald patches on the market's people (v4.9)."""
import pathlib
import sys

import numpy as np
import pytest

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import cover_scalp as cs  # noqa: E402

QUAD = np.array([[[0, 0, 0], [1, 0, 0], [0, 0, 1]]], float)


def test_a_point_is_covered_by_hair_right_over_or_under_it_only():
    assert cs.under(QUAD, QUAD + [0, 0.01, 0])[0] == 1, "a cap 1 cm over the skin"
    assert cs.under(QUAD, QUAD - [0, 0.01, 0])[0] == 1, "a cap that sank into it"
    assert cs.under(QUAD, QUAD + [0, 0.05, 0])[0] == 0, "the brim of a hat"
    assert cs.under(QUAD, QUAD + [1.1, 0, 0])[0] == 0, "beside the hairline"


@pytest.mark.parametrize("name", [f"citizen_{k}{s}.glb" for k in ("colonist", "porter") for s in ("", "_lod")])
def test_the_scalp_does_not_come_through_the_hair(name):
    glb = cs.Glb(cs.CITIZENS / name)
    assert glb.json["asset"]["extras"]["scalp"] == 1, "run tools/blender/cover_scalp.py after an export"
    prims = cs.head(glb)
    pos = {k: glb.get(prims[k]["attributes"]["POSITION"]) for k in ("Skin", "Hair")}
    # behind and above the ears there is nothing but hair (models face +Z, the head's middle is the hair's)
    tri = pos["Skin"][glb.get(prims["Skin"]["indices"]).reshape(-1, 3)].mean(1)
    mid = (pos["Hair"].min(0) + pos["Hair"].max(0)) / 2
    top = pos["Hair"][:, 1].max()
    crown = (tri[:, 1] > top - 0.07) & (tri[:, 2] < mid[2])
    assert crown.sum() == 0, f"{crown.sum()} bald triangles on the crown"
    assert cs.cover(glb) == 0, "once is enough"


def test_what_moves_stays_where_it_was(tmp_path):
    src = cs.Glb(cs.CITIZENS / "citizen_porter_lod.glb")
    path = tmp_path / "again.glb"
    src.write(path)
    back = cs.Glb(path)
    for i in range(len(src.json["accessors"])):
        assert np.array_equal(src.get(i), back.get(i))
