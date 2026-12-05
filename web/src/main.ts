// Loading shell for the Godot web export: WebGL2 nebula + Canvas2D stars/ring, Godot boot,
// progress, a fade into the game, and a readable error card if anything fails.
// v4.3: picks the desktop or phone pack (packs.ts), keeps the canvas in the safe area (viewport.ts),
// stores the engine and the pack for offline starts as they download (store.ts) and registers the
// service worker for the shell files (pwa.ts).
import { loadFonts } from "./fonts";
import "./fonts/shell-ko.css";
import "./style.css";
import { startNebula } from "./nebula";
import { choosePack, deviceHints, isHandheld, probeTextures } from "./packs";
import { readBuildInfo, startServiceWorker } from "./pwa";
import { startStars } from "./stars";
import { startLoader, type Source } from "./store";
import { keepCanvasFitted } from "./viewport";

declare const Engine: any;
interface ShellInfo {
  progress: number;
  state: string;
  version?: string;
  engineFile?: string;
  pack?: string;
  packFile?: string;
  packReason?: string;
  worker?: string;
  sources?: Record<string, Source>;
}
declare global {
  interface Window {
    GODOT_CONFIG: Record<string, unknown>;
    GODOT_THREADS_ENABLED: boolean;
    __shellBooted?: boolean;
    __shellGL?: boolean;
    __shell?: ShellInfo;
    /** phone or tablet (packs.ts isHandheld): the game's InputMode takes its phone path from this */
    __exolens_handheld?: boolean;
  }
}

window.__shellBooted = true;
window.__exolens_handheld = isHandheld(deviceHints());
loadFonts();
const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;
const shell = $<HTMLDivElement>("shell");
const pctEl = $<HTMLSpanElement>("shell-pct");
const statusEl = $<HTMLParagraphElement>("shell-status");
const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const st = { progress: 0, indeterminate: true, state: "loading" };
const build = readBuildInfo();
const meta: Omit<ShellInfo, "progress" | "state"> = { version: build ? build.version : "dev" };
const publish = () => {
  window.__shell = { progress: st.progress, state: st.state, ...meta };
};
publish();
// before Godot reads the canvas size (canvas_resize_policy=0)
keepCanvasFitted($<HTMLCanvasElement>("canvas"), $("safe-probe"));

const stops: Array<() => void> = [];
try {
  stops.push(startNebula($<HTMLCanvasElement>("shell-gl"), () => st.progress, reduceMotion));
  window.__shellGL = true;
} catch (e) {
  console.warn("shell nebula disabled:", e);
  $<HTMLCanvasElement>("shell-gl").remove();
}
try {
  stops.push(startStars($<HTMLCanvasElement>("shell-2d"), $("shell-ring"), () => st.progress, () => st.indeterminate, reduceMotion));
} catch (e) {
  console.warn("shell stars disabled:", e);
}

let lastStatus = "";
let lastBucket = -1;
function setStatus(text: string) {
  if (text !== lastStatus) {
    statusEl.textContent = text;
    lastStatus = text;
  }
}

// the loader worker reports per file; the ring shows both together
const loadedBy: Record<string, number> = {};
const totals: Record<string, number> = {};
function onFileProgress(name: string, loaded: number, total: number) {
  loadedBy[name] = loaded;
  if (total > 0) totals[name] = total;
  const sum = (o: Record<string, number>) => Object.values(o).reduce((a, b) => a + b, 0);
  setProgress(sum(loadedBy), sum(totals));
}

function setProgress(current: number, total: number) {
  if (current > 0 && total > 0) {
    st.indeterminate = false;
    st.progress = Math.min(1, current / total);
    pctEl.textContent = String(Math.floor(st.progress * 100));
    const mb = (n: number) => (n / 1048576).toFixed(1);
    // the status line is a live region: update it in 10 % steps so screen readers are not flooded
    const bucket = Math.floor(st.progress * 10);
    if (bucket !== lastBucket) {
      lastBucket = bucket;
      setStatus(st.progress >= 1 ? "엔진 초기화 중…" : `엔진을 내려받는 중… ${mb(current)} / ${mb(total)} MB`);
    }
  } else {
    st.indeterminate = true;
  }
  publish();
}

function finish() {
  st.state = "ready";
  st.progress = 1;
  st.indeterminate = false;
  pctEl.textContent = "100";
  setStatus("준비 완료");
  publish();
  shell.classList.add("done");
  window.setTimeout(() => {
    stops.forEach((s) => s());
    shell.remove();
  }, reduceMotion ? 50 : 700);
}

function fail(err: unknown) {
  console.error(err);
  if (!shell.isConnected) {
    // the engine already started and the loader is gone: bring the card back on top
    shell.classList.remove("done");
    document.body.appendChild(shell);
  }
  st.state = "error";
  publish();
  const msg = err instanceof Error ? err.message : typeof err === "string" ? err : "알 수 없는 오류가 발생했습니다.";
  $("shell-notice-text").textContent = msg;
  $("shell-loader").hidden = true;
  $("shell-notice").hidden = false;
  $<HTMLButtonElement>("shell-retry").focus();
}
$<HTMLButtonElement>("shell-retry").addEventListener("click", () => window.location.reload());

async function boot() {
  if (typeof Engine === "undefined") {
    fail(new Error("엔진 스크립트를 불러오지 못했습니다. 네트워크를 확인하고 다시 시도해 주세요."));
    return;
  }
  const cfg = window.GODOT_CONFIG as Record<string, unknown> & { mainPack?: string; fileSizes?: Record<string, number> };
  const choice = choosePack(probeTextures(), deviceHints(), new URLSearchParams(window.location.search).get("pack"));
  const pack = build?.packs[choice.kind];
  if (pack) {
    cfg.mainPack = pack.file;
    cfg.fileSizes = { ...(cfg.fileSizes || {}), [pack.file]: pack.size }; // progress uses the chosen pack's size
  }
  meta.pack = pack ? choice.kind : "desktop";
  meta.packFile = cfg.mainPack || "index.pck";
  meta.packReason = choice.reason;
  publish();
  const engine = new Engine(cfg);
  const missing: string[] = Engine.getMissingFeatures({ threads: window.GODOT_THREADS_ENABLED });
  if (missing.length !== 0) {
    if (cfg["serviceWorker"] && cfg["ensureCrossOriginIsolationHeaders"] && "serviceWorker" in navigator) {
      // a service worker can supply the missing cross-origin isolation; install it and reload
      Promise.race([
        Promise.resolve().then(() => navigator.serviceWorker.getRegistration())
          .then((reg) => (reg != null ? Promise.reject(new Error("service worker already exists")) : reg))
          .then(() => engine.installServiceWorker()),
        new Promise((resolve) => window.setTimeout(resolve, 2000)),
      ]).then(() => window.location.reload()).catch((e) => fail(e));
    } else {
      fail(new Error("이 브라우저에는 게임에 필요한 기능이 없습니다:\n" + missing.join("\n")));
    }
    return;
  }
  const onExit = (status: number) => {
    // a crash after start would otherwise leave a frozen canvas
    if (status !== 0) fail(new Error(`게임이 예기치 않게 종료되었습니다 (코드 ${status}). 다시 시도해 주세요.`));
  };
  setStatus("엔진을 내려받는 중…");
  const packFile = meta.packFile || "index.pck";
  // &store=0: Godot downloads the files itself and nothing is stored (memory comparisons)
  const storeOff = new URLSearchParams(window.location.search).get("store") === "0";
  const loader = build && !storeOff ? startLoader(onFileProgress) : null;
  if (build) {
    // the service worker only serves the small shell files; nothing waits for it
    startServiceWorker(build.version).then((s) => { meta.worker = s; publish(); });
  }
  const sizes = (cfg.fileSizes || {}) as Record<string, number>;
  const exe = String(cfg["executable"] || "index");
  const asked = `${exe}.wasm`;   // the name Godot's loader asks for
  // v4.4 (#6): the engine ships under its content name; Godot still asks for index.wasm
  const wasmFile = build?.engine?.file || asked;
  meta.engineFile = wasmFile;
  publish();
  const plain = window.fetch.bind(window);
  let wasmAnswer: (() => Promise<Response>) | null = wasmFile !== asked ? () => plain(wasmFile) : null;
  window.fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const raw = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    const url = new URL(raw, window.location.href);
    if (wasmAnswer && url.origin === window.location.origin && !url.search && url.pathname.endsWith(`/${asked}`)) {
      return wasmAnswer();
    }
    return plain(input, init);
  };
  if (!build || !loader) {
    // v4.5 (v4.4 #3/#8): Godot's own loader reports a missing engine only as an unhandled "Failed
    // loading file" (its init promise never settles: the shell sat on the loading screen for good),
    // and a missing pack without a status. Either way, ask the server whether the engine or the pack
    // is gone: a page older than the server reloads once, anything else ends on the error card.
    let settled = false;
    const lost = (ev: PromiseRejectionEvent) => {
      const why = ev.reason instanceof Error ? ev.reason.message : String(ev.reason);
      if (!/Failed loading file/.test(why)) return;
      ev.preventDefault();   // handled here
      failed(ev.reason);
    };
    const done = () => {
      settled = true;
      window.removeEventListener("unhandledrejection", lost);
    };
    const failed = (err: unknown) => {
      if (settled) return;
      done();
      filesGone([wasmFile, packFile], plain).then((gone) => { if (!(gone && reloadOnce())) fail(err); });
    };
    window.addEventListener("unhandledrejection", lost);
    engine.startGame({ onProgress: setProgress, onExit }).then(() => { done(); finish(); }, failed);
    return;
  }
  // the engine and the chosen pack: one download each, stored on the way, or Cache Storage
  totals[wasmFile] = build.engine?.size || sizes[asked] || 0;
  totals[packFile] = sizes[packFile] || 0;
  const wasm = loader.get(wasmFile, totals[wasmFile]);
  const pck = loader.get(packFile, totals[packFile]);
  const sources: Record<string, Source> = {};
  meta.sources = sources;
  wasm.then((l) => { sources[wasmFile] = l.source; publish(); }, () => {});
  pck.then((l) => { sources[packFile] = l.source; publish(); }, () => {});
  // Godot's loader fetches the wasm itself: answer that one request with the worker's buffer
  wasmAnswer = () => wasm.then((l) => new Response(l.buffer, { headers: { "Content-Type": "application/wasm" } }));
  // what startGame does (init, the pack as a file, --main-pack), with the pack from the worker
  // (the wasm promise too: Godot's init never settles if its download fails)
  const [, packData] = await Promise.all([engine.init(exe), pck, wasm]);
  engine.preloadFile(packData.buffer, packFile);
  const args = Array.isArray(cfg["args"]) ? (cfg["args"] as string[]) : [];
  await engine.start({ args: ["--main-pack", packFile, ...args], onExit });
  finish();
}

// v4.4 (#6): a page older than the server (an index.html from the HTTP cache, max-age=600, on a load
// no service worker controls) names engine and pack files the new release no longer has. One reload
// asks the server again (a reload revalidates the page); a second miss in this tab shows the card.
function staleShell(err: unknown): boolean {
  return /HTTP 404/.test(err instanceof Error ? err.message : String(err)) && reloadOnce();
}

// one reload per release and tab: a second miss shows the card (never a reload loop)
function reloadOnce(): boolean {
  const key = `exolens-stale-${meta.version}`;
  try {
    if (window.sessionStorage.getItem(key)) return false;
    window.sessionStorage.setItem(key, "1");
  } catch {
    return false;   // no session storage: no way to stop a reload loop, show the card
  }
  setStatus("새 버전을 불러오는 중…");
  window.location.reload();
  return true;
}

// Whether the server no longer has one of these files: a 404 to a HEAD request past every cache. A
// request that fails (offline) is not "gone": that ends on the error card.
async function filesGone(files: string[], get: typeof window.fetch): Promise<boolean> {
  for (const f of files) {
    try {
      const r = await get(f, { method: "HEAD", cache: "no-store", credentials: "same-origin" });
      if (r.status === 404) return true;
    } catch {
      // offline or refused: not a stale page
    }
  }
  return false;
}

// anything thrown while starting (a broken engine script, a bad config) ends on the error card
boot().catch((e) => { if (!staleShell(e)) fail(e); });
