// The page's side of the file loader: the engine, the core pack and the add-on packs of this build, by
// the content names its index.html gives (tools/web/finish_web.py) — so it never runs another build's
// files, whatever service worker or HTTP cache answers, and a file two releases share is kept.
// The work happens in a dedicated worker (loader.worker.ts, files.ts); where workers are missing the
// same code runs on the page.
import { createFiles, type FileSpec, type GetOptions, type Got, type Source } from "./files.ts";
import LoaderWorker from "./loader.worker.ts?worker&inline";

export type { FileSpec, Got, Source };
export interface Loader {
  get(file: FileSpec, opt: GetOptions): Promise<Got>;
  stored(urls: string[]): Promise<string[]>;
  prune(keepUrls: string[]): Promise<number>;
}

/** The big files, by content name, across releases (web/pwa/sw.js keeps this cache). */
export const FILES_CACHE = "exolens-files";

/** `store`: keep the files in Cache Storage (false: &store=0, memory comparisons). `onStored`: a file is
 *  completely stored now. */
export function startLoader(store: boolean, onStored: (url: string) => void): Loader {
  const here = () => createFiles({
    caches: store && "caches" in window ? window.caches : null,
    fetch: window.fetch.bind(window),
    warn: (m) => console.warn(m),
    onStored,
  }, FILES_CACHE);
  if (!store || typeof Worker === "undefined") return here();
  let worker: Worker;
  try {
    worker = new LoaderWorker();
  } catch (e) {
    console.warn("loader worker unavailable:", e);
    return here();
  }
  let next = 0;
  type Pending = { resolve: (v: any) => void; reject: (e: Error) => void; onProgress?: GetOptions["onProgress"] };
  const pending = new Map<number, Pending>();
  worker.onmessage = (e: MessageEvent) => {
    const m = e.data;
    if (m.type === "warn") console.warn(m.message);
    else if (m.type === "stored") onStored(m.url);
    const job = pending.get(m.id);
    if (!job) return;
    if (m.type === "progress") job.onProgress?.(m.loaded, m.total);
    else {
      pending.delete(m.id);
      if (m.type === "done") job.resolve(m.value);
      else job.reject(new Error(m.message));
    }
  };
  worker.onerror = (e) => {
    for (const job of pending.values()) job.reject(new Error(e.message || "loader worker failed"));
    pending.clear();
  };
  const ask = <T>(msg: object, onProgress?: GetOptions["onProgress"]) => new Promise<T>((resolve, reject) => {
    const id = next++;
    pending.set(id, { resolve, reject, onProgress });
    worker.postMessage({ id, ...msg });
  });
  return {
    get: (file, opt) => ask<Got>({ type: "get", file, deliver: opt.deliver, protect: opt.protect || [] }, opt.onProgress),
    stored: (urls) => ask<string[]>({ type: "stored", urls }),
    prune: (urls) => ask<number>({ type: "prune", urls }),
  };
}
