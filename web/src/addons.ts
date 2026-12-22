// The add-on packs (a planet's maps, a creature, a sector's sky, the city, the ship) after the core pack
// has started: which are there, fetching one now, fetching the rest ahead. The game asks through
// window.__exolens_packs (game/scripts/planet_packs.gd); the browser tests use the same object.
//
//   request   the player needs it: fetched at once, decoded and put into the engine's file system, where
//             the game mounts it (a pack cannot be unmounted, so only what a visited planet needs)
//   want      fetched ahead, one at a time, into Cache Storage only: no memory, no work for the page
//
// Fetching ahead starts when nothing is being waited for, stops while the player waits for something,
// and does not happen with the browser's data saver on, on a 2G or 3G link, without Cache Storage or
// once the device has no space left.
import type { FileSpec, Loader } from "./store";

export interface PackFile {
  file: string;
  size: number;   // raw bytes
  gz: number;     // as shipped
}
export interface AddonManifest {
  addons: Record<string, PackFile>;
  planets: Record<string, string[]>;
  ship: string[];
}
/** idle: not here · loading: on its way for the player · ready: in the engine's file system, to be
 *  mounted · mounted · error: could not be fetched (request it again) */
export type AddonState = "idle" | "loading" | "ready" | "mounted" | "error";
interface Entry {
  state: AddonState;
  stored: boolean;
  loaded: number;
  total: number;
  error: string;
  net: number;
}
interface Copier {
  copyToFS(path: string, buffer: ArrayBuffer): void;
}

const DIR = "/packs/";
export const fileOf = (f: PackFile): FileSpec => ({ name: f.file, url: new URL(f.file, window.location.href).href, size: f.size, gz: f.gz });

/** A planet by name, or "ship": what has to be mounted for it. */
export function packsFor(m: AddonManifest, id: string): string[] {
  return id === "ship" ? m.ship : m.planets[id] || [];
}

/** The planet this page will most likely land on first: ?planet=, the one the game noted at the last
 *  landing (exolens-planet), the newest save the page mirrors; a first visit starts on Nova Terra. ""
 *  when there is a save it cannot read: the game says, once it runs. */
export async function likelyStart(m: AddonManifest): Promise<string> {
  const known = (p: unknown) => (typeof p === "string" && m.planets[p] ? p : "");
  const asked = known(new URLSearchParams(window.location.search).get("planet"));
  if (asked) return asked;
  try {
    const noted = known(window.localStorage.getItem("exolens-planet"));
    if (noted) return noted;
    let best = "";
    let at = -1;
    for (let i = 0; i < window.localStorage.length; i++) {
      const key = window.localStorage.key(i) || "";
      if (!key.startsWith("exolens-save:")) continue;
      const save = JSON.parse(window.localStorage.getItem(key) || "null");
      const when = Number(save?.saved_at) || 0;
      if (known(save?.current_planet) && when > at) [best, at] = [save.current_planet, when];
    }
    if (best) return best;
  } catch {
    // no storage, or a save that is not JSON
  }
  try {
    const dbs = await window.indexedDB.databases();
    if (dbs.some((d) => (d.name || "").includes("userfs"))) return "";   // has played before v4.8
  } catch {
    // Firefox before 126: no databases()
  }
  return known("novaterra");
}

export function startAddons(manifest: AddonManifest, kind: string, loader: Loader, core: string[], engine: Promise<Copier>) {
  const entries: Record<string, Entry> = {};
  for (const name of Object.keys(manifest.addons)) entries[name] = { state: "idle", stored: false, loaded: 0, total: manifest.addons[name].gz, error: "", net: 0 };
  const byUrl = new Map(Object.keys(manifest.addons).map((n) => [fileOf(manifest.addons[n]).url, n]));
  const running = new Map<string, Promise<void>>();
  let order: string[] = [];         // packs to fetch ahead, first first
  let ahead: { name: string; stop: AbortController } | null = null;   // the one on its way
  const missed: Record<string, number> = {};   // how often one the player got past the store could not be stored
  let held = true;                  // until the engine and the core pack are here
  let stopped = "";                 // why nothing is fetched ahead any more

  const path = (name: string) => `${DIR}${name}.pck`;
  /** What must stay on the device when space runs out: the engine, the core pack, what is mounted or asked for. */
  const protect = () => core.concat(Object.keys(entries).filter((n) => entries[n].state !== "idle" && entries[n].state !== "error").map((n) => fileOf(manifest.addons[n]).url));
  const track = (e: Entry) => (loaded: number, total: number) => {
    e.loaded = loaded;
    e.total = total;
  };

  async function bring(name: string): Promise<void> {
    const e = entries[name];
    e.state = "loading";
    e.error = "";
    try {
      const got = await loader.get(fileOf(manifest.addons[name]), { deliver: true, protect: protect(), onProgress: track(e) });
      e.net += got.net;
      if (got.source === "cache") e.stored = true;
      (await engine).copyToFS(path(name), got.buffer!);
      e.loaded = e.total;
      e.state = "ready";
    } catch (err) {
      e.state = "error";
      e.loaded = 0;
      e.error = err instanceof Error ? err.message : String(err);
      throw err;
    }
  }

  function fetchPack(name: string): Promise<void> {
    const e = entries[name];
    if (!e) return Promise.reject(new Error(`no pack ${name}`));
    if (e.state === "ready" || e.state === "mounted") return Promise.resolve();
    let p = running.get(name);
    if (!p) {
      // The link is the player's now. The same pack on its way ahead is asked for anew, from its last whole
      // part on: that download may be stalled, and would keep the player for all its tries.
      if (ahead && (ahead.name === name || !e.stored)) ahead.stop.abort();
      p = bring(name).finally(() => {
        running.delete(name);
        pump();
      });
      running.set(name, p);
    }
    return p;
  }

  const link = () => (navigator as Navigator & { connection?: { saveData?: boolean; effectiveType?: string } }).connection;
  /** Why nothing is fetched ahead now ("" when it may be). */
  function resting(): string {
    if (stopped) return stopped;
    if (held) return "starting";
    if (running.size > 0) return "the player waits";
    if (!navigator.onLine) return "offline";
    const c = link();
    if (c?.saveData) return "data saver";
    if (/2g|3g/.test(c?.effectiveType || "")) return `a ${c!.effectiveType} link`;
    return "";
  }

  /** The next one to fetch ahead. A pack that is in the game but not in the store comes first, and once
   *  more after all the others: the player's download goes past the store while a file is locked, and the
   *  page before this one, reloaded while it fetched ahead, keeps its lock for some seconds. */
  function nextAhead(): string | undefined {
    const unkept = (tries: number) => Object.keys(entries).find((n) => {
      const e = entries[n];
      return (e.state === "ready" || e.state === "mounted") && !e.stored && (missed[n] || 0) === tries;
    });
    return unkept(0) || order.find((n) => entries[n].state === "idle" && !entries[n].stored) || unkept(1);
  }

  function pump(): void {
    if (ahead !== null || resting()) return;
    const name = nextAhead();
    if (!name) return;
    const e = entries[name];
    const stop = new AbortController();
    ahead = { name, stop };
    const progress = track(e);
    const here = e.state !== "idle";
    loader.get(fileOf(manifest.addons[name]), { deliver: false, protect: protect(), signal: stop.signal,
      onProgress: here ? undefined : (n, t) => { if (!stop.signal.aborted) progress(n, t); } }).then((got) => {
      e.net += got.net;
      e.stored = true;
      return true;
    }, (err) => {
      if (e.state === "idle") e.loaded = 0;
      if (stop.signal.aborted) return navigator.onLine;   // (it keeps its place in the order)
      if (here) missed[name] = (missed[name] || 0) + 1;
      const why = err instanceof Error ? err.message : String(err);
      if (/not stored/.test(why)) stopped = why;       // no space, or no store: what is needed still comes
      order = order.filter((n) => n !== name);         // gone from the server, the link broke, another tab has it
      return navigator.onLine;
    }).then((on) => {
      ahead = null;
      if (on) pump();
    });
  }
  window.addEventListener("online", () => pump());
  /** Which packs are on the device (another tab may have stored some). */
  async function look(): Promise<void> {
    for (const url of await loader.stored([...byUrl.keys()]).catch(() => [] as string[])) entries[byUrl.get(url)!].stored = true;
  }
  window.addEventListener("offline", () => look());

  const quiet = (p: Promise<unknown>) => p.catch((e) => console.warn(`pack: ${e instanceof Error ? e.message : e}`));
  /** The planet the player lands on first, then the ship of the first warp (that one only stored ahead,
   *  like the other planets, with the data saver on). */
  async function start(planet: string): Promise<void> {
    await Promise.all(packsFor(manifest, planet).map((n) => quiet(fetchPack(n))));
    if (!link()?.saveData) await Promise.all(packsFor(manifest, "ship").map((n) => quiet(fetchPack(n))));
  }

  const api = {
    split: true,
    kind,
    manifest,
    state: entries,
    /** What the game's gate shows: "", "<planet> waits", or "<planet> offline | gone | network" (the
     *  browser tests read it). */
    gate: "",
    /** Fetches a pack into the engine's file system; rejects when it cannot. */
    fetch: fetchPack,
    /** The same for the game (a comma-separated list): starts, and the game reads status(). */
    request(names: string): void {
      for (const n of names.split(",")) if (n) fetchPack(n).catch((e) => console.warn(`pack ${n}: ${e instanceof Error ? e.message : e}`));
    },
    /** Packs to fetch ahead, first first (replaces the list before). */
    want(names: string): void {
      order = [...new Set(names.split(",").filter((n) => entries[n]))];
      pump();
    },
    /** Where the game stands with these packs, as JSON: all "ready" or "mounted", the bytes, the first
     *  error, and whether they are all on this device already. */
    status(names: string): string {
      const list = names.split(",").filter((n) => n);
      const es = list.map((n) => entries[n]).filter((e) => e);
      const here = (e: Entry) => e.state === "ready" || e.state === "mounted";
      return JSON.stringify({
        ready: es.length === list.length && es.every(here),
        stored: es.length === list.length && es.every((e) => here(e) || e.stored),
        loaded: es.reduce((a, e) => a + e.loaded, 0),
        total: es.reduce((a, e) => a + e.total, 0),
        error: es.map((e) => (e.state === "error" ? e.error : "")).find((t) => t) || "",
        online: navigator.onLine,
      });
    },
    path,
    mounted(name: string): void {
      if (entries[name]) entries[name].state = "mounted";
    },
    /** It arrived but the game could not mount it (and deleted the file): the next request fetches it anew,
     *  past the stored copy, which holds the same bytes, unless that is all there is. */
    unmountable(name: string): void {
      const e = entries[name];
      if (!e) return;
      [e.state, e.loaded] = ["idle", 0];
      if (!navigator.onLine) return;
      e.stored = false;
      loader.drop([fileOf(manifest.addons[name]).url]).catch(() => {});
    },
    /** The player landed: packs that came for a planet not chosen after all ("ready", never mounted, not
     *  in `names`), as a comma-separated list. They are not here any more: the game deletes the files (a
     *  phone needs the memory; Cache Storage still has them). */
    spare(names: string): string {
      const keep = names.split(",");
      const out = Object.keys(entries).filter((n) => entries[n].state === "ready" && !keep.includes(n));
      for (const n of out) [entries[n].state, entries[n].loaded] = ["idle", 0];
      return out.join(",");
    },
    /** The game knows its first planet (the save's, the one asked for): right, whatever was guessed. */
    start(planet: string): void {
      start(planet);
    },
    /** The planet of a landing: this device's next visit fetches it first (likelyStart). */
    note(planet: string): void {
      try {
        window.localStorage.setItem("exolens-planet", planet);
      } catch {
        // no storage: the next visit guesses
      }
    },
    resting,
    next: () => ({ ahead: ahead && ahead.name, order: order.filter((n) => entries[n].state === "idle" && !entries[n].stored) }),
  };

  return {
    api,
    onStored(url: string): void {
      const name = byUrl.get(url);
      if (name) entries[name].stored = true;
    },
    /** The engine and the core pack are here: the likely first planet and the ship, then what was wanted. */
    async begin(): Promise<void> {
      await look();
      held = false;
      const first = await likelyStart(manifest);
      if (first) await start(first);
      pump();
    },
  };
}
