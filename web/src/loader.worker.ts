// Dedicated worker (web/src/store.ts starts it): downloads the engine (index.<hash>.wasm) and the pack,
// or reads them from Cache Storage, and hands each to the page as one transferred ArrayBuffer.
// Why a worker of the page: a service worker's events end after 5 minutes in Chrome (a slow link
// never finishes a 170-250 MB pack), and on the page's main thread the game loop starves the storing
// (measured: Cache Storage never finished while the engine ran).
// Stored in 8 MB parts (<name>?part=<i>) plus, last, an index entry under the file's own URL: one
// cache.put of a 170 MB body held a second full copy in memory while it was written (measured +167
// MB peak); a part holds 8 MB. A file without its index entry counts as not stored.
// v4.4 (#6): the files ship under content names (tools/web/finish_web.py) and live in one cache,
// exolens-files, across releases: a release with the same engine keeps its stored 40 MB copy. A file
// that is stored drops every other file of its kind (one engine, one pack per device). When storing
// fails part way (a full phone: QuotaExceededError) the parts already written are removed at once:
// they would hold the space the game's saves (IndexedDB, same quota) need.
/// <reference lib="webworker" />

interface Job {
  id: number;
  url: string;
  cacheName: string;
  name: string;
  kind: "wasm" | "pck";
  size: number;
}

const PART = 8 * 1024 * 1024;
const ATTEMPTS = 4;
const STORE_WAIT_MS = 15000; // after the download, storing gets this long to catch up, then is dropped
const INDEX_TYPE = "application/x-exolens-parts+json";
const post = (msg: unknown, transfer: Transferable[] = []) => (self as unknown as DedicatedWorkerGlobalScope).postMessage(msg, transfer);
const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
const partUrl = (url: string, i: number) => `${url}?part=${i}`;
const sameFile = (a: string, b: string) => new URL(a).pathname === new URL(b).pathname;

/** Removes a file (its index entry and every part) from one cache. */
async function forget(cache: Cache, url: string): Promise<void> {
  for (const req of await cache.keys()) if (sameFile(req.url, url)) await cache.delete(req);
}

/** Every other stored file of this kind (an older engine, another pack) in every exolens-* cache. */
async function dropOthers(job: Job): Promise<void> {
  const keep = new URL(job.url).pathname;
  for (const k of await caches.keys()) {
    if (!k.startsWith("exolens-")) continue;
    const c = await caches.open(k);
    for (const req of await c.keys()) {
      const path = new URL(req.url).pathname;
      if (path !== keep && path.endsWith(`.${job.kind}`)) await c.delete(req);
    }
  }
}

/** The stored file, or null if it is not (completely) stored. */
async function readStored(cache: Cache, job: Job): Promise<ArrayBuffer | null> {
  const index = await cache.match(job.url);
  if (!index) return null;
  if (index.headers.get("Content-Type") !== INDEX_TYPE) {
    await forget(cache, job.url);   // not ours (an older layout): download again
    return null;
  }
  const { parts, size } = (await index.json()) as { parts: number; size: number };
  const out = new Uint8Array(size);
  let at = 0;
  for (let i = 0; i < parts; i++) {
    const part = await cache.match(partUrl(job.url, i));
    if (!part) {
      await forget(cache, job.url);
      return null;
    }
    // straight into the result, chunk by chunk (a whole part as its own buffer is garbage to collect)
    const reader = part.body!.getReader();
    for (;;) {
      const r = await reader.read();
      if (r.done) break;
      if (at + r.value.length > size) {
        await forget(cache, job.url);
        return null;
      }
      out.set(r.value, at);
      at += r.value.length;
    }
  }
  if (at !== size) {
    await forget(cache, job.url);
    return null;
  }
  return out.buffer;
}

// v4.4: files are stored one after another, in the order their responses arrive (the downloads still
// run together; the engine is asked for first). Interleaved parts of the engine and the pack shared a
// nearly full phone's quota, so the engine (the one that fits) could be refused for the pack's parts
// and downloaded again on every visit. A file that does not fit gives up and frees its parts before
// the next one stores.
let storeQueue: Promise<void> = Promise.resolve();

async function download(job: Job, cache: Cache | null): Promise<ArrayBuffer> {
  const res = await fetch(job.url, { cache: "no-cache", credentials: "same-origin" });
  if (!res.ok || !res.body) throw new Error(`${job.name}: HTTP ${res.status}`);
  let release = () => {};
  let turn: Promise<void> = Promise.resolve();
  if (cache) {
    turn = storeQueue;
    storeQueue = new Promise<void>((r) => (release = r));
  }
  let chain: Promise<void> = Promise.resolve();
  try {
    return await downloadAndStore(job, cache, res, turn, (c) => (chain = c));
  } finally {
    // the next file stores once this one's storing has settled (or was dropped as too slow)
    Promise.race([chain.catch(() => {}), sleep(STORE_WAIT_MS)]).then(() => release());
  }
}

async function downloadAndStore(job: Job, cache: Cache | null, res: Response, turn: Promise<void>, track: (c: Promise<void>) => void): Promise<ArrayBuffer> {
  if (!res.body) throw new Error(`${job.name}: no body`);
  // the build knows the exact size; Content-Length is the compressed size when the server gzips
  const total = job.size || Number(res.headers.get("content-length")) || 0;
  let out = new Uint8Array(total || 16 * 1024 * 1024);
  let loaded = 0;
  // storing runs one part behind the download, one put at a time
  let storing = !!cache;
  let stored = 0;   // bytes handed to cache.put
  let chain: Promise<void> = turn;
  const give_up = (e: unknown) => {
    if (!storing) return;
    storing = false;
    post({ id: job.id, type: "warn", message: `${job.name} not stored: ${e}` });
    // the parts written so far would hold the space (and count as nothing without their index)
    if (cache) chain = chain.catch(() => {}).then(() => forget(cache, job.url)).catch(() => {});
  };
  if (cache) {
    chain = chain.then(async () => {
      await forget(cache, job.url);
      await dropOthers(job);   // first free the space of the file this one replaces
    }).catch(give_up);
  }
  const storeUpTo = (end: number) => {
    while (storing && cache && end - stored >= PART) {
      const from = stored;
      const i = from / PART;
      stored += PART;
      chain = chain.then(async () => {
        if (!storing) return;
        await cache.put(partUrl(job.url, i), new Response(out.slice(from, from + PART)));
      }).catch(give_up);
    }
  };
  const reader = res.body.getReader();
  let lastPost = 0;
  for (;;) {
    const r = await reader.read();
    if (r.done) break;
    const chunk = r.value;
    if (loaded + chunk.length > out.length) {
      const grown = new Uint8Array(Math.max(out.length * 2, loaded + chunk.length));
      grown.set(out.subarray(0, loaded));
      out = grown;
    }
    out.set(chunk, loaded);
    loaded += chunk.length;
    storeUpTo(loaded);
    const now = Date.now();
    if (now - lastPost > 100) {
      lastPost = now;
      post({ id: job.id, type: "progress", loaded, total: Math.max(total, loaded) });
    }
  }
  if (loaded !== out.length) out = out.slice(0, loaded);
  if (cache && storing) {
    // the last, short part and then the index entry that makes the file count as stored
    const from = stored;
    const parts = Math.ceil(loaded / PART);
    chain = chain.then(async () => {
      if (!storing) return;
      if (from < loaded) await cache.put(partUrl(job.url, from / PART), new Response(out.slice(from, loaded)));
      await cache.put(job.url, new Response(JSON.stringify({ parts, size: loaded }), { headers: { "Content-Type": INDEX_TYPE } }));
    }).catch(give_up);
  }
  if (cache) {
    // the buffer goes to the page next: storing (or cleaning up after it) must be done with it first
    const done = await Promise.race([chain.then(() => true), sleep(STORE_WAIT_MS).then(() => false)]);
    if (!done) {
      give_up("Cache Storage too slow");
      await Promise.race([chain, sleep(2000)]);
    }
  }
  track(chain);
  return out.buffer;
}

self.onmessage = async (e: MessageEvent<Job>) => {
  const job = e.data;
  try {
    let cache: Cache | null = null;
    try {
      cache = await caches.open(job.cacheName);
      const buffer = await readStored(cache, job);
      if (buffer) {
        post({ id: job.id, type: "done", source: "cache", buffer }, [buffer]);
        dropOthers(job).catch(() => {});   // an older engine or another pack left behind
        return;
      }
    } catch (err) {
      post({ id: job.id, type: "warn", message: `Cache Storage unavailable: ${err}` });
      cache = null;
    }
    for (let attempt = 1; ; attempt++) {
      try {
        const buffer = await download(job, cache);
        post({ id: job.id, type: "done", source: "network", buffer }, [buffer]);
        return;
      } catch (err) {
        // a missing file is not a bad link: this page is older than the server (the shell reloads)
        if (attempt >= ATTEMPTS || /HTTP 404/.test(String(err))) throw err;
        await sleep(1000);
      }
    }
  } catch (err) {
    post({ id: job.id, type: "error", message: `${job.name}: ${err instanceof Error ? err.message : err}` });
  }
};
