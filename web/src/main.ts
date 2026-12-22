// Loading shell for the Godot web export: WebGL2 nebula + Canvas2D stars/ring, Godot boot,
// progress, a fade into the game, and a readable error card if anything fails.
// v4.3: picks the desktop or phone pack (packs.ts), keeps the canvas in the safe area (viewport.ts),
// stores the engine and the pack for offline starts as they download (store.ts) and registers the
// service worker for the shell files (pwa.ts).
// v4.8: the pack is a small core one; the planets' add-on packs follow behind the game (addons.ts), and
// every big file ships gzipped (files.ts).
// v4.9: the game's WebGL context gets a layer that drops what changes nothing, and its shader programs
// are made while the engine and the pack download (gl/).
import { fileOf, startAddons } from "./addons";
import { loadFonts } from "./fonts";
import "./fonts/shell-ko.css";
import "./style.css";
import { frontCanvas, glMode, type GlFront } from "./gl/front";
import { trying } from "./gl/trying";
import { prepareAll } from "./gl/programs";
import { firstOf, openRecipes, type RecipeFile } from "./gl/recipes";
import { startNebula } from "./nebula";
import { choosePack, deviceHints, isHandheld, probeTextures } from "./packs";
import { offlineNeeds, readBuildInfo, startServiceWorker, usesServiceWorker } from "./pwa";
import { startStars } from "./stars";
import { startLoader, type Got, type Source } from "./store";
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
  /** bytes that came over the network, by file (the engine and the core pack; add-ons: __exolens_packs) */
  net?: Record<string, number>;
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
    /** v4.8: the add-on packs (addons.ts): the game's PlanetPacks and the browser tests ask here */
    __exolens_packs?: ReturnType<typeof startAddons>["api"];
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

// v4.9 P1: how long the start waits for shader programs once everything has come down. What is not done by
// then is made behind the intro and the title. A device that has the game already is kept waiting less: there
// was no download to hide the work behind, and its first screen is the title, where nothing moves.
const PREPARE_WAIT_MS = 12000, PREPARE_WAIT_STORED_MS = 4000;
const memory = (() => { try { return window.localStorage; } catch { return null; } })();

/** How many programs may be made at a time now that the game runs: none while somebody plays. `soon`: they
    are the first landing's, which the intro may be held up for (the landing would be otherwise). */
function atRest(soon: boolean): number {
  const scene = window.__exolens?.scene;
  if (scene === "title" || scene === "warp") return soon ? 2 : 1;
  return soon && scene === "intro" ? 1 : 0;
}

/** Makes the build's recorded shader programs; done when those of a first visit are (the others, of the
    other planets, follow on the title and while the ship warps, one at a time). Whatever goes wrong here costs nothing but
    the time saved: the engine makes its own. */
function prepareShaders(front: GlFront, file: Promise<Got>): Promise<void> {
  const mark = trying(memory);
  if (!mark.may) return Promise.resolve();
  const kept = () => mark.busy(false);   // (a page that is closed, reloaded or put away has not died of it)
  window.addEventListener("pagehide", kept);
  document.addEventListener("visibilitychange", () => { if (document.visibilityState === "hidden") kept(); });
  front.gl.canvas.addEventListener("webglcontextlost", () => mark.lost());
  return new Promise((ready) => {
    void (async () => {
      try {
        const got = await file;
        const recorded = JSON.parse(new TextDecoder().decode(got.buffer!)) as RecipeFile;
        const recipes = openRecipes(recorded, front.gl.getParameter(front.gl.MAX_UNIFORM_BLOCK_SIZE) as number);
        got.buffer = null;
        front.recipes = recipes.length;
        const first = firstOf(recorded);
        let made = 0;
        await prepareAll(front.programs, recipes, {
          stopped: () => front.gl.isContextLost(),
          inFlight: () => {
            const n = st.state === "loading" ? 4 : atRest(made < first);
            mark.busy(n > 0 && document.visibilityState === "visible");
            return n;
          },
          onProgress: (n) => {
            made = n;
            if (n >= first) ready();
            else if (st.progress >= 1 && st.state === "loading") setStatus(`화면을 준비하는 중… ${Math.floor((n / first) * 10) * 10}%`);
          },
        });
      } catch (e) {
        console.warn("shaders:", e);
      }
      kept();
      ready();
    })();
  });
}

async function boot() {
  if (typeof Engine === "undefined") {
    fail(new Error("엔진 스크립트를 불러오지 못했습니다. 네트워크를 확인하고 다시 시도해 주세요."));
    return;
  }
  const cfg = window.GODOT_CONFIG as Record<string, unknown> & { mainPack?: string; fileSizes?: Record<string, number> };
  const choice = choosePack(probeTextures(), deviceHints(), new URLSearchParams(window.location.search).get("pack"));
  const pack = build?.packs[choice.kind];
  meta.pack = pack ? choice.kind : "desktop";
  meta.packFile = pack ? pack.file : cfg.mainPack || "index.pck";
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
  if (!build || !pack) {
    // a plain Godot export of the shell (no tools/web/finish_web.py): Godot's own loader. It reports a
    // missing engine only as an unhandled "Failed loading file" (its init promise never settles)
    window.addEventListener("unhandledrejection", (ev) => {
      if (/Failed loading file/.test(ev.reason instanceof Error ? ev.reason.message : String(ev.reason))) fail(ev.reason);
    });
    await engine.startGame({ onProgress: setProgress, onExit });
    finish();
    return;
  }
  // the service worker only serves the small shell files; nothing waits for it
  startServiceWorker(build.version).then((s) => { meta.worker = s; publish(); });
  if (typeof DecompressionStream === "undefined") {
    // Safari before 16.4, Firefox before 113, Chrome before 80
    fail(new Error("이 브라우저는 게임 데이터의 압축을 풀지 못해요. 브라우저(또는 기기의 운영체제)를 최신 버전으로 업데이트한 뒤 다시 열어 주세요."));
    return;
  }
  const engineFile = fileOf(build.engine);
  const coreFile = fileOf(pack);
  meta.engineFile = engineFile.name;
  meta.sources = {};
  meta.net = {};
  publish();
  // &store=0: nothing is stored (memory comparisons)
  const storeOff = new URLSearchParams(window.location.search).get("store") === "0";
  const loader = startLoader(!storeOff, (url) => addons.onStored(url));
  const exe = String(cfg["executable"] || "index");
  const shaderFile = build.shaders ? fileOf(build.shaders[choice.kind]) : null;
  const core = [engineFile.url, coreFile.url, ...(shaderFile ? [shaderFile.url] : [])];
  let engineIsUp: (e: any) => void = () => {};
  const addons = startAddons({ addons: pack.addons, planets: build.planets, ship: build.ship }, choice.kind, loader, core, new Promise((r) => (engineIsUp = r)));
  window.__exolens_packs = addons.api;
  // first the space of what this build does not use: an older engine, v4.7's one big pack. While an
  // offline start would still be an older build, that one's files stay until there is no room for them.
  const names = core.concat(Object.values(pack.addons).map((f) => fileOf(f).url));
  const tidy = async () => {
    const older = usesServiceWorker() ? await offlineNeeds(build.version) : [];
    await (older ? loader.prune(names, older) : loader.keep(names));
  };
  const tidied = () => tidy().catch((e) => console.warn("prune:", e));
  if (usesServiceWorker()) navigator.serviceWorker.addEventListener("controllerchange", tidied);   // (the new worker has taken over)
  await Promise.race([tidied(), new Promise((r) => window.setTimeout(r, 3000))]);
  // the engine and the core pack: one download each, stored on the way, or Cache Storage
  // (`shown`: its bytes move the bar. Not the small shader file's: it is there first, and a download that
  // goes on where it broke off would begin at 0 % again)
  const bring = (f: typeof engineFile, shown = true): Promise<Got> => {
    if (shown) totals[f.name] = f.gz;
    return loader.get(f, { deliver: true, protect: core, onProgress: shown ? (n, t) => onFileProgress(f.name, n, t) : undefined }).then((got) => {
      if (shown) onFileProgress(f.name, totals[f.name], totals[f.name]);
      meta.sources![f.name] = got.source;
      meta.net![f.name] = got.net;
      publish();
      return got;
    });
  };
  const front = frontCanvas($<HTMLCanvasElement>("canvas"), glMode(window.location.search));
  const shaders = front && shaderFile && front.mode === "on" ? prepareShaders(front, bring(shaderFile, false)) : Promise.resolve();
  const wasm = bring(engineFile);
  const pck = bring(coreFile);
  Promise.all([wasm, pck]).then(() => addons.begin(), () => {});
  // Godot's loader fetches the wasm itself, as <exe>.wasm: that one request gets the loader's buffer.
  // The buffer is let go at once (the engine keeps its compiled module): 40 MB a phone needs elsewhere.
  const plain = window.fetch;
  window.fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const raw = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    const url = new URL(raw, window.location.href);
    if (url.origin === window.location.origin && url.pathname.endsWith(`/${exe}.wasm`)) {
      window.fetch = plain;
      return wasm.then((got) => {
        const res = new Response(got.buffer, { headers: { "Content-Type": "application/wasm" } });
        got.buffer = null;
        return res;
      });
    }
    return plain.call(window, input, init);
  };
  // what startGame does (init, the pack as a file, --main-pack), with the pack from the loader
  // (the wasm promise too: Godot's init never settles if its download fails)
  const packPath = `${exe}.pck`;
  const [, packData] = await Promise.all([engine.init(exe).then(() => engineIsUp(engine)), pck, wasm]);
  engine.preloadFile(packData.buffer, packPath);
  packData.buffer = null;
  await Promise.race([shaders, new Promise((r) => window.setTimeout(r, packData.source === "network" ? PREPARE_WAIT_MS : PREPARE_WAIT_STORED_MS))]);
  // The canvas had its context during the whole download: a phone may have taken it back since (another app in
  // front, too little memory). The engine cannot start on a lost one, and a page gets a new one by loading again.
  if (front?.gl.isContextLost()) {
    if (reloadOnce()) return;
    throw new Error("그래픽 장치와의 연결이 끊겼습니다. 다른 앱을 닫고 다시 시도해 주세요.");
  }
  const args = Array.isArray(cfg["args"]) ? (cfg["args"] as string[]) : [];
  await engine.start({ args: ["--main-pack", packPath, ...args], onExit });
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

// anything thrown while starting (a broken engine script, a bad config) ends on the error card
boot().catch((e) => { if (!staleShell(e)) fail(e); });
