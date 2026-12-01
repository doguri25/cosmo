// Dedicated worker (web/src/store.ts starts it): downloads the engine (index.wasm) and the pack, or
// reads them from this build's Cache Storage, and hands each to the page as one transferred
// ArrayBuffer. While downloading it stores the same chunks in Cache Storage.
// Why a worker of the page: a service worker's events end after 5 minutes in Chrome (a slow link
// never finishes a 170-250 MB pack), and on the page's main thread the game loop starves the
// storing (measured: Cache Storage never finished while the engine ran).
/// <reference lib="webworker" />

interface Job {
  id: number;
  url: string;
  cacheName: string;
  name: string;
  packs: string[];
  size: number;
}

const QUEUE_BYTES = 16 * 1024 * 1024; // Cache Storage may fall this far behind before the download waits
const STALL_MS = 15000; // then storing (not the game) is dropped if it makes no progress
const ATTEMPTS = 4;
const post = (msg: unknown, transfer: Transferable[] = []) => (self as unknown as DedicatedWorkerGlobalScope).postMessage(msg, transfer);
const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

async function dropOtherPacks(job: Job): Promise<void> {
  for (const k of await caches.keys()) {
    if (!k.startsWith("exolens-")) continue;
    const c = await caches.open(k);
    for (const p of job.packs) if (p !== job.name) await c.delete(new URL(p, job.url).href);
  }
}

async function download(job: Job, cache: Cache | null): Promise<ArrayBuffer> {
  const res = await fetch(job.url, { cache: "no-cache", credentials: "same-origin" });
  if (!res.ok || !res.body) throw new Error(`${job.name}: HTTP ${res.status}`);
  const total = Number(res.headers.get("content-length")) || job.size || 0;
  let out = new Uint8Array(total || 16 * 1024 * 1024);
  let loaded = 0;
  let writer: WritableStreamDefaultWriter<Uint8Array> | null = null;
  let storing = !!cache;
  const stop = (why: unknown) => {
    if (!storing) return;
    storing = false;
    writer?.abort(why).catch(() => {});
  };
  if (cache) {
    const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>({}, new ByteLengthQueuingStrategy({ highWaterMark: QUEUE_BYTES }));
    writer = writable.getWriter();
    const headers = new Headers(res.headers);
    (async () => {
      if (job.packs.includes(job.name)) await dropOtherPacks(job);
      await cache.put(job.url, new Response(readable, { status: 200, headers }));
    })().catch((e) => {
      stop(e);
      post({ id: job.id, type: "warn", message: `${job.name} not stored for offline use: ${e}` });
    });
  }
  const reader = res.body.getReader();
  let lastPost = 0;
  for (;;) {
    let r: ReadableStreamReadResult<Uint8Array>;
    try {
      r = await reader.read();
    } catch (e) {
      stop(e);
      throw e;
    }
    if (r.done) break;
    const chunk = r.value;
    if (loaded + chunk.length > out.length) {
      const grown = new Uint8Array(Math.max(out.length * 2, loaded + chunk.length));
      grown.set(out.subarray(0, loaded));
      out = grown;
    }
    out.set(chunk, loaded);
    loaded += chunk.length;
    if (storing && writer) {
      const ready = await Promise.race([writer.ready.then(() => true, () => false), sleep(STALL_MS).then(() => false)]);
      if (ready && storing) writer.write(chunk).catch((e) => stop(e));
      else stop(new Error("Cache Storage stopped taking the download"));
    }
    const now = Date.now();
    if (now - lastPost > 100) {
      lastPost = now;
      post({ id: job.id, type: "progress", loaded, total });
    }
  }
  if (storing && writer) {
    storing = false;
    writer.close().catch(() => {});
  }
  return loaded === out.length ? out.buffer : out.slice(0, loaded).buffer;
}

self.onmessage = async (e: MessageEvent<Job>) => {
  const job = e.data;
  try {
    let cache: Cache | null = null;
    try {
      cache = await caches.open(job.cacheName);
      const hit = await cache.match(job.url);
      if (hit) {
        const buffer = await hit.arrayBuffer();
        post({ id: job.id, type: "done", source: "cache", buffer }, [buffer]);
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
        if (attempt >= ATTEMPTS) throw err;
        await sleep(1000);
      }
    }
  } catch (err) {
    post({ id: job.id, type: "error", message: `${job.name}: ${err instanceof Error ? err.message : err}` });
  }
};
