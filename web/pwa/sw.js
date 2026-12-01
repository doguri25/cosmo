// EXO-LENS ARCADIA service worker (hand-written: Godot's own would store both packs).
// tools/web/finish_web.py fills in the __EXO_*__ values for each build.
//   - install: stores the small shell files of this build
//   - the engine (index.wasm) and the one pack this device uses are stored when first fetched;
//     storing one pack removes the other, so a device never keeps both
//   - index.html: network first (a new release shows on the next reload), the stored copy offline
//   - activate: deletes the caches of older builds
// Every fetch the worker stores revalidates with the server (cache: "no-cache"): GitHub Pages sends
// max-age=600, and a file from the browser's HTTP cache could belong to the previous release.
const BUILD = "__EXO_VERSION__";
const SHELL = __EXO_SHELL__;
const PACKS = __EXO_PACKS__;
const LARGE = __EXO_LARGE__;
const PREFIX = "exolens-";
const CACHE = PREFIX + BUILD;
const NAV_TIMEOUT_MS = 5000;

const scope = new URL(self.registration.scope);
const local = (url) => (url.origin === scope.origin && url.pathname.startsWith(scope.pathname) ? url.pathname.slice(scope.pathname.length) : null);
const fresh = (path) => new Request(new URL(path, scope).href, { cache: "no-cache" });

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

async function page(request) {
  const cache = await caches.open(CACHE);
  try {
    const net = await Promise.race([
      fetch(request.url, { cache: "no-cache", credentials: "same-origin" }),
      new Promise((_, reject) => setTimeout(() => reject(new Error("slow network")), NAV_TIMEOUT_MS)),
    ]);
    if (net.ok) {
      await cache.put(fresh("index.html"), net.clone());
      return net;
    }
  } catch {
    // offline or very slow: fall back to this build's copy
  }
  return (await cache.match(fresh("index.html"), { ignoreSearch: true })) || fetch(request);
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

async function small(name) {
  const cache = await caches.open(CACHE);
  return (await cache.match(fresh(name))) || fetch(fresh(name));
}

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const name = local(new URL(request.url));
  if (name === null) return;
  if (request.mode === "navigate" || name === "" || name === "index.html") {
    event.respondWith(page(request));
  } else if (LARGE.includes(name)) {
    event.respondWith(large(event, name));
  } else if (SHELL.includes(name)) {
    event.respondWith(small(name));
  }
});
