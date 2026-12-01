"""python3 -m pytest tools/web/test_pck.py"""
import hashlib
import pathlib
import struct
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import pck  # noqa: E402

FIXTURE = pathlib.Path(__file__).parent / "fixtures" / "godot_packer.pck"   # written by Godot's PCKPacker


def test_reads_a_pack_written_by_godot():
    p = pck.read_pack(FIXTURE)
    assert p.version == 4 and p.godot[:2] == (4, 7)
    files = {e.path: p.read(e) for e in p.entries}
    assert files == {
        "a.txt": b"hello pack\n",
        "dir/b.bin": b"0123456789abcdef0123456789abcdef!",
        ".godot/imported/c.etc2.ctex": b"not a real texture",
    }
    for e in p.entries:
        assert e.md5 == hashlib.md5(files[e.path]).digest()


def test_rewrite_replaces_files_and_keeps_the_rest(tmp_path):
    src = pck.read_pack(FIXTURE)
    out = tmp_path / "out.pck"
    pck.write_pack(src, out, {"dir/b.bin": b"shorter"})
    p = pck.read_pack(out)
    assert [e.path for e in p.entries] == [e.path for e in src.entries]   # same directory order
    files = {e.path: p.read(e) for e in p.entries}
    assert files["dir/b.bin"] == b"shorter"
    assert files["a.txt"] == b"hello pack\n"
    assert files[".godot/imported/c.etc2.ctex"] == b"not a real texture"
    for e in p.entries:
        assert e.md5 == hashlib.md5(files[e.path]).digest()
        assert e.offset % pck.PAD == 0                         # Godot pads every file to 16 bytes
    raw = out.read_bytes()
    magic, version, major, minor, patch, flags, base, diro = struct.unpack_from("<4sIIIIIQQ", raw, 0)
    assert (magic, version, major, minor, flags) == (b"GDPC", 4, 4, 7, pck.FLAG_REL_FILEBASE)
    assert diro % pck.PAD == 0 and p.dir_offset == diro


def test_rewrite_without_changes_round_trips(tmp_path):
    src = pck.read_pack(FIXTURE)
    out = tmp_path / "same.pck"
    pck.write_pack(src, out, {})
    p = pck.read_pack(out)
    assert {e.path: p.read(e) for e in p.entries} == {e.path: src.read(e) for e in src.entries}


def test_create_pack_writes_what_the_reader_and_godot_layout_expect(tmp_path):
    files = [("project.binary", b"cfg"), (".godot/imported/t.etc2.ctex", b"x" * 37), ("assets/t.png.import", b"[remap]\n")]
    out = tmp_path / "new.pck"
    p = pck.create_pack(out, files, godot=(4, 7, 2))
    assert (p.version, p.godot, p.flags) == (4, (4, 7, 2), pck.FLAG_REL_FILEBASE)
    assert [(e.path, p.read(e)) for e in p.entries] == files
    assert p.file_base % pck.PAD == 0


def test_refuses_unknown_paths_and_encrypted_packs(tmp_path):
    src = pck.read_pack(FIXTURE)
    try:
        pck.write_pack(src, tmp_path / "x.pck", {"missing.txt": b""})
    except KeyError:
        pass
    else:
        raise AssertionError("an unknown path must not be silently ignored")
    raw = bytearray(FIXTURE.read_bytes())
    struct.pack_into("<I", raw, 20, pck.FLAG_REL_FILEBASE | pck.FLAG_DIR_ENCRYPTED)
    enc = tmp_path / "enc.pck"
    enc.write_bytes(bytes(raw))
    try:
        pck.read_pack(enc)
    except ValueError:
        pass
    else:
        raise AssertionError("encrypted directories are not supported and must be refused")
