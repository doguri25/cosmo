// Dedicated worker (web/src/store.ts starts it) around files.ts: downloads the engine and the packs, or
// reads them from Cache Storage, and hands each to the page as one transferred ArrayBuffer.
// Why a worker of the page: a service worker's events end after 5 minutes in Chrome (a slow link
// never finishes a large pack), and on the page's main thread the game loop starves the storing
// (measured: Cache Storage never finished while the engine ran); a file fetched ahead while the player
// walks around costs the game no frame here.
/// <reference lib="webworker" />
import { createFiles, FILES_CACHE, type FileSpec } from "./files.ts";

export type Ask =
  | { id: number; type: "get"; file: FileSpec; deliver: boolean; protect: string[] }
  | { id: number; type: "stored" | "keep" | "drop"; urls: string[] }
  | { id: number; type: "prune"; urls: string[]; older: string[] }
  | { type: "cancel"; target: number }
  | { type: "ping" };

const post = (msg: unknown, transfer: Transferable[] = []) => (self as unknown as DedicatedWorkerGlobalScope).postMessage(msg, transfer);
const files = createFiles({
  caches: "caches" in self ? self.caches : null,
  fetch: (...a) => fetch(...a),
  estimate: self.navigator.storage?.estimate ? () => self.navigator.storage.estimate() : undefined,
  locks: self.navigator.locks,
  warn: (message) => post({ type: "warn", message }),
  onStored: (url) => post({ type: "stored", url }),
}, FILES_CACHE);
const stops = new Map<number, AbortController>();   // by question, while it is being answered

self.onmessage = async (e: MessageEvent<Ask>) => {
  const ask = e.data;
  if (ask.type === "ping") return post({ type: "pong" });
  if (ask.type === "cancel") return stops.get(ask.target)?.abort();
  try {
    if (ask.type === "get") {
      const stop = new AbortController();
      stops.set(ask.id, stop);
      let last = 0;
      const got = await files.get(ask.file, {
        deliver: ask.deliver,
        protect: ask.protect,
        signal: stop.signal,
        onProgress: (loaded, total) => {
          const now = Date.now();
          if (now - last < 100 && loaded < total) return;
          last = now;
          post({ id: ask.id, type: "progress", loaded, total });
        },
      });
      post({ id: ask.id, type: "done", value: got }, got.buffer ? [got.buffer] : []);
    } else {
      post({ id: ask.id, type: "done", value: await (ask.type === "prune" ? files.prune(ask.urls, ask.older) : files[ask.type](ask.urls)) });
    }
  } catch (err) {
    post({ id: ask.id, type: "error", message: err instanceof Error ? err.message : String(err) });
  } finally {
    stops.delete(ask.id);
  }
};
