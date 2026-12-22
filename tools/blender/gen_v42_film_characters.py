"""v4.2 film-look city characters (spec v4.2 §7c): the seven citizen kinds and the two city NPCs.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v42_film_characters.py [what ...] [--fast]
  what: strands | citizens | citizen:<kind> | npcs | npc:<elena|victor> | faces | face:<tile,..>   (nothing = everything)
  --fast  256 px bakes with few samples (a quick look while iterating)

Writes
  game/assets/models/citizens/citizen_<kind>_film.glb   skinned, <= 20k triangles (near the camera)
  game/assets/models/citizens/citizen_<kind>.glb        parts, <= 5k triangles (MultiMesh, middle distance)
  game/assets/models/citizens/citizen_<kind>_lod.glb    parts, <= 1.5k triangles (far, low quality)
  game/assets/models/characters/city_elena.glb, city_victor.glb   skinned NPCs
  game/assets/textures/citizens/<kind|elena|victor>_albedo.png (1024), _normal.png (1024), _orm.png (512)
  game/assets/textures/citizens/strands.png            hair / fur / lash / brow strands (512, RGBA)

The outfits are the v4.2 builders of gen_v4_characters.py (T5), run with the film kit swapped in
(tools/blender/filmkit.py): the 7.5-head figure, the sculpted head with painted eyes, lids, lash and
brow cards, hair and fur cards, recorded seams and hems for the stitching, and this script's finish
(UV atlas, high-res bake, texture synthesis, the three exports). This script replaces the citizen
group of gen_v4_characters.py: run this one after it, not the other way round.

T10b: the human heads (colonist, trader, porter, Elena, Victor) are portrait-kit heads with a face
island (filmfaces.py), and `faces` bakes the face tiles (eight citizens, Victor from his portrait's
spec, Elena) into textures/citizens/faces_albedo.png / faces_normal.png and game/data/city_faces.json;
the animal-folk's heads are sculpted raccoon / fox (Hana's) / rabbit heads with layered fur cards and
coat markings (filmanimals.py), without the pale chest blob. A full run takes about 45 min on 4 CPU
cores (the face tiles most of it).

T10c: the clothed figure (filmcloth.py, patched in below): a torso narrowing above the chest with the
trapezius and deltoids on every garment that reaches the neck, sleeves starting inside the deltoid (no
block shoulder pads), a placket and a turned-up hem on the jackets, trousers gathering at the knee and
above the shoe, the layered pieces of KIND_LOOK (vest, apron, satchel), fold sculpting in the bake; the
hair a thin cap flush at a broken hairline under clumps of cards, the head wrap wound bands with a knot
(filmkit.film_hair); the human heads' necks cut inside the collar (filmfaces.CUT_Z).
"""
import math
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402
import numpy as np  # noqa: E402

import cover_scalp  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import common as C  # noqa: E402
import gen_v3_assets as V  # noqa: E402
import charkit as K  # noqa: E402
from charkit import Q, HeadSpec, ell  # noqa: E402
import filmkit as FK  # noqa: E402
from filmkit import Film  # noqa: E402
import filmfaces as FF  # noqa: E402
import filmanimals as FA  # noqa: E402
import filmcloth as FC  # noqa: E402
import gen_v4_characters as G4  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
FAST = "--fast" in sys.argv
RES = 256 if FAST else 1024
FILM_TRIS = 20000
MID_TRIS = 4800
FAR_TRIS = 1450
ANIMALS = ("raccoon", "fox", "rabbit")
# segment-count factor of the film build per kind (fits the 20k budget with the cards)
FILM_K = {"colonist": 1.2, "trader": 1.17, "alien": 1.35, "porter": 1.1, "raccoon": 1.08, "fox": 1.08, "rabbit": 1.1,
          "elena": 1.3, "victor": 1.18}
REPORT = []
STATE = {}


# ================================================================== patches
_ORIG = {"head42": K.head42, "animal_head42": K.animal_head42, "seam": K.seam, "mats_std": K.mats_std, "fluff": K.fluff,
         "fur_tail": K.fur_tail, "build_parts": K.build_parts, "new_parts": K.new_parts,
         "Fig": G4.Fig, "neck42": G4.neck42, "hem_band": G4.hem_band, "finish42": G4.finish42,
         "loft42": K.loft42, "torso_point": K.torso_point, "garment": G4.garment, "upper_arm42": G4.upper_arm42,
         "thigh42": G4.thigh42, "shin42": G4.shin42, "legs42": G4.legs42}


def _mats_std(*a, **k):
    M = _ORIG["mats_std"](*a, **k)
    M["lid"] = C.material("SkinLid", M["skin"].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value[:3], rough=0.5)
    STATE["M"] = M   # the builders extend this dict (fur, ears ...); the fur cards need it before the head
    return M


def _new_parts(tail=False):
    P = _ORIG["new_parts"](tail)
    STATE["mb_part"] = {id(mb): n for n, mb in P.items()}
    return P


def _part_of(mb):
    return STATE.get("mb_part", {}).get(id(mb), "Body")


def _fluff(mb, c, R, mat, seg=10, rings=6, tufts=0.18, rot=(0, 0, 0)):
    if Film.animal and _part_of(mb) == "Body" and mat is STATE.get("M", {}).get("pale"):
        return   # T10b: no pale chest blob; the throat's fur grows down the neck (filmanimals.animal_neck)
    start = len(mb.v)
    _ORIG["fluff"](mb, c, R, mat, seg=seg, rings=rings, tufts=tufts, rot=rot)
    if FK.film() and Film.animal:
        samples = FK.surface_samples(mb, range(start, len(mb.v)), c)
        r = max(R) if isinstance(R, (tuple, list)) else max(R.x, R.y, R.z)
        FK.fur_cards(_part_of(mb), samples, 14, r * 0.9, r * 0.6, Vector((0, -0.2, -1.0)), STATE["M"], seed=len(mb.v), mat=mat)


def _fur_tail(mb, pts, radii, mats, band=None, tufts=8, seg=8):
    start = len(mb.v)
    out = _ORIG["fur_tail"](mb, pts, radii, mats, band=band, tufts=tufts, seg=seg)
    STATE["tail_pts"] = [Vector(p) for p in pts]
    if FK.film():
        sp = V.smooth([Vector(p) for p in pts], 2)
        samples = []
        rr = V.interp(list(radii), len(sp))
        for i in range(1, len(sp) - 1):
            t = (sp[i + 1] - sp[i - 1]).normalized()
            n0 = V.perp(t)
            for j in range(8):
                a = j / 8 * math.tau + i * 0.4
                n = (n0 * math.cos(a) + t.cross(n0) * math.sin(a)).normalized()
                samples.append((sp[i] + n * rr[i] * 0.9, n))
        tip = sp[-1]
        L = sum((sp[k + 1] - sp[k]).length for k in range(len(sp) - 1))

        def band_mat(p):   # the band (rings, white tip) at the card's place along the tail
            if band is None:
                return mats[0]
            best, acc, at = 1e9, 0.0, 0.0
            for k in range(len(sp) - 1):
                d = (p - sp[k]).length
                if d < best:
                    best, at = d, acc
                acc += (sp[k + 1] - sp[k]).length
            return mats[band(min(1.0, at / max(L, 1e-6)))]
        FK.fur_cards("Tail", samples, 44, max(radii) * 1.5, max(radii) * 0.7, lambda p: tip - p, STATE["M"], seed=11, mat=band_mat, rise=0.12,
                     lift=0.002)
    return out


def _build_parts(parts, F, tail_root=None):
    STATE["F"] = F
    STATE["tail_root"] = tail_root
    if "Body" in parts:   # T10c: the kind's layered pieces over its garments
        FC.layers(parts, F, Film.kind)
    objs = _ORIG["build_parts"](parts, F, tail_root=tail_root)
    fuv = getattr(parts.get("Head"), "fuv", None)
    if fuv and Film.mode != "far":   # the face island's own UVs (filmfaces: the face tiles' space)
        ob = next(o for o in objs if o.name.startswith("Head"))
        me = ob.data
        lay = me.uv_layers.new(name="FaceUV")
        n = len(me.loops)
        a = np.full(n * 2, -1.0, dtype=np.float32)
        for fi, corners in fuv.items():
            poly = me.polygons[fi]
            for k, li in enumerate(poly.loop_indices):
                a[li * 2], a[li * 2 + 1] = corners[k]
        lay.data.foreach_set("uv", a)
    if Film.kind in FF.PK_KINDS and "Head" in parts:
        objs = _neck_to_body(objs, F)
    return objs


def _neck_to_body(objs, F):
    """T10c: the head's neck runs down into the collar (filmfaces.CUT_Z); the part of it below the T10b
    cut (2.5 cm under the chin) goes to the body's part, so the head part is the head (its proportions,
    the middle model's rigid head) and the neck one smooth surface through the join (the same rings)."""
    import bmesh
    head = next(o for o in objs if o.name.startswith("Head"))
    body = next(o for o in objs if o.name.startswith("Body"))
    kit = FF.PKHead(FF.head_spec(Film.kind))
    z_cut = FF.Frame(F, kit)(np.array([0.0, 0.0, FF.CUT_Z_PART]))[2]
    bpy.context.view_layer.update()
    mw = head.matrix_world
    bm = bmesh.new()
    bm.from_mesh(head.data)
    sel = [f for f in bm.faces if any((mw @ v.co).z < z_cut - 1e-5 for v in f.verts)]   # the head part ends at the cut
    if not sel:
        bm.free()
        return objs
    for f in bm.faces:
        f.select_set(f in sel)
    bm.to_mesh(head.data)
    bm.free()
    FK.select([head])
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="FACE")
    bpy.ops.mesh.separate(type="SELECTED")
    bpy.ops.object.mode_set(mode="OBJECT")
    neck = next(o for o in bpy.context.selected_objects if o is not head)
    # the neck's front keeps its FaceUV: unwrap puts it in the face's rectangle with the head's, one island
    # across the join (no texture seam there); the body's other faces are outside it (-1)
    if "FaceUV" in neck.data.uv_layers and "FaceUV" not in body.data.uv_layers:
        lay = body.data.uv_layers.new(name="FaceUV")
        lay.data.foreach_set("uv", np.full(len(body.data.loops) * 2, -1.0, dtype=np.float32))
    FK.select([body, neck], active=body)
    bpy.ops.object.join()
    return [o for o in objs if o.name in bpy.data.objects]


def _head42(mb, F, S, M):
    STATE["M"] = M
    if Film.kind in FF.PK_KINDS:   # T10b: the portrait kit's head (filmfaces)
        return FF.pk_head(mb, F, S, M, Film.kind)
    return FK.film_head(mb, F, S, M)


def _neck42(b, F, skin, r=0.036):
    if Film.kind in FF.PK_KINDS:
        return FF.pk_neck(b, F, skin, Film.kind)
    if Film.kind in FA.HEADS:
        return FA.animal_neck(b, F, skin, Film.kind, STATE.get("M"))
    return FK.film_neck(b, F, skin, r=r)


def _animal_head42(mb, F, S, M):
    STATE["M"] = M
    if Film.kind in FA.HEADS:   # T10b: the sculpted heads (filmanimals)
        return FA.animal_head(mb, F, S, M, Film.kind)
    return FK.film_animal_head(mb, F, S, M)


def patch(on=True):
    if on:
        K.head42, K.animal_head42 = _head42, _animal_head42
        K.seam = FK.record_seam(_ORIG["seam"])
        K.mats_std, K.fluff, K.fur_tail = _mats_std, _fluff, _fur_tail
        K.build_parts, K.new_parts = _build_parts, _new_parts
        G4.Fig = FK.FilmFig
        G4.neck42 = _neck42
        G4.hem_band = FK.record_hem(FC.hem_band)
        G4.finish42 = finish
        K.loft42, K.torso_point = FC.loft, FC.torso_point
        G4.garment, G4.upper_arm42, G4.thigh42, G4.shin42, G4.legs42 = FC.garment, FC.upper_arm, FC.thigh, FC.shin, FC.legs
    else:
        K.head42, K.animal_head42, K.seam, K.mats_std = _ORIG["head42"], _ORIG["animal_head42"], _ORIG["seam"], _ORIG["mats_std"]
        K.fluff, K.fur_tail, K.build_parts, K.new_parts = _ORIG["fluff"], _ORIG["fur_tail"], _ORIG["build_parts"], _ORIG["new_parts"]
        G4.Fig, G4.neck42, G4.hem_band, G4.finish42 = _ORIG["Fig"], _ORIG["neck42"], _ORIG["hem_band"], _ORIG["finish42"]
        K.loft42, K.torso_point = _ORIG["loft42"], _ORIG["torso_point"]
        G4.garment, G4.upper_arm42, G4.thigh42, G4.shin42 = _ORIG["garment"], _ORIG["upper_arm42"], _ORIG["thigh42"], _ORIG["shin42"]
        G4.legs42 = _ORIG["legs42"]


# ================================================================== finish: atlas, bakes, exports
def finish(name):
    kind = Film.kind
    parts = [o for o in FK.mesh_objects() if not o.get("cards")]
    if Film.mode == "far":
        _export_far(name, parts)
        return
    FK.triangulate(parts)
    cards = FK.build_cards()
    FK.unwrap(parts, face_rect=FF.FACE_RECT if kind in FF.PK_KINDS else None)
    _textures(kind, parts)
    _export_film(name, parts, cards)
    _export_mid(name, parts)


def _textures(kind, parts):
    F = STATE["F"]
    low = FK.duplicate(parts, "_bk")
    for o in low:
        FK.apply_world(o)
    FK.select(low)
    bpy.ops.object.join()
    low = bpy.context.view_layer.objects.active
    low.name = "BakeLow"
    high = FK.make_high(parts, F)
    mats = list(low.data.materials)
    G = FK.bake_all(low, high, RES, fast=FAST)
    alb, orm, nrm = FK.synth(G, mats, F)
    out = FK.TEX
    FK.save_png(alb, out / f"{kind}_albedo.png", srgb=True)
    FK.save_png(nrm, out / f"{kind}_normal.png")
    FK.save_png(FK.downsample(orm, 2), out / f"{kind}_orm.png")
    for k in ("albedo", "normal", "orm"):
        FK.write_import(out / f"{kind}_{k}.png", normal=k == "normal")
    for o in high + [low]:
        bpy.data.objects.remove(o, do_unlink=True)
    print(f"[film] {kind}: textures -> {out}")


def _weights_into(o, part, F, J):
    me = o.data
    mats = [m.name.split(".")[0] if m else "" for m in me.materials]
    vmat = [""] * len(me.vertices)
    for poly in me.polygons:
        for vi in poly.vertices:
            vmat[vi] = mats[poly.material_index]
    groups = {}
    mw = o.matrix_world
    for v in me.vertices:
        w = FK.weights(part, mw @ v.co, vmat[v.index], J, F)
        for bone, x in w.items():
            if bone not in J:
                continue
            if bone not in groups:
                groups[bone] = o.vertex_groups.get(bone) or o.vertex_groups.new(name=bone)
            groups[bone].add([v.index], x, "REPLACE")


def _export_film(name, parts, cards, out_dir=None, file_name=None):
    F = STATE["F"]
    J = FK.joints(F, STATE.get("tail_root"), STATE.get("tail_pts"))
    objs = FK.duplicate(parts, "_film") + FK.duplicate(cards, "_film")
    for o in objs:
        part = o.get("part", o.name.replace("_film", "").split(".")[0])
        if part.endswith("_cards"):
            part = part[:-6]
        _weights_into(o, part, F, J)
        FK.apply_world(o)
    FK.select(objs)
    bpy.ops.object.join()
    me_ob = bpy.context.view_layer.objects.active
    me_ob.name = "Citizen"
    rig = FK.build_rig(J)
    mod = me_ob.modifiers.new("rig", "ARMATURE")
    mod.object = rig
    me_ob.parent = rig
    n = FK.tris([me_ob])
    REPORT.append(("film", file_name or name + "_film", n, FILM_TRIS))
    print(f"[film] {name}_film: tris={n}/{FILM_TRIS}{'   !!! OVER' if n > FILM_TRIS else ''}  bones={len(J)}")
    FK.select([rig, me_ob], active=rig)
    out = out_dir or (C.MODELS / "citizens")
    out.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=str(out / f"{file_name or name + '_film'}.glb"), export_format="GLB", use_selection=True,
                              export_yup=True, export_skins=True, export_animations=False, export_tangents=True,
                              export_vertex_color="NONE", export_materials="EXPORT", export_image_format="NONE")
    bpy.data.objects.remove(me_ob, do_unlink=True)
    bpy.data.objects.remove(rig, do_unlink=True)


KEEP = {"Head": 2.4, "Forearm_L": 1.3, "Forearm_R": 1.3}   # the face and hands keep more of their triangles


def _decimate(objs, target):
    counts = {o.name: FK.tris([o]) for o in objs}
    lo, hi = 0.0, 1.0
    for _ in range(30):   # one ratio for the body, more for the head and hands, `target` in all
        r = (lo + hi) * 0.5
        n = sum(c * min(1.0, r * KEEP.get(nm.split(".")[0], 1.0)) for nm, c in counts.items())
        lo, hi = (r, hi) if n < target else (lo, r)
    for o in objs:
        m = o.modifiers.new("dec", "DECIMATE")
        m.ratio = min(1.0, lo * KEEP.get(o.name.split(".")[0], 1.0))
        FK.select([o])
        bpy.ops.object.modifier_apply(modifier="dec")
    return FK.tris(objs)


def _cover(path):
    """v4.9: the scalp that the decimation let through the hair is hair (cover_scalp.py)."""
    glb = cover_scalp.Glb(path)
    if cover_scalp.cover(glb):
        glb.write(path)


def _export_mid(name, parts):
    n = _decimate(parts, MID_TRIS)
    K.bake_ao(parts, near={"Head": 0.045})
    REPORT.append(("mid", name, n, 5000))
    print(f"[film] {name}: mid tris={n}")
    FK.select(parts)
    out = C.MODELS / "citizens"
    bpy.ops.export_scene.gltf(filepath=str(out / f"{name}.glb"), export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_vertex_color="ACTIVE", export_image_format="NONE")
    _cover(out / f"{name}.glb")


def _export_far(name, parts):
    n = _decimate(parts, FAR_TRIS)
    K.bake_ao(parts, near={"Head": 0.045})
    REPORT.append(("far", name + "_lod", n, 1500))
    print(f"[film] {name}_lod: far tris={n}")
    FK.select(parts)
    bpy.ops.export_scene.gltf(filepath=str(C.MODELS / "citizens" / f"{name}_lod.glb"), export_format="GLB", use_selection=True,
                              export_apply=True, export_yup=True, export_vertex_color="ACTIVE", export_image_format="NONE")
    _cover(C.MODELS / "citizens" / f"{name}_lod.glb")


# ================================================================== citizens
def build_citizen(kind):
    fn = getattr(G4, kind)
    patch(True)
    try:
        for mode in ("film", "far"):
            Film.reset(kind, mode, animal=kind in ANIMALS)
            STATE.clear()
            Q.lod = mode == "far"
            Q.k = 0.6 if mode == "far" else FILM_K[kind]
            fn()
    finally:
        Q.lod, Q.k = False, 1.0
        patch(False)


# ================================================================== NPCs
def npc_finish(name):
    parts = [o for o in FK.mesh_objects() if not o.get("cards")]
    FK.triangulate(parts)
    cards = FK.build_cards()
    FK.unwrap(parts, face_rect=FF.FACE_RECT)
    _textures(Film.kind, parts)
    _export_film(name, parts, cards, out_dir=C.MODELS / "characters", file_name=f"city_{Film.kind}")


def _npc_run(kind, builder):
    patch(True)
    try:
        Film.reset(kind, "film", animal=False)
        STATE.clear()
        Q.lod, Q.k = False, FILM_K[kind]
        G4.finish42 = npc_finish
        builder()
    finally:
        Q.lod, Q.k = False, 1.0
        patch(False)


def victor():
    """빅터 정비장 (Victor, chief of the Nova Terra workshop), matching his story portrait: a big grey-
    bearded veteran in a flat cap, a blue-grey work shirt with the sleeves rolled to the elbow, a
    heavy leather apron with a bib and a pocket of tools, a tool belt, a mechanical brace on the
    right forearm, work trousers and scuffed boots."""
    C.reset()
    F = G4.Fig(H=1.8, heads=7.5, shoulders=1.12, girth=1.2, hips=1.08)
    H = F.H
    M = K.mats_std((0.82, 0.62, 0.5), hair_col=(0.62, 0.6, 0.58), iris_col=(0.18, 0.24, 0.32))
    shirt = G4.mat("ClothB", (0.36, 0.42, 0.5), 0.85)
    sdark = G4.mat("ClothBDark", (0.24, 0.28, 0.34), 0.85)
    apron = G4.mat("Apron", (0.34, 0.21, 0.12), 0.6)
    leather = G4.mat("Leather", (0.22, 0.15, 0.1), 0.6)
    metal = G4.mat("Metal", (0.55, 0.57, 0.6), 0.3, 0.85)
    trous = G4.mat("Cloth", (0.22, 0.24, 0.27), 0.85)
    tdark = G4.mat("ClothDark", (0.14, 0.15, 0.17), 0.85)
    boot = G4.mat("Boot", (0.18, 0.13, 0.1), 0.6)
    sole = G4.mat("Sole", (0.06, 0.06, 0.06), 0.9)
    hat = G4.mat("Hat", (0.25, 0.27, 0.3), 0.85)
    P = K.new_parts()
    b = P["Body"]
    G4.neck42(b, F, M["skin"], r=0.04)
    K.loft42(b, F.torso(inflate=0.003, top=H * 0.6), trous, n=20, p=2.15, per=1)
    secs = G4.garment(b, F, shirt, H * 0.5, inflate=0.006, folds=0.8)
    G4.collar42(b, F, shirt, turned=True)
    G4.front_line(b, F, secs, sdark, H * 0.51, F.neck_base - 0.01 * H, r=0.003)
    G4.side_seams(b, F, secs, sdark, H * 0.52)
    # the apron: a panel over the front from the knees to the chest, a bib, straps round the neck
    G4.front_panel(b, F, H * 0.34, H * 0.78, lambda z: 1.05 if z < H * 0.6 else 1.05 - (z - H * 0.6) / (H * 0.18) * 0.5, apron, inflate=0.024,
                   rows=10, cols=10)
    top = K.torso_front(F.torso(inflate=0.024), H * 0.78)
    for x in (-1, 1):
        V.tube(b, [top + Vector((x * 0.05 * H, 0, 0)), K.torso_point(F.torso(inflate=0.02), F.neck_base - 0.01 * H, math.pi / 2 + x * 1.35)],
               [0.009 * H] * 2, leather, n=5)
    K.patch(b, F.torso(inflate=0.026), H * 0.6, H * 0.66, -math.pi / 2, 0.32, apron, rim=leather, out=0.004)
    pf = K.torso_front(F.torso(inflate=0.03), H * 0.64, 0.03 * H)
    V.tube(b, [pf + Vector((0, -0.006, -0.02 * H)), pf + Vector((0.004, -0.006, 0.07 * H))], [0.004 * H, 0.004 * H], metal, n=6)
    V.tube(b, [pf + Vector((-0.02 * H, -0.006, -0.02 * H)), pf + Vector((-0.024 * H, -0.006, 0.06 * H))], [0.005 * H, 0.0035 * H], leather, n=6)
    bs = G4.belt42(b, F, leather, metal, z=0.565, inflate=0.03)
    for a in (-1.2, 0.9, 1.5):
        p = K.torso_point(bs, H * 0.545, -math.pi / 2 + a) + Vector((math.cos(-math.pi / 2 + a), math.sin(-math.pi / 2 + a), 0)) * 0.02
        G4.pouch(b, p, (0.04 * H, 0.032 * H, 0.05 * H), leather, rot=(0, 0, a), flap=leather)
    hd = K.head42(P["Head"], F, HeadSpec(hair="crop", hair_mat="hair", jaw=0.82, chin=1.2, nose=1.22, brow=1.35, beard="full", width=1.06, lid=0.98), M)
    hh = F.hh   # flat cap with a short brim
    c, R = hd["c"], hd["R"]
    ctop = c.z + R.z - 0.015 * hh   # resting on the hair
    V.lathe(P["Head"], [(0.0, ctop - 0.08 * hh), (0.41 * hh, ctop - 0.06 * hh), (0.34 * hh, ctop + 0.08 * hh), (0.0, ctop + 0.1 * hh)], hat,   # outward faces
            n=Q.n(20, 10), M=V.xform((0, c.y + 0.03 * hh, 0), (0, 0, 0), (1.0, 1.12, 1.0)))
    K.sq(P["Head"], Vector((0, c.y - R.y * 1.02, ctop - 0.04 * hh)), (0.56 * hh, 0.3 * hh, 0.04 * hh), hat, e=0.4, seg=12, rings=4)
    G4.legs42(P, F, trous, {"upper": boot, "sole": sole, "cuff": tdark, "seam": sole, "lace": leather}, girth=1.12, shoe_scale=1.06, seam_mat=tdark)
    for s, nm in ((1, "L"), (-1, "R")):   # rolled sleeves, bare forearms
        G4.upper_arm42(P["UpperArm_" + nm], F, s, shirt, girth=1.16, seam_mat=sdark)
        el, wr = F.side(F.el, s), F.side(F.wr, s)
        K.tube42(P["Forearm_" + nm], [el + (el - wr).normalized() * 0.02 * H, el, el + (wr - el) * 0.45, wr + (el - wr).normalized() * 0.01 * H],
                 [0.03 * H, 0.031 * H, 0.028 * H, 0.02 * H], M["skin"], n=14, per=2,
                 disp=lambda t, a: 0.06 * K.gauss(t - 0.35, 0.2) * max(0.0, math.sin(a)))
        V.tube(P["Forearm_" + nm], [el + (wr - el) * 0.02, el + (wr - el) * 0.16], [0.034 * H * 1.0, 0.033 * H], shirt, n=14)
        K.hand42(P["Forearm_" + nm], F, s, wr, {"skin": M["skin"]}, width=1.12, curl=0.35)
    el, wr = F.side(F.el, -1), F.side(F.wr, -1)   # mechanical brace on the right forearm
    for t in (0.4, 0.78):
        K.cuff(P["Forearm_R"], F, -1, metal, at=t, r=0.03, w=0.03)
    K.tube42(P["Forearm_R"], [el + (wr - el) * 0.35 + Vector((-0.032 * H, 0, 0)), el + (wr - el) * 0.82 + Vector((-0.028 * H, 0, 0))],
             [0.007 * H, 0.006 * H], metal, n=8, per=1)
    ell(P["Forearm_R"], el + (wr - el) * 0.58 + Vector((-0.036 * H, 0, 0)), 0.007 * H, M["glow"], seg=8, rings=5)
    K.build_parts(P, F)
    G4.finish42("city_victor")


def elena():
    """엘레나 국장 (Director Elena of the Nova Terra exploration bureau): a woman in her forties in a
    navy officer's long coat with the bureau's emerald trim and shoulder boards, a high collar, an
    insignia, a belt, slim trousers and boots; dark auburn hair in a low bun; a data slate."""
    C.reset()
    F = G4.Fig(H=1.7, heads=7.5, shoulders=0.95, hips=1.02, girth=0.94, fem=0.85)
    H = F.H
    M = K.mats_std((0.86, 0.68, 0.56), hair_col=(0.24, 0.11, 0.07), iris_col=(0.2, 0.32, 0.22), lip=(0.66, 0.36, 0.34))
    coat = G4.mat("Cloth", (0.1, 0.14, 0.26), 0.7)
    cdark = G4.mat("ClothDark", (0.07, 0.09, 0.16), 0.7)
    trim = G4.mat("Trim", (0.2, 0.83, 0.6), 0.4, 0.3)
    under = G4.mat("ClothB", (0.88, 0.9, 0.92), 0.8)
    trous = G4.mat("Trousers", (0.08, 0.1, 0.16), 0.8)
    leather = G4.mat("Leather", (0.12, 0.09, 0.08), 0.5)
    metal = G4.mat("Metal", (0.8, 0.72, 0.45), 0.3, 0.9)
    boot = G4.mat("Boot", (0.1, 0.08, 0.07), 0.45)
    sole = G4.mat("Sole", (0.05, 0.05, 0.05), 0.9)
    glass = G4.mat("Lens", (0.1, 0.35, 0.4), 0.1)
    P = K.new_parts()
    b = P["Body"]
    G4.neck42(b, F, M["skin"], r=0.032)
    K.loft42(b, F.torso(inflate=0.003, top=H * 0.6), trous, n=20, p=2.15, per=1)
    secs = G4.garment(b, F, coat, H * 0.53, inflate=0.01, folds=0.7, waist=0.6)
    G4.coat_skirt42(b, F, coat, H * 0.3, 0.125, 0.12, flutes=7, amp=0.009)
    G4.hem_band(b, [(0, 0.006 * H, H * 0.3, 0.125 * H, 0.12 * H)], H * 0.305, trim, h=0.01)
    G4.collar42(b, F, coat, turned=False, h=0.045, w=0.06, d=0.05)
    G4.front_line(b, F, secs, trim, H * 0.54, F.neck_base - 0.01 * H, x=0.012 * H, r=0.003)
    V.tube(b, [Vector((0.012 * H, -0.12 * H - 0.004, H * 0.31)), Vector((0.012 * H, -0.11 * H, H * 0.43)),
               K.torso_front(secs, H * 0.54, 0.012 * H) + Vector((0, -0.004, 0))], 0.003 * H, trim, n=4)
    G4.side_seams(b, F, secs, cdark, H * 0.54)
    f = K.torso_front(secs, F.neck_base - 0.02 * H, 0.0)
    V.poly(b, [f + Vector((-0.022 * H, -0.003, 0.02 * H)), f + Vector((0.022 * H, -0.003, 0.02 * H)), f + Vector((0, -0.003, -0.03 * H))], under,
           facing=(0, -1, 0))
    for x in (-1, 1):   # shoulder boards with trim
        sp = K.torso_point(F.torso(inflate=0.012), H * 0.8, -math.pi / 2 + x * 1.2)
        K.sq(b, sp + Vector((0, 0.004, 0.006 * H)), (0.07 * H, 0.04 * H, 0.008 * H), cdark, rot=(0, x * 0.25, 0), e=0.3, seg=10, rings=4)
        K.sq(b, sp + Vector((0, 0.004, 0.0105 * H)), (0.062 * H, 0.008 * H, 0.002 * H), trim, rot=(0, x * 0.25, 0), e=0.3, seg=8, rings=3)
    ip = K.torso_front(secs, H * 0.74, 0.05 * H)
    K.sq(b, ip + Vector((0, -0.004, 0)), (0.022 * H, 0.006, 0.026 * H), metal, e=0.5, seg=10, rings=5)
    ell(b, ip + Vector((0, -0.008, 0)), 0.0045 * H, trim, seg=8, rings=4)
    G4.belt42(b, F, leather, metal, z=0.595, inflate=0.014, h=0.02)
    K.head42(P["Head"], F, HeadSpec(hair="bun", hair_mat="hair", jaw=0.64, chin=0.9, nose=0.92, lips=1.12, brow=0.85, width=0.96, cheek=1.15,
                                    eye_h=0.52), M)
    G4.legs42(P, F, trous, {"upper": boot, "sole": sole, "cuff": boot, "seam": sole, "lace": boot}, style="boot", girth=0.92, shoe_scale=0.96)
    G4.arms42(P, F, coat, M["skin"], cuff=trim, girth=0.92, cuff_at=0.86, seam_mat=cdark)
    G4.held_slate(P["Forearm_L"], F, 1, [leather, glass], tilt=0.5)
    K.build_parts(P, F)
    G4.finish42("city_elena")


NPCS = {"elena": elena, "victor": victor}


# ================================================================== main
def main():
    wanted = ARGS or ["strands", "citizens", "npcs", "faces"]
    if any(w in ("citizens", "npcs") or w.startswith(("citizen:", "npc:")) for w in wanted):
        FF.write_heads_json()   # the head grid these characters are built on (the face tiles must match it)
    for w in wanted:
        if w == "strands":
            FK.render_strands(FK.TEX / "strands.png")
            FK.write_import(FK.TEX / "strands.png")
        elif w == "citizens":
            for kind in ("colonist", "trader", "alien", "porter", "raccoon", "fox", "rabbit"):
                build_citizen(kind)
        elif w.startswith("citizen:"):
            build_citizen(w[8:])
        elif w == "faces":
            FF.bake_tiles(fast=FAST)
        elif w.startswith("face:"):
            FF.bake_tiles(which=[int(x) for x in w[5:].split(",")], fast=FAST)
        elif w == "npcs":
            for k, fn in NPCS.items():
                _npc_run(k, fn)
        elif w.startswith("npc:"):
            _npc_run(w[4:], NPCS[w[4:]])
        else:
            sys.exit(f"unknown target {w!r}")
    print("\nsummary")
    for level, name, n, budget in REPORT:
        print(f"  {level:5s} {name:28s} tris={n:6d} / {budget}{'   !!! OVER' if n > budget else ''}")


if __name__ == "__main__":
    main()
