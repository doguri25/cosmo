"""Re-export glTF files through Blender so Godot can import them.
3dassets.dev ships web-optimised GLBs (KHR_mesh_quantization, EXT_texture_webp) that
Godot 4.7 rejects; Blender reads them and writes a plain GLB.
Usage: /root/tools/bpyenv/bin/python tools/blender/normalize_gltf.py in1.glb out1.glb [in2 out2 ...]
"""
import sys

import bpy

args = sys.argv[1:]
for src, dst in zip(args[0::2], args[1::2]):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=src)
    tris = 0
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            o.data.calc_loop_triangles()
            tris += len(o.data.loop_triangles)
    bpy.ops.export_scene.gltf(filepath=dst, export_format="GLB", export_yup=True, export_image_format="AUTO")
    print(f"normalized {dst} tris={tris}")
