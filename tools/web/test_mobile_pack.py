"""python3 -m pytest tools/web/test_mobile_pack.py"""
import pathlib
import struct
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import ctex  # noqa: E402
import mobile_pack  # noqa: E402
import pck  # noqa: E402

ETC2_RGB8, RGBA8 = 30, 5


def vram(w, h, mipmapped=True, fmt=ETC2_RGB8):
    mips = 0
    if mipmapped:
        a, b = w, h
        while a > 1 or b > 1:
            a, b = max(1, a >> 1), max(1, b >> 1)
            mips += 1
    head = b"GST2" + struct.pack("<IIIIiIII", 1, w, h, 0, -1, 0, 0, 0)
    body = struct.pack("<IHHII", ctex.DATA_IMAGE, w, h, mips, fmt) + b"\x07" * ctex.chain_size(w, h, fmt, mipmapped)
    return head + body


def webp_array(w, layers=2):
    head = b"GSTL" + struct.pack("<IIIIiIII", 1, layers, 0, 0, 0, 0, 0, 0)
    out = head
    for _ in range(layers):
        sizes, a = [], w
        while True:
            sizes.append(a)
            if a == 1:
                break
            a >>= 1
        blobs = b"".join(struct.pack("<I", s) + b"w" * s for s in sizes)
        out += struct.pack("<IHHII", ctex.DATA_WEBP, w, w, len(sizes) - 1, RGBA8) + blobs
    return out


def make(tmp_path, min_side=64):
    files = [
        ("project.binary", b"settings"),
        ("assets/huge.png.import", b"[remap]\npath.etc2=\"res://.godot/imported/huge.png-1.etc2.ctex\"\n"),
        (".godot/imported/huge.png-1.etc2.ctex", vram(256, 256)),       # 4 x min_side: one step only
        (".godot/imported/big.png-2.etc2.ctex", vram(64, 32)),          # larger side == min_side
        (".godot/imported/small.png-3.etc2.ctex", vram(32, 32)),        # below the limit
        (".godot/imported/ui.png-4.ctex", vram(128, 64, mipmapped=False, fmt=RGBA8)),   # UI: no mipmaps
        (".godot/imported/ground.png-5.ctexarray", webp_array(64)),
        ("scripts/a.gdc", b"code"),
    ]
    src = pck.create_pack(tmp_path / "in.pck", files)
    out = tmp_path / "out.pck"
    report = mobile_pack.shrink(src.path, out, min_side=min_side)
    return files, pck.read_pack(out), report


def test_mipmapped_textures_at_or_over_the_limit_lose_one_level(tmp_path):
    files, out, report = make(tmp_path)
    got = {e.path: out.read(e) for e in out.entries}
    size = {p: ctex.info(got[p])[1:3] for p in got if p.endswith((".ctex", ".ctexarray"))}
    assert size == {
        ".godot/imported/huge.png-1.etc2.ctex": (128, 128),
        ".godot/imported/big.png-2.etc2.ctex": (32, 16),
        ".godot/imported/small.png-3.etc2.ctex": (32, 32),
        ".godot/imported/ui.png-4.ctex": (128, 64),
        ".godot/imported/ground.png-5.ctexarray": (32, 32),
    }
    assert sorted(r["path"] for r in report) == [
        ".godot/imported/big.png-2.etc2.ctex", ".godot/imported/ground.png-5.ctexarray", ".godot/imported/huge.png-1.etc2.ctex"]
    for path, data in files:
        if not path.startswith(".godot/imported/") or path.startswith((".godot/imported/small", ".godot/imported/ui")):
            assert got[path] == data           # everything else is byte for byte the same
    assert set(got) == {p for p, _ in files} | {mobile_pack.MARKER}
    assert out.total_size < (tmp_path / "in.pck").stat().st_size


def test_default_limit_is_1024(tmp_path):
    assert mobile_pack.MIN_SIDE == 1024
    src = pck.create_pack(tmp_path / "in.pck", [(".godot/imported/a.png-1.etc2.ctex", vram(1024, 512)),
                                                 (".godot/imported/b.png-2.etc2.ctex", vram(512, 512))])
    mobile_pack.shrink(src.path, tmp_path / "out.pck")
    out = pck.read_pack(tmp_path / "out.pck")
    assert [ctex.info(out.read(e))[1:3] for e in out.entries if e.path.endswith(".ctex")] == [(512, 256), (512, 512)]


def test_shrinking_twice_is_refused(tmp_path):
    files, out, report = make(tmp_path)
    try:
        mobile_pack.shrink(out.path, tmp_path / "again.pck", min_side=64)
    except ValueError:
        pass
    else:
        raise AssertionError("a pack that was already reduced must not lose another level")
