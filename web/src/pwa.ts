// Service worker (web/pwa/sw.js, filled in by tools/web/finish_web.py) and build info.
// The page waits until the worker of its own build controls it before the engine downloads anything,
// so the wasm and the chosen pack go through the worker (stored on first use) and a page of a new
// release never gets files of the old one from the old worker's cache.

export interface BuildInfo {
  version: string;
  packs: Record<"desktop" | "mobile", { file: string; size: number }>;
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

export type WorkerState = "controlled" | "timeout" | "unsupported" | "disabled" | "error";

function controlledBy(version: string): boolean {
  const c = navigator.serviceWorker.controller;
  return !!c && new URL(c.scriptURL).searchParams.get("v") === version;
}

export async function startServiceWorker(version: string, timeoutMs: number): Promise<WorkerState> {
  if (!("serviceWorker" in navigator) || !window.isSecureContext) return "unsupported";
  if (new URLSearchParams(window.location.search).get("sw") === "0") return "disabled";
  const ready = new Promise<WorkerState>((resolve) => {
    if (controlledBy(version)) {
      resolve("controlled");
      return;
    }
    navigator.serviceWorker.addEventListener("controllerchange", () => {
      if (controlledBy(version)) resolve("controlled");
    });
  });
  try {
    const url = `sw.js?v=${encodeURIComponent(version)}`;
    await navigator.serviceWorker.register(url, { scope: "./", updateViaCache: "none" });
  } catch (e) {
    console.warn("service worker not registered:", e);
    return "error";
  }
  const timeout = new Promise<WorkerState>((resolve) => window.setTimeout(() => resolve("timeout"), timeoutMs));
  return Promise.race([ready, timeout]);
}
