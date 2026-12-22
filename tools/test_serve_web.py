"""python3 -m pytest tools/test_serve_web.py"""
import http.server
import importlib.util
import pathlib
import threading
import urllib.request

spec = importlib.util.spec_from_file_location("serve_web", pathlib.Path(__file__).with_name("serve_web.py"))
serve_web = importlib.util.module_from_spec(spec)
spec.loader.exec_module(serve_web)


def test_handler_serves_wasm_mime(tmp_path):
    handler = serve_web.make_handler(tmp_path)
    assert handler.extensions_map[".wasm"] == "application/wasm"
    assert handler.extensions_map[".webmanifest"] == "application/manifest+json"
    assert handler.extensions_map[".pck"] == "application/octet-stream"


def serve(handler):
    httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, f"http://127.0.0.1:{httpd.server_address[1]}"


def test_overlay_files_win_and_pages_style_cache_header(tmp_path):
    root, overlay = tmp_path / "root", tmp_path / "overlay"
    root.mkdir()
    overlay.mkdir()
    (root / "index.html").write_text("old")
    (root / "index.js").write_text("engine")
    httpd, base = serve(serve_web.make_handler(root, overlay=overlay, max_age=600))
    try:
        r = urllib.request.urlopen(base + "/index.html")
        assert r.read() == b"old" and r.headers["Cache-Control"] == "max-age=600"
        (overlay / "index.html").write_text("new")          # a later release, written while serving
        assert urllib.request.urlopen(base + "/index.html").read() == b"new"
        assert urllib.request.urlopen(base + "/index.js").read() == b"engine"
    finally:
        httpd.shutdown()


def test_stall_marker_sends_the_headers_then_holds_the_body(tmp_path):
    # <file>.stall in the overlay (seconds): a flaky network that answers but stops mid-body
    import time
    root, overlay = tmp_path / "root", tmp_path / "overlay"
    root.mkdir()
    overlay.mkdir()
    (root / "index.html").write_text("x" * 5000)
    (overlay / "index.html.stall").write_text("0.6")
    httpd, base = serve(serve_web.make_handler(root, overlay=overlay))
    try:
        t0 = time.monotonic()
        r = urllib.request.urlopen(base + "/index.html")
        headers_after = time.monotonic() - t0
        body = r.read()
        assert headers_after < 0.4 and time.monotonic() - t0 >= 0.6
        assert body == b"x" * 5000
        # a revalidating client (If-Modified-Since) still gets the full, stalled answer
        req = urllib.request.Request(base + "/index.html", headers={"If-Modified-Since": "Wed, 01 Jan 2031 00:00:00 GMT"})
        t0 = time.monotonic()
        r = urllib.request.urlopen(req)
        assert r.status == 200 and r.read() == b"x" * 5000 and time.monotonic() - t0 >= 0.6
    finally:
        httpd.shutdown()


def test_gz_files_go_out_as_files_or_decoded_by_the_browser(tmp_path):
    # GitHub Pages sends a .gz file as it is; some hosts name the encoding and the browser decodes it
    import gzip
    import urllib.error
    data = gzip.compress(b"pack")
    (tmp_path / "a.pck.gz").write_bytes(data)
    (tmp_path / "index.html").write_text("page")
    for flag, encoding in ((False, None), (True, "gzip")):
        httpd, base = serve(serve_web.make_handler(tmp_path, gz_encoding=flag))
        try:
            r = urllib.request.urlopen(base + "/a.pck.gz")
            assert r.read() == data and r.headers["Content-Encoding"] == encoding
            assert urllib.request.urlopen(base + "/index.html").headers["Content-Encoding"] is None
            try:
                urllib.request.urlopen(base + "/gone.pck.gz")
                raise AssertionError("served a missing file")
            except urllib.error.HTTPError as e:
                assert e.code == 404 and e.headers["Content-Encoding"] is None
        finally:
            httpd.shutdown()


def ask(url, **headers):
    """(status, body, headers) of a GET; keyword Range="bytes=5-", If_Range=..."""
    import urllib.error
    req = urllib.request.Request(url, headers={k.replace("_", "-"): v for k, v in headers.items()})
    try:
        r = urllib.request.urlopen(req)
        return r.status, r.read(), r.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read(), e.headers


def test_range_requests_as_github_pages_answers_them(tmp_path):
    data = bytes(range(256)) * 40
    (tmp_path / "a.pck.gz").write_bytes(data)
    httpd, base = serve(serve_web.make_handler(tmp_path, max_age=600))
    url = base + "/a.pck.gz"
    n = len(data)
    try:
        status, body, h = ask(url)
        assert (status, body, h["Accept-Ranges"]) == (200, data, "bytes")
        for want, first, last in (("bytes=4000-", 4000, n - 1), ("bytes=0-", 0, n - 1), ("bytes=5-9", 5, 9), ("bytes=9000-999999", 9000, n - 1), ("bytes=-100", n - 100, n - 1)):
            status, body, h = ask(url, Range=want)
            assert status == 206 and body == data[first:last + 1], want
            assert h["Content-Range"] == f"bytes {first}-{last}/{n}" and int(h["Content-Length"]) == len(body)
            assert h["Cache-Control"] == "max-age=600"
        status, body, h = ask(url, Range=f"bytes={n}-")
        assert status == 416 and h["Content-Range"] == f"bytes */{n}"
        # several ranges, or something that is no range: the whole file (RFC 9110 lets a server do that)
        for want in ("bytes=0-1,5-9", "bytes=9-5", "lines=1-2", "bytes=-"):
            assert ask(url, Range=want)[:2] == (200, data), want
        # a piece of another version is no piece of this one
        modified = ask(url)[2]["Last-Modified"]
        assert ask(url, Range="bytes=5-", If_Range=modified)[0] == 206
        assert ask(url, Range="bytes=5-", If_Range="Wed, 01 Jan 2020 00:00:00 GMT")[:2] == (200, data)
        assert ask(base + "/gone.pck.gz", Range="bytes=5-")[0] == 404
        assert b"a.pck.gz" in ask(base + "/", Range="bytes=5-")[1]   # a folder without a page: its listing
    finally:
        httpd.shutdown()


def test_cut_marker_breaks_the_connection_at_that_byte(tmp_path):
    # <file>.cut in the overlay (a byte offset): no byte of the file from there on comes through
    import http.client
    root, overlay = tmp_path / "root", tmp_path / "overlay"
    root.mkdir()
    overlay.mkdir()
    (root / "packs").mkdir()
    data = bytes(range(256)) * 4000
    (root / "packs" / "a.pck.gz").write_bytes(data)
    httpd, base = serve(serve_web.make_handler(root, overlay=overlay))
    url = base + "/packs/a.pck.gz"

    def partial(**headers):
        r = urllib.request.urlopen(urllib.request.Request(url, headers=headers))
        try:
            r.read()
        except http.client.IncompleteRead as e:
            return r.status, e.partial
        raise AssertionError("came through whole")

    try:
        (overlay / "packs").mkdir()
        (overlay / "packs" / "a.pck.gz.cut").write_text("700000")
        assert partial() == (200, data[:700000])
        assert partial(Range="bytes=500000-") == (206, data[500000:700000])
        assert partial(Range="bytes=700000-") == (206, b"")
        (overlay / "packs" / "a.pck.gz.cut").unlink()
        assert ask(url, Range="bytes=700000-")[:2] == (206, data[700000:])
    finally:
        httpd.shutdown()
