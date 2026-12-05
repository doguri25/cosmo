"""The small copies of the v4.5 science illustrations (final review #2).

Banners and the terminal's gallery show a picture at 256 x 160. Making that copy in the game meant
loading the whole 1024 x 640 picture and reading it back from the GPU, which stalls a frame on the web
build (no threads there). So the small copies ship as their own files:
game/assets/illustrations/thumbs/<id>.jpg, made from game/assets/illustrations/<id>.jpg.

Run after gen_v45_illustrations.py:  python3 tools/blender/make_illustration_thumbs.py [id ...]
"""
import pathlib
import sys

from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "game" / "assets" / "illustrations"
OUT = SRC / "thumbs"
SIZE = (256, 160)


def make(ids=None):
    OUT.mkdir(exist_ok=True)
    pics = sorted(SRC.glob("*.jpg"))
    if ids:
        pics = [p for p in pics if p.stem in ids]
    for p in pics:
        with Image.open(p) as im:
            im.convert("RGB").resize(SIZE, Image.LANCZOS).save(OUT / p.name, quality=88, optimize=True)
    print(f"{len(pics)} thumbnails in {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    make(sys.argv[1:])
