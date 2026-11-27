// Loading shell for the Godot web export: WebGL2 nebula + Canvas2D stars/ring, Godot boot,
// progress, a fade into the game, and a readable error card if anything fails.
import { loadFonts } from "./fonts";
import "./fonts/shell-ko.css";
import "./style.css";
import { startNebula } from "./nebula";
import { startStars } from "./stars";

declare const Engine: any;
declare global {
  interface Window {
    GODOT_CONFIG: Record<string, unknown>;
    GODOT_THREADS_ENABLED: boolean;
    __shellBooted?: boolean;
    __shellGL?: boolean;
    __shell?: { progress: number; state: string };
  }
}

window.__shellBooted = true;
loadFonts();
const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;
const shell = $<HTMLDivElement>("shell");
const pctEl = $<HTMLSpanElement>("shell-pct");
const statusEl = $<HTMLParagraphElement>("shell-status");
const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const st = { progress: 0, indeterminate: true, state: "loading" };
window.__shell = { progress: 0, state: "loading" };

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
  window.__shell = { progress: st.progress, state: st.state };
}

function finish() {
  st.state = "ready";
  st.progress = 1;
  st.indeterminate = false;
  pctEl.textContent = "100";
  setStatus("준비 완료");
  window.__shell = { progress: 1, state: "ready" };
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
  window.__shell = { progress: st.progress, state: "error" };
  const msg = err instanceof Error ? err.message : typeof err === "string" ? err : "알 수 없는 오류가 발생했습니다.";
  $("shell-notice-text").textContent = msg;
  $("shell-loader").hidden = true;
  $("shell-notice").hidden = false;
  $<HTMLButtonElement>("shell-retry").focus();
}
$<HTMLButtonElement>("shell-retry").addEventListener("click", () => window.location.reload());

function boot() {
  if (typeof Engine === "undefined") {
    fail(new Error("엔진 스크립트를 불러오지 못했습니다. 네트워크를 확인하고 다시 시도해 주세요."));
    return;
  }
  const engine = new Engine(window.GODOT_CONFIG);
  const missing: string[] = Engine.getMissingFeatures({ threads: window.GODOT_THREADS_ENABLED });
  if (missing.length !== 0) {
    const cfg = window.GODOT_CONFIG as Record<string, unknown>;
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
  setStatus("엔진을 내려받는 중…");
  engine.startGame({
    onProgress: setProgress,
    // a crash after start would otherwise leave a frozen canvas
    onExit: (status: number) => {
      if (status !== 0) fail(new Error(`게임이 예기치 않게 종료되었습니다 (코드 ${status}). 다시 시도해 주세요.`));
    },
  }).then(finish, fail);
}

// anything thrown while starting (a broken engine script, a bad config) ends on the error card
try {
  boot();
} catch (e) {
  fail(e);
}
