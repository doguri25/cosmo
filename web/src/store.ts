// The engine (index.<hash>.wasm) and the pack for offline starts. A dedicated worker
// (loader.worker.ts) downloads each once, storing the same chunks in Cache Storage (exolens-files), or
// reads them from there, and hands the page one ArrayBuffer per file. Storing a file first removes
// every other file of its kind (one engine and one pack per device).
// Not the service worker: Chrome ends its events after 5 minutes, which killed slow pack downloads.
// Not the page's main thread: the game loop starves the storing there.
// v4.4 (#6): the files are named after their content (tools/web/finish_web.py) and the page asks only
// for the names its index.html gives, so it never runs another build's engine or pack, whatever
// service worker or HTTP cache answers; an unchanged engine keeps its stored copy across releases.
import LoaderWorker from "./loader.worker.ts?worker&inline";

export type Source = "cache" | "network";
export interface Loaded {
  buffer: ArrayBuffer;
  source: Source;
}
export interface Loader {
  get(name: string, size: number): Promise<Loaded>;
}

/** The engine and the pack, by content name, across releases (web/pwa/sw.js keeps this cache). */
export const FILES_CACHE = "exolens-files";

/** A loader, or null where workers or Cache Storage are missing (the engine then loads as usual). */
export function startLoader(onProgress: (name: string, loaded: number, total: number) => void): Loader | null {
  if (!("caches" in window) || typeof Worker === "undefined") return null;
  let worker: Worker;
  try {
    worker = new LoaderWorker();
  } catch (e) {
    console.warn("loader worker unavailable:", e);
    return null;
  }
  let next = 0;
  const pending = new Map<number, { name: string; resolve: (l: Loaded) => void; reject: (e: Error) => void }>();
  worker.onmessage = (e: MessageEvent) => {
    const m = e.data;
    const job = pending.get(m.id);
    if (!job) return;
    if (m.type === "progress") onProgress(job.name, m.loaded, m.total);
    else if (m.type === "warn") console.warn(m.message);
    else if (m.type === "done") {
      pending.delete(m.id);
      onProgress(job.name, m.buffer.byteLength, m.buffer.byteLength);
      job.resolve({ buffer: m.buffer, source: m.source });
    } else if (m.type === "error") {
      pending.delete(m.id);
      job.reject(new Error(m.message));
    }
  };
  worker.onerror = (e) => {
    for (const job of pending.values()) job.reject(new Error(e.message || "loader worker failed"));
    pending.clear();
  };
  return {
    get(name: string, size: number): Promise<Loaded> {
      const id = next++;
      return new Promise<Loaded>((resolve, reject) => {
        pending.set(id, { name, resolve, reject });
        const kind = name.endsWith(".wasm") ? "wasm" : "pck";
        worker.postMessage({ id, url: new URL(name, window.location.href).href, cacheName: FILES_CACHE, name, kind, size });
      });
    },
  };
}
