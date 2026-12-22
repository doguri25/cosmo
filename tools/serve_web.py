"""Serve build/web locally: python3 tools/serve_web.py [port] [--overlay DIR] [--max-age S] [--gz-encoding]
-> http://localhost:8060

--overlay DIR  files in DIR are served instead of the build's (the smoke test publishes a "new
               release" of index.html and sw.js this way, on the same origin)
--max-age S    send Cache-Control: max-age=S like GitHub Pages (600) does
--gz-encoding  send *.gz with Content-Encoding: gzip, as some hosts do: the browser hands the page the
               decoded file, which the loader must take as it is
A file "<name>.stall" in the overlay (its text: seconds) makes <name> answer at once and then hold the
rest of its body that long (a link that stalls mid-download; the smoke test's worker time limit).
A file "<name>.cut" (its text: a byte offset) breaks the connection there: no byte of <name> from that one
on comes through, whatever is asked for (a download that is cut off, and stays so until the file is gone).
Range requests (one range) are answered as GitHub Pages does: 206, or 416 past the end.
"""
import http.server
import os
import pathlib
import re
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

        def _marker(self, kind):
            """The number in <name>.<kind> in the overlay; None without one."""
            if overlay is None:
                return None
            marker = overlay / (os.path.relpath(super().translate_path(self.path), str(root)) + "." + kind)
            try:
                return float(marker.read_text().strip() or 0)
            except (OSError, ValueError):
                return None

        def _range(self, size, modified):
            """What a Range header asks for: (first, last), () past the end; None: the whole file (several
            ranges, something that is no range, a piece of another version)."""
            m = re.fullmatch(r"bytes=(\d*)-(\d*)", self.headers.get("Range") or "")
            if not m or not any(m.groups()) or self.headers.get("If-Range", modified) != modified:
                return None
            if not m[1]:
                return (max(0, size - int(m[2])), size - 1) if int(m[2]) and size else ()
            first, last = int(m[1]), min(int(m[2] or size - 1), size - 1)
            if m[2] and int(m[2]) < first:
                return None
            return (first, last) if first < size else ()

        def send_head(self):
            self._span = None
            if self._marker("stall"):
                # always a full answer (never 304), or a revalidating client would skip the stall
                for k in ("If-Modified-Since", "If-None-Match"):
                    del self.headers[k]
            path = self.translate_path(self.path)
            if "Range" not in self.headers or not os.path.isfile(path):
                return super().send_head()
            stat = os.stat(path)
            modified = self.date_time_string(stat.st_mtime)
            span = self._range(stat.st_size, modified)
            if span is None:
                return super().send_head()
            if span == ():
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{stat.st_size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return None
            self._span = span
            self.send_response(206)
            self.send_header("Content-Type", self.guess_type(path))
            self.send_header("Content-Range", f"bytes {span[0]}-{span[1]}/{stat.st_size}")
            self.send_header("Content-Length", str(span[1] - span[0] + 1))
            self.send_header("Last-Modified", modified)
            self.end_headers()
            return open(path, "rb")

        def copyfile(self, source, outputfile):
            cut, stall = self._marker("cut"), self._marker("stall")
            if self._span is None and cut is None and not stall:
                return super().copyfile(source, outputfile)   # (a folder's listing is no file)
            first, last = self._span or (0, os.fstat(source.fileno()).st_size - 1)
            end = last + 1 if cut is None else min(last + 1, int(cut))
            source.seek(first)
            if stall:
                outputfile.write(source.read(min(64, max(0, end - first))))
                outputfile.flush()
                time.sleep(stall)
            while source.tell() < end:
                outputfile.write(source.read(min(1 << 16, end - source.tell())))

        def send_response(self, code, message=None):
            self._code = code
            super().send_response(code, message)

        def end_headers(self):
            if gz_encoding and self._code in (200, 206) and self.path.split("?")[0].endswith(".gz"):
                self.send_header("Content-Encoding", "gzip")
            if self._code in (200, 206):
                self.send_header("Accept-Ranges", "bytes")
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
