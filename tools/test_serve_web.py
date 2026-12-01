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
