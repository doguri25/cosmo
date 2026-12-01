"""Build-only digest of the portrait generator's scene (v4.2 T11b), for proving that a kit change
leaves a character's portrait untouched. It runs the generator's own render() path (build, head pose,
studio, camera, focus) with the render and the finish stubbed out, then hashes every object
(transform, parent, modifiers, mesh / curves attributes), every material and world node tree,
every light and camera, and the scene's render / Cycles / colour settings.

usage: /root/tools/bpyenv/bin/python tools/blender/portrait_digest.py SRC_DIR OUT.json id [id ...]
  SRC_DIR: a tools/blender directory holding gen_v42_portraits.py (e.g. this one, or an older
           revision from `git archive <rev> tools/blender`); run both into OUT.json files in the same
           directory (the render path is part of the scene) and compare the "total" per id.
Meshes are hashed in a canonical element order: Blender's primitive operators order corners and edges
differently from run to run, which changes nothing that renders. Repeated runs give the same digest.
"""
import hashlib
import json
import pathlib
import sys
import time

src = pathlib.Path(sys.argv[1]).resolve()
out_json = pathlib.Path(sys.argv[2])
ids = sys.argv[3:]
scratch = out_json.parent / "digest_out"
scratch.mkdir(parents=True, exist_ok=True)
sys.argv = [sys.argv[0], "--keep-raw", f"--out={scratch}"]
sys.path.insert(0, str(src))

import bpy  # noqa: E402
import numpy as np  # noqa: E402

import gen_v42_portraits as G  # noqa: E402

assert pathlib.Path(G.__file__).resolve().parent == src, G.__file__


class _Render:
    def render(self, **kw):
        pass


class _Ops:
    def __getattr__(self, n):
        return _Render() if n == "render" else getattr(bpy.ops, n)


class _Bpy:
    def __getattr__(self, n):
        return _Ops() if n == "ops" else getattr(bpy, n)


G.bpy = _Bpy()
G.L.finish = lambda *a, **k: None

SKIP = {"rna_type", "select", "is_active_output", "show_options", "show_preview", "show_texture", "dimensions",
        "location_absolute", "is_evaluated", "original", "users", "session_uid", "is_runtime_data", "tag",
        "is_missing", "is_embedded_data", "is_library_indirect", "use_fake_user", "use_extra_user", "name_full",
        "id_type", "is_editmode", "mode", "hide_select", "hide_viewport", "show_expanded", "is_override_data",
        "library", "library_weak_reference", "override_library", "preview", "asset_data", "bl_description",
        "bl_icon", "bl_label", "bl_static_type", "bl_width_default", "bl_width_min", "bl_width_max",
        "bl_height_default", "bl_height_min", "bl_height_max", "internal_links", "debug_zone_body_lazy_function_graph",
        "debug_zone_lazy_function_graph", "warning_propagation", "color_tag", "is_active_paint_slot"}


def props(o, depth=0):
    """Simple RNA properties of o (sorted), pointers to IDs by name, nested structs to depth 1."""
    out = []
    for p in o.bl_rna.properties:
        k = p.identifier
        if k in SKIP:
            continue
        try:
            v = getattr(o, k)
        except Exception:
            continue
        if p.type in ("BOOLEAN", "INT", "FLOAT", "ENUM", "STRING"):
            if p.type == "ENUM" and getattr(p, "is_enum_flag", False):
                v = sorted(v)
            elif hasattr(v, "__len__") and not isinstance(v, str):
                try:
                    v = [list(x) if hasattr(x, "__len__") else x for x in v]
                except TypeError:
                    v = str(v)
            out.append((k, repr(v)))
        elif p.type == "POINTER":
            if v is None:
                out.append((k, "None"))
            elif isinstance(v, bpy.types.ID):
                out.append((k, "ID:" + v.name))
            elif depth < 1 and k not in ("bl_rna", "id_data", "parent", "node_tree", "texture_mapping", "color_mapping"):
                try:
                    out.append((k, props(v, depth + 1)))
                except Exception:
                    pass
    return sorted(out, key=lambda kv: kv[0])


KEY = {"FLOAT": ("value", 1, np.float32), "INT": ("value", 1, np.int32), "BOOLEAN": ("value", 1, bool),
       "INT8": ("value", 1, np.int8), "FLOAT_VECTOR": ("vector", 3, np.float32), "FLOAT_COLOR": ("color", 4, np.float32),
       "BYTE_COLOR": ("color", 4, np.float32), "FLOAT2": ("vector", 2, np.float32), "INT32_2D": ("value", 2, np.int32),
       "QUATERNION": ("value", 4, np.float32), "FLOAT4X4": ("value", 16, np.float32)}


def mesh_canon(me, h):
    """Mesh attributes in a canonical element order (faces sorted by their vertex loops rotated to
    start at the lowest vertex, edges by their sorted vertex pairs): Blender's primitive operators
    order corners and edges differently from run to run, which changes nothing that renders."""
    nl = len(me.loops)
    cv = np.empty(nl, dtype=np.int32)
    me.loops.foreach_get("vertex_index", cv)
    ls = np.empty(len(me.polygons), dtype=np.int32)
    me.polygons.foreach_get("loop_start", ls)
    lt = np.empty(len(me.polygons), dtype=np.int32)
    me.polygons.foreach_get("loop_total", lt)
    faces = []
    for f, (s0, n) in enumerate(zip(ls, lt)):
        idx = list(range(s0, s0 + n))
        r = int(np.argmin(cv[idx]))
        idx = idx[r:] + idx[:r]
        faces.append((tuple(cv[idx]), f, idx))
    faces.sort()
    corner_order = np.array([c for fc in faces for c in fc[2]], dtype=np.int64)
    face_order = np.array([fc[1] for fc in faces], dtype=np.int64)
    ev = np.empty(len(me.edges) * 2, dtype=np.int32)
    me.edges.foreach_get("vertices", ev)
    ev = np.sort(ev.reshape(-1, 2), axis=1)
    edge_order = np.lexsort((ev[:, 1], ev[:, 0]))
    edge_rank = np.empty_like(edge_order)
    edge_rank[edge_order] = np.arange(len(edge_order))
    h.update(repr([fc[0] for fc in faces]).encode())
    h.update(ev[edge_order].tobytes())
    for a in sorted(me.attributes, key=lambda a: a.name):
        h.update(f"attr {a.name} {a.domain} {a.data_type} {len(a.data)}".encode())
        if a.name in (".corner_vert", ".edge_verts"):
            continue
        key, k, dt = KEY.get(a.data_type, (None, 0, None))
        if key is None:
            continue
        arr = np.empty(len(a.data) * k, dtype=dt)
        a.data.foreach_get(key, arr)
        arr = arr.reshape(len(a.data), k)
        if a.name == ".corner_edge":
            arr = edge_rank[arr[corner_order]]
        elif a.domain == "CORNER":
            arr = arr[corner_order]
        elif a.domain == "FACE":
            arr = arr[face_order]
        elif a.domain == "EDGE":
            arr = arr[edge_order]
        h.update(np.ascontiguousarray(arr).tobytes())


def attrs(data, h):
    if isinstance(data, bpy.types.Mesh):
        return mesh_canon(data, h)
    for a in sorted(data.attributes, key=lambda a: a.name):
        h.update(f"attr {a.name} {a.domain} {a.data_type} {len(a.data)}".encode())
        key, k, dt = KEY.get(a.data_type, (None, 0, None))
        if key is None:
            continue
        arr = np.empty(len(a.data) * k, dtype=dt)
        try:
            a.data.foreach_get(key, arr)
        except Exception as e:  # noqa: BLE001
            h.update(f"!{e}".encode())
            continue
        h.update(arr.tobytes())


def tree(nt, h):
    for n in sorted(nt.nodes, key=lambda n: n.name):
        h.update(f"node {n.name} {n.bl_idname} {props(n)}".encode())
        if hasattr(n, "color_ramp") and n.color_ramp:
            for e in n.color_ramp.elements:
                h.update(f"ramp {e.position!r} {tuple(e.color)!r}".encode())
            h.update(n.color_ramp.interpolation.encode())
        for s in list(n.inputs) + list(n.outputs):
            dv = getattr(s, "default_value", None)
            if dv is not None and hasattr(dv, "__len__") and not isinstance(dv, str):
                dv = tuple(dv)
            h.update(f"sock {s.identifier} {s.enabled} {dv!r}".encode())
    for lk in sorted(nt.links, key=lambda l: (l.to_node.name, l.to_socket.identifier, l.from_node.name, l.from_socket.identifier)):
        h.update(f"link {lk.from_node.name}.{lk.from_socket.identifier}->{lk.to_node.name}.{lk.to_socket.identifier}".encode())


def digest():
    sc = bpy.context.scene
    bpy.context.view_layer.update()
    res = {"objects": {}, "materials": {}}
    for ob in sorted(sc.objects, key=lambda o: o.name):
        h = hashlib.sha256()
        h.update(f"{ob.name} {ob.type} {ob.parent.name if ob.parent else None} {props(ob)}".encode())
        h.update(np.array(ob.matrix_world, dtype=np.float64).tobytes())
        for m in ob.modifiers:
            h.update(f"mod {m.name} {m.type} {props(m)}".encode())
        d = ob.data
        if d is not None:
            h.update(f"data {d.name} {props(d)}".encode())
            if ob.type in ("MESH", "CURVES"):
                attrs(d, h)
                h.update(repr([m.name if m else None for m in d.materials]).encode())
            if ob.type == "CURVES":
                off = np.empty(len(d.curve_offset_data), dtype=np.int32)
                d.curve_offset_data.foreach_get("value", off)
                h.update(off.tobytes())
            if ob.type == "MESH":
                h.update(repr([m.name if m else None for m in ob.material_slots and [s.material for s in ob.material_slots]]).encode())
        res["objects"][ob.name] = h.hexdigest()
    for m in sorted(bpy.data.materials, key=lambda m: m.name):
        h = hashlib.sha256()
        h.update(f"{m.name} {props(m)}".encode())
        if m.node_tree:
            tree(m.node_tree, h)
        res["materials"][m.name] = h.hexdigest()
    h = hashlib.sha256()
    h.update(repr(props(sc.render)).encode())
    h.update(repr(props(sc.render.image_settings)).encode())
    h.update(repr(props(sc.cycles)).encode())
    h.update(repr(props(sc.cycles_curves)).encode())
    h.update(repr(props(sc.view_settings)).encode())
    h.update(repr(props(sc.display_settings)).encode())
    h.update(f"camera {sc.camera.name if sc.camera else None}".encode())
    if sc.world:
        h.update(repr(props(sc.world)).encode())
        tree(sc.world.node_tree, h)
    res["scene"] = h.hexdigest()
    t = hashlib.sha256()
    for k in ("objects", "materials"):
        for n, v in res[k].items():
            t.update(f"{k}:{n}:{v}".encode())
    t.update(res["scene"].encode())
    res["total"] = t.hexdigest()
    return res


results = json.loads(out_json.read_text()) if out_json.exists() else {}
for i in ids:
    t0 = time.time()
    G.render(i)
    results[i] = digest()
    results[i]["n_objects"] = len(results[i]["objects"])
    print(f"[digest] {i}: {results[i]['total']} ({results[i]['n_objects']} objects, {time.time() - t0:.0f} s)", flush=True)
    out_json.write_text(json.dumps(results, indent=1, sort_keys=True))
