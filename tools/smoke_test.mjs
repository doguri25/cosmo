// Web smoke test for the exported game (build/web).
// Usage: node tools/smoke_test.mjs <screenshot_dir>
// Serves build/web, opens it in headless Chromium (WebGL 2 via SwiftShader), and checks:
// intro -> title, every planet, one cave, and a phone-sized viewport. Fails on console errors.
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }

const outDir = process.argv[2] || "smoke-shots";
fs.mkdirSync(outDir, { recursive: true });
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const PORT = 8765;
const BASE = `http://localhost:${PORT}/index.html`;
// refuse to test whatever else might be listening on the port
const busy = await fetch(BASE).then(() => true, () => false);
if (busy) { console.error(`port ${PORT} is already in use — stop that server first`); process.exit(2); }
const server = spawn("python3", [path.join(root, "tools/serve_web.py"), String(PORT)], { stdio: ["ignore", "pipe", "inherit"] });
server.on("exit", (code) => { if (code) { console.error(`serve_web.py exited with ${code}`); process.exit(2); } });
for (let i = 0; i < 50 && !(await fetch(BASE).then((r) => r.ok, () => false)); i++) await new Promise((r) => setTimeout(r, 200));
if (!(await fetch(BASE).then((r) => r.ok, () => false))) { console.error("web server did not start"); process.exit(2); }
const PLANETS = ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies", "architect"];
const BENIGN = [/GPU stall due to ReadPixels/, /AudioContext was not allowed/, /favicon/];
const failures = [];

async function waitScene(page, scene, detail, timeout = 180000) {
  await page.waitForFunction(([s, d]) => window.__exolens && window.__exolens.scene === s && (!d || window.__exolens.detail === d),
    [scene, detail], { timeout, polling: 500 });
}

async function run(browser, name, url, scene, detail, opts = {}, after) {
  const ctx = await browser.newContext(opts.context || { viewport: { width: 1280, height: 720 } });
  const page = await ctx.newPage();
  const errors = [];
  page.on("console", (m) => { if (m.type() === "error" && !BENIGN.some((r) => r.test(m.text()))) errors.push(m.text()); });
  page.on("pageerror", (e) => errors.push(String(e)));
  const t0 = Date.now();
  try {
    await page.goto(url);
    await waitScene(page, scene, detail);
    await page.waitForTimeout(opts.settle ?? 4000);
    await page.screenshot({ path: path.join(outDir, `${name}.png`) });
    if (after) await after(page);
    console.log(`ok   ${name}  (${((Date.now() - t0) / 1000).toFixed(1)}s)`);
  } catch (e) {
    failures.push(`${name}: ${e.message.split("\n")[0]}`);
    await page.screenshot({ path: path.join(outDir, `${name}-FAILED.png`) }).catch(() => {});
    console.log(`FAIL ${name}`);
  }
  if (errors.length) failures.push(`${name}: console errors:\n    ${errors.slice(0, 8).join("\n    ")}`);
  await ctx.close();
}

const browser = await chromium.launch({ args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--autoplay-policy=no-user-gesture-required"] });
try {
  await run(browser, "01-intro", BASE, "intro", "", { settle: 6000 }, async (page) => {
    await page.mouse.click(640, 360);
    await page.keyboard.press("Escape");
    await waitScene(page, "title", "", 60000);
    await page.waitForTimeout(1500);
    await page.screenshot({ path: path.join(outDir, "02-title.png") });
  });
  for (const p of PLANETS) {
    await run(browser, `planet-${p}`, `${BASE}?planet=${p}&skip_intro=1`, "world", p);
  }
  await run(browser, "cave-glacies", `${BASE}?planet=glacies&cave=1&skip_intro=1`, "cave", "glacies");
  await run(browser, "mobile-aether", `${BASE}?planet=aether&skip_intro=1&quality=low`, "world", "aether",
    { context: { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true } });
} finally {
  await browser.close();
  server.kill();
}
if (failures.length) {
  console.log("\nSMOKE FAILED\n" + failures.join("\n"));
  process.exit(1);
}
console.log("\nSMOKE PASSED");
