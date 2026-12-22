"""The built game in WebKit, the engine family of Safari (v4.8.1): python3 tools/web/webkit_checks.py <shots> [options]

  --web DIR       the build to open (default build/web)
  --port N        the web server; the driver takes the next one (default 8795)
  --only REGEX    only the checks whose name matches

Needs WebKitGTK's driver and small browser, and an X server or Xvfb (Ubuntu: apt install webkit2gtk-driver
libwebkit2gtk-4.1-0 xvfb). It speaks plain W3C WebDriver over HTTP: nothing to install for Python. Playwright's
own WebKit is not used: it is patched, and its download is not reachable everywhere.

What it cannot tell about an iPhone or iPad: how much memory a page may use before iOS ends it, how fast the
GPU is (Mesa draws in software here), Metal's shader compiler, touch, the notch, the home screen app, sound
that needs a tap, how long Safari keeps stored files, and iOS's own network stack (this one is libsoup). It does
tell whether the page's code runs on JavaScriptCore and WebKit's own streams, Cache Storage, workers, service
workers, WebAssembly and WebGL 2.
"""
from __future__ import annotations

import base64
import collections
import http.client
import json
import os
import pathlib
import pty
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import serve_web  # noqa: E402

DRIVER = shutil.which("WebKitWebDriver") or "/usr/bin/WebKitWebDriver"
BROWSER = next(iter(sorted(pathlib.Path("/usr/lib").glob("*/webkit2gtk-4.1/MiniBrowser"))), None)
FILES = "exolens-files"
PART = 8 * 1024 * 1024
# a page's console, as WebKit writes it to its output: "<url>:1:2: CONSOLE ERROR ...", "... CONSOLE JS ERROR ..."
CONSOLE_ERROR = re.compile(r"CONSOLE (?:\w+ )?ERROR (.*)")
# Known, and named in the result: from its third frame on the engine's last step (Emscripten's
# blitOffscreenFramebuffer in index.js, off-screen picture to canvas) is an error to WebKitGTK, but the canvas
# holds the picture (read back and compared, 42 frames of 42). Why is not known; Chromium has no such error.
KNOWN = "glBlitFramebuffer: Read and write color attachments cannot be the same image."
# put into index.html when its address asks for it (?hook=workers): the checks get hold of the page's workers
HOOKS = {
    "workers": """const Real = window.Worker; window.__workers = [];
        window.Worker = class extends Real { constructor(...a) { super(...a); window.__workers.push(this); } };""",
    # the page tells by console where it is; an error of its own and one of a worker show that they are heard
    "state": """console.error("probe-page"); new Worker(URL.createObjectURL(new Blob(["console.error('probe-worker')"])));
        setInterval(() => console.log("STATE " + JSON.stringify({ at: window.__exolens, sources: window.__shell?.sources, card: document.getElementById("shell-notice")?.hidden === false })), 500);""",
}


class Site:
    """serve_web.py on a port, with a list of what was asked for; it can go away and come back."""

    def __init__(self, web, port, **options):
        self.overlay = pathlib.Path(tempfile.mkdtemp(prefix="exolens-overlay-"))
        self.asked: list = []      # (path, first byte of the Range or None, status)
        site, base = self, serve_web.make_handler(web, overlay=self.overlay, max_age=600, **options)

        class Handler(base):
            def send_response(self, code, message=None):
                m = re.match(r"bytes=(\d+)-", self.headers.get("Range") or "")
                site.asked.append((self.path.split("?")[0].lstrip("/"), int(m[1]) if m else None, code))
                super().send_response(code, message)

            def do_GET(self):
                hook = re.search(r"^/index\.html\?.*\bhook=(\w+)", self.path)
                if not hook:
                    return super().do_GET()
                page = (pathlib.Path(web) / "index.html").read_bytes().replace(b"<head>", f"<head><script>{{{HOOKS[hook[1]]}}}</script>".encode(), 1)
                self.send_response(200)
                self.send_header("Content-Type", "text/html")
                self.send_header("Content-Length", str(len(page)))
                self.end_headers()
                self.wfile.write(page)

        self.port, self.handler, self.httpd = port, Handler, None
        self.up()

    def up(self):
        self.httpd = serve_web.Server(("127.0.0.1", self.port), self.handler)
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def down(self):
        if self.httpd:
            self.httpd.shutdown()
            self.httpd.server_close()
            self.httpd = None

    def url(self, query=""):
        return f"http://localhost:{self.port}/index.html{query}"

    def big(self, since=0):
        """Requests for engines and packs."""
        return [a for a in self.asked[since:] if a[0].endswith(".gz")]


class Browser:
    """One MiniBrowser under WebKitWebDriver, with a profile of its own that lives as long as it does."""

    def __init__(self, port, size=(1280, 760)):
        self.port = port
        self.home = pathlib.Path(tempfile.mkdtemp(prefix="exolens-webkit-"))
        self.driver = subprocess.Popen([DRIVER, f"--port={port}"], env=profile(self.home), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.session = ""
        try:
            wait("the driver", lambda: socket.create_connection(("127.0.0.1", port), 1).close() or True, 20, quiet=OSError)
            args = ["--automation", f"--geometry={size[0]}x{size[1]}"]
            got = self.call("POST", "/session", {"capabilities": {"alwaysMatch": {"webkitgtk:browserOptions": {"binary": str(BROWSER), "args": args}}}})
            self.version = got["capabilities"]["browserVersion"]
            self.session = "/session/" + got["sessionId"]
            self.call("POST", self.session + "/timeouts", {"script": 120000, "pageLoad": 120000, "implicit": 0})
        except BaseException:
            self.close()
            raise

    def call(self, method, path, body=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=240)
        try:
            c.request(method, path, None if body is None else json.dumps(body), {"Content-Type": "application/json"})
            value = json.loads(c.getresponse().read() or b"{}").get("value")
        finally:
            c.close()
        if isinstance(value, dict) and "error" in value:
            raise RuntimeError(f"{value['error']}: {value.get('message')}")
        return value

    def go(self, url):
        self.call("POST", self.session + "/url", {"url": url})

    def reload(self):
        self.call("POST", self.session + "/refresh", {})

    def js(self, code, *args):
        return self.call("POST", self.session + "/execute/sync", {"script": code, "args": list(args)})

    def wait_js(self, code, *args):
        """The value of an async function's body."""
        got = self.call("POST", self.session + "/execute/async", {"args": list(args), "script":
            "const done = arguments[arguments.length - 1], a = [...arguments].slice(0, -1);"
            f"(async (...a) => {{ {code} }})(...a).then((v) => done([v]), (e) => done(String(e)));"})
        if not isinstance(got, list):
            raise RuntimeError(got)
        return got[0]

    def press(self, key):
        self.js("document.getElementById('canvas').focus()")
        self.call("POST", self.session + "/actions", {"actions": [{"type": "key", "id": "keys", "actions": [
            {"type": "keyDown", "value": key}, {"type": "pause", "duration": 120}, {"type": "keyUp", "value": key}]}]})

    def shot(self, path):
        path.write_bytes(base64.b64decode(self.call("GET", self.session + "/screenshot")))

    def close(self):
        if self.session:
            try:
                self.call("DELETE", self.session)
            except (OSError, RuntimeError, http.client.HTTPException, ValueError):
                pass      # it has ended by itself
        self.driver.terminate()
        self.driver.wait(20)
        shutil.rmtree(self.home, ignore_errors=True)


class PlainBrowser:
    """MiniBrowser as a person starts it, for what a driven one does not do: it writes the console to its output
    (page and workers), and what a page stores is still there at the next start with the same `home`."""

    def __init__(self, home, url):
        self.lines: list = []
        # (a terminal: into a pipe WebKit writes in blocks, and the last lines would be missing)
        self.tty, slave = pty.openpty()
        self.proc = subprocess.Popen([str(BROWSER), "--enable-write-console-messages-to-stdout=true", url], env=profile(home), stdout=slave, stderr=slave, stdin=slave)
        os.close(slave)
        threading.Thread(target=self.listen, daemon=True).start()

    def listen(self):
        rest = b""
        while True:
            try:
                got = os.read(self.tty, 65536)
            except OSError:
                got = b""
            if not got:
                return os.close(self.tty)      # the browser has ended
            *whole, rest = (rest + got).split(b"\n")
            self.lines += [line.decode(errors="replace").rstrip("\r") for line in whole]

    def state(self):
        last = next((line for line in reversed(self.lines) if "CONSOLE LOG STATE " in line), "")
        return json.loads(last.split("STATE ", 1)[1]) if last else {}

    def errors(self):
        return [m[1] for m in map(CONSOLE_ERROR.search, self.lines) if m]

    def close(self):
        self.proc.terminate()
        self.proc.wait(20)


def profile(home):
    return dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(home / "data"), XDG_CACHE_HOME=str(home / "cache"), XDG_CONFIG_HOME=str(home / "config"))


def wait(what, check, timeout=180.0, quiet=()):
    end = time.monotonic() + timeout
    while True:
        try:
            got = check()
        except quiet:
            got = None
        if got:
            return got
        if time.monotonic() > end:
            raise RuntimeError(f"timed out waiting for {what}")
        time.sleep(0.25)


class Checks:
    def __init__(self, web, out, port, only):
        self.out, self.port, self.only, self.web = out, port, only, web
        html = (web / "index.html").read_text(encoding="utf-8")
        self.info = json.loads(re.search(r'<script id="exo-build" type="application/json">(.*?)</script>', html, re.S)[1])
        self.engine, self.core = self.info["engine"], self.info["packs"]["desktop"]
        self.failures: list = []
        self.b: Browser | None = None
        self.site = Site(web, port)

    # ---- the page
    def shell(self):
        return self.b.js("return window.__shell || {}")

    def scene(self, name, detail=None, timeout=240):
        def there():
            card = self.b.js("const n = document.getElementById('shell-notice'); return n && !n.hidden ? n.textContent : ''")
            if card:
                raise RuntimeError(f"the error card: {card.strip()[:200]}")
            at = self.b.js("return window.__exolens || {}")
            return at.get("scene") == name and (detail is None or at.get("detail") == detail)
        wait(f"scene {name} {detail or ''} (it is {self.b.js('return JSON.stringify([window.__exolens, window.__exolens_packs?.gate])')})", there, timeout)

    def entries(self, name):
        """What Cache Storage has of a file: "index", "?part=0" ..."""
        return self.b.wait_js("return (await (await caches.open(a[0])).keys()).map((r) => new URL(r.url)).filter((u) => u.pathname.endsWith(a[1])).map((u) => u.search || 'index')", FILES, name)

    def stored(self, *files):
        for f in files:
            wait(f"{f['file']} in the store", lambda: "index" in self.entries(f["file"]), 60)

    def sources(self, where, *files):
        got = self.shell().get("sources") or {}
        if {got.get(f["file"]) for f in files} != {where}:
            raise RuntimeError(f"sources {got}, want {where}")

    def look(self, name):
        """A screenshot; one colour all over is no picture (it packs to nothing)."""
        time.sleep(4)
        path = self.out / f"{name}.png"
        self.b.shot(path)
        if path.stat().st_size < 60000:
            raise RuntimeError(f"{path.name} shows next to nothing ({path.stat().st_size} bytes)")

    def run(self, name, body):
        if self.only and not re.search(self.only, name):
            return
        t0 = time.monotonic()
        try:
            self.b = self.b or Browser(self.port + 1)
            note = body() or ""
            print(f"ok   {name}  ({time.monotonic() - t0:.1f}s){'  ' + note if note else ''}", flush=True)
        except Exception as e:  # noqa: BLE001 (whatever it is, the next check runs)
            self.failures.append(f"{name}: {type(e).__name__ if not isinstance(e, RuntimeError) else ''} {e}")
            print(f"FAIL {name}: {e}", flush=True)
            if self.b:
                try:
                    self.b.shot(self.out / ("FAILED-" + re.sub(r"\W+", "-", name)[:50] + ".png"))
                except Exception:  # noqa: BLE001
                    pass
            self.fresh()

    def fresh(self):
        """The next check gets a new browser with nothing stored, and a server that does as it should."""
        if self.b:
            self.b.close()
        self.b = None
        for marker in self.site.overlay.iterdir():
            marker.unlink()
        if not self.site.httpd:
            self.site.up()

    # ---- the checks
    def features(self):
        self.b.go(self.site.url().replace("index.html", "manifest.webmanifest"))
        got = self.b.js("""const gl = document.createElement('canvas').getContext('webgl2');
            const ext = new Set(gl ? gl.getSupportedExtensions() : []);
            return { 'WebGL 2': !!gl, 'S3TC': ext.has('WEBGL_compressed_texture_s3tc'), 'ETC2': ext.has('WEBGL_compressed_texture_etc'), 'ASTC': ext.has('WEBGL_compressed_texture_astc'),
              'DecompressionStream': typeof DecompressionStream === 'function', 'Cache Storage': 'caches' in window, 'service worker': 'serviceWorker' in navigator,
              'Web Locks': !!navigator.locks, 'storage.estimate': !!navigator.storage?.estimate, 'WebAssembly': typeof WebAssembly === 'object', 'AudioWorklet': 'AudioWorklet' in window }""")
        needed = ["WebGL 2", "DecompressionStream", "Cache Storage", "service worker", "Web Locks", "WebAssembly", "AudioWorklet"]
        missing = [k for k in needed if not got[k]]
        if missing:
            raise RuntimeError(f"missing: {', '.join(missing)}")
        return f"WebKitGTK {self.b.version}; not there: {', '.join(k for k, v in got.items() if not v) or 'nothing'}"

    def first_visit(self):
        self.b.go(self.site.url("?skip_intro=1"))
        if not self.b.js("return window.__shellGL === true && !!document.querySelector('#shell .title')"):
            raise RuntimeError("no loading shell, or no WebGL nebula in it")
        self.b.shot(self.out / "1-shell.png")
        self.scene("title")
        self.look("2-title")
        self.sources("network", self.engine, self.core)
        self.stored(self.engine, self.core)
        for f in (self.engine, self.core):
            times = [a for a in self.site.big() if a[0] == f["file"]]
            if len(times) != 1:
                raise RuntimeError(f"{f['file']} asked for {len(times)} times")

    def from_store(self):
        wait("a service worker in control", lambda: self.b.js("return !!navigator.serviceWorker.controller"), 30)
        n = len(self.site.asked)
        self.b.reload()
        self.scene("title")
        self.sources("cache", self.engine, self.core)
        again = [a for a in self.site.big(n) if a[0] in (self.engine["file"], self.core["file"])]
        if again:
            raise RuntimeError(f"asked for again: {again}")

    def landing(self, planet, name, query=""):
        self.b.go(self.site.url(f"?skip_intro=1&quality=low&planet={planet}{query}"))
        self.scene("world", planet)
        self.look(name)
        need = self.info["planets"][planet]
        state = self.b.js("return Object.fromEntries(Object.entries(window.__exolens_packs.state).map(([k, e]) => [k, e.state]))")
        late = [n for n in need if state[n] != "mounted"]
        if late:
            raise RuntimeError(f"landed without {late}")
        # the keyboard reaches the game, and the landing is saved
        self.b.press("t")
        self.scene("terminal", timeout=60)
        self.look(name + "-terminal")
        self.b.press("\ue00c")      # Escape: back in the world, where the map opens
        time.sleep(1)
        self.b.press("m")
        self.scene("map", "open", timeout=60)
        self.b.press("m")
        wait("the landing's save", lambda: self.b.wait_js("""const db = await new Promise((r, no) => { const o = indexedDB.open('/userfs'); o.onsuccess = () => r(o.result); o.onerror = no; });
            const keys = await new Promise((r) => { const q = db.transaction('FILE_DATA').objectStore('FILE_DATA').getAllKeys(); q.onsuccess = () => r(q.result); }); db.close();
            return keys.some((k) => /\\/save[^/]*\\.json$/.test(k))"""), 60)

    def offline(self):
        """The server is gone: the service worker's shell, the stored engine and packs, a stored planet."""
        packs = [self.core["addons"][n] for n in self.info["planets"]["aether"]]
        self.stored(self.engine, self.core, *packs)
        wait("the shell in the store", lambda: self.b.wait_js("return !!(await caches.match('index.html', { cacheName: 'exolens-' + window.__shell.version }))"), 30)
        self.site.down()
        try:
            self.b.go(self.site.url("?skip_intro=1&quality=low&planet=aether"))
            self.scene("world", "aether")
            self.sources("cache", self.engine, self.core)
            self.look("5-offline")
        finally:
            self.site.up()

    def cut(self):
        """The core pack's link breaks: at 25 MB, back a second later; then for good, and a new visit."""
        name, gz = self.core["file"], self.core["gz"]
        marker = self.site.overlay / (name + ".cut")
        asked = lambda n: [a[1:] for a in self.site.asked[n:] if a[0] == name]
        self.b.go(self.site.url().replace("index.html", "manifest.webmanifest"))
        marker.write_text("25000000")
        n = len(self.site.asked)
        self.b.go(self.site.url("?skip_intro=1"))
        wait("a request for the rest", lambda: len(asked(n)) > 1, 60)
        marker.unlink()
        self.scene("title")
        first, rest = asked(n)[0], asked(n)[1:]
        if first != (None, 200) or any(at is None or not 12e6 < at <= 25e6 or code != 206 for at, code in rest):
            raise RuntimeError(f"asked for {asked(n)}")
        same_visit = f"went on at {rest[0][0] / 1e6:.1f} MB"
        self.stored(self.core)
        self.b.wait_js("const c = await caches.open(a[0]); for (const r of await c.keys()) if (new URL(r.url).pathname.endsWith(a[1])) await c.delete(r)", FILES, name)
        marker.write_text("25000000")
        self.b.reload()
        wait("the card", lambda: self.shell().get("state") == "error", 60)
        left = sorted(self.entries(name))
        if left != ["?part=0", "?part=1"]:
            raise RuntimeError(f"the store holds {left}")
        marker.unlink()
        n = len(self.site.asked)
        self.b.js("document.getElementById('shell-retry').click()")
        wait("the game", lambda: self.shell().get("state") == "ready", quiet=RuntimeError)
        if asked(n) != [(2 * PART, 206)] or self.shell()["net"][name] != gz - 2 * PART:
            raise RuntimeError(f"after the reload: asked for {asked(n)}, {self.shell()['net'][name]} bytes")
        self.stored(self.core)
        self.b.reload()
        self.scene("title")
        self.sources("cache", self.core)      # (put together from two visits, it unzips to the file)
        return f"same visit: {same_visit}; new visit: at {2 * PART / 1e6:.1f} MB"

    def dead_worker(self):
        """A worker that ends without a word while the core pack arrives (iOS does that when memory is short)."""
        name = self.core["file"]
        marker = self.site.overlay / (name + ".stall")
        cut = self.site.overlay / (name + ".cut")
        self.b.go(self.site.url().replace("index.html", "manifest.webmanifest"))
        # two parts, then a link that breaks, comes back and hangs: the worker dies waiting
        cut.write_text(str(2 * PART + 1000))
        n = len(self.site.asked)
        self.b.go(self.site.url("?sw=0&skip_intro=1&hook=workers"))
        wait("two parts in the store", lambda: {"?part=0", "?part=1"} <= set(self.entries(name)), 60)
        marker.write_text("60")
        tried = len(self.site.asked)
        wait("a request that hangs", lambda: any(a[0] == name for a in self.site.asked[tried:]), 20)
        self.b.js("window.__workers.at(-1).terminate()")
        cut.unlink()
        marker.unlink()
        self.scene("title")
        if self.b.js("return window.__workers.length") != 2:
            raise RuntimeError(f"{self.b.js('return window.__workers.length')} workers")
        last = [a[1:] for a in self.site.asked[n:] if a[0] == name][-1]
        self.sources("network", self.core)
        return f"the new worker went on at {last[0] / 1e6:.1f} MB" if last[0] else "the new worker began at 0"

    def left(self):
        """A page that is left while the core pack arrives stays in the back/forward cache; the lock of the file it
        was storing must not stay with it, or the next page cannot store that file."""
        name = self.core["file"]
        marker = self.site.overlay / (name + ".stall")
        self.b.go(self.site.url().replace("index.html", "manifest.webmanifest"))
        marker.write_text("60")
        n = len(self.site.asked)
        self.b.go(self.site.url("?sw=0&skip_intro=1"))
        wait("a request that hangs", lambda: any(a[0] == name for a in self.site.asked[n:]), 30)
        time.sleep(1)
        marker.unlink()
        self.b.go(self.site.url("?sw=0&skip_intro=1&again=1"))
        self.scene("title")
        self.stored(self.core)

    def encoded(self):
        """A host that sends *.gz with Content-Encoding: WebKit unzips it, the loader takes it as it is."""
        other = Site(self.web, self.port + 2, gz_encoding=True)
        try:
            self.b.go(other.url("?sw=0&skip_intro=1&quality=low"))
            self.scene("title")
        finally:
            other.down()
            shutil.rmtree(other.overlay, ignore_errors=True)

    def console(self):
        """No errors in the console, a landing included; and the files are there when the browser starts again."""
        home = pathlib.Path(tempfile.mkdtemp(prefix="exolens-webkit-"))
        # (packs of other planets are fetched ahead in every visit)
        needed = {self.engine["file"], self.core["file"], *(self.core["addons"][a]["file"] for a in self.info["planets"]["aether"])}
        try:
            for visit in ("first", "second"):
                n = len(self.site.asked)
                p = PlainBrowser(home, self.site.url("?sw=0&skip_intro=1&quality=low&planet=aether&hook=state"))
                try:
                    def there():
                        s = p.state()
                        if s.get("card") or p.proc.poll() is not None:
                            raise RuntimeError("the error card, or no browser: " + " | ".join(p.lines[-6:])[-600:])
                        return (s.get("at") or {}).get("scene") == "world"
                    wait(f"the landing of the {visit} visit", there, 240)
                    time.sleep(8)
                    errors, probes = p.errors(), ["probe-page", "probe-worker"]
                    if [e for e in probes if e not in errors]:
                        raise RuntimeError(f"the console is not heard: {errors}")
                    known = sum(KNOWN in e for e in errors)
                    bad = collections.Counter(e for e in errors if e not in probes and KNOWN not in e)
                    if bad:
                        raise RuntimeError(f"{visit} visit, console errors:\n    " + "\n    ".join(f"{n} x {e}" for e, n in bad.most_common(8)))
                    asked = {a[0] for a in self.site.big(n)} & needed
                    if asked != (needed if visit == "first" else set()):
                        raise RuntimeError(f"the {visit} visit asked for {sorted(asked)} of {sorted(needed)}")
                finally:
                    p.close()
            return f"known, {known} x in the second visit: {KNOWN}" if known else ""
        finally:
            shutil.rmtree(home, ignore_errors=True)

    def all(self):
        try:
            self.run("the engine has what the game needs", self.features)
            self.run("first visit: shell, engine and core pack, title", self.first_visit)
            self.run("a reload reads the store", self.from_store)
            self.run("a landing, the terminal by key, a save", lambda: self.landing("aether", "3-landed"))
            self.run("offline start on a stored planet", self.offline)
            self.fresh()
            self.run("a landing on the phone textures", lambda: self.landing("novaterra", "4-phone-pack", "&pack=mobile"))
            self.fresh()
            self.run("a cut download goes on: same visit, new visit", self.cut)
            self.fresh()
            self.run("a loader worker that dies is replaced", self.dead_worker)
            self.fresh()
            self.run("a page left while a file arrives: the next page stores it", self.left)
            self.fresh()
            self.run("a host that unzips", self.encoded)
            self.fresh()
            self.run("no unknown console errors; the store outlives the browser", self.console)
        finally:
            self.fresh()
            self.site.down()
            shutil.rmtree(self.site.overlay, ignore_errors=True)
        return self.failures


def main(argv):
    options = {"--web": str(ROOT / "build" / "web"), "--port": "8795", "--only": ""}
    args = argv[1:]
    for flag in options:
        if flag in args:
            i = args.index(flag)
            options[flag] = args[i + 1]
            del args[i:i + 2]
    if len(args) != 1:
        print(__doc__)
        return 2
    if BROWSER is None or not pathlib.Path(DRIVER).exists():
        print("WebKitGTK's MiniBrowser or WebKitWebDriver is not installed (see the top of this file)")
        return 2
    if not os.environ.get("DISPLAY"):
        return subprocess.call(["xvfb-run", "-a", "-s", "-screen 0 1280x800x24", sys.executable, __file__, *argv[1:]])
    out = pathlib.Path(args[0])
    out.mkdir(parents=True, exist_ok=True)
    failures = Checks(pathlib.Path(options["--web"]), out, int(options["--port"]), options["--only"]).all()
    print("\nWEBKIT FAILED\n" + "\n".join(failures) if failures else "\nWEBKIT PASSED")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
