// The engine (index.wasm) and the pack for offline starts. A dedicated worker (loader.worker.ts)
// downloads each once, storing the same chunks in this build's Cache Storage (exolens-<version>), or
// reads them from there, and hands the page one ArrayBuffer per file. Storing a pack first removes
// every other pack from Cache Storage (one pack per device).
// Not the service worker: Chrome ends its events after 5 minutes, which killed slow pack downloads.
// Not the page's main thread: the game loop starves the storing there.
// Only this build's cache is read, so a page of a new release never runs an older engine or pack,
// whatever service worker controls it (web/pwa/sw.js leaves these files alone).
import LoaderWorker from "./loader.worker.ts?worker&inline";

export type Source = "cache" | "network";
export interface Loaded {
  buffer: ArrayBuffer;
  source: Source;
}
export interface Loader {
  get(name: string, size: number): Promise<Loaded>;
}

export const cacheName = (version: string) => `exolens-${version}`;

/** A loader, or null where workers or Cache Storage are missing (the engine then loads as usual). */
export function startLoader(version: string, packs: string[], onProgress: (name: string, loaded: number, total: number) => void): Loader | null {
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
        worker.postMessage({ id, url: new URL(name, window.location.href).href, cacheName: cacheName(version), name, packs, size });
      });
    },
  };
}
