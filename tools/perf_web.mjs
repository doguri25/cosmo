// Web performance probe (spec v4.2 §8): planet loading and first-use frame spikes of the web build.
// Usage: node tools/perf_web.mjs <out.jsonl> <planet[,planet..]> <low|high> [action|-] [width] [height]
//   action: laser | capture | scanner | terminal | warp (PerfDrive, ?perf=<action>), "-" for loading only.
// Serves build/web (or WEB_DIR) on port 8767, opens each planet in headless Chromium (WebGL 2 via SwiftShader, a fresh
// context: no shader cache) with ?planet=<id>&skip_intro=1&seed=1234&quality=<q>, and records
//   - boot_ms: page start -> the world scene is ready (engine download and start-up, title skipped, the load),
//   - load_ms: PlanetWorld.load_planet (window.__exolens_perf: its stages),
//   - first frames: requestAnimationFrame gaps right after the world appears (shader compiles),
//   - with an action: window.__exolens_perf_use (PerfDrive's baseline and the frames after the action).
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }

const [out, planetsArg, quality = "high", action = "-", wArg, hArg] = process.argv.slice(2);
if (!out || !planetsArg) { console.error("usage: node tools/perf_web.mjs <out.jsonl> <planets> <low|high> [action|-] [w] [h]"); process.exit(2); }
const width = Number(wArg || 1280);
const height = Number(hArg || 720);
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const PORT = 8767;
// SKIP_MS / PLAY_MS: "steady" is the frames of PLAY_MS after the first SKIP_MS of the world (default: the
// frames after the first ten, in 8 s). EXTRA=scale=0.75 pins the 3D scale, so two builds draw as many pixels.
const SKIP_MS = Number(process.env.SKIP_MS || 0);
const PLAY_MS = Number(process.env.PLAY_MS || 8000);
const BASE = `http://localhost:${PORT}/index.html`;
const probe = () => fetch(BASE).then(async (r) => { await r.arrayBuffer().catch(() => {}); return r.ok; }, () => false);
if (await probe()) { console.error(`port ${PORT} is already in use`); process.exit(2); }
// WEB_DIR=<dir> serves another export (e.g. a copy of an earlier build) instead of build/web
const webDir = process.env.WEB_DIR ? path.resolve(process.env.WEB_DIR) : path.join(root, "build/web");
const server = spawn("python3", ["-c", `import sys, pathlib, http.server; sys.path.insert(0, ${JSON.stringify(path.join(root, "tools"))}); import serve_web; ` +
  `http.server.ThreadingHTTPServer(("", ${PORT}), serve_web.make_handler(pathlib.Path(${JSON.stringify(webDir)}))).serve_forever()`], { stdio: ["ignore", "pipe", "inherit"] });
process.on("exit", () => server.kill());
for (let i = 0; i < 50 && !(await probe()); i++) await new Promise((r) => setTimeout(r, 200));

// no program cache in the GPU process, and a fresh browser per planet: every run compiles its shaders
const launch = () => chromium.launch({ args: ["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--disable-gpu-program-cache", "--disable-gpu-shader-disk-cache"] });
for (const planet of planetsArg.split(",")) {
  const browser = await launch();
  const ctx = await browser.newContext({ viewport: { width, height } });
  const page = await ctx.newPage();
  // every frame's time stamp from the very start (the first world frames: shader compiles)
  await page.addInitScript(() => {
    window.__frames = [];
    const tick = (t) => { window.__frames.push(t); requestAnimationFrame(tick); };
    requestAnimationFrame(tick);
  });
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e)));
  // TITLE_DWELL=<ms>: the title screen for that long first (T7b: its shader warm-up runs), then the planet
  const q = `planet=${planet}&skip_intro=1&seed=1234&quality=${quality}` + (action !== "-" ? `&perf=${action}` : "") +
    (process.env.TITLE_DWELL ? `&title_dwell=${process.env.TITLE_DWELL}` : "") + (process.env.PREWARM === "0" ? "&prewarm=0" : "") +
    (process.env.EXTRA ? `&${process.env.EXTRA}` : "");   // e.g. EXTRA="sw=0&pack=desktop" (v4.3 builds; older ones ignore it)
  const t0 = Date.now();
  // when the title screen showed (its frames: the T7b shader warm-up runs behind it)
  await page.addInitScript(() => {
    const poll = () => {
      if (window.__exolens && window.__exolens.scene === "title" && !window.__titleAt) window.__titleAt = performance.now();
      if (!window.__titleAt || !(window.__exolens && window.__exolens.scene === "world")) setTimeout(poll, 50);
    };
    poll();
  });
  await page.goto(`${BASE}?${q}`);
  await page.waitForFunction(() => window.__exolens && window.__exolens.scene === "world", null, { timeout: 600000, polling: 100 });
  const bootMs = Date.now() - t0;
  // the world mark's own time (the end of load_planet), on the rAF clock
  const worldAt = await page.evaluate(() => window.__exolens.t - performance.timeOrigin);
  let use = null;
  if (action !== "-") {
    await page.waitForFunction(() => window.__exolens_perf_use, null, { timeout: 900000, polling: 250 });
    use = await page.evaluate(() => window.__exolens_perf_use);
  } else {
    await page.waitForTimeout(SKIP_MS + PLAY_MS);
  }
  const res = await page.evaluate(([at, skip]) => {
    const f = window.__frames;
    const gaps = [];
    for (let i = 1; i < f.length; i++) if (f[i] >= at) gaps.push(+(f[i] - f[i - 1]).toFixed(1));
    const late = skip > 0 ? f.slice(1).map((t, i) => [t, t - f[i]]).filter(([t]) => t >= at + skip).map(([, g]) => +g.toFixed(1)) : gaps.slice(10);
    const tail = [...late].sort((a, b) => a - b);
    // the title screen's frames (from the title mark to the world's loading screen): how it kept answering
    let title = null;
    if (window.__titleAt) {
      const tg = [];
      for (let i = 1; i < f.length; i++) if (f[i] >= window.__titleAt && f[i] < at - (window.__exolens_perf ? window.__exolens_perf.total_ms : 0)) tg.push(f[i] - f[i - 1]);
      const s = [...tg].sort((a, b) => a - b);
      title = { ms: Math.round(at - (window.__exolens_perf ? window.__exolens_perf.total_ms : 0) - window.__titleAt), frames: tg.length,
        median_ms: s.length ? +s[Math.floor(s.length / 2)].toFixed(1) : null, p90_ms: s.length ? +s[Math.floor(s.length * 0.9)].toFixed(1) : null,
        peak_ms: s.length ? +s[s.length - 1].toFixed(1) : null };
    }
    return { perf: window.__exolens_perf || null, first_gaps: gaps.slice(0, 10), first_peak: Math.max(0, ...gaps.slice(0, 30)),
      steady_median: tail.length ? tail[Math.floor(tail.length / 2)] : null,
      steady_mean: tail.length ? +(tail.reduce((a, b) => a + b, 0) / tail.length).toFixed(1) : null, steady_frames: tail.length, title };
  }, [worldAt, SKIP_MS]);
  const row = { web: true, planet, quality, action, title_dwell_ms: Number(process.env.TITLE_DWELL || 0), boot_ms: bootMs, load_ms: res.perf ? res.perf.total_ms : null,
    stages: res.perf ? res.perf.stages : null, first_gaps_ms: res.first_gaps, first_peak_ms: res.first_peak,
    steady_median_ms: res.steady_median, steady_mean_ms: res.steady_mean, steady_frames: res.steady_frames, title: res.title, use, errors, load_avg: os.loadavg().map((x) => x.toFixed(2)).join(" ") };
  console.log("PERF_WEB", JSON.stringify(row));
  fs.appendFileSync(out, JSON.stringify(row) + "\n");
  await ctx.close();
  await browser.close();
}
process.exit(0);
