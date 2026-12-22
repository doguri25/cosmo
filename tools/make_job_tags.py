#!/usr/bin/env python3
"""Draw the jobs of Nova Terra's people into one picture (v4.8 M2).

game/scripts/world/crowd_jobs.gd holds the list (ALL), the tile size and the size of the words; the
picture is white words on black, a tile per job in the list's order. Run it after a change of the list:
    python3 tools/make_job_tags.py
"""
import re
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

GAME = Path(__file__).resolve().parent.parent / "game"
SOURCE = GAME / "scripts/world/crowd_jobs.gd"
FONT = GAME / "assets/fonts/Pretendard-SemiBold.otf"
PICTURE = GAME / "assets/textures/city/jobs.png"


def main() -> None:
    code = SOURCE.read_text(encoding="utf-8")
    jobs = re.findall(r'"([^"]+)"', re.search(r"const ALL: Array\[String\] = \[(.*?)\n\]", code, re.S)[1])
    cols = int(re.search(r"const COLS := (\d+)", code)[1])
    w, h = map(int, re.search(r"const TILE := Vector2i\((\d+), (\d+)\)", code).groups())
    font = ImageFont.truetype(str(FONT), int(re.search(r"const FONT_PX := (\d+)", code)[1]))
    rows = -(-len(jobs) // cols)
    img = Image.new("L", (cols * w, rows * h), 0)
    draw = ImageDraw.Draw(img)
    # every word on one line, whatever its letters: the middle of the box of them all
    top, bottom = (f(font.getbbox(j)[k] for j in jobs) for f, k in ((min, 1), (max, 3)))
    for i, job in enumerate(jobs):
        x0, _, x1, _ = font.getbbox(job)
        assert x1 - x0 < w - 16, job
        x, y = i % cols * w, i // cols * h
        draw.text((x + (w - x0 - x1) / 2, y + (h - top - bottom) / 2), job, fill=255, font=font)
    img.save(PICTURE, optimize=True)
    print(f"{PICTURE.relative_to(GAME.parent)}: {len(jobs)} jobs, {img.width}x{img.height}, {PICTURE.stat().st_size} bytes")


if __name__ == "__main__":
    main()
