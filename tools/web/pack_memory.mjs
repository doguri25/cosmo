// Download and memory of a web build on a phone profile (iPhone 14 screen, touch, iOS UA, S3TC hidden
// like an Apple GPU before the M chips), in headless Chromium with SwiftShader.
// Usage: NODE_PATH=... node tools/web/pack_memory.mjs <label>=<build dir>[:sw] [...] [--runs N]
// For each build, alternating, N runs (default 2), each on a fresh browser profile on disk:
//   <dir>      lands on Aether (quality low) with ?sw=0&store=0: no service worker, Godot downloads
//              the files itself and nothing is stored (v4.2.0 ignores both parameters)
//   <dir>:sw   the way a visitor gets it: the first visit (download, stored on the way by the shell's
//              loader worker), then a second visit in a new browser on the same profile (engine and
//              pack from Cache Storage)
// sampling every 250 ms until 8 s after the world is ready:
//   pack     the (core) pack the page fetched and its size as shipped
//   memfs    the packs in the engine's own file system at the end (raw; v4.8: core and what is mounted)
//   rss      peak resident memory of the page's renderer process (JS heap, ArrayBuffers, wasm heap)
//   js       peak JS heap (CDP Runtime.getHeapUsage)
// Prints one JSON line per visit and a median summary per build and visit.
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { DEVICES, HIDE_S3TC } from "./pwa_checks.mjs";
import { packNeeds } from "./traffic.mjs";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "../..");
const args = process.argv.slice(2);
const runs = args.includes("--runs") ? Number(args[args.indexOf("--runs") + 1]) : 2;
const builds = args.filter((a) => a.includes("=")).map((a) => {
  const [label, spec] = a.split("=");
  const sw = spec.endsWith(":sw");
  return { label, dir: path.resolve(sw ? spec.slice(0, -3) : spec), sw };
});
if (!builds.length) { console.error("usage: pack_memory.mjs label=dir[:sw] [label=dir ...] [--runs N]"); process.exit(2); }

const rssOf = (pid) => {
  try {
    const s = fs.readFileSync(`/proc/${pid}/status`, "utf8");
    return Number(/VmRSS:\s+(\d+)/.exec(s)[1]) * 1024;
  } catch { return 0; }
};
// renderer processes of the browser that runs with this profile (its renderers do not name it)
const procs = () => fs.readdirSync("/proc").filter((d) => /^\d+$/.test(d)).map((pid) => {
  try {
    const cmd = fs.readFileSync(`/proc/${pid}/cmdline`, "utf8").replace(/\0/g, " ");
    const ppid = Number(fs.readFileSync(`/proc/${pid}/stat`, "utf8").split(") ")[1].split(" ")[1]);
    return { pid: Number(pid), ppid, cmd };
  } catch { return null; }
}).filter(Boolean);
function renderersOf(profile) {
  const all = procs();
  const browser = all.find((p) => p.cmd.includes(`--user-data-dir=${profile}`) && !p.cmd.includes("--type="));
  if (!browser) return [];
  const byPid = new Map(all.map((p) => [p.pid, p]));
  const under = (p) => { for (let q = p; q; q = byPid.get(q.ppid)) if (q.pid === browser.pid) return true; return false; };
  return all.filter((p) => p.cmd.includes("--type=renderer") && under(p)).map((p) => p.pid);
}

async function visit(ctx, profile, page, url) {
  const cdp = await ctx.newCDPSession(page);
  let peakRss = 0, peakJs = 0, world = 0;
  const t0 = Date.now();
  await page.goto(url, { waitUntil: "commit" });
  while (Date.now() - t0 < 300000) {
    for (const pid of renderersOf(profile)) peakRss = Math.max(peakRss, rssOf(pid));
    try { peakJs = Math.max(peakJs, (await cdp.send("Runtime.getHeapUsage")).usedSize); } catch { /* navigating */ }
    if (!world && (await page.evaluate(() => window.__exolens && window.__exolens.scene === "world").catch(() => false))) world = Date.now();
    if (world && Date.now() - world > 8000) break;
    await new Promise((r) => setTimeout(r, 250));
  }
  const info = await page.evaluate(() => ({ shell: window.__shell }));
  info.needs = await page.evaluate(packNeeds, "aether").catch(() => null);
  await cdp.detach().catch(() => {});
  return { peakRss, peakJs, world: world ? world - t0 : null, ...info };
}

async function measure(build, port) {
  const server = spawn("python3", ["-c", `import sys; sys.path.insert(0, ${JSON.stringify(path.join(root, "tools"))}); import serve_web, http.server; serve_web.Server(("127.0.0.1", ${port}), serve_web.make_handler(${JSON.stringify(build.dir)}, max_age=600)).serve_forever()`], { stdio: "ignore" });
  await new Promise((r) => setTimeout(r, 800));
  // a profile on disk, like a phone's: the cached visit runs in a new browser on the same profile
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), "exolens-mem-"));
  const open = async () => {
    const ctx = await chromium.launchPersistentContext(profile, { ...DEVICES.iphone, args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"] });
    await ctx.addInitScript(HIDE_S3TC);
    return { ctx, page: ctx.pages()[0] || await ctx.newPage() };
  };
  const base = `http://127.0.0.1:${port}/index.html?planet=aether&skip_intro=1&quality=low`;
  const out = [];
  const record = (kind, v) => {
    const pack = v.shell && v.shell.packFile ? v.shell.packFile : "index.pck";
    const r = { build: build.label, visit: kind, pack, pack_mb: +(fs.statSync(path.join(build.dir, pack)).size / 1e6).toFixed(1),
      sources: v.shell && v.shell.sources ? Object.values(v.shell.sources).join("/") : "-",
      memfs_mb: v.needs ? v.needs.memfs_mb : null, rss_mb: +(v.peakRss / 1e6).toFixed(0), js_mb: +(v.peakJs / 1e6).toFixed(0), world_s: v.world ? +(v.world / 1000).toFixed(1) : null };
    out.push(r);
    console.log(JSON.stringify(r));
  };
  let { ctx, page } = await open();
  if (!build.sw) {
    record("plain", await visit(ctx, profile, page, `${base}&sw=0&store=0`));
  } else {
    record("first", await visit(ctx, profile, page, base));
    // wait until the engine and the pack are stored (their index entries), then a new browser
    for (let i = 0; i < 240; i++) {
      const done = await page.evaluate(async () => {
        const names = [];
        for (const k of await caches.keys()) for (const r of await (await caches.open(k)).keys()) names.push(r.url.split("/").pop());
        return names.some((n) => /^index(\.[0-9a-f]{10})?\.wasm(\.gz)?$/.test(n)) && names.some((n) => /^index\..*pck(\.gz)?$/.test(n));   // v4.4: content names
      });
      if (done) break;
      await new Promise((r) => setTimeout(r, 500));
    }
    await ctx.close();
    ({ ctx, page } = await open());
    record("cached", await visit(ctx, profile, page, base));
  }
  await ctx.close();
  fs.rmSync(profile, { recursive: true, force: true });
  server.kill();
  return out;
}

const all = [];
for (let i = 0; i < runs; i++) {
  for (const b of builds) all.push(...(await measure(b, (Number(process.env.PORT) || 8780) + all.length)));
}
const median = (xs) => { const s = [...xs].sort((a, b) => a - b); return s[Math.floor((s.length - 1) / 2)]; };
for (const b of builds) {
  for (const kind of [...new Set(all.filter((r) => r.build === b.label).map((r) => r.visit))]) {
    const rs = all.filter((r) => r.build === b.label && r.visit === kind);
    console.log(`${b.label} (${kind}): ${rs[0].pack} ${rs[0].pack_mb} MB [${rs[0].sources}], packs in memory ${rs[0].memfs_mb} MB, peak renderer RSS ${median(rs.map((r) => r.rss_mb))} MB, peak JS heap ${median(rs.map((r) => r.js_mb))} MB, world after ${median(rs.map((r) => r.world_s))} s (median of ${rs.length})`);
  }
}
