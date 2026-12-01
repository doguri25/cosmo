"""python3 -m pytest tools/web/test_ctex.py"""
import pathlib
import struct
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import ctex  # noqa: E402

ETC2_RGB8, ETC2_RGBA8, ASTC_8X8, RGBA8 = 30, 31, 37, 5


def header2d(w, h, flags=0x0D800000, mip_limit=-1):
    return b"GST2" + struct.pack("<IIIIiIII", 1, w, h, flags, mip_limit, 0, 0, 0)


def image(data_format, w, h, mipmaps, fmt, payload):
    return struct.pack("<IHHII", data_format, w, h, mipmaps, fmt) + payload


def chain(w, h, fmt):
    """Raw mip chain with every level filled with its own index (so a test can see which survived)."""
    levels = []
    while True:
        levels.append(bytes([len(levels)]) * ctex.level_size(w, h, fmt))
        if w == 1 and h == 1:
            break
        w, h = max(1, w >> 1), max(1, h >> 1)
    return levels


def test_level_sizes_follow_godot_block_rules():
    assert ctex.level_size(64, 32, ETC2_RGB8) == 64 * 32 // 2      # 8 bytes per 4x4 block
    assert ctex.level_size(64, 32, ETC2_RGBA8) == 64 * 32          # 16 bytes per 4x4 block
    assert ctex.level_size(2, 1, ETC2_RGB8) == 8                   # padded to one block
    assert ctex.level_size(16, 16, ASTC_8X8) == 4 * 16             # 16 bytes per 8x8 block
    assert ctex.level_size(3, 3, RGBA8) == 36


def test_drops_the_top_level_of_a_vram_texture():
    levels = chain(64, 32, ETC2_RGB8)
    raw = header2d(64, 32) + image(ctex.DATA_IMAGE, 64, 32, len(levels) - 1, ETC2_RGB8, b"".join(levels))
    assert ctex.info(raw) == ctex.Info("2d", 64, 32, len(levels) - 1, ETC2_RGB8, ctex.DATA_IMAGE, 1)
    out = ctex.drop_top_mip(raw)
    assert ctex.info(out) == ctex.Info("2d", 32, 16, len(levels) - 2, ETC2_RGB8, ctex.DATA_IMAGE, 1)
    assert out[:4] == b"GST2" and out[16:20] == raw[16:20]         # flags kept
    assert out[52:] == b"".join(levels[1:])


def test_non_power_of_two_atlas():
    levels = chain(1920, 768, ETC2_RGBA8)
    raw = header2d(1920, 768) + image(ctex.DATA_IMAGE, 1920, 768, len(levels) - 1, ETC2_RGBA8, b"".join(levels))
    out = ctex.drop_top_mip(raw)
    assert ctex.info(out)[1:4] == (960, 384, len(levels) - 2)
    assert out[52:] == b"".join(levels[1:])


def test_leaves_textures_without_mipmaps_or_with_odd_sizes_alone():
    flat = header2d(2048, 1024) + image(ctex.DATA_IMAGE, 2048, 1024, 0, ETC2_RGB8, b"\0" * ctex.level_size(2048, 1024, ETC2_RGB8))
    assert ctex.drop_top_mip(flat) is None
    levels = chain(64, 64, ETC2_RGB8)
    broken = header2d(64, 64) + image(ctex.DATA_IMAGE, 64, 64, len(levels) - 1, ETC2_RGB8, b"".join(levels)[:-3])
    assert ctex.drop_top_mip(broken) is None                        # sizes do not add up: do not guess


def test_lossless_levels_drop_their_first_blob():
    blobs = [b"RIFF-level0-xxxxxxxx", b"RIFF-level1", b"RIFF-2"]
    payload = b"".join(struct.pack("<I", len(b)) + b for b in blobs)
    raw = header2d(4, 4) + image(ctex.DATA_WEBP, 4, 4, 2, RGBA8, payload)
    out = ctex.drop_top_mip(raw)
    assert ctex.info(out) == ctex.Info("2d", 2, 2, 1, RGBA8, ctex.DATA_WEBP, 1)
    assert out[52:] == b"".join(struct.pack("<I", len(b)) + b for b in blobs[1:])


def test_texture_arrays_drop_the_top_level_of_every_layer():
    def layer(tag):
        blobs = [tag * 9, tag * 4, tag]
        return image(ctex.DATA_WEBP, 4, 4, 2, RGBA8, b"".join(struct.pack("<I", len(b)) + b for b in blobs))
    head = b"GSTL" + struct.pack("<IIIIiIII", 1, 2, 0, 0, 0, 0, 0, 0)
    raw = head + layer(b"a") + layer(b"b")
    assert ctex.info(raw) == ctex.Info("layered", 4, 4, 2, RGBA8, ctex.DATA_WEBP, 2)
    out = ctex.drop_top_mip(raw)
    assert ctex.info(out) == ctex.Info("layered", 2, 2, 1, RGBA8, ctex.DATA_WEBP, 2)
    assert out[:36] == head
    rest = out[36:]
    for tag in (b"a", b"b"):
        assert struct.unpack_from("<IHHII", rest, 0) == (ctex.DATA_WEBP, 2, 2, 1, RGBA8)
        assert rest[16:16 + 4 + 4 + 4 + 1] == struct.pack("<I", 4) + tag * 4 + struct.pack("<I", 1) + tag
        rest = rest[16 + 4 + 4 + 4 + 1:]
    assert rest == b""
