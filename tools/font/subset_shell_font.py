"""Subset Pretendard (OFL) to the Hangul the web loading shell shows.

Reads web/index.html and web/src/*.ts, keeps ASCII plus every character found there,
writes web/src/fonts/PretendardShell-{SemiBold,Black}.woff2.
Usage: python tools/font/subset_shell_font.py <pretendard_static_dir>
"""
import pathlib
import sys

from fontTools import subset

ROOT = pathlib.Path(__file__).resolve().parents[2]


def main() -> None:
    src = pathlib.Path(sys.argv[1])
    text = "".join(chr(c) for c in range(0x20, 0x7F)) + "…·—%"
    for p in [ROOT / "web/index.html", *sorted((ROOT / "web/src").glob("*.ts"))]:
        text += p.read_text(encoding="utf-8")
    unicodes = sorted({ord(c) for c in text if ord(c) >= 0x20})
    out = ROOT / "web/src/fonts"
    out.mkdir(parents=True, exist_ok=True)
    for weight in ("SemiBold", "Black"):
        opts = subset.Options()
        opts.flavor = "woff2"
        opts.layout_features = ["*"]
        font = subset.load_font(str(src / f"Pretendard-{weight}.otf"), opts)
        sub = subset.Subsetter(opts)
        sub.populate(unicodes=unicodes)
        sub.subset(font)
        dst = out / f"PretendardShell-{weight}.woff2"
        subset.save_font(font, str(dst), opts)
        print(dst.relative_to(ROOT), dst.stat().st_size, "bytes", len(unicodes), "codepoints")


if __name__ == "__main__":
    main()
