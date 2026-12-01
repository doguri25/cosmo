"""Serve build/web locally: python3 tools/serve_web.py [port] [--overlay DIR] [--max-age S]  -> http://localhost:8060

--overlay DIR  files in DIR are served instead of the build's (the smoke test publishes a "new
               release" of index.html and sw.js this way, on the same origin)
--max-age S    send Cache-Control: max-age=S like GitHub Pages (600) does
"""
import http.server
import os
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1] / "build" / "web"


def make_handler(root, overlay=None, max_age=None):
    root = pathlib.Path(root)
    overlay = pathlib.Path(overlay) if overlay else None

    class Handler(http.server.SimpleHTTPRequestHandler):
        extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map, ".wasm": "application/wasm",
                          ".webmanifest": "application/manifest+json", ".pck": "application/octet-stream"}

        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(root), **kwargs)

        def translate_path(self, path):
            served = super().translate_path(path)
            if overlay is not None:
                rel = os.path.relpath(served, str(root))
                if not rel.startswith(".."):
                    candidate = overlay / rel
                    if candidate.is_file():
                        return str(candidate)
            return served

        def end_headers(self):
            if max_age is not None:
                self.send_header("Cache-Control", f"max-age={max_age}")
            super().end_headers()

        def log_message(self, *args):
            pass

    return Handler


class Server(http.server.ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        # a browser that drops a download (a test aborting the pack it did not want) is not an error
        if isinstance(sys.exc_info()[1], (ConnectionResetError, BrokenPipeError)):
            return
        super().handle_error(request, client_address)


if __name__ == "__main__":
    args = sys.argv[1:]
    opts = {}
    for flag in ("--overlay", "--max-age"):
        if flag in args:
            i = args.index(flag)
            opts[flag] = args[i + 1]
            del args[i:i + 2]
    port = int(args[0]) if args else 8060
    max_age = int(opts["--max-age"]) if "--max-age" in opts else None
    print(f"serving {ROOT} on http://localhost:{port}", flush=True)
    Server(("", port), make_handler(ROOT, opts.get("--overlay"), max_age)).serve_forever()
