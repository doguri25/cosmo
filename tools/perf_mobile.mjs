// Mobile frame probe (v4.3 T2): the web build in an iPhone 14 emulation, landing and 60 s of play.
// Usage: node tools/perf_mobile.mjs <out.jsonl> <planet[,planet..]> [seconds]
// Env: WEB_DIR=<dir> (default build/web: a copy of an earlier export works the same, whatever its files —
//      one pck or a desktop and a mobile pck, with or without a service worker), LABEL=<name for the row>,
//      CPU=<throttle rate, default 4>, QUALITY=<low|high> (default: the game's own choice for the device),
//      PORT=<port, default 8768>, W/H/DPR (default 844×390 CSS at 3).
//
// Chromium with SwiftShader (WebGL 2 in software: its cost follows the pixels drawn), a phone context
// (844×390 CSS landscape, devicePixelRatio 3, touch, an iOS Safari user agent: the game sees
// OS.has_feature("web_ios")), the page's CPU throttled ×4 through the DevTools protocol. The planet loads
// (?planet=<id>&skip_intro=1&seed=1234), the world settles for 5 s, then a scripted minute of touch play —
// the left thumb on the move pad, the right one dragging to look — walks and looks around:
//   0-15 s walk ahead, 15-30 s walk and turn right, 30-45 s stand and look around, 45-60 s walk and turn left.
// Recorded over that minute: requestAnimationFrame gaps (median, p95, p99, max, how many over 50, 100 and
// 250 ms), the canvas size and the 3D pixels (window.__exolens_render when the build reports it, else the
// canvas × the v4.2 low-quality 3D scale 0.75²), the JS heap and the wasm memory, the bytes downloaded
// (v4.8: by the landing, what the title and the landing need of them, the packs in memory).
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { packNeeds, trackTraffic } from "./web/traffic.mjs";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }

const [out, planetsArg, secArg] = process.argv.slice(2);
if (!out || !planetsArg) { console.error("usage: node tools/perf_mobile.mjs <out.jsonl> <planets> [seconds]"); process.exit(2); }
const SECONDS = Number(secArg || 60);
const W = Number(process.env.W || 844), H = Number(process.env.H || 390), DPR = Number(process.env.DPR || 3);
const CPU = Number(process.env.CPU || 4);
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const PORT = Number(process.env.PORT || 8768);
const BASE = `http://localhost:${PORT}/index.html`;
const probe = () => fetch(BASE).then(async (r) => { await r.arrayBuffer().catch(() => {}); return r.ok; }, () => false);
if (await probe()) { console.error(`port ${PORT} is already in use`); process.exit(2); }
const webDir = process.env.WEB_DIR ? path.resolve(process.env.WEB_DIR) : path.join(root, "build/web");
const server = spawn("python3", ["-c", `import sys, pathlib, http.server; sys.path.insert(0, ${JSON.stringify(path.join(root, "tools"))}); import serve_web; ` +
  `http.server.ThreadingHTTPServer(("", ${PORT}), serve_web.make_handler(pathlib.Path(${JSON.stringify(webDir)}))).serve_forever()`], { stdio: ["ignore", "pipe", "inherit"] });
process.on("exit", () => server.kill());
for (let i = 0; i < 50 && !(await probe()); i++) await new Promise((r) => setTimeout(r, 200));

const IOS_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1";
const launch = () => chromium.launch({ args: ["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--disable-gpu-program-cache", "--disable-gpu-shader-disk-cache"] });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const stats = (gaps) => {
  const s = [...gaps].sort((a, b) => a - b);
  const at = (q) => (s.length ? +s[Math.min(s.length - 1, Math.floor(s.length * q))].toFixed(1) : null);
  return { frames: s.length, median_ms: at(0.5), p95_ms: at(0.95), p99_ms: at(0.99), max_ms: s.length ? +s[s.length - 1].toFixed(1) : null,
    over_50: s.filter((v) => v > 50).length, over_100: s.filter((v) => v > 100).length, over_250: s.filter((v) => v > 250).length,
    // stutters: a frame twice as long as the median or longer (what an explorer sees as a hitch, whatever the pace)
    over_2x_median: s.length ? s.filter((v) => v >= 2 * s[Math.floor(s.length / 2)]).length : 0 };
};

for (const planet of planetsArg.split(",")) {
  const browser = await launch();
  const ctx = await browser.newContext({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, userAgent: IOS_UA });
  const page = await ctx.newPage();
  const cdp = await ctx.newCDPSession(page);
  await cdp.send("Emulation.setCPUThrottlingRate", { rate: CPU });
  const traffic = trackTraffic(page);
  await page.addInitScript(() => {
    window.__frames = [];
    const tick = (t) => { window.__frames.push(t); requestAnimationFrame(tick); };
    requestAnimationFrame(tick);
    // the engine's wasm memory, whatever the shell: made in JS and imported (Emscripten), or exported
    const Mem = WebAssembly.Memory;
    window.__wasmMemories = [];
    WebAssembly.Memory = function (desc) { const m = new Mem(desc); window.__wasmMemories.push(m); return m; };
    WebAssembly.Memory.prototype = Mem.prototype;
    const keep = (res) => {   // (export names may be minified: any exported Memory)
      const inst = res && (res.instance || res);
      try { for (const v of Object.values((inst && inst.exports) || {})) if (v instanceof Mem) window.__wasmMemories.push(v); } catch (e) {}
      return res;
    };
    const ins = WebAssembly.instantiate, ist = WebAssembly.instantiateStreaming;
    WebAssembly.instantiate = function (...a) { return ins.apply(this, a).then(keep); };
    if (ist) WebAssembly.instantiateStreaming = function (...a) { return ist.apply(this, a).then(keep); };
  });
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e)));
  const q = `planet=${planet}&skip_intro=1&seed=1234` + (process.env.QUALITY ? `&quality=${process.env.QUALITY}` : "") + (process.env.EXTRA ? `&${process.env.EXTRA}` : "");
  const t0 = Date.now();
  await page.goto(`${BASE}?${q}`);
  await page.waitForFunction(() => window.__exolens && window.__exolens.scene === "world", null, { timeout: 1800000, polling: 250 });
  const bootMs = Date.now() - t0;
  const landedAt = Date.now();
  await sleep(5000);   // settle (the loading screen fades, ground cover fills in)

  // scripted touch play: finger 1 on the move pad (left half), finger 2 dragging to look (right half)
  const touch = async (type, points) => cdp.send("Input.dispatchTouchEvent", { type, touchPoints: points.map((p) => ({ x: p.x, y: p.y, id: p.id, radiusX: 4, radiusY: 4, force: 1 })) });
  await touch("touchStart", [{ x: W * 0.75, y: H * 0.4, id: 9 }]);   // the first touch shows the touch controls
  await touch("touchEnd", []);
  await sleep(300);
  const shot = async (tag) => { if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, `${process.env.LABEL || "run"}-${planet}-${tag}.png`) }).catch(() => {}); };
  await shot("start");
  // the background warm-up's count at the start: the next report after it (one a second)
  const render0 = await page.evaluate(async () => {
    const was = window.__exolens_render;
    for (let i = 0; i < 30 && window.__exolens_render === was; i++) await new Promise((r) => setTimeout(r, 100));
    return window.__exolens_render || null;
  });
  await cdp.send("Performance.enable");
  const metrics = async () => Object.fromEntries((await cdp.send("Performance.getMetrics")).metrics.map((m) => [m.name, m.value]));
  const m0 = await metrics();
  const pad = { x: W * 0.18, y: H * 0.7 };
  let look = { x: W * 0.75, y: H * 0.45 };
  let down = [];   // the fingers down now (DevTools diffs each event's points against the last)
  const start = await page.evaluate(() => performance.now());   // the minute starts now (after the screenshot)
  const tStart = Date.now();
  while (Date.now() - tStart < SECONDS * 1000) {
    const t = (Date.now() - tStart) / 1000;
    const walk = !(t >= 30 && t < 45);
    const turn = t >= 15 && t < 30 ? 1 : t >= 45 ? -1 : t >= 30 && t < 45 ? Math.sin(t * 1.3) * 2 : 0;
    const pts = [];
    if (walk) pts.push({ x: pad.x, y: down.some((p) => p.id === 1) ? pad.y - 60 : pad.y, id: 1 });   // from the pad's centre, then ahead
    if (turn !== 0) {
      if (down.some((p) => p.id === 2)) look = { x: look.x + turn * 6, y: H * 0.45 + Math.sin(t * 0.7) * 20 };
      if (look.x > W * 0.95 || look.x < W * 0.55) look = { x: W * 0.75, y: H * 0.45 };   // lift, and put down again at the centre
      else pts.push({ x: look.x, y: look.y, id: 2 });
    }
    const ids = (a) => a.map((p) => p.id).sort().join();
    const gone = down.filter((p) => !pts.some((q) => q.id === p.id));
    const added = pts.filter((p) => !down.some((q) => q.id === p.id));
    if (gone.length) await touch("touchEnd", down.filter((p) => pts.some((q) => q.id === p.id)));
    if (added.length) await touch("touchStart", pts);
    else if (pts.length && ids(pts) === ids(down)) await touch("touchMove", pts);
    down = pts;
    await sleep(50);
  }
  await touch("touchEnd", []);
  const end = await page.evaluate(() => performance.now());   // the minute's frames only (not the screenshot's)
  const m1 = await metrics();
  await shot("end");
  const res = await page.evaluate(([from, to]) => {
    const f = window.__frames;
    const gaps = [];
    for (let i = 1; i < f.length; i++) if (f[i - 1] >= from && f[i] <= to) gaps.push(f[i] - f[i - 1]);
    const c = document.querySelector("canvas");
    const mem = (window.__wasmMemories || []).reduce((m, x) => Math.max(m, x.buffer.byteLength), 0) || null;
    return { gaps, canvas: c ? [c.width, c.height] : null, render: window.__exolens_render || null, perf: window.__exolens_perf || null,
      heap: performance.memory ? performance.memory.usedJSHeapSize : null, wasm: mem, dpr: window.devicePixelRatio, ua: navigator.userAgent };
  }, [start, end]);
  const st = stats(res.gaps);
  // the page's main thread (JS and wasm: the engine's CPU work, its GL calls) per frame, throttled
  const busy = (k) => (m1[k] - m0[k]) * 1000 / Math.max(1, st.frames);
  st.main_ms_per_frame = +busy("TaskDuration").toFixed(1);
  st.script_ms_per_frame = +busy("ScriptDuration").toFixed(1);
  const px3d = res.render && res.render.px ? res.render.px : res.canvas ? Math.round(res.canvas[0] * res.canvas[1] * 0.75 * 0.75) : null;
  const row = { label: process.env.LABEL || path.basename(webDir), planet, cpu_throttle: CPU, viewport: [W, H, DPR], seconds: SECONDS,
    boot_ms: bootMs, load_ms: res.perf ? res.perf.total_ms : null, quality: res.perf && res.perf.quality ? res.perf.quality : (process.env.QUALITY || "default"),
    ...st, canvas: res.canvas, render: res.render, px3d, px3d_estimated: !(res.render && res.render.px),
    warm_steps_in_play: res.render && render0 && res.render.warm != null ? res.render.warm - render0.warm : null,
    js_heap_mb: res.heap ? +(res.heap / 1048576).toFixed(1) : null, wasm_mb: res.wasm ? +(res.wasm / 1048576).toFixed(1) : null,
    downloaded_mb: traffic.mbBy(Infinity), landing_mb: traffic.mbBy(landedAt), ...(await page.evaluate(packNeeds, planet).catch(() => null)), errors, load_avg: os.loadavg().map((x) => x.toFixed(2)).join(" "),
    gaps_ms: res.gaps.map((v) => Math.round(v)) };
  console.log("PERF_MOBILE", JSON.stringify(row));
  fs.appendFileSync(out, JSON.stringify(row) + "\n");
  await ctx.close();
  await browser.close();
}
process.exit(0);
