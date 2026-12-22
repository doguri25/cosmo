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
// v4.8.1: a download that is cut off (the link, a file called off, a page that went away) keeps its whole
// parts, and the rest is asked for with a Range request: from the byte reached in the same visit, from the
// last whole part in a later one. The names say what is in a file, so parts of it never belong to another
// version; an answer that does not go on exactly there (a server without Range sends the whole file)
// starts the file over: two answers that do not fit are never put together.

/** The big files' cache, across releases (web/pwa/sw.js keeps it). */
export const FILES_CACHE = "exolens-files";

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
  signal?: AbortSignal;         // stops it: the promise rejects ("cancelled"), its whole parts stay
}
export interface Env {
  caches: CacheStorage | null;
  fetch: typeof fetch;
  estimate?: () => Promise<{ quota?: number; usage?: number }>;
  warn?: (message: string) => void;
  onStored?: (url: string) => void;
  /** navigator.locks: only one tab at a time writes or removes a file (without it, parts are counted) */
  locks?: Pick<LockManager, "request">;
  part?: number;
  storeWaitMs?: number;
  stallMs?: number;
  retryMs?: number;
}

interface InCache {
  url: string;
  index: boolean;
  parts: Set<string>;   // "?part=0" ...
}
/** The whole parts of a file that is not complete. */
interface Begun {
  parts: number;
  bytes: number;
}
interface Link {
  res: Response;
  stop: AbortController;
}
/** The link broke: what has come so far is good. */
class Cut extends Error {}
/** The server's answer cannot follow what is here: the file starts over (with `link`, when that is the
 *  whole file from its first byte). */
class StartOver extends Error {
  link: Link | null;
  constructor(message: string, link: Link | null = null) {
    super(message);
    this.link = link;
  }
}

const PART = 8 * 1024 * 1024;
const MAX_PENDING = 3;          // parts waiting for Cache Storage before the download waits for it
const ATTEMPTS = 4;
const STORE_WAIT_MS = 15000;    // Cache Storage gets this long to take a part, then the file is not stored
const STALL_MS = 30000;         // a connection that sends nothing for this long is dropped and tried again
const HEADROOM = 40 * 1024 * 1024;   // left free by what is fetched ahead: the saves share the quota
const CANCELLED = "cancelled";
const NOTHING: Begun = { parts: 0, bytes: 0 };
const INDEX_TYPE = "application/x-exolens-parts+json";
const BIG = /\.(wasm|pck)(\.gz)?$/;

const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
const partUrl = (url: string, i: number) => `${url}?part=${i}`;
const pathOf = (url: string) => new URL(url).pathname;
const isGzip = (b: Uint8Array) => b.length >= 2 && b[0] === 0x1f && b[1] === 0x8b;
const isMissing = (e: unknown) => /HTTP 404/.test(String(e));
const said = (e: unknown) => (e instanceof Error ? e.message : String(e));

export function createFiles(env: Env, cacheName: string) {
  const PART_BYTES = env.part || PART;
  const STEP = PART_BYTES / 8;   // a try that brings a file this much further is no failed one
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

  /** The right to write or remove a file, among all tabs of the game: a function that gives it back, null
   *  while another tab has it (nobody waits: a frozen tab would hold the player up). */
  function claim(url: string): Promise<(() => void) | null> {
    const locks = env.locks;
    if (!locks) return Promise.resolve(() => {});
    return new Promise((resolve) => {
      Promise.resolve(locks.request(`exolens-file:${pathOf(url)}`, { ifAvailable: true }, (lock) => {
        if (!lock) return resolve(null);
        return new Promise<void>((free) => resolve(free));
      })).catch(() => resolve(() => {}));   // (not allowed here: as without locks)
    });
  }

  /** The bytes the browser says are free here (no answer: plenty). */
  async function room(): Promise<number> {
    const e = await Promise.race([env.estimate?.().catch(() => null), sleep(storeWait)]);
    return e?.quota ? e.quota - (e.usage || 0) : Infinity;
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

  /** What of each file is in the cache: its index entry, its parts. */
  async function listing(cache: Cache): Promise<Map<string, InCache>> {
    const all = new Map<string, InCache>();
    for (const req of await cache.keys()) {
      const url = new URL(req.url);
      const e = all.get(url.pathname) || { url: url.origin + url.pathname, index: false, parts: new Set<string>() };
      all.set(url.pathname, e);
      if (url.search) e.parts.add(url.search);
      else e.index = true;
    }
    return all;
  }
  const allThere = (e: InCache | undefined, parts: number) =>
    parts === 0 || (e !== undefined && Array.from({ length: parts }, (_, i) => e.parts.has(`?part=${i}`)).every(Boolean));

  /** What an unfinished download left of a file: its whole parts from the first one on, when they are the
   *  file as shipped (a host may have undone the gzip: no Range request can go on from that). */
  async function begun(cache: Cache, spec: FileSpec): Promise<Begun> {
    let [parts, bytes] = [0, 0];
    for (;; parts++) {
      const part = await cache.match(partUrl(spec.url, parts));
      if (!part) break;
      const data = await part.blob();
      if (parts === 0 && !isGzip(new Uint8Array(await data.slice(0, 2).arrayBuffer()))) return NOTHING;
      bytes += data.size;
    }
    return bytes <= spec.gz ? { parts, bytes } : NOTHING;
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

  let mine: Set<string> | null = null;   // this build's files, once the page has said (keep, prune)

  /** Makes room by dropping something that is not protected: parts of an unfinished file first, then an
   *  older build's file, then one of this build's; false when there is none left. A file nobody waits for
   *  (`needed` false) pushes out no whole file of this build. */
  async function dropOne(cache: Cache, spec: FileSpec, needed: boolean, protect: string[]): Promise<boolean> {
    const keep = new Set([spec.url, ...protect].map(pathOf));
    const worth = (path: string, e: InCache) => (!e.index ? 0 : mine !== null && !mine.has(path) ? 1 : 2);
    const all = [...(await listing(cache))].filter(([path, e]) => !keep.has(path) && !busy.has(e.url))
      .map(([path, e]) => ({ e, worth: worth(path, e) })).filter((f) => needed || f.worth < 2).sort((a, b) => a.worth - b.worth);
    for (const { e } of all) {
      const free = await claim(e.url);
      if (!free) continue;
      try {
        if (!e.index && (await cache.match(e.url))) continue;   // (it has just been finished)
        await forget(cache, e.url);
      } finally {
        free();
      }
      warn(`${pathOf(e.url).split("/").pop()} removed from the store: no space for ${spec.name}`);
      return true;
    }
    return false;
  }

  /** Stores a file as it arrives, behind the parts of it that are here already. */
  function storing(cache: Cache, spec: FileSpec, needed: boolean, protect: string[], have: Begun) {
    let release = () => {};
    let chain: Promise<void> = Promise.resolve();
    let begun = false;     // has a place in storeQueue
    let waiting = false;   // for the files before it: their downloads may take long, that is no slow store
    let part = new Uint8Array(Math.min(PART_BYTES, spec.gz || PART_BYTES));
    let fill = 0;
    let count = have.parts;
    let bytes = have.bytes;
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
          if (!(await dropOne(cache, spec, needed, protect))) throw e;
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
      if (have.parts === 0) queue(() => forget(cache, spec.url));   // parts of no use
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
        const good = dead === CANCELLED || dead instanceof Cut;   // the parts are: the next try goes on from them
        if (!good && !(dead instanceof StartOver)) warn(`${spec.name} not stored: ${dead}`);
        // (waiting for the files before it, it has written nothing and will not)
        const still = waiting || (await Promise.race([chain.then(() => true), sleep(storeWait).then(() => false)]));
        if (!good || !still || (await room()) < HEADROOM) await Promise.race([forget(cache, spec.url).catch(() => {}), sleep(storeWait)]);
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
        queue(async () => {
          // (another tab, one without locks, may have cleared them away as leftovers)
          if (!allThere((await listing(cache)).get(pathOf(spec.url)), parts)) throw new Error("parts of it are gone");
          await put(spec.url, () => new Response(JSON.stringify({ parts, size: bytes }), { headers: { "Content-Type": INDEX_TYPE } }));
        });
        await settle(0);
        const ok = await end();
        if (ok) env.onStored?.(spec.url);
        return ok;
      },
      async abandon(why: unknown): Promise<void> {
        if (why instanceof Cut && !waiting) await settle(0);   // what has come is worth writing
        giveUp(why);
        await end();
      },
      stop: giveUp,
      failed: () => dead,
    };
  }

  /** How often a file is tried: ATTEMPTS times without getting further. (It counts from the furthest byte
   *  so far, so a server without Range, where every try begins at 0, has its end too.) */
  function patience(best: number) {
    let tries = 1;
    return {
      last: () => tries >= ATTEMPTS,
      /** After a try that ended at byte `at`: is there another one? */
      again(at: number): boolean {
        tries = at - best >= STEP ? 1 : tries + 1;
        best = Math.max(best, at);
        return tries <= ATTEMPTS;
      },
    };
  }

  /** Downloads a file behind what is here of it (`have`), going on where it was when the link breaks.
   *  `first`: an answer that is here already. Throws StartOver when only the whole file will do. */
  async function download(spec: FileSpec, cache: Cache | null, have: Begun, opt: GetOptions, tries: ReturnType<typeof patience>, first: Link | null): Promise<{ got: Got; stored: Promise<boolean> }> {
    let link = first;
    let store: ReturnType<typeof storing> | null = null;
    let waits: AbortController | null = null;   // the request on its way
    const cancelled = new Promise<never>((_, no) => opt.signal?.addEventListener("abort", () => {
      no(new Error(`${spec.name}: ${CANCELLED}`));
      waits?.abort();
      store?.stop(CANCELLED);
    }, { once: true }));
    cancelled.catch(() => {});
    /** Waits for the network, not for ever; whatever fails here is the link. */
    const alive = async <T>(p: Promise<T>, stop: AbortController): Promise<T> => {
      let timer: ReturnType<typeof setTimeout> | undefined;
      waits = stop;
      try {
        return await Promise.race([p.catch((e) => { throw new Cut(said(e)); }), cancelled, new Promise<never>((_, no) => {
          timer = setTimeout(() => {
            no(new Cut(`${spec.name}: no data for ${Math.round(stallMs / 1000)} s`));
            stop.abort();
          }, stallMs);
        })]);
      } finally {
        clearTimeout(timer);
      }
    };
    /** The file from byte `at` on. */
    const ask = async (at: number): Promise<Link> => {
      if (opt.signal?.aborted) return cancelled;
      const stop = new AbortController();
      // (the rest of a file past the HTTP cache, which may hold a piece of the cut answer)
      const res = await alive(env.fetch(spec.url, { cache: at > 0 ? "no-store" : "no-cache", credentials: "same-origin", signal: stop.signal,
        ...(at > 0 && { headers: { Range: `bytes=${at}-` } }) }), stop);
      const link = { res, stop };
      if (res.status === 200 && res.body) {
        if (at === 0) return link;
        throw new StartOver(`${spec.name}: the server sends whole files only`, link);
      }
      const range = /^bytes (\d+)-\d+\/(\d+)$/.exec(res.headers.get("Content-Range") || "");
      // (Content-Encoding: the browser would unzip a piece from the middle)
      if (at > 0 && res.status === 206 && res.body && range && Number(range[1]) === at && Number(range[2]) === spec.gz && !res.headers.get("Content-Encoding")) return link;
      stop.abort();
      if (res.status === 404) throw new Error(`${spec.name}: HTTP 404`);
      if (at > 0 && (res.status === 206 || res.status === 416)) throw new StartOver(`${spec.name}: HTTP ${res.status} does not go on from byte ${at}`);
      throw new Cut(`${spec.name}: HTTP ${res.status}`);
    };
    /** The last try to go on: where Range requests always fail (some proxy) the player would be shut out for
     *  good. When the server does send the file, one more request for the rest decides. */
    const askAgain = async (at: number): Promise<Link> => {
      const whole = await ask(0);
      try {
        const rest = await ask(at);
        whole.stop.abort();
        return rest;
      } catch (e) {
        if (e instanceof Cut) throw new StartOver(e.message, whole);
        whole.stop.abort();
        throw e;
      }
    };
    if (cache) store = storing(cache, spec, opt.deliver, opt.protect || [], have);
    let net = 0;
    let at = have.bytes;
    const head: number[] = at > 0 ? [0x1f, 0x8b] : [];   // the first two bytes
    async function* chunks(): AsyncGenerator<Uint8Array> {
      if (at > 0) {
        opt.onProgress?.(at, spec.gz);
        if (opt.deliver) yield* storedChunks(cache!, spec, have.parts);
      }
      // the host undid the gzip itself: what arrives is the raw file
      const raw = () => head.length === 2 && !isGzip(Uint8Array.from(head));
      const total = () => (raw() ? spec.size : spec.gz);
      while (at !== total()) {
        try {
          link = link || (await (at > 0 && tries.last() ? askAgain(at) : ask(at)));
          const { res, stop } = link;
          const reader = res.body!.getReader();
          const start = at;
          for (;;) {
            const r = await alive(reader.read(), stop);
            if (r.done) break;
            head.push(...r.value.subarray(0, 2 - head.length));
            at += r.value.length;
            net += r.value.length;
            opt.onProgress?.(Math.min(at, total()), total());
            if (store) {
              await store.add(r.value);
              if (!opt.deliver && store.failed() !== null) throw new Error(`${spec.name} not stored: ${store.failed()}`);
            }
            yield r.value;
          }
          if (at === total()) return;
          const short = `${spec.name}: ${at} of ${total()} bytes`;
          if (at < total() && (res.status === 206 || at - start < Number(res.headers.get("Content-Length")))) throw new Cut(short);
          // a whole answer of another length than the page was told: what it decodes to decides (collect)
          if (opt.deliver) return;
          throw new Error(short);
        } catch (e) {
          if (!(e instanceof Cut)) throw e;
          const more = tries.again(at);
          if (at > 0 && (raw() || head.length < 2)) throw more ? new StartOver(e.message) : new Error(e.message);
          if (!more) throw e;
          link = null;
          await Promise.race([sleep(env.retryMs ?? 1000), cancelled]);
        }
      }
    }
    try {
      let buffer: ArrayBuffer | null = null;
      if (opt.deliver) buffer = await collect(chunks(), spec);
      else for await (const _ of chunks()) { /* stored on the way */ }
      return { got: { buffer, source: net > 0 ? "network" : "cache", net }, stored: store ? store.finish() : Promise.resolve(false) };
    } catch (e) {
      link?.stop.abort();
      await store?.abandon(e);
      throw e;
    }
  }

  /** The file from Cache Storage; null when it is not there, or not whole. */
  async function fromStore(cache: Cache, spec: FileSpec, opt: GetOptions): Promise<Got | null> {
    try {
      const index = await indexOf(cache, spec.url);
      if (!index) return null;
      if (opt.deliver) return { buffer: await collect(storedChunks(cache, spec, index.parts), spec), source: "cache", net: 0 };
      if (!allThere((await listing(cache)).get(pathOf(spec.url)), index.parts)) throw new Error("parts of it are gone");
      return { buffer: null, source: "cache", net: 0 };
    } catch (e) {
      warn(`${spec.name}: the stored copy is broken (${e})`);
      await forget(cache, spec.url).catch(() => {});
      return null;
    }
  }

  async function fetchOne(spec: FileSpec, opt: GetOptions, hold: (p: Promise<unknown>) => void): Promise<Got> {
    const go = () => { if (opt.signal?.aborted) throw new Error(`${spec.name}: ${CANCELLED}`); };
    go();
    const cache = await openCache();
    const kept = cache && await fromStore(cache, spec, opt);
    if (kept) return kept;
    if (!opt.deliver && !cache) throw new Error(`${spec.name} not stored: no Cache Storage`);
    // while another tab stores this file, the player's download goes past the store
    const free = cache ? await claim(spec.url) : null;
    if (!free && !opt.deliver) throw new Error(`${spec.name}: another tab is fetching it`);
    let keeping: Promise<unknown> = Promise.resolve();
    try {
      const late = free && await fromStore(cache!, spec, opt);   // (that tab may just have finished)
      if (late) return late;
      let have = free ? await begun(cache!, spec).catch(() => NOTHING) : NOTHING;
      while (!opt.deliver && (await room()) < spec.gz - have.bytes + HEADROOM) {
        if (!(await dropOne(cache!, spec, false, opt.protect || []))) throw new Error(`${spec.name} not stored: not enough space`);
      }
      const tries = patience(have.bytes);
      for (let link: Link | null = null; ; ) {
        go();
        try {
          const { got, stored } = await download(spec, free ? cache : null, have, opt, tries, link);
          if (!opt.deliver && !(await stored)) throw new Error(`${spec.name} not stored`);
          keeping = stored;   // the file goes to the page now, the last parts to the store behind it
          return got;
        } catch (e) {
          // a missing file is not a bad link: this page is older than the server; one that does not fit
          // does not fit better the second time
          if (e instanceof Cut || isMissing(e) || opt.signal?.aborted || / not stored/.test(String(e))) throw e;
          have = NOTHING;
          link = e instanceof StartOver ? e.link : null;
          if (link) continue;
          if (!(e instanceof StartOver) && !tries.again(0)) throw e;   // (a StartOver follows a try that has been counted)
          await sleep(env.retryMs ?? 1000);
        }
      }
    } finally {
      hold(keeping.catch(() => {}).then(() => free?.()));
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
      const have = await listing(cache);
      const whole = await Promise.all(urls.map(async (u) => {
        const e = have.get(pathOf(u));
        if (!e?.index) return false;
        const index = await indexOf(cache, u).catch(() => null);
        return index !== null && allThere(e, index.parts);
      }));
      return urls.filter((_, i) => whole[i]);
    },

    /** Names this build's files: the others are the first to go when room is needed. */
    async keep(urls: string[]): Promise<void> {
      mine = new Set(urls.map(pathOf));
    },

    /** Removes stored files (a pack the engine cannot read). */
    async drop(urls: string[]): Promise<void> {
      const cache = await openCache();
      for (const url of cache ? urls : []) {
        while (busy.has(url)) await busy.get(url);   // (its last parts may still be on their way in)
        const free = await claim(url);
        if (free) await forget(cache!, url).finally(free);
      }
    },

    /** Removes every big file this build does not name (an older engine, v4.7's one big pack, the other
     *  kind of pack) from every exolens-* cache. Parts of this build's files that never got their index
     *  entry stay: the next download goes on from them. `older`: what an older shell still needs to start
     *  offline (pwa.ts offlineNeeds): whole files of it stay too. */
    async prune(keepUrls: string[], older: string[] = []): Promise<number> {
      const keep = (mine = new Set(keepUrls.map(pathOf)));
      const old = new Set(older.map(pathOf));
      if (!env.caches) return 0;
      let gone = 0;
      for (const name of await env.caches.keys()) {
        if (!name.startsWith("exolens-")) continue;
        const cache = await env.caches.open(name);
        for (const [path, e] of await listing(cache)) {
          if (!BIG.test(path) || (name === cacheName && keep.has(path)) || (e.index && old.has(path))) continue;   // the shell's own small files are the service worker's
          const free = await claim(e.url);   // (an older build may still run in another tab)
          if (!free) continue;
          try {
            for (const req of await cache.keys()) if (pathOf(req.url) === path && (await cache.delete(req))) gone++;
          } finally {
            free();
          }
        }
      }
      return gone;
    },
  };
}

export type Files = ReturnType<typeof createFiles>;
