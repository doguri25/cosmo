"""Serve build/web locally: python3 tools/serve_web.py [port]  -> http://localhost:8060"""
import functools
import http.server
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parents[1] / "build" / "web"
port = int(sys.argv[1]) if len(sys.argv) > 1 else 8060
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(root))
handler.extensions_map[".wasm"] = "application/wasm"
print(f"serving {root} on http://localhost:{port}")
http.server.ThreadingHTTPServer(("", port), handler).serve_forever()
