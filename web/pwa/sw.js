// EXO-LENS ARCADIA service worker (hand-written: Godot's own would store both packs).
// tools/web/finish_web.py fills in the __EXO_*__ values for each build.
//   - install: stores the small shell files of this build
//   - the small shell files (index.html, the engine loader index.js, the audio worklets, manifest,
//     icons): network first, the stored copy offline. index.js runs before the page can wait for a
//     new worker, so after a release the old worker must not hand out its own copy.
//   - the engine (index.wasm) and the one pack this device uses: stored when first fetched, then
//     from the cache; storing one pack removes the other, so a device never keeps both
//   - activate: deletes the caches of older builds
// Every fetch revalidates with the server (cache: "no-cache"; unchanged files cost a 304):
// GitHub Pages sends max-age=600, and the browser's HTTP cache could hold the previous release.
const BUILD = "__EXO_VERSION__";
const SHELL = __EXO_SHELL__;
const PACKS = __EXO_PACKS__;
const LARGE = __EXO_LARGE__;
const PREFIX = "exolens-";
const CACHE = PREFIX + BUILD;
const NET_TIMEOUT_MS = 5000;

const scope = new URL(self.registration.scope);
const local = (url) => (url.origin === scope.origin && url.pathname.startsWith(scope.pathname) ? url.pathname.slice(scope.pathname.length) : null);
const fresh = (path) => new Request(new URL(path, scope).href, { cache: "no-cache" });
// shell files go to the page as "no-cache": the browser's in-memory cache must not reuse them on the
// next load without asking this worker (the server's max-age=600 would let it)
const forPage = (res) => {
  const headers = new Headers(res.headers);
  headers.set("Cache-Control", "no-cache");
  return new Response(res.body, { status: res.status, statusText: res.statusText, headers });
};

self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL.map(fresh))).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k.startsWith(PREFIX) && k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("message", (event) => {
  if (event.data === "version") event.source?.postMessage({ version: BUILD });
});

// network first with a time limit, the stored copy when offline or slow (a page navigation, with
// or without a query, is index.html)
async function networkFirst(name, url) {
  const cache = await caches.open(CACHE);
  try {
    const net = await Promise.race([
      fetch(url, { cache: "no-cache", credentials: "same-origin" }),
      new Promise((_, reject) => setTimeout(() => reject(new Error("slow network")), NET_TIMEOUT_MS)),
    ]);
    if (net.ok && net.status === 200) {
      await cache.put(fresh(name), net.clone());
      return forPage(net);
    }
  } catch {
    // offline or very slow: fall back to this build's copy
  }
  return forPage((await cache.match(fresh(name), { ignoreSearch: true })) || (await fetch(fresh(name))));
}

async function large(event, name) {
  const cache = await caches.open(CACHE);
  const hit = await cache.match(fresh(name));
  if (hit) return hit;
  const net = await fetch(fresh(name));
  if (net.ok && net.status === 200) {
    const copy = net.clone(); // now, before the page starts reading the body
    const store = (async () => {
      if (PACKS.includes(name)) {
        // never keep both packs on one device
        await Promise.all(PACKS.filter((p) => p !== name).map((p) => cache.delete(fresh(p))));
      }
      await cache.put(fresh(name), copy);
    })().catch((e) => console.warn("not stored:", name, e));
    event.waitUntil(store);
  }
  return net;
}

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const name = local(new URL(request.url));
  if (name === null) return;
  if (request.mode === "navigate" || name === "" || name === "index.html") {
    event.respondWith(networkFirst("index.html", request.url));
  } else if (LARGE.includes(name)) {
    event.respondWith(large(event, name));
  } else if (SHELL.includes(name)) {
    event.respondWith(networkFirst(name, fresh(name).url));
  }
});
