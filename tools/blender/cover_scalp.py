#!/usr/bin/env python3
"""No bald patches: the skin right under the hair becomes hair (v4.9).

Run: python3 tools/blender/cover_scalp.py [citizen_<kind>[_lod].glb ...]   (nothing: the three human kinds)

The hair of the human citizens is a thin cap flush with the scalp (filmkit.film_hair). The decimation of
the parts models (gen_v42_film_characters.py _export_mid, _export_far) moves both surfaces by more than
the cap is thick: the scalp comes through in patches, most of all in the _lod models a phone draws at
every distance. Here the triangles of the head's Skin that lie under or just over a hair triangle go to
the Hair (their vertices take the colour and UV of the nearest hair vertex). The surface stays the same,
and so does the number of triangles and of draws. A model that is done says so (asset.extras) and is left
alone.
gen_v42_film_characters.py runs it on what it exports.
"""
import json
import pathlib
import struct
import sys

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2]
CITIZENS = ROOT / "game/assets/models/citizens"
KINDS = ("colonist", "trader", "porter")
REACH = 0.02          # m between a point of the scalp and the hair over (or just under) it
SHARE = 0.5           # of a triangle's points that have hair over them: the triangle is hair
DTYPES = {5121: "u1", 5123: "<u2", 5125: "<u4", 5126: "<f4"}
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


class Glb:
    """A .glb with one accessor per buffer view (as Blender writes them)."""

    def __init__(self, path):
        b = pathlib.Path(path).read_bytes()
        n = struct.unpack_from("<I", b, 12)[0]
        self.json = json.loads(b[20:20 + n])
        data = b[20 + n + 8:]
        self.views = [data[v.get("byteOffset", 0):v.get("byteOffset", 0) + v["byteLength"]] for v in self.json["bufferViews"]]

    def get(self, i):
        a = self.json["accessors"][i]
        out = np.frombuffer(self.views[a["bufferView"]], DTYPES[a["componentType"]], a["count"] * WIDTH[a["type"]], a.get("byteOffset", 0))
        return out.reshape(a["count"], WIDTH[a["type"]])

    def set(self, i, values):
        a = self.json["accessors"][i]
        values = np.asarray(values, DTYPES[a["componentType"]]).reshape(-1, WIDTH[a["type"]])
        self.views[a["bufferView"]] = values.tobytes()
        a["count"] = len(values)
        if "min" in a:
            a["min"], a["max"] = values.min(0).tolist(), values.max(0).tolist()

    def write(self, path):
        data = b""
        for v, raw in zip(self.json["bufferViews"], self.views):
            v["byteOffset"], v["byteLength"] = len(data), len(raw)
            data += raw + b"\0" * (-len(raw) % 4)
        self.json["buffers"][0]["byteLength"] = len(data)
        head = json.dumps(self.json, separators=(",", ":")).encode()
        head += b" " * (-len(head) % 4)
        pathlib.Path(path).write_bytes(struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(data)) + struct.pack("<I4s", len(head), b"JSON") + head + struct.pack("<I4s", len(data), b"BIN\0") + data)


def head(glb):
    """{material: primitive} of the head's mesh."""
    names = [m["name"] for m in glb.json["materials"]]
    mesh = next(m for m in glb.json["meshes"] if m["name"].split(".")[0] == "Head")
    return {names[p["material"]].split(".")[0]: p for p in mesh["primitives"]}


# a triangle's points: near its corners, the middles of its sides and its middle (barycentric)
_POINTS = np.array([[.8, .1, .1], [.1, .8, .1], [.1, .1, .8], [.45, .45, .1], [.45, .1, .45], [.1, .45, .45], [1 / 3, 1 / 3, 1 / 3]])


def under(skin, hair, reach=REACH):
    """For each skin triangle [n,3,3]: the share of its points with a hair triangle [m,3,3] over or under them."""
    a, u, v = hair[:, 0], hair[:, 1] - hair[:, 0], hair[:, 2] - hair[:, 0]
    n = np.cross(u, v)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
    uu, uv, vv = (u * u).sum(1), (u * v).sum(1), (v * v).sum(1)
    det = np.maximum(uu * vv - uv * uv, 1e-18)
    p = np.einsum("pk,nkc->npc", _POINTS, skin)[:, :, None, :] - a      # [n, points, m, 3]
    pu, pv = (p * u).sum(-1), (p * v).sum(-1)
    s, t = (vv * pu - uv * pv) / det, (uu * pv - uv * pu) / det
    e = 0.02      # (a point on the seam of two hair triangles belongs to them)
    hit = (s >= -e) & (t >= -e) & (s + t <= 1 + e) & (np.abs((p * n).sum(-1)) < reach)
    return hit.any(2).mean(1)


def bare(glb):
    """Which of the head's skin triangles the hair should cover."""
    prims = head(glb)
    if "Hair" not in prims or "Skin" not in prims:
        return np.zeros(0, bool)
    tris = {k: glb.get(prims[k]["attributes"]["POSITION"])[glb.get(prims[k]["indices"]).reshape(-1, 3)].astype(np.float64) for k in ("Skin", "Hair")}
    return under(tris["Skin"], tris["Hair"]) >= SHARE


def cover(glb):
    """Moves them to the hair; how many."""
    done = glb.json["asset"].setdefault("extras", {})
    if done.get("scalp"):   # (the hair reaches farther now: once more would take in the skin beside it)
        return 0
    done["scalp"] = 1
    move = bare(glb)
    if not move.any():
        return 0
    skin, hair = head(glb)["Skin"], head(glb)["Hair"]
    tris = glb.get(skin["indices"]).reshape(-1, 3).astype(np.int64)
    old = {k: glb.get(i).copy() for k, i in skin["attributes"].items()}
    had = {k: glb.get(i).copy() for k, i in hair["attributes"].items()}
    used, index = np.unique(tris[move], return_inverse=True)
    pos = old["POSITION"][used]
    near = np.linalg.norm(pos[:, None] - had["POSITION"][None], axis=2).argmin(1)
    for k, i in hair["attributes"].items():
        glb.set(i, np.vstack([had[k], old[k][used] if k in ("POSITION", "NORMAL") else had[k][near]]))
    glb.set(hair["indices"], np.concatenate([glb.get(hair["indices"]).ravel().astype(np.int64), index.ravel() + len(had["POSITION"])]))
    kept, index = np.unique(tris[~move], return_inverse=True)
    for k, i in skin["attributes"].items():
        glb.set(i, old[k][kept])
    glb.set(skin["indices"], index.ravel())
    return int(move.sum())


def main(names):
    for name in names or [f"citizen_{k}{s}.glb" for k in KINDS for s in ("", "_lod")]:
        path = pathlib.Path(name) if "/" in name else CITIZENS / name
        glb = Glb(path)
        n = cover(glb)
        if n:
            glb.write(path)
        print(f"{path.name}: {n} triangles of the scalp are hair now")


if __name__ == "__main__":
    main(sys.argv[1:])
