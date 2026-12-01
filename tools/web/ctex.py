"""Godot 4 compressed texture files (.ctex, .ctexarray): read the size and drop the top mip level.

Layout (scene/resources/compressed_texture.cpp):
  2D       "GST2", u32 version, u32 width, u32 height, u32 flags, i32 mipmap limit, 3 x u32 reserved
  layered  "GSTL", u32 version, u32 layers, u32 type, u32 flags, i32 mipmap limit, 3 x u32 reserved
  then one image (2D) or one per layer:
           u32 data format, u16 width, u16 height, u32 mipmaps, u32 Image::Format, then
           DATA_IMAGE: the raw mip chain;  DATA_PNG / DATA_WEBP: per level u32 size + file.

Dropping the top level of a mipmapped texture gives exactly the texture the importer would have made
at half the size (its own level 1 and below), so nothing is re-encoded.
"""
from __future__ import annotations

import struct
from typing import NamedTuple

DATA_IMAGE, DATA_PNG, DATA_WEBP, DATA_BASIS = 0, 1, 2, 3
HEADER = 36
IMAGE_HEADER = 16

# Image::Format -> (pixel size, right shift, block size), from core/io/image.cpp
_FORMATS = {
    0: (1, 0, 1), 1: (2, 0, 1), 2: (1, 0, 1), 3: (2, 0, 1), 4: (3, 0, 1), 5: (4, 0, 1), 6: (2, 0, 1), 7: (2, 0, 1),
    8: (4, 0, 1), 9: (8, 0, 1), 10: (12, 0, 1), 11: (16, 0, 1), 12: (2, 0, 1), 13: (4, 0, 1), 14: (6, 0, 1), 15: (8, 0, 1),
    16: (4, 0, 1),
    17: (1, 1, 4), 18: (1, 0, 4), 19: (1, 0, 4), 20: (1, 1, 4), 21: (1, 0, 4),            # DXT1 DXT3 DXT5 RGTC
    22: (1, 0, 4), 23: (1, 0, 4), 24: (1, 0, 4),                                          # BPTC
    25: (1, 1, 4), 26: (1, 1, 4), 27: (1, 1, 4), 28: (1, 0, 4), 29: (1, 0, 4),            # ETC ETC2 R11 RG11
    30: (1, 1, 4), 31: (1, 0, 4), 32: (1, 1, 4), 33: (1, 0, 4), 34: (1, 0, 4),            # ETC2 RGB8 RGBA8 A1, RA_AS_RG
    35: (1, 0, 4), 36: (1, 0, 4), 37: (1, 2, 8), 38: (1, 2, 8),                           # ASTC 4x4, 8x8
    39: (2, 0, 1), 40: (4, 0, 1), 41: (6, 0, 1), 42: (8, 0, 1), 43: (2, 0, 1), 44: (4, 0, 1), 45: (6, 0, 1), 46: (8, 0, 1),
}


class Info(NamedTuple):
    kind: str          # "2d" or "layered"
    width: int
    height: int
    mipmaps: int       # levels below the top one
    format: int        # Image::Format
    data_format: int
    layers: int


def level_size(w: int, h: int, fmt: int) -> int:
    pix, shift, block = _FORMATS[fmt]
    bw = -(-w // block) * block
    bh = -(-h // block) * block
    return (bw * bh * pix) >> shift


def chain_size(w: int, h: int, fmt: int, mipmaps: bool) -> int:
    size = 0
    while True:
        size += level_size(w, h, fmt)
        if not mipmaps or (w == 1 and h == 1):
            return size
        w, h = max(1, w >> 1), max(1, h >> 1)


def info(data: bytes) -> Info:
    magic = data[:4]
    if magic == b"GST2":
        layers = 1
    elif magic == b"GSTL":
        layers = struct.unpack_from("<I", data, 8)[0]
    else:
        raise ValueError("not a Godot compressed texture")
    df, w, h, mips, fmt = struct.unpack_from("<IHHII", data, HEADER)
    return Info("2d" if magic == b"GST2" else "layered", w, h, mips, fmt, df, layers)


def _drop_in_image(data: bytes, pos: int):
    """Returns (new image block, position after the old block) or None if it cannot be reduced."""
    df, w, h, mips, fmt = struct.unpack_from("<IHHII", data, pos)
    body = pos + IMAGE_HEADER
    if mips == 0 or (w == 1 and h == 1):
        return None
    nw, nh = max(1, w >> 1), max(1, h >> 1)
    if df == DATA_IMAGE:
        if fmt not in _FORMATS:
            return None
        total = chain_size(w, h, fmt, True)
        if len(data) - body < total:
            return None
        top = level_size(w, h, fmt)
        if chain_size(nw, nh, fmt, True) != total - top:
            return None
        rest = data[body + top:body + total]
        end = body + total
    elif df in (DATA_PNG, DATA_WEBP):
        p = body
        blobs = []
        for _ in range(mips + 1):
            if p + 4 > len(data):
                return None
            n = struct.unpack_from("<I", data, p)[0]
            if p + 4 + n > len(data):
                return None
            blobs.append(data[p:p + 4 + n])
            p += 4 + n
        rest = b"".join(blobs[1:])
        end = p
    else:
        return None
    return struct.pack("<IHHII", df, nw, nh, mips - 1, fmt) + rest, end


def drop_top_mip(data: bytes) -> bytes | None:
    """The texture one mip level smaller, or None when it has no mip levels (UI images, panoramas,
    data maps) or its layout is not one this tool knows exactly."""
    try:
        meta = info(data)
    except (ValueError, struct.error):
        return None
    head = bytearray(data[:HEADER])
    pos = HEADER
    out = []
    for _ in range(meta.layers):
        r = _drop_in_image(data, pos)
        if r is None:
            return None
        block, pos = r
        out.append(block)
    if pos != len(data):
        return None
    if meta.kind == "2d":
        w, h = struct.unpack_from("<II", head, 8)
        struct.pack_into("<II", head, 8, max(1, w >> 1), max(1, h >> 1))
    return bytes(head) + b"".join(out)
