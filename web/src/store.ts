// The page, not the service worker, stores the engine (index.wasm) and the pack as it downloads them.
// Chrome ends a service worker's event after 5 minutes, so a worker that streams a 170-250 MB pack
// into Cache Storage kills every download on a slow link; the page has no such limit.
//
// Godot's loader fetches index.wasm and the pack with window.fetch. While the engine loads, fetch for
// those files is wrapped:
//   - this build's cache (exolens-<version>) has the file: Godot reads it from Cache Storage, no
//     network (offline start)
//   - otherwise one download: its chunks go to Godot and, as they arrive, to Cache Storage (the
//     same chunks, not a copy). Storing a pack first removes every other pack from Cache Storage.
// Only this build's cache is read, so a page of a new release never runs an older engine or pack,
// whatever worker controls it. The worker leaves these files alone (web/pwa/sw.js).

export type Source = "cache" | "network";

const PREFIX = "exolens-";
// the download waits for Cache Storage when it falls this far behind (memory stays bounded), and
// gives up storing (the game still loads) if Cache Storage makes no progress for STALL_MS
const QUEUE_BYTES = 16 * 1024 * 1024;
const STALL_MS = 15000;

export const cacheName = (version: string) => PREFIX + version;

async function dropOtherPacks(keep: string, packs: string[]): Promise<void> {
  for (const k of await caches.keys()) {
    if (!k.startsWith(PREFIX)) continue;
    const c = await caches.open(k);
    for (const p of packs) if (p !== keep) await c.delete(new URL(p, window.location.href).href);
  }
}

const sleep = (ms: number) => new Promise<void>((r) => window.setTimeout(r, ms));

function teeIntoCache(net: Response, cache: Cache, key: string, name: string, packs: string[]): Response {
  const reader = net.body!.getReader();
  const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>({}, new ByteLengthQueuingStrategy({ highWaterMark: QUEUE_BYTES }));
  const writer = writable.getWriter();
  let storing = true;
  const stop = (why: unknown) => {
    if (!storing) return;
    storing = false;
    writer.abort(why).catch(() => {});
  };
  const headers = new Headers(net.headers);
  (async () => {
    if (packs.includes(name)) await dropOtherPacks(name, packs);
    await cache.put(key, new Response(readable, { status: 200, statusText: net.statusText, headers }));
  })().catch((e) => {
    stop(e);
    console.warn(`${name} not stored for offline use:`, e);
  });
  const pageBody = new ReadableStream<Uint8Array>({
    async pull(c) {
      let r: ReadableStreamReadResult<Uint8Array>;
      try {
        r = await reader.read();
      } catch (e) {
        stop(e);
        throw e;
      }
      if (r.done) {
        c.close();
        if (storing) {
          storing = false;
          writer.close().catch(() => {});
        }
        return;
      }
      if (storing) {
        // the same chunk goes to both; wait while Cache Storage is QUEUE_BYTES behind
        const ready = await Promise.race([writer.ready.then(() => true, () => false), sleep(STALL_MS).then(() => false)]);
        if (ready && storing) writer.write(r.value).catch((e) => stop(e));
        else stop(new Error("Cache Storage stopped taking the download"));
      }
      c.enqueue(r.value);
    },
    cancel(reason) {
      stop(reason);
      return reader.cancel(reason);
    },
  });
  return new Response(pageBody, { status: net.status, statusText: net.statusText, headers });
}

/** Wraps window.fetch for `files` (page-relative names); `sources` records where each came from. */
export function storeWhileLoading(version: string, files: string[], packs: string[], sources: Record<string, Source>): void {
  if (!("caches" in window)) return;
  const plain = window.fetch.bind(window);
  window.fetch = async (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
    const raw = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    const url = new URL(raw, window.location.href);
    const name = url.pathname.split("/").pop() || "";
    if (url.origin !== window.location.origin || url.search || !files.includes(name) || (init && init.method && init.method !== "GET")) {
      return plain(input, init);
    }
    const key = new URL(name, window.location.href).href;
    let cache: Cache | null = null;
    try {
      cache = await caches.open(cacheName(version));
      const hit = await cache.match(key);
      if (hit) {
        sources[name] = "cache";
        return hit;
      }
    } catch (e) {
      console.warn("Cache Storage unavailable:", e);
      cache = null;
    }
    // revalidate: GitHub Pages sends max-age=600 and the HTTP cache may hold the previous release
    const net = await plain(key, { cache: "no-cache", credentials: "same-origin" });
    sources[name] = "network";
    if (!cache || !net.ok || net.status !== 200 || !net.body) return net;
    return teeIntoCache(net, cache, key, name, packs);
  };
}
