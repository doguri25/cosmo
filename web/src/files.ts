// The big files of a build (the engine, the core pack, the add-on packs): downloaded once, kept in
// Cache Storage, handed over as one raw ArrayBuffer each. Runs in a worker of the page
// (loader.worker.ts); tools/web/files.test.mjs runs the same code under Node.
//
// Every file ships gzipped (<name>.<hash>.wasm.gz / .pck.gz). A host may send it as it is, or with
// "Content-Encoding: gzip", and then the browser has already undone it: the first two bytes tell
// (1f 8b). What arrives is what is stored, and decoding happens on the way to the page, chunk by chunk
// into a buffer of the final size: the packed and the raw copy of a file are never both whole in memory
// (a phone has the raw core pack, the engine's memory and the page to hold already).
//
// Stored in 8 MB parts (<url>?part=<i>) and, last, an index entry under the file's own URL: a file
// without its index entry counts as not stored. One cache.put of a whole pack held a second copy of it
// in memory while it was written (v4.3: +167 MB at the peak).
// v4.4 (#6): the files are named after their content and live in one cache (exolens-files) across
// releases: a file the new release still has is not downloaded again. prune() removes every other one.
// When the space runs out: a file the player needs now pushes out add-ons of other planets; a file
// fetched ahead gives up. Either way the parts written so far are removed at once: they would hold the
// space the game's saves (IndexedDB, the same quota) need.

export interface FileSpec {
  name: string;   // for messages and progress
  url: string;    // absolute
  size: number;   // raw bytes
  gz: number;     // bytes as shipped
}
export type Source = "cache" | "network";
export interface Got {
  buffer: ArrayBuffer | null;   // null when only storing was asked for
  source: Source;
  net: number;                  // bytes that came over the network
}
export interface GetOptions {
  deliver: boolean;             // hand over the raw bytes (false: only see to it that the file is stored)
  protect?: string[];           // URLs that must stay when space runs out
  onProgress?: (loaded: number, total: number) => void;
}
export interface Env {
  caches: CacheStorage | null;
  fetch: typeof fetch;
  estimate?: () => Promise<{ quota?: number; usage?: number }>;
  warn?: (message: string) => void;
  onStored?: (url: string) => void;
  part?: number;
  storeWaitMs?: number;
  stallMs?: number;
  retryMs?: number;
}

const PART = 8 * 1024 * 1024;
const MAX_PENDING = 3;          // parts waiting for Cache Storage before the download waits for it
const ATTEMPTS = 4;
const STORE_WAIT_MS = 15000;    // Cache Storage gets this long to take a part, then the file is not stored
const STALL_MS = 30000;         // a connection that sends nothing for this long is dropped and tried again
const HEADROOM = 40 * 1024 * 1024;   // left free by what is fetched ahead: the saves share the quota
const INDEX_TYPE = "application/x-exolens-parts+json";
const BIG = /\.(wasm|pck)(\.gz)?$/;

const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
const partUrl = (url: string, i: number) => `${url}?part=${i}`;
const pathOf = (url: string) => new URL(url).pathname;
const isGzip = (b: Uint8Array) => b.length >= 2 && b[0] === 0x1f && b[1] === 0x8b;
const isMissing = (e: unknown) => /HTTP 404/.test(String(e));

export function createFiles(env: Env, cacheName: string) {
  const PART_BYTES = env.part || PART;
  const storeWait = env.storeWaitMs ?? STORE_WAIT_MS;
  const stallMs = env.stallMs ?? STALL_MS;
  const warn = env.warn || (() => {});
  const busy = new Map<string, Promise<unknown>>();   // url -> what is being done with that file now

  // Files are stored one after another, in the order their first part is full or they are here (the
  // downloads still run together, and a small file does not wait behind one that has only begun). Interleaved parts of two files shared a nearly full phone's quota (v4.4), so the engine,
  // which fits, could be refused for the pack's parts and downloaded again on every visit.
  let storeQueue: Promise<unknown> = Promise.resolve();
  let hungUntil = 0;   // Cache Storage has just not answered for one file: the files behind it give up too

  async function openCache(): Promise<Cache | null> {
    if (!env.caches) return null;
    try {
      return await env.caches.open(cacheName);
    } catch (e) {
      warn(`Cache Storage unavailable: ${e}`);
      return null;
    }
  }

  /** Removes a file (its index entry first, then every part). */
  async function forget(cache: Cache, url: string): Promise<void> {
    await cache.delete(url);
    for (const req of await cache.keys()) if (pathOf(req.url) === pathOf(url)) await cache.delete(req);
  }

  /** The index entry of a stored file: how many parts, how many bytes. */
  async function indexOf(cache: Cache, url: string): Promise<{ parts: number; size: number } | null> {
    const hit = await cache.match(url);
    if (!hit || hit.headers.get("Content-Type") !== INDEX_TYPE) return null;
    return (await hit.json()) as { parts: number; size: number };
  }

  async function* storedChunks(cache: Cache, spec: FileSpec, parts: number): AsyncGenerator<Uint8Array> {
    for (let i = 0; i < parts; i++) {
      const part = await cache.match(partUrl(spec.url, i));
      if (!part || !part.body) throw new Error(`${spec.name}: part ${i} is gone`);
      const reader = part.body.getReader();
      for (;;) {
        const r = await reader.read();
        if (r.done) break;
        yield r.value;
      }
    }
  }

  /** The raw bytes of a file from its chunks, gzipped or not. */
  async function collect(chunks: AsyncIterable<Uint8Array>, spec: FileSpec): Promise<ArrayBuffer> {
    const out = new Uint8Array(spec.size);
    let at = 0;
    const put = (c: Uint8Array) => {
      if (at + c.length > out.length) throw new Error(`${spec.name}: longer than ${spec.size} bytes`);
      out.set(c, at);
      at += c.length;
    };
    let head: Uint8Array | null = new Uint8Array(0);   // until two bytes tell what it is
    let writer: WritableStreamDefaultWriter<any> | null = null;
    let drained: Promise<void> | null = null;
    const feed = async (c: Uint8Array) => {
      if (writer) await writer.write(c);   // resolves once decoded: the download waits for the decoder
      else put(c);
    };
    try {
      for await (const c of chunks) {
        if (head === null) {
          await feed(c);
          continue;
        }
        const joined: Uint8Array = head.length ? new Uint8Array(head.length + c.length) : c;
        if (head.length) {
          joined.set(head);
          joined.set(c, head.length);
        }
        if (joined.length < 2) {
          head = joined;
          continue;
        }
        head = null;
        if (isGzip(joined)) {
          const ds = new DecompressionStream("gzip");
          writer = ds.writable.getWriter();
          drained = (async () => {
            const reader = ds.readable.getReader();
            for (;;) {
              const r = await reader.read();
              if (r.done) return;
              put(r.value);
            }
          })();
          drained.catch(() => {});   // (reported below, or by the write that fails with it)
        }
        await feed(joined);
      }
      if (head) put(head);
      if (writer) {
        await writer.close();
        await drained;
      }
    } catch (e) {
      writer?.abort(e).catch(() => {});
      if (drained) await drained;   // a bad stream: its own error says more than the write's
      throw e;
    }
    if (at !== spec.size) throw new Error(`${spec.name}: ${at} of ${spec.size} bytes`);
    return out.buffer;
  }

  /** Makes room by dropping one stored add-on that is not protected; false when there is none left. */
  async function dropOne(cache: Cache, spec: FileSpec, protect: string[]): Promise<boolean> {
    const keep = new Set([spec.url, ...protect].map(pathOf));
    for (const req of await cache.keys()) {
      const url = new URL(req.url);
      if (!url.search && !keep.has(url.pathname) && !busy.has(req.url)) {
        await forget(cache, req.url);
        warn(`${url.pathname.split("/").pop()} removed from the store: no space for ${spec.name}`);
        return true;
      }
    }
    return false;
  }

  /** Stores a file as it arrives. */
  function storing(cache: Cache, spec: FileSpec, needed: boolean, protect: string[]) {
    let release = () => {};
    let chain: Promise<void> = Promise.resolve();
    let begun = false;     // has a place in storeQueue
    let waiting = false;   // for the files before it: their downloads may take long, that is no slow store
    let part = new Uint8Array(Math.min(PART_BYTES, spec.gz || PART_BYTES));
    let fill = 0;
    let count = 0;
    let bytes = 0;
    let pending = 0;
    let dead: unknown = null;
    let freed = () => {};
    const giveUp = (e: unknown) => {
      if (dead !== null) return;
      dead = e || "stopped";
      freed();
    };
    const put = async (url: string, make: () => Response) => {
      for (;;) {
        try {
          return await cache.put(url, make());
        } catch (e) {
          if (!needed || !(await dropOne(cache, spec, protect))) throw e;
        }
      }
    };
    const queue = (work: () => Promise<unknown>) => {
      pending++;
      chain = chain.then(async () => {
        if (dead === null) await work();
      }).catch(giveUp).then(() => {
        pending--;
        freed();
      });
    };
    const begin = () => {
      if (begun) return;
      begun = waiting = true;
      const before = storeQueue;
      // (one that gives up before its turn does not let the next past the ones before it)
      storeQueue = Promise.all([before, new Promise<void>((r) => (release = r))]);
      chain = before.then(() => {
        waiting = false;
        if (Date.now() < hungUntil) giveUp("Cache Storage too slow");
        freed();
      });
      queue(() => forget(cache, spec.url));   // parts of an earlier try
    };
    const flush = () => {
      begin();
      const i = count++;
      const data = fill === part.length ? part : part.slice(0, fill);
      part = new Uint8Array(0);
      fill = 0;
      queue(() => put(partUrl(spec.url, i), () => new Response(data)));
    };
    /** Waits until fewer than `most` parts are on their way (or gives the storing up). */
    const settle = async (most: number) => {
      while (dead === null && pending > most) {
        if (waiting) {
          await new Promise<void>((r) => (freed = r));
          continue;
        }
        const before = pending;
        const moved = await Promise.race([new Promise<boolean>((r) => (freed = () => r(true))), sleep(storeWait).then(() => false)]);
        if (!moved && pending >= before) {
          hungUntil = Date.now() + storeWait;
          giveUp("Cache Storage too slow");
          release();
        }
      }
    };
    const end = async (): Promise<boolean> => {
      const ok = dead === null;
      if (!ok) {
        warn(`${spec.name} not stored: ${dead}`);
        await Promise.race([chain, sleep(storeWait)]);
        await Promise.race([forget(cache, spec.url).catch(() => {}), sleep(storeWait)]);
      }
      release();
      return ok;
    };
    return {
      async add(c: Uint8Array): Promise<void> {
        bytes += c.length;
        for (let at = 0; at < c.length && dead === null; ) {
          if (part.length === 0) part = new Uint8Array(PART_BYTES);
          const n = Math.min(part.length - fill, c.length - at);
          part.set(c.subarray(at, at + n), fill);
          fill += n;
          at += n;
          if (fill === part.length) flush();
        }
        if (pending > MAX_PENDING) await settle(MAX_PENDING);
      },
      /** The last part and the index entry; true once the file counts as stored. */
      async finish(): Promise<boolean> {
        begin();
        if (fill > 0) flush();
        const parts = count;
        queue(() => put(spec.url, () => new Response(JSON.stringify({ parts, size: bytes }), { headers: { "Content-Type": INDEX_TYPE } })));
        await settle(0);
        const ok = await end();
        if (ok) env.onStored?.(spec.url);
        return ok;
      },
      async abandon(why: unknown): Promise<void> {
        giveUp(why);
        await end();
      },
      failed: () => dead,
    };
  }

  async function download(spec: FileSpec, cache: Cache | null, opt: GetOptions): Promise<{ got: Got; stored: Promise<boolean> }> {
    const abort = new AbortController();
    const alive = async <T>(p: Promise<T>): Promise<T> => {
      let timer: ReturnType<typeof setTimeout> | undefined;
      try {
        return await Promise.race([p, new Promise<never>((_, no) => {
          timer = setTimeout(() => {
            no(new Error(`${spec.name}: no data for ${Math.round(stallMs / 1000)} s`));
            abort.abort();
          }, stallMs);
        })]);
      } finally {
        clearTimeout(timer);
      }
    };
    const res = await alive(env.fetch(spec.url, { cache: "no-cache", credentials: "same-origin", signal: abort.signal }));
    if (!res.ok || !res.body) throw new Error(`${spec.name}: HTTP ${res.status}`);
    const store = cache ? storing(cache, spec, opt.deliver, opt.protect || []) : null;
    let net = 0;
    let total = spec.gz;
    const body = res.body;
    async function* chunks(): AsyncGenerator<Uint8Array> {
      const reader = body.getReader();
      for (;;) {
        const r = await alive(reader.read());
        if (r.done) return;
        // the host undid the gzip itself: what arrives is the raw file
        if (net === 0 && r.value.length >= 2 && !isGzip(r.value)) total = spec.size;
        net += r.value.length;
        opt.onProgress?.(Math.min(net, total), total);
        if (store) {
          await store.add(r.value);
          if (!opt.deliver && store.failed() !== null) throw new Error(`${spec.name} not stored: ${store.failed()}`);
        }
        yield r.value;
      }
    }
    try {
      let buffer: ArrayBuffer | null = null;
      if (opt.deliver) {
        buffer = await collect(chunks(), spec);
      } else {
        for await (const _ of chunks()) { /* stored on the way */ }
        if (net !== spec.gz && net !== spec.size) throw new Error(`${spec.name}: ${net} of ${spec.gz} bytes`);
      }
      return { got: { buffer, source: "network", net }, stored: store ? store.finish() : Promise.resolve(false) };
    } catch (e) {
      abort.abort();
      await store?.abandon(e);
      throw e;
    }
  }

  async function fetchOne(spec: FileSpec, opt: GetOptions, hold: (p: Promise<unknown>) => void): Promise<Got> {
    const cache = await openCache();
    if (cache) {
      try {
        const index = await indexOf(cache, spec.url);
        if (index && !opt.deliver) return { buffer: null, source: "cache", net: 0 };
        if (index) return { buffer: await collect(storedChunks(cache, spec, index.parts), spec), source: "cache", net: 0 };
      } catch (e) {
        warn(`${spec.name}: the stored copy is broken (${e})`);
        await forget(cache, spec.url).catch(() => {});
      }
    }
    if (!opt.deliver) {
      if (!cache) throw new Error(`${spec.name} not stored: no Cache Storage`);
      const e = await env.estimate?.().catch(() => null);
      if (e && e.quota && e.quota - (e.usage || 0) < spec.gz + HEADROOM) throw new Error(`${spec.name} not stored: not enough space`);
    }
    for (let attempt = 1; ; attempt++) {
      try {
        const { got, stored } = await download(spec, cache, opt);
        if (!opt.deliver && !(await stored)) throw new Error(`${spec.name} not stored`);
        hold(stored);   // the file goes to the page now, the last parts to the store behind it
        return got;
      } catch (e) {
        // a missing file is not a bad link: this page is older than the server; one that does not fit
        // does not fit better the second time
        if (attempt >= ATTEMPTS || isMissing(e) || / not stored/.test(String(e))) throw e;
        await sleep(env.retryMs ?? 1000);
      }
    }
  }

  return {
    /** The file, from the store or the network (stored on the way). One thing at a time per file: a
     *  file asked for while it is being fetched ahead comes from the store right after. */
    async get(spec: FileSpec, opt: GetOptions): Promise<Got> {
      while (busy.has(spec.url)) await busy.get(spec.url);
      let held: Promise<unknown> = Promise.resolve();
      const work = fetchOne(spec, opt, (p) => (held = p));
      const mine = work.catch(() => {}).then(() => held).catch(() => {});
      busy.set(spec.url, mine);
      mine.then(() => { if (busy.get(spec.url) === mine) busy.delete(spec.url); });
      return work;
    },

    /** Which of these files are stored. */
    async stored(urls: string[]): Promise<string[]> {
      const cache = await openCache();
      if (!cache) return [];
      const have = new Set((await cache.keys()).filter((r) => !new URL(r.url).search).map((r) => pathOf(r.url)));
      return urls.filter((u) => have.has(pathOf(u)));
    },

    /** Removes every big file this build does not name (an older engine, v4.7's one big pack, the other
     *  kind of pack) from every exolens-* cache, and parts of files that never got their index entry. */
    async prune(keepUrls: string[]): Promise<number> {
      if (!env.caches) return 0;
      const keep = new Set(keepUrls.map(pathOf));
      let gone = 0;
      for (const name of await env.caches.keys()) {
        if (!name.startsWith("exolens-")) continue;
        const cache = await env.caches.open(name);
        const reqs = await cache.keys();
        const whole = new Set(reqs.filter((r) => !new URL(r.url).search).map((r) => pathOf(r.url)));
        for (const req of reqs) {
          const url = new URL(req.url);
          if (!BIG.test(url.pathname)) continue;   // the shell's own small files are the service worker's
          const being = [...busy.keys()].some((u) => pathOf(u) === url.pathname);
          if (!being && (!keep.has(url.pathname) || !whole.has(url.pathname) || name !== cacheName)) {
            if (await cache.delete(req)) gone++;
          }
        }
      }
      return gone;
    },
  };
}

export type Files = ReturnType<typeof createFiles>;
