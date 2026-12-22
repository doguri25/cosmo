"""Serve build/web locally: python3 tools/serve_web.py [port] [--overlay DIR] [--max-age S] [--gz-encoding]
-> http://localhost:8060

--overlay DIR  files in DIR are served instead of the build's (the smoke test publishes a "new
               release" of index.html and sw.js this way, on the same origin)
--max-age S    send Cache-Control: max-age=S like GitHub Pages (600) does
--gz-encoding  send *.gz with Content-Encoding: gzip, as some hosts do: the browser hands the page the
               decoded file, which the loader must take as it is
A file "<name>.stall" in the overlay (its text: seconds) makes <name> answer at once and then hold the
rest of its body that long (a link that stalls mid-download; the smoke test's worker time limit).
"""
import http.server
import os
import pathlib
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[1] / "build" / "web"


def make_handler(root, overlay=None, max_age=None, gz_encoding=False):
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

        def _stall_seconds(self):
            if overlay is None:
                return 0.0
            rel = os.path.relpath(super().translate_path(self.path), str(root))
            marker = overlay / (rel + ".stall")
            try:
                return float(marker.read_text().strip() or 0) if marker.is_file() else 0.0
            except (OSError, ValueError):
                return 0.0

        def send_head(self):
            if self._stall_seconds() > 0:
                # always a full answer (never 304), or a revalidating client would skip the stall
                for k in ("If-Modified-Since", "If-None-Match"):
                    del self.headers[k]
            return super().send_head()

        def copyfile(self, source, outputfile):
            stall = self._stall_seconds()
            if stall <= 0:
                return super().copyfile(source, outputfile)
            outputfile.write(source.read(64))
            outputfile.flush()
            time.sleep(stall)
            return super().copyfile(source, outputfile)

        def send_response(self, code, message=None):
            self._code = code
            super().send_response(code, message)

        def end_headers(self):
            if gz_encoding and self._code == 200 and self.path.split("?")[0].endswith(".gz"):
                self.send_header("Content-Encoding", "gzip")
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
    gz_encoding = "--gz-encoding" in args
    args = [a for a in args if a != "--gz-encoding"]
    for flag in ("--overlay", "--max-age"):
        if flag in args:
            i = args.index(flag)
            opts[flag] = args[i + 1]
            del args[i:i + 2]
    port = int(args[0]) if args else 8060
    max_age = int(opts["--max-age"]) if "--max-age" in opts else None
    print(f"serving {ROOT} on http://localhost:{port}", flush=True)
    Server(("", port), make_handler(ROOT, opts.get("--overlay"), max_age, gz_encoding)).serve_forever()
