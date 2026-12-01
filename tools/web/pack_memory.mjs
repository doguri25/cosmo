// Download and memory of a web build on a phone profile (iPhone 14 screen, touch, iOS UA, S3TC hidden
// like an Apple GPU before the M chips), in headless Chromium with SwiftShader.
// Usage: NODE_PATH=... node tools/web/pack_memory.mjs <label>=<build dir> [<label>=<build dir> ...] [--runs N]
// For each build, alternating, N runs (default 2): lands on Aether (quality low, no service worker)
// and samples every 250 ms until 8 s after the world is ready:
//   pack     the .pck the page fetched and its size
//   rss      peak resident memory of the page's renderer process (JS heap, ArrayBuffers, wasm heap)
//   js       peak JS heap (CDP Runtime.getHeapUsage)
// Prints one JSON line per run and a median summary per build.
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";
import { DEVICES, HIDE_S3TC } from "./pwa_checks.mjs";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "../..");
const args = process.argv.slice(2);
const runs = args.includes("--runs") ? Number(args[args.indexOf("--runs") + 1]) : 2;
const builds = args.filter((a) => a.includes("=")).map((a) => { const [label, dir] = a.split("="); return { label, dir: path.resolve(dir) }; });
if (!builds.length) { console.error("usage: pack_memory.mjs label=dir [label=dir ...] [--runs N]"); process.exit(2); }

const rssOf = (pid) => {
  try {
    const s = fs.readFileSync(`/proc/${pid}/status`, "utf8");
    return Number(/VmRSS:\s+(\d+)/.exec(s)[1]) * 1024;
  } catch { return 0; }
};

async function measure(build, port) {
  const server = spawn("python3", ["-c", `import sys; sys.path.insert(0, ${JSON.stringify(path.join(root, "tools"))}); import serve_web, http.server; serve_web.Server(("127.0.0.1", ${port}), serve_web.make_handler(${JSON.stringify(build.dir)})).serve_forever()`], { stdio: "ignore" });
  await new Promise((r) => setTimeout(r, 800));
  const browser = await chromium.launch({ args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"] });
  const bcdp = await browser.newBrowserCDPSession();
  const ctx = await browser.newContext(DEVICES.iphone);
  await ctx.addInitScript(HIDE_S3TC);
  const page = await ctx.newPage();
  const cdp = await ctx.newCDPSession(page);
  const before = new Set((await bcdp.send("SystemInfo.getProcessInfo")).processInfo.filter((p) => p.type === "renderer").map((p) => p.id));
  let peakRss = 0, peakJs = 0, world = 0;
  const t0 = Date.now();
  await page.goto(`http://127.0.0.1:${port}/index.html?sw=0&planet=aether&skip_intro=1&quality=low`, { waitUntil: "commit" });
  while (Date.now() - t0 < 240000) {
    const procs = (await bcdp.send("SystemInfo.getProcessInfo")).processInfo.filter((p) => p.type === "renderer");
    for (const p of procs) if (!before.has(p.id) || procs.length === 1) peakRss = Math.max(peakRss, rssOf(p.id));
    try { peakJs = Math.max(peakJs, (await cdp.send("Runtime.getHeapUsage")).usedSize); } catch { /* navigating */ }
    if (!world && (await page.evaluate(() => window.__exolens && window.__exolens.scene === "world").catch(() => false))) world = Date.now();
    if (world && Date.now() - world > 8000) break;
    await new Promise((r) => setTimeout(r, 250));
  }
  const packs = await page.evaluate(() => performance.getEntriesByType("resource").filter((e) => e.name.endsWith(".pck")).map((e) => new URL(e.name).pathname.split("/").pop()));
  await browser.close();
  server.kill();
  const pack = packs[0] || "?";
  return { build: build.label, pack, pack_mb: +(fs.statSync(path.join(build.dir, pack)).size / 1e6).toFixed(1),
    rss_mb: +(peakRss / 1e6).toFixed(0), js_mb: +(peakJs / 1e6).toFixed(0), world_s: world ? +((world - t0) / 1000).toFixed(1) : null };
}

const all = [];
for (let i = 0; i < runs; i++) {
  for (const b of builds) {
    const r = await measure(b, 8780 + all.length);
    all.push(r);
    console.log(JSON.stringify(r));
  }
}
const median = (xs) => { const s = [...xs].sort((a, b) => a - b); return s[Math.floor((s.length - 1) / 2)]; };
for (const b of builds) {
  const rs = all.filter((r) => r.build === b.label);
  console.log(`${b.label}: ${rs[0].pack} ${rs[0].pack_mb} MB, peak renderer RSS ${median(rs.map((r) => r.rss_mb))} MB, peak JS heap ${median(rs.map((r) => r.js_mb))} MB, world after ${median(rs.map((r) => r.world_s))} s (median of ${rs.length})`);
}
