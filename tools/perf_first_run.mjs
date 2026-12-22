// First-run probe (v4.6 P): what an explorer sees the first time after downloading the game, and on
// the next visit.
// Usage: node tools/perf_first_run.mjs <out.jsonl> [desktop|mobile] [visits]
//   visits: "cold,warm" (default). The cold visit opens the build in a fresh browser profile (no Cache
//   Storage, no HTTP cache, no GPU program cache, no save); each later visit reopens the same profile
//   (the stored engine and pack, the GPU program cache, the save: the intro is seen).
// Env: WEB_DIR=<dir> (default build/web), PORT (default 8769), LABEL, PLAY_S (default 60: the play after
//      landing), TITLE_S (default 12: the title screen before Start), CPU=<throttle rate, default 1>,
//      PROFILE=<dir> (default a fresh temp dir, removed at the end), SHOTS=<dir> (screenshots), SEED (1234).
//
// Chromium with SwiftShader (WebGL 2 in software) as the smoke test runs it. desktop: 1280×720, the
// desktop pack, the game's default quality there (high). mobile: an iPhone 14 landscape context
// (844×390 CSS, DPR 3, touch, iOS user agent: the shell picks the phone pack and the game low quality),
// with &pack=mobile. The page is opened without debug shortcuts (no skip_intro, no planet): shell →
// intro (watched to the end, never skipped) → title → Start (Enter: a new free game, through its steps, or continue) →
// the first landing → PLAY_S of scripted play (walk, turn, stand and look around, walk).
//
// Every requestAnimationFrame time is recorded in the page and tagged with a phase:
//   shell    page open → the loader shell says ready (download or Cache Storage, engine start)
//   boot     → the first game scene (the shell fades out)
//   intro    → the title screen
//   title    → the press of Start
//   loading  → the world is shown (the scene cover, then the planet's loading screen)
//   play     → PLAY_S after that
// Per phase: duration, frames, p50 / p95 / max frame, frames over 100 and 250 ms, WebGL program links
// (linkProgram wrapped in the page: a link and its LINK_STATUS read, the time between) and the longest
// frames with the links inside them. "outside" sums the phases a person watches outside a loading screen
// or cover: boot, intro, title, play; a frame the build reports covered (window.__exolens_cover: the
// intro held black at a cut) counts apart. hitch_*: a frame over the phase median by more than 100 /
// 250 ms; stall_*: over the median of the LOCAL frames before and after it (software GL draws a busier
// view slower for seconds: only a stall is a stutter there). Cache Storage entries of exolens-files are
// sampled every 2 s. "traffic" (v4.8): the MB the title and the first landing need, the MB that had come by
// then (what is fetched ahead counts), and the packs in the engine's memory at the end. TRACE=1 (a build with ?warm_trace=1): the warm-up steps in each long frame;
// TRACE_ALL=1 too: every trace line and GL link of the run on the page clock (v4.7).
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { packNeeds, trackTraffic } from "./web/traffic.mjs";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }

const [out, packArg = "desktop", visitsArg = "cold,warm"] = process.argv.slice(2);
if (!out || !["desktop", "mobile"].includes(packArg)) {
  console.error("usage: node tools/perf_first_run.mjs <out.jsonl> [desktop|mobile] [cold,warm]");
  process.exit(2);
}
const MOBILE = packArg === "mobile";
const PLAY_S = Number(process.env.PLAY_S || 60);
const TITLE_S = Number(process.env.TITLE_S || 12);
const CPU = Number(process.env.CPU || 1);
const SEED = process.env.SEED || "1234";
const TRACE = process.env.TRACE === "1";
const QUERY = (process.env.QUERY || "").replace(/^[?&]+/, "");   // extra URL params (v4.6: cut_hold=, cut_frame=, cut_first=)
const LOCAL = 10;   // frames before and after a frame that set its local pace (stall_*)
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const PORT = Number(process.env.PORT || 8769);
const BASE = `http://localhost:${PORT}/index.html`;
const webDir = process.env.WEB_DIR ? path.resolve(process.env.WEB_DIR) : path.join(root, "build/web");
const probe = () => fetch(BASE).then(async (r) => { await r.arrayBuffer().catch(() => {}); return r.ok; }, () => false);
if (await probe()) { console.error(`port ${PORT} is already in use`); process.exit(2); }
// GitHub Pages sends max-age=600: the warm visit's shell files come from the HTTP cache or the service worker
const srv = spawn("python3", ["-c", `import sys, pathlib, http.server; sys.path.insert(0, ${JSON.stringify(path.join(root, "tools"))}); import serve_web; ` +
  `http.server.ThreadingHTTPServer(("", ${PORT}), serve_web.make_handler(pathlib.Path(${JSON.stringify(webDir)}), max_age=600)).serve_forever()`],
  { stdio: ["ignore", "ignore", "inherit"] });
const profile = process.env.PROFILE ? path.resolve(process.env.PROFILE) : fs.mkdtempSync(path.join(os.tmpdir(), "exolens-first-run-"));
process.on("exit", () => {
  srv.kill();
  if (!process.env.PROFILE) fs.rmSync(profile, { recursive: true, force: true });
});
for (let i = 0; i < 50 && !(await probe()); i++) await new Promise((r) => setTimeout(r, 200));
if (!(await probe())) { console.error("web server did not start"); process.exit(2); }

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const IOS_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1";
// the GPU program cache stays on (it is what makes a second visit different); only the GL is software
const ARGS = ["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist",
  "--autoplay-policy=no-user-gesture-required"];
const W = MOBILE ? 844 : 1280, H = MOBILE ? 390 : 720;
const contextOpts = MOBILE
  ? { viewport: { width: W, height: H }, deviceScaleFactor: 3, isMobile: true, hasTouch: true, userAgent: IOS_UA }
  : { viewport: { width: W, height: H } };
const PHASES = ["shell", "boot", "intro", "title", "loading", "play"];
const OUTSIDE = ["boot", "intro", "title", "play"];

// In the page, before any of its scripts: every frame's time, the game's scene marks, WebGL links.
function pageProbe() {
  const F = (window.__fr = { frames: [], marks: [], links: [], cache: [], covers: [], pending: new Map() });
  // the marks at the moment they are set (the shell's state, the game's scene marks, and the cover
  // marks a build may publish: window.__exolens_cover = {on, why}), not when a frame next runs
  const watch = (name, keyOf) => {
    let v;
    let last = "";
    Object.defineProperty(window, name, {
      configurable: true,
      get: () => v,
      set: (x) => {
        v = x;
        const key = keyOf(x);
        if (key && key !== last) {
          F[name === "__exolens_cover" ? "covers" : "marks"].push([performance.now(), key]);
          last = key;
        }
      },
    });
  };
  watch("__shell", (s) => (s ? `shell:${s.state}` : ""));
  watch("__exolens", (e) => (e ? `${e.scene}:${e.detail || ""}` : ""));
  watch("__exolens_cover", (c) => (c ? `${c.on ? "on" : "off"}:${c.why || ""}` : ""));
  // (v4.9: from the engine's first frame on its own frames count: one held up for a GPU that is behind is none)
  let next = null, engine = false;
  Object.defineProperty(window, "__exolens_raf", {
    configurable: true, get: () => next,
    set: (f) => { next = f && ((frame) => f((t) => { engine = true; F.frames.push(t); frame(t); })); },
  });
  const tick = (t) => {
    if (!engine) F.frames.push(t);
    requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
  for (const C of [window.WebGL2RenderingContext, window.WebGLRenderingContext]) {
    if (!C) continue;
    const P = C.prototype;
    const link = P.linkProgram;
    // what a program draws, from its vertex source (Godot's GLES3 shaders): scene, canvas, sky,
    // particles or other (copy, effects)
    const kindOf = (gl, p) => {
      try {
        for (const sh of gl.getAttachedShaders(p) || []) {
          if (gl.getShaderParameter(sh, 0x8b4f) !== 0x8b31) continue;   // SHADER_TYPE: VERTEX_SHADER
          const src = gl.getShaderSource(sh) || "";
          if (/scene_data/i.test(src)) return "scene";
          if (/canvas_transform|CanvasData/.test(src)) return "canvas";
          if (/particle/i.test(src)) return "particles";
          if (/\bsky\b|sky_/i.test(src)) return "sky";
          return "other";
        }
      } catch (e) { /* (a lost context) */ }
      return "?";
    };
    P.linkProgram = function (p) {
      F.pending.set(p, [performance.now(), kindOf(this, p)]);
      return link.call(this, p);
    };
    const gpp = P.getProgramParameter;
    P.getProgramParameter = function (p, pname) {
      const r = gpp.call(this, p, pname);
      if (pname === 0x8b82 && F.pending.has(p)) {   // LINK_STATUS: the link has finished
        const [t0, kind] = F.pending.get(p);
        F.pending.delete(p);
        F.links.push([t0, performance.now() - t0, kind]);
      }
      return r;
    };
  }
  // how far the loader worker's storing is (exolens-files entries), every 2 s
  setInterval(async () => {
    try {
      if (!(await caches.has("exolens-files"))) return;
      const c = await caches.open("exolens-files");
      F.cache.push([performance.now(), (await c.keys()).length]);
    } catch (e) { /* no Cache Storage */ }
  }, 2000);
}

const stats = (gaps) => {
  const s = [...gaps].sort((a, b) => a - b);
  const at = (q) => (s.length ? +s[Math.min(s.length - 1, Math.floor(s.length * q))].toFixed(1) : null);
  return { frames: s.length, p50_ms: at(0.5), p95_ms: at(0.95), max_ms: s.length ? +s[s.length - 1].toFixed(1) : null,
    over_100: s.filter((v) => v > 100).length, over_250: s.filter((v) => v > 250).length };
};

async function waitScene(page, scenes, timeout) {
  await page.waitForFunction((ss) => window.__exolens && ss.includes(window.__exolens.scene), scenes, { timeout, polling: 200 });
  return page.evaluate(() => window.__exolens.scene);
}

async function markNow(page, name) {
  return page.evaluate((n) => { const t = performance.now(); window.__fr.marks.push([t, n]); return t; }, name);
}

async function play(page, cdp) {
  const t0 = Date.now();
  if (!MOBILE) {
    // keys: 0-15 s walk ahead, 15-30 s walk and turn right, 30-45 s stand and look around, 45-60 s walk and turn left
    const held = new Set();
    const hold = async (keys) => {
      for (const k of held) if (!keys.includes(k)) { await page.keyboard.up(k); held.delete(k); }
      for (const k of keys) if (!held.has(k)) { await page.keyboard.down(k); held.add(k); }
    };
    while (Date.now() - t0 < PLAY_S * 1000) {
      const t = ((Date.now() - t0) / 1000) % 60;
      if (t < 15) await hold(["KeyW"]);
      else if (t < 30) await hold(["KeyW", "ArrowRight"]);
      else if (t < 45) await hold([Math.floor(t / 2) % 2 ? "ArrowLeft" : "ArrowRight", ...(Math.floor(t / 3) % 2 ? ["ArrowUp"] : [])]);
      else await hold(["KeyW", "ArrowLeft"]);
      await sleep(100);
    }
    await hold([]);
    return;
  }
  // touch (tools/perf_mobile.mjs): finger 1 on the move pad, finger 2 dragging to look
  const touch = async (type, points) => cdp.send("Input.dispatchTouchEvent", { type, touchPoints: points.map((p) => ({ x: p.x, y: p.y, id: p.id, radiusX: 4, radiusY: 4, force: 1 })) });
  await touch("touchStart", [{ x: W * 0.75, y: H * 0.4, id: 9 }]);   // the first touch shows the touch controls
  await touch("touchEnd", []);
  await sleep(300);
  const pad = { x: W * 0.18, y: H * 0.7 };
  let look = { x: W * 0.75, y: H * 0.45 };
  let down = [];
  while (Date.now() - t0 < PLAY_S * 1000) {
    const t = ((Date.now() - t0) / 1000) % 60;
    const walk = !(t >= 30 && t < 45);
    const turn = t >= 15 && t < 30 ? 1 : t >= 45 ? -1 : t >= 30 && t < 45 ? Math.sin(t * 1.3) * 2 : 0;
    const pts = [];
    if (walk) pts.push({ x: pad.x, y: down.some((p) => p.id === 1) ? pad.y - 60 : pad.y, id: 1 });
    if (turn !== 0) {
      if (down.some((p) => p.id === 2)) look = { x: look.x + turn * 6, y: H * 0.45 + Math.sin(t * 0.7) * 20 };
      if (look.x > W * 0.95 || look.x < W * 0.55) look = { x: W * 0.75, y: H * 0.45 };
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
}

async function visit(name) {
  const load0 = os.loadavg()[0];
  const ctx = await chromium.launchPersistentContext(profile, { ...contextOpts, args: ARGS });
  const page = ctx.pages()[0] || (await ctx.newPage());
  const cdp = await ctx.newCDPSession(page);
  if (CPU > 1) await cdp.send("Emulation.setCPUThrottlingRate", { rate: CPU });
  await page.addInitScript(pageProbe);
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e)));
  const traffic = trackTraffic(page);
  // TRACE=1 (a build with ?warm_trace=1, v4.6): the warm-up's steps, stamped in unix ms, from the console
  const trace = [];
  if (TRACE) page.on("console", (m) => { const s = m.text(); if (/^(WARM_P|PROBE_T) /.test(s)) trace.push(s); });
  const shot = async (tag) => { if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, `${process.env.LABEL || "run"}-${packArg}-${name}-${tag}.png`) }).catch(() => {}); };
  const url = `${BASE}?seed=${SEED}${MOBILE ? "&pack=mobile" : ""}${TRACE ? "&warm_trace=1" : ""}${QUERY ? "&" + QUERY : ""}`;
  const t0 = Date.now();
  await page.goto(url);
  const first = await waitScene(page, ["intro", "title"], 900000);
  await page.evaluate(() => { const c = document.getElementById("canvas"); if (c) c.focus(); });
  if (first === "intro") {
    await shot("intro");
    await waitScene(page, ["title"], 300000);   // watched to the end
  }
  await sleep(1500);
  await shot("title");
  // the explorer reads the title and points around (each pointer move rests the title's warm-up a second)
  const until = Date.now() + TITLE_S * 1000;
  let i = 0;
  while (Date.now() < until) {
    if (!MOBILE) await page.mouse.move(200 + (i % 5) * 60, 600 - (i % 3) * 40, { steps: 4 });
    i++;
    await sleep(3000);
  }
  await page.evaluate(() => { const c = document.getElementById("canvas"); if (c) c.focus(); });
  // a new free game (no save), or continue it. Since v4.8 a new game goes through steps (how, who, where):
  // Enter goes on from each; the last press is the start (before v4.8 the first one is)
  const leaving = () => page.evaluate(() => (window.__exolens || {}).scene !== "title" || !!(window.__exolens_cover && window.__exolens_cover.on));
  for (let k = 0; k < 8 && !(await leaving()); k++) {
    await markNow(page, "press");
    await page.keyboard.press("Enter");
    for (let w = 0; w < 20 && !(await leaving()); w++) await sleep(100);
  }
  await waitScene(page, ["world"], 1800000);
  await shot("landed");
  await play(page, cdp);
  const end = await markNow(page, "end");
  await shot("played");
  const res = await page.evaluate(() => ({ frames: window.__fr.frames, marks: window.__fr.marks, links: window.__fr.links, cache: window.__fr.cache,
    covers: window.__fr.covers, shell: window.__shell || null, perf: window.__exolens_perf || null, render: window.__exolens_render || null,
    origin: performance.timeOrigin }));
  const landedOn = (res.marks.find((m) => m[1].startsWith("world:")) || [0, "world:"])[1].slice(6);
  const needs = await page.evaluate(packNeeds, landedOn).catch(() => null);
  await ctx.close();
  // the trace lines on the page clock: [t, text]
  const traced = trace.map((s) => {
    const p = s.split(" ");
    return [Number(p[p[0] === "WARM_P" ? 1 : 2]) - res.origin, p[0] === "WARM_P" ? p.slice(2, 5).join(" ") : p[1]];
  });
  const load1 = os.loadavg()[0];
  // phase bounds on the page clock
  const markAt = (pred) => { const m = res.marks.find(pred); return m ? m[0] : null; };
  const readyAt = markAt((m) => m[1] === "shell:ready");
  const sceneAt = markAt((m) => /^(intro|title):/.test(m[1]));
  const introAt = markAt((m) => m[1].startsWith("intro:"));
  const titleAt = markAt((m) => m[1].startsWith("title:"));
  const pressAt = markAt((m) => m === res.marks.filter((x) => x[1] === "press").pop());
  const worldAt = markAt((m) => m[1].startsWith("world:"));
  const playEnd = Math.min(end, worldAt + PLAY_S * 1000);
  // (the engine can show its first scene before the shell's start promise settles: then no boot)
  const shellEnd = Math.min(readyAt ?? sceneAt, sceneAt);
  const bounds = {
    shell: [0, shellEnd],
    boot: shellEnd < sceneAt ? [shellEnd, sceneAt] : null,
    intro: introAt != null ? [introAt, titleAt] : null,
    title: [titleAt, pressAt],
    loading: [pressAt, worldAt],
    play: [worldAt, playEnd],
  };
  // covered moments the build reports (window.__exolens_cover: an intro cut held black, a scene cover)
  const coverSpans = [];
  let open = null;
  for (const [t, key] of res.covers) {
    if (key.startsWith("on:") && open == null) open = [t, key.slice(3)];
    else if (key.startsWith("off:") && open != null) { coverSpans.push([open[0], t, open[1]]); open = null; }
  }
  if (open != null) coverSpans.push([open[0], Infinity, open[1]]);
  // a frame is covered when a cover span overlaps it (a hold begins inside the frame that draws the batch)
  const coveredAt = (t, g = 0) => coverSpans.some((c) => t + g > c[0] && t < c[1]);
  const kindCount = (lk) => { const c = {}; for (const l of lk) c[l[2]] = (c[l[2]] || 0) + 1; return c; };
  const f = res.frames;
  const phases = {};
  const longest = [];
  for (const ph of PHASES) {
    const b = bounds[ph];
    if (!b || b[0] == null || b[1] == null) { phases[ph] = null; continue; }
    // a frame belongs to the phase it starts in: the frame that builds a scene (and sets its mark) is
    // the last one of the phase before
    const all = [];
    for (let k = 1; k < f.length; k++) if (f[k - 1] >= b[0] && f[k - 1] < b[1]) all.push([f[k - 1], f[k] - f[k - 1]]);
    const seen = all.filter(([t, g]) => !coveredAt(t, g));
    const covered = all.filter(([t, g]) => coveredAt(t, g));
    const st = stats(seen.map(([, g]) => g));
    const med = st.p50_ms || 0;
    // a hitch: the time a frame takes beyond the phase's steady pace (its median). Software GL draws a 3D
    // frame in 0.3-1 s, so in play only the hitch says what a compile added (v4.5's "spike_ms")
    st.hitch_100 = seen.filter(([, g]) => g - med > 100).length;
    st.hitch_250 = seen.filter(([, g]) => g - med > 250).length;
    st.max_hitch_ms = seen.length ? Math.round(Math.max(...seen.map(([, g]) => g - med))) : null;
    // a stall against the frames around it (the median of the LOCAL frames before and after): a busier
    // view in software GL slows every frame of it for a while, a compile slows one
    const local = seen.map(([, g], i) => {
      const around = seen.slice(Math.max(0, i - LOCAL), i).concat(seen.slice(i + 1, i + 1 + LOCAL)).map(([, x]) => x).sort((a, c) => a - c);
      return around.length ? g - around[Math.floor(around.length / 2)] : 0;
    });
    st.stall_100 = local.filter((x) => x > 100).length;
    st.stall_250 = local.filter((x) => x > 250).length;
    st.max_stall_ms = local.length ? Math.round(Math.max(...local)) : null;
    st.frames_ms = all.map(([t, g]) => [Math.round(t - b[0]), Math.round(g), coveredAt(t, g) ? 1 : 0]);   // (to recount later)
    if (covered.length) {
      st.covered = { frames: covered.length, ms: Math.round(covered.reduce((a, [, g]) => a + g, 0)),
        max_ms: Math.round(Math.max(...covered.map(([, g]) => g))) };
    }
    if (OUTSIDE.includes(ph)) {
      for (const [t, g] of seen) {
        if (g <= 100) continue;
        const lk = res.links.filter((l) => l[0] >= t && l[0] < t + g);
        const tr = traced.filter(([at]) => at >= t && at < t + g).map(([, s]) => s);
        longest.push({ phase: ph, at_s: +((t - b[0]) / 1000).toFixed(2), ms: Math.round(g), hitch_ms: Math.round(g - med),
          links: lk.length, link_ms: Math.round(lk.reduce((a, l) => a + l[1], 0)), kinds: kindCount(lk), ...(TRACE ? { trace: tr.slice(0, 6) } : {}) });
      }
    }
    const lk = res.links.filter((l) => l[0] >= b[0] && l[0] < b[1]);
    phases[ph] = { dur_ms: Math.round(b[1] - b[0]), ...st, links: lk.length, link_ms: Math.round(lk.reduce((a, l) => a + l[1], 0)), link_kinds: kindCount(lk),
      links_covered: lk.filter((l) => coveredAt(l[0])).length };
  }
  const outside = { frames: 0, over_100: 0, over_250: 0, max_ms: 0, hitch_100: 0, hitch_250: 0, max_hitch_ms: 0, stall_100: 0, stall_250: 0, max_stall_ms: 0, links: 0 };
  for (const ph of OUTSIDE) {
    const p = phases[ph];
    if (!p) continue;
    for (const k of ["frames", "over_100", "over_250", "hitch_100", "hitch_250", "stall_100", "stall_250"]) outside[k] += p[k];
    outside.max_ms = Math.max(outside.max_ms, p.max_ms || 0);
    outside.max_hitch_ms = Math.max(outside.max_hitch_ms, p.max_hitch_ms || 0);
    outside.max_stall_ms = Math.max(outside.max_stall_ms, p.max_stall_ms || 0);
    outside.links += p.links - p.links_covered;
  }
  longest.sort((a, b) => b.ms - a.ms);
  // when the loader worker had stored everything (entries stopped growing), on the page clock
  let cacheFull = null;
  for (let k = 0; k < res.cache.length; k++) if (k === 0 || res.cache[k][1] !== res.cache[k - 1][1]) cacheFull = res.cache[k];
  const row = { label: process.env.LABEL || path.basename(webDir), pack: packArg, visit: name, cpu_throttle: CPU, title_s: TITLE_S, play_s: PLAY_S,
    wall_s: Math.round((Date.now() - t0) / 1000), load_avg: [+load0.toFixed(2), +load1.toFixed(2)],
    sources: res.shell && res.shell.sources, pack_file: res.shell && res.shell.packFile,
    quality: res.perf && res.perf.quality, load_ms: res.perf ? Math.round(res.perf.total_ms) : null,
    stages: res.perf ? Object.fromEntries(res.perf.stages.map((s) => [s.name, Math.round(s.ms)])) : null,
    phases, outside, longest: TRACE ? longest : longest.slice(0, 25),   // (traced: every frame over 100 ms, for attribution)
    covers: coverSpans.slice(0, 200).map(([a, b2, w]) => [Math.round(a), Number.isFinite(b2) ? Math.round(b2) : null, w]),
    cache_entries_last_change: cacheFull ? { at_s: +(cacheFull[0] / 1000).toFixed(1), entries: cacheFull[1] } : null,
    render: res.render, errors: errors.slice(0, 5),
    traffic: { came_by_title_mb: traffic.mbBy(res.origin + titleAt), came_by_landing_mb: traffic.mbBy(res.origin + worldAt), came_in_all_mb: traffic.mbBy(Infinity), landed_on: landedOn, ...needs },
    // TRACE_ALL=1 (with TRACE=1): every trace line and GL link on the page clock, for offline analysis
    ...(TRACE && process.env.TRACE_ALL === "1" ? { trace_all: trace.map((s) => { const p = s.split(" ");
      return [Math.round(Number(p[p[0] === "WARM_P" ? 1 : 2]) - res.origin), s]; }), links_all: res.links.map((l) => [Math.round(l[0]), Math.round(l[1])]),
      bounds } : {}) };
  console.log("FIRST_RUN", JSON.stringify(row));
  fs.appendFileSync(out, JSON.stringify(row) + "\n");
  const fmt = (p) => (p ? `${(p.dur_ms / 1000).toFixed(1)}s ${p.frames}f p50 ${p.p50_ms} max ${p.max_ms} >100:${p.over_100} >250:${p.over_250}` +
    ` hitch>100:${p.hitch_100} >250:${p.hitch_250} max+${p.max_hitch_ms} stall>100:${p.stall_100} >250:${p.stall_250} max+${p.max_stall_ms} links ${p.links}` +
    (p.covered ? ` (covered ${p.covered.frames}f ${(p.covered.ms / 1000).toFixed(1)}s, links ${p.links_covered})` : "") : "-");
  const tr = row.traffic;
  console.log(`  ${name.padEnd(5)} traffic  title: needs ${tr.need_title_mb} MB, ${tr.came_by_title_mb} came; landing: needs ${tr.need_landing_mb} MB, ${tr.came_by_landing_mb} came; packs in memory ${tr.memfs_mb} MB`);
  for (const ph of PHASES) console.log(`  ${name.padEnd(5)} ${ph.padEnd(8)} ${fmt(phases[ph])}`);
  console.log(`  ${name.padEnd(5)} outside  >100:${outside.over_100} >250:${outside.over_250} max ${outside.max_ms} hitch>100:${outside.hitch_100}` +
    ` >250:${outside.hitch_250} max+${outside.max_hitch_ms} stall>100:${outside.stall_100} >250:${outside.stall_250} max+${outside.max_stall_ms} links ${outside.links}  (load ${load0.toFixed(2)} → ${load1.toFixed(2)})`);
}

try {
  for (const v of visitsArg.split(",")) await visit(v);
} catch (e) {
  console.error(e);
  process.exit(1);
}
process.exit(0);
