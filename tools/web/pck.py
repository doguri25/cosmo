"""Read and rewrite Godot 4 PCK files (unencrypted; format v2 to v4 read, v3/v4 written).

Layout (core/io/file_access_pack.cpp, editor_export_platform.cpp save_pack):
  header  "GDPC", u32 format, u32 major, minor, patch, u32 flags, u64 file base,
          [v3/v4] u64 directory offset, 16 reserved u32, padding to 16
  files   each padded to 16 bytes
  dir     u32 count, then per file: u32 path length (padded to 4), path (utf-8, no "res://"),
          u64 offset (from the file base), u64 size, 16 byte md5, u32 flags
"""
from __future__ import annotations

import dataclasses
import hashlib
import os
import pathlib
import struct

MAGIC = b"GDPC"
PAD = 16
FLAG_DIR_ENCRYPTED = 1 << 0
FLAG_REL_FILEBASE = 1 << 1
FLAG_SPARSE_BUNDLE = 1 << 2
FILE_ENCRYPTED = 1 << 0
FILE_REMOVAL = 1 << 1
FILE_DELTA = 1 << 2
_CHUNK = 1 << 20


@dataclasses.dataclass
class Entry:
    path: str          # as stored, e.g. ".godot/imported/x.png-<hash>.etc2.ctex"
    offset: int        # absolute position in the pack file
    size: int
    md5: bytes
    flags: int


@dataclasses.dataclass
class Pack:
    path: pathlib.Path
    version: int
    godot: tuple
    flags: int
    file_base: int     # absolute
    dir_offset: int    # absolute (v3/v4), or the end of the header (v2)
    entries: list

    def get(self, path: str) -> Entry | None:
        for e in self.entries:
            if e.path == path:
                return e
        return None

    def read(self, entry: Entry) -> bytes:
        with open(self.path, "rb") as f:
            f.seek(entry.offset)
            return f.read(entry.size)

    @property
    def total_size(self) -> int:
        return os.path.getsize(self.path)


def read_pack(path) -> Pack:
    path = pathlib.Path(path)
    with open(path, "rb") as f:
        head = f.read(40)
        if head[:4] != MAGIC:
            raise ValueError(f"{path}: not a Godot pack")
        version, major, minor, patch, flags = struct.unpack_from("<IIIII", head, 4)
        if version not in (2, 3, 4):
            raise ValueError(f"{path}: pack format {version} is not supported")
        if flags & (FLAG_DIR_ENCRYPTED | FLAG_SPARSE_BUNDLE):
            raise ValueError(f"{path}: encrypted or sparse packs are not supported")
        file_base = struct.unpack_from("<Q", head, 24)[0]
        if version >= 3:
            dir_offset = struct.unpack_from("<Q", head, 32)[0]
        else:
            dir_offset = 32 + 16 * 4
        f.seek(dir_offset)
        count = struct.unpack("<I", f.read(4))[0]
        entries = []
        for _ in range(count):
            n = struct.unpack("<I", f.read(4))[0]
            name = f.read(n).split(b"\0", 1)[0].decode("utf-8")
            ofs, size = struct.unpack("<QQ", f.read(16))
            md5 = f.read(16)
            fflags = struct.unpack("<I", f.read(4))[0]
            if fflags & (FILE_ENCRYPTED | FILE_DELTA):
                raise ValueError(f"{path}: {name} is encrypted or a delta patch")
            entries.append(Entry(name, file_base + ofs, size, md5, fflags))
    return Pack(path, version, (major, minor, patch), flags, file_base, dir_offset, entries)


def _pad(f, align: int = PAD) -> None:
    gap = (-f.tell()) % align
    if gap:
        f.write(b"\0" * gap)


def write_pack(src: Pack, out_path, replace: dict, add: list | None = None, keep: list | None = None) -> Pack:
    """Writes a copy of `src` to `out_path` where the files named in `replace` get new contents and
    the (path, bytes) pairs in `add` are appended. Header fields and the order of the existing
    files stay as in `src`. With `keep`, only those files are copied, in that order."""
    if src.version < 3:
        raise ValueError("writing format v2 packs is not supported")
    names = {e.path for e in src.entries}
    unknown = set(replace) - names
    if unknown:
        raise KeyError(f"not in the pack: {sorted(unknown)}")
    add = list(add or [])
    if names & {p for p, _ in add}:
        raise KeyError("added files must be new")
    entries = src.entries
    order = sorted(entries, key=lambda e: e.offset)
    if keep is not None:
        by_path = {e.path: e for e in entries}
        entries = order = [by_path[p] for p in keep]
    out_path = pathlib.Path(out_path)
    rows = {}
    with open(src.path, "rb") as fin, open(out_path, "wb") as fout:
        fout.write(fin.read(src.file_base))           # header + padding, offsets patched below
        for e in order:
            start = fout.tell()
            if e.path in replace:
                data = replace[e.path]
                fout.write(data)
                rows[e.path] = (start - src.file_base, len(data), hashlib.md5(data).digest())
            else:
                fin.seek(e.offset)
                left = e.size
                while left:
                    chunk = fin.read(min(_CHUNK, left))
                    if not chunk:
                        raise ValueError(f"{src.path}: {e.path} is truncated")
                    fout.write(chunk)
                    left -= len(chunk)
                rows[e.path] = (start - src.file_base, e.size, e.md5)
            _pad(fout)
        for path, data in add:
            rows[path] = (fout.tell() - src.file_base, len(data), hashlib.md5(data).digest())
            fout.write(data)
            _pad(fout)
        dir_offset = fout.tell()
        fout.write(struct.pack("<I", len(entries) + len(add)))
        for path, flags in [(e.path, e.flags) for e in entries] + [(p, 0) for p, _ in add]:
            name = path.encode("utf-8")
            name += b"\0" * ((-len(name)) % 4)
            ofs, size, md5 = rows[path]
            fout.write(struct.pack("<I", len(name)) + name + struct.pack("<QQ", ofs, size) + md5 + struct.pack("<I", flags))
        fout.seek(32)
        fout.write(struct.pack("<Q", dir_offset))
    return read_pack(out_path)


def create_pack(out_path, files: list, godot: tuple = (4, 7, 2)) -> Pack:
    """A new format v4 pack holding the (path, bytes) pairs in `files`, laid out like Godot's export."""
    out_path = pathlib.Path(out_path)
    with open(out_path, "wb") as f:
        f.write(MAGIC + struct.pack("<IIIII", 4, *godot, FLAG_REL_FILEBASE) + struct.pack("<QQ", 0, 0) + b"\0" * 64)
        _pad(f)
        base = f.tell()
        f.seek(24)
        f.write(struct.pack("<QQ", base, base))
        f.seek(base)
        f.write(struct.pack("<I", 0))      # an empty directory, replaced by write_pack below
    empty = read_pack(out_path)
    empty.entries = []
    tmp = out_path.with_name(out_path.name + ".tmp")
    write_pack(empty, tmp, {}, add=files)
    os.replace(tmp, out_path)
    return read_pack(out_path)
