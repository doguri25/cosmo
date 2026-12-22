// EXO-LENS ARCADIA service worker (hand-written: Godot's own would store both packs).
// tools/web/finish_web.py fills in the __EXO_*__ values for each build.
//   - install: stores the small shell files of this build (index.html, the engine loader index.js,
//     the audio worklets, manifest, two icons) and refuses an index.html of another build.
//     Nothing else is ever stored by the worker: a cache holds one build's shell, so an old worker
//     never mixes in files of a newer release.
//   - fetch, shell files: network first, the stored copy when offline or when the whole answer
//     (headers and body) takes longer than NET_TIMEOUT_MS. The fresh answer always wins, even when
//     storage is full.
//   - the engine (index.<hash>.wasm.gz) and the packs (*.pck.gz): not handled here. The page stores them while it
//     downloads them (web/src/store.ts): Chrome ends a worker's event after 5 minutes, which would
//     kill a slow 170-250 MB download the worker is streaming. v4.4 (#6): they are named after their
//     content and live in exolens-files across releases (an unchanged engine is not downloaded again).
//   - activate: deletes the shell caches of older builds; exolens-files stays (the page keeps one
//     engine and one pack in it, by name, so it never holds another build's file under this one's).
// Requests revalidate with the server (cache: "no-cache"; unchanged files cost a 304): GitHub Pages
// sends max-age=600, and the browser's HTTP cache could hold the previous release.
const BUILD = "__EXO_VERSION__";
const SHELL = __EXO_SHELL__;
const PREFIX = "exolens-";
const CACHE = PREFIX + BUILD;
const FILES = PREFIX + "files";   // the page's engine and pack (web/src/store.ts), kept across releases
const NET_TIMEOUT_MS = 5000;

const scope = new URL(self.registration.scope);
const local = (url) => (url.origin === scope.origin && url.pathname.startsWith(scope.pathname) ? url.pathname.slice(scope.pathname.length) : null);
const fresh = (path) => new Request(new URL(path, scope).href, { cache: "no-cache" });
// shell files go to the page as "no-cache": the browser's in-memory cache must not reuse them on the
// next load without asking this worker (the server's max-age=600 would let it)
const forPage = (res, body) => {
  const headers = new Headers(res.headers);
  headers.set("Cache-Control", "no-cache");
  return new Response(body === undefined ? res.body : body, { status: res.status, statusText: res.statusText, headers });
};

self.addEventListener("install", (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    await cache.addAll(SHELL.map(fresh));
    // the server may already have a newer release than this worker: do not install a mixed shell
    const page = await cache.match(fresh("index.html"));
    if (!page || !(await page.text()).includes(`"version":"${BUILD}"`)) {
      await Promise.all(SHELL.map((name) => cache.delete(fresh(name))));   // keep what the page stored
      throw new Error(`index.html is not build ${BUILD}`);
    }
    await self.skipWaiting();
  })());
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k.startsWith(PREFIX) && k !== CACHE && k !== FILES).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("message", (event) => {
  if (event.data === "version") event.source?.postMessage({ version: BUILD });
});

async function networkFirst(name, url) {
  // the whole answer, body included, within the time limit (a link can stall after the headers)
  const pending = fetch(url, { cache: "no-cache", credentials: "same-origin" })
    .then(async (res) => (res.ok && res.status === 200 ? { res, body: await res.arrayBuffer() } : null));
  const timeout = new Promise((resolve) => setTimeout(() => resolve(null), NET_TIMEOUT_MS));
  const got = await Promise.race([pending.catch(() => null), timeout]);
  if (got) return forPage(got.res, got.body);
  const hit = await caches.open(CACHE).then((c) => c.match(fresh(name), { ignoreSearch: true })).catch(() => undefined);
  if (hit) return forPage(hit);
  // nothing stored yet (first visit, still installing): keep waiting for the network
  const late = await pending.catch(() => null);
  return late ? forPage(late.res, late.body) : fetch(fresh(name));
}

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const name = local(new URL(request.url));
  if (name === null) return;
  if (request.mode === "navigate" || name === "" || name === "index.html") {
    event.respondWith(networkFirst("index.html", request.url));
  } else if (SHELL.includes(name)) {
    event.respondWith(networkFirst(name, fresh(name).url));
  }
  // anything else, the engine and the packs included, goes to the network untouched
});
