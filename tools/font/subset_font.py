"""Subset Pretendard (OFL) to the glyphs the game needs.

Keeps: ASCII, KS X 1001 Hangul (2,350 common syllables), Hangul jamo used in
UI, a symbol set, plus every character that appears in game text files.
Usage: python tools/font/subset_font.py <pretendard_static_dir> <out_dir>
"""
import pathlib
import sys

from fontTools import subset

ROOT = pathlib.Path(__file__).resolve().parents[2]
SYMBOLS = "·→←↑↓★☆●○■□▲△▼▽◆◇%°μ₂₃₄₀₁₅₆₇₈₉²³±×÷…“”‘’「」『』《》〈〉—–·※♪✓✕"


def ksx1001_hangul() -> str:
    out = []
    for hi in range(0xB0, 0xC9):
        for lo in range(0xA1, 0xFF):
            try:
                out.append(bytes([hi, lo]).decode("euc-kr"))
            except UnicodeDecodeError:
                pass
    return "".join(out)


def game_text_chars() -> str:
    chars = set()
    for pattern in ("**/*.gd", "**/*.json", "**/*.tscn", "**/*.tres"):
        for p in (ROOT / "game").glob(pattern):
            if ".godot" in p.parts:
                continue
            chars.update(p.read_text(encoding="utf-8", errors="ignore"))
    return "".join(sorted(chars))


def main() -> None:
    src = pathlib.Path(sys.argv[1])
    out = pathlib.Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    text = "".join(chr(c) for c in range(0x20, 0x7F)) + ksx1001_hangul() + SYMBOLS + game_text_chars()
    unicodes = sorted({ord(c) for c in text if ord(c) >= 0x20})
    for weight in ("SemiBold", "Black"):
        opts = subset.Options()
        opts.layout_features = ["*"]
        opts.name_IDs = ["*"]
        opts.notdef_outline = True
        font = subset.load_font(str(src / f"Pretendard-{weight}.otf"), opts)
        sub = subset.Subsetter(opts)
        sub.populate(unicodes=unicodes)
        sub.subset(font)
        dst = out / f"Pretendard-{weight}.otf"
        subset.save_font(font, str(dst), opts)
        print(dst, dst.stat().st_size, "bytes", len(unicodes), "codepoints")


if __name__ == "__main__":
    main()
