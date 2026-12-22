// Service worker (web/pwa/sw.js, filled in by tools/web/finish_web.py) and build info.
// The worker serves the small shell files offline; the page stores the engine and the pack itself
// (store.ts), so the engine never waits for a worker and never gets files of another build from one.

import type { PackFile } from "./addons";
import { FILES_CACHE } from "./store";

export interface BuildInfo {
  version: string;
  /** the engine and the packs under their content names, gzipped (tools/web/finish_web.py) */
  engine: PackFile;
  packs: Record<"desktop" | "mobile", PackFile & { addons: Record<string, PackFile> }>;
  /** what has to be mounted, besides the core pack, to land on a planet and to warp */
  planets: Record<string, string[]>;
  ship: string[];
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

/** False while an offline start would still show an older build's shell: its engine and packs are worth
 *  keeping until this build's service worker has stored the new one (v4.8 opened once and closed at once
 *  left the old shell without its pack). */
export async function shellIsCurrent(version: string): Promise<boolean> {
  try {
    const mine = `exolens-${version}`;
    const older = (await caches.keys()).some((n) => n.startsWith("exolens-") && n !== FILES_CACHE && n !== mine);
    return !older || (await caches.match(new URL("index.html", window.location.href).href, { cacheName: mine })) !== undefined;
  } catch {
    return true;   // no Cache Storage: nothing to keep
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
