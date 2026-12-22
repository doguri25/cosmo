// Service worker (web/pwa/sw.js, filled in by tools/web/finish_web.py) and build info.
// The worker serves the small shell files offline; the page stores the engine and the pack itself
// (store.ts), so the engine never waits for a worker and never gets files of another build from one.

import type { PackFile } from "./addons";
import { FILES_CACHE } from "./files.ts";

export interface BuildInfo {
  version: string;
  /** the engine and the packs under their content names, gzipped (tools/web/finish_web.py) */
  engine: PackFile;
  packs: Record<"desktop" | "mobile", PackFile & { addons: Record<string, PackFile> }>;
  /** what has to be mounted, besides the core pack, to land on a planet and to warp */
  planets: Record<string, string[]>;
  ship: string[];
  /** v4.9: the shader sources of a first visit (gl/recipes.ts), made into programs while the rest downloads */
  shaders?: Record<"desktop" | "mobile", PackFile>;
}

export function readBuildInfo(): BuildInfo | null {
  try {
    const el = document.getElementById("exo-build");
    const info = JSON.parse(el?.textContent || "null");
    if (info && typeof info.version === "string" && info.version !== "dev" && info.packs) return info as BuildInfo;
  } catch {
    // no build info: a plain Godot export of the shell
  }
  return null;
}

/** Whether build a ("4.10.0-<hash>") is of a later version than build b. */
const newer = (a: string, b: string) => {
  const [x, y] = [a, b].map((v) => v.split("-")[0].split(".").map(Number));
  const i = x.findIndex((n, k) => n !== y[k]);
  return i >= 0 && x[i] > y[i];
};

/** The engine and the packs an offline start still needs of an older build (v4.8 opened once and closed at
 *  once left the old shell without its pack): none once this build's service worker has stored the new
 *  shell. A worker that never gets that far must not let the files of build after build pile up, so it is
 *  only what the shell that would start names (its worker is the active one), in its index.html. null: that
 *  shell cannot be read (before v4.4 it does not name its engine), or a newer build's is here too. */
export async function offlineNeeds(version: string): Promise<string[] | null> {
  const mine = `exolens-${version}`;
  const index = new URL("index.html", window.location.href).href;
  let older: string[];
  try {
    older = (await caches.keys()).filter((n) => n.startsWith("exolens-") && n !== FILES_CACHE && n !== mine);
    // this page is the old one, out of its worker's cache: the newer build's files are not its to sweep
    if (older.some((n) => newer(n.slice("exolens-".length), version))) return null;
    if (older.length === 0 || (await caches.match(index, { cacheName: mine }))) return [];
  } catch {
    return [];   // no Cache Storage: nothing to keep
  }
  try {
    const active = (await navigator.serviceWorker.getRegistration())?.active?.scriptURL;
    const running = active && `exolens-${new URL(active).searchParams.get("v")}`;
    const names: string[] = [];
    for (const cacheName of running && older.includes(running) ? [running] : older) {
      const page = await caches.match(index, { cacheName });
      if (!page) continue;   // a worker that could not finish installing leaves an empty cache
      const info = JSON.parse(/<script id="exo-build"[^>]*>(.*?)<\/script>/s.exec(await page.text())![1]) as BuildInfo;
      names.push(info.engine.file, ...Object.values(info.packs).flatMap((p) => [p.file, ...Object.values(p.addons || {}).map((f) => f.file)]));
    }
    return names.length ? names.map((n) => new URL(n, index).href) : null;
  } catch {
    return null;
  }
}

export type WorkerState = "registered" | "unsupported" | "disabled" | "error";

const supported = () => "serviceWorker" in navigator && window.isSecureContext;
const disabled = () => new URLSearchParams(window.location.search).get("sw") === "0";
export const usesServiceWorker = () => supported() && !disabled();

/** Registers sw.js?v=<build> (a new release is a new script URL, so it installs on the next visit). */
export async function startServiceWorker(version: string): Promise<WorkerState> {
  if (!supported()) return "unsupported";
  if (disabled()) return "disabled";
  try {
    const url = `sw.js?v=${encodeURIComponent(version)}`;
    await navigator.serviceWorker.register(url, { scope: "./", updateViaCache: "none" });
    return "registered";
  } catch (e) {
    console.warn("service worker not registered:", e);
    return "error";
  }
}
