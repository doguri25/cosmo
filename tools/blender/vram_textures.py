"""Switch the textures Godot extracted from generated GLBs to VRAM compression with mipmaps
(compress/mode=2, mipmaps/generate=true), the way the warp ship's textures are imported.

Run after `tools/godot.sh --headless --path game --import` has created the .png.import files:
    python3 tools/blender/vram_textures.py game/assets/models/ship/lander_*.png game/assets/models/market/*_*.png
then import again so Godot rebuilds them. Idempotent; prints the files it changed.
"""
import pathlib
import re
import sys


def fix(png):
    imp = pathlib.Path(str(png) + ".import")
    if not imp.exists():
        return False
    txt = imp.read_text()
    new = re.sub(r"^compress/mode=\d+$", "compress/mode=2", txt, flags=re.M)
    new = re.sub(r"^mipmaps/generate=\w+$", "mipmaps/generate=true", new, flags=re.M)
    if new != txt:
        imp.write_text(new)
        return True
    return False


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        p = pathlib.Path(arg)
        if p.suffix == ".png" and fix(p):
            print("vram:", p)
