// The page's questions to its loader worker, and the watch over it: a phone short of memory can end a
// page's worker without any event, and a promise nobody settles would leave the player waiting for good
// ("다시 시도" asks for a file that is already "on its way"). While an answer is due the worker is pinged;
// one that stays silent is replaced and asked again.

export interface WorkerLike {
  postMessage(message: unknown): void;
  terminate(): void;
  onmessage: ((e: MessageEvent) => void) | null;
  onerror: ((e: ErrorEvent) => void) | null;
}
export interface AskOptions {
  onProgress?: (loaded: number, total: number) => void;
  signal?: AbortSignal;
}
export type Asker = <T>(message: object, opt?: AskOptions) => Promise<T>;
interface Pending extends AskOptions {
  message: object;
  tries: number;
  resolve: (v: any) => void;
  reject: (e: Error) => void;
}

const BEAT_MS = 5000;
const DEAF = 3;    // pings without any word from the worker before it counts as gone (a tab that slept has one)
const TRIES = 3;   // workers a question is put to

/** `make` starts a worker (the first one now: what it throws is the caller's); `note` gets what it says that answers no question ({type: "warn" | "stored"}).
 *  `page`: the window; while it is put away (the back/forward cache) there is no worker, which would keep the lock
 *  of the file it is storing: the next page of the game could then not store that one (web/src/files.ts claim). */
export function startCalls(make: () => WorkerLike, note: (m: any) => void, { beatMs = BEAT_MS, page }: { beatMs?: number; page?: EventTarget } = {}): Asker {
  const pending = new Map<number, Pending>();
  let next = 0;
  let silent = 0;
  let beat: ReturnType<typeof setInterval> | null = null;
  let away = false;                            // put away; what is pending is asked again afterwards
  let worker: WorkerLike | null = start();   // null: gone, and nobody has asked since

  function start(): WorkerLike {
    const w = make();
    w.onmessage = (e) => {
      if (w !== worker) return;
      silent = 0;
      const m = e.data;
      if (m.type === "pong") return;
      const job = pending.get(m.id);
      if (m.id === undefined) note(m);
      else if (!job) return;
      else if (m.type === "progress") job.onProgress?.(m.loaded, m.total);
      else {
        pending.delete(m.id);
        rest();
        if (m.type === "done") job.resolve(m.value);
        else job.reject(new Error(m.message));
      }
    };
    w.onerror = (e) => { if (w === worker) lost(e.message || "it failed"); };
    return w;
  }

  function lost(why: string): void {
    note({ type: "warn", message: `loader worker lost: ${why}` });
    worker?.terminate();
    worker = null;
    silent = 0;
    for (const [id, job] of [...pending]) {
      if (!job.signal?.aborted && ++job.tries <= TRIES && send({ id, ...job.message })) continue;
      pending.delete(id);
      job.reject(new Error(job.signal?.aborted ? "cancelled" : `loader worker: ${why}`));
    }
    rest();
  }

  page?.addEventListener("pagehide", () => {
    worker?.terminate();
    worker = null;
    away = true;
  });
  page?.addEventListener("pageshow", back);
  /** (Also at the next question or beat: not every pagehide is followed by a pageshow.) */
  function back(): void {
    if (!away) return;
    away = false;
    silent = 0;
    for (const [id, job] of [...pending]) {
      if (!job.signal?.aborted && send({ id, ...job.message })) continue;
      pending.delete(id);
      job.reject(new Error(job.signal?.aborted ? "cancelled" : "loader worker: none can be started"));
    }
    rest();
  }

  /** false when no worker can be had. */
  function send(message: object): boolean {
    try {
      worker = worker || start();
    } catch {
      return false;
    }
    worker.postMessage(message);
    return true;
  }

  function rest(): void {
    if (pending.size > 0 || beat === null) return;
    clearInterval(beat);
    beat = null;
  }

  return <T>(message: object, opt: AskOptions = {}) => new Promise<T>((resolve, reject) => {
    back();
    const id = next++;
    pending.set(id, { message, tries: 1, resolve, reject, ...opt });
    opt.signal?.addEventListener("abort", () => {
      back();
      if (pending.has(id)) send({ type: "cancel", target: id });
    }, { once: true });
    if (!send({ id, ...message })) {
      pending.delete(id);
      return reject(new Error("loader worker: none can be started"));
    }
    if (beat !== null) return;
    silent = 0;
    beat = setInterval(() => {
      back();
      if (silent >= DEAF) return lost("no answer");
      silent++;
      send({ type: "ping" });
    }, beatMs);
  });
}
