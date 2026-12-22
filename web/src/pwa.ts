// Service worker (web/pwa/sw.js, filled in by tools/web/finish_web.py) and build info.
// The worker serves the small shell files offline; the page stores the engine and the pack itself
// (store.ts), so the engine never waits for a worker and never gets files of another build from one.

import type { PackFile } from "./addons";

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

export type WorkerState = "registered" | "unsupported" | "disabled" | "error";

/** Registers sw.js?v=<build> (a new release is a new script URL, so it installs on the next visit). */
export async function startServiceWorker(version: string): Promise<WorkerState> {
  if (!("serviceWorker" in navigator) || !window.isSecureContext) return "unsupported";
  if (new URLSearchParams(window.location.search).get("sw") === "0") return "disabled";
  try {
    const url = `sw.js?v=${encodeURIComponent(version)}`;
    await navigator.serviceWorker.register(url, { scope: "./", updateViaCache: "none" });
    return "registered";
  } catch (e) {
    console.warn("service worker not registered:", e);
    return "error";
  }
}
