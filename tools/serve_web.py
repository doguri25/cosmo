"""Serve build/web locally: python3 tools/serve_web.py [port]  -> http://localhost:8060"""
import http.server
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1] / "build" / "web"


def make_handler(root):
    class Handler(http.server.SimpleHTTPRequestHandler):
        extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map, ".wasm": "application/wasm"}

        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(root), **kwargs)

        def log_message(self, *args):
            pass

    return Handler


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8060
    print(f"serving {ROOT} on http://localhost:{port}", flush=True)
    http.server.ThreadingHTTPServer(("", port), make_handler(ROOT)).serve_forever()
