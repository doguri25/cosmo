// Web smoke test for the exported game (build/web).
// Usage: node tools/smoke_test.mjs <screenshot_dir>
// Serves build/web, opens it in headless Chromium (WebGL 2 via SwiftShader), and checks:
// loader shell (Vite + WebGL2 + Canvas2D) -> intro -> title, every planet (Boreas, Corvus and Lyra), one cave,
// the market street, a night and a dusk sky with a fixed seed, the academy tab (desktop and phone),
// a phone-sized viewport, and the shell's error card when the
// engine script cannot load. Fails on console errors.
// v4.3 (tools/web/pwa_checks.mjs, also with --shell-only): the pack each device downloads, the game
// on the phone pack inside the safe area, the manifest, the service worker, an offline start, a new
// release after one reload and one pack in Cache Storage. The server sends max-age=600 like GitHub
// Pages. SMOKE_PORT picks another port (default 8765; the next one is used too).
// v4.8 (tools/web/pack_checks.mjs, also with --shell-only, or alone with --packs-only): the add-on packs.
// v4.8 (tools/web/ui_checks.mjs, or alone with --ui-only): a new game by keys and by fingers, the menus.
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { packChecks } from "./web/pack_checks.mjs";
import { pwaChecks } from "./web/pwa_checks.mjs";
import { uiChecks } from "./web/ui_checks.mjs";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }

const outDir = process.argv.slice(2).find((a) => !a.startsWith("--")) || "smoke-shots";
const SHELL_ONLY = process.argv.includes("--shell-only");
const PACKS_ONLY = process.argv.includes("--packs-only");
const UI_ONLY = process.argv.includes("--ui-only");
fs.mkdirSync(outDir, { recursive: true });
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const PORT = Number(process.env.SMOKE_PORT || 8765);
const BASE = `http://localhost:${PORT}/index.html`;
// the planet checks skip the service worker (it would store a 250 MB pack per browser context);
// the shell check and the v4.3 checks keep it
const GAME = `${BASE}?sw=0`;
// files put here are served instead of the build's: the "new release" of the update check
const overlay = fs.mkdtempSync(path.join(os.tmpdir(), "exolens-overlay-"));
// refuse to test whatever else might be listening on the port
// read each probe's body in full: leaving it unread can crash Node's fetch (undici "assert(!this.paused)")
const probe = () => fetch(BASE).then(async (r) => { await r.arrayBuffer().catch(() => {}); return r.ok; }, () => false);
const busy = await fetch(BASE).then(async (r) => { await r.arrayBuffer().catch(() => {}); return true; }, () => false);
if (busy) { console.error(`port ${PORT} is already in use — stop that server first`); process.exit(2); }
const server = spawn("python3", [path.join(root, "tools/serve_web.py"), String(PORT), "--overlay", overlay, "--max-age", "600"], { stdio: ["ignore", "pipe", "inherit"] });
server.on("exit", (code) => { if (code) { console.error(`serve_web.py exited with ${code}`); process.exit(2); } });
process.on("exit", () => { server.kill(); fs.rmSync(overlay, { recursive: true, force: true }); });   // never leave the server holding the port
for (let i = 0; i < 50 && !(await probe()); i++) await new Promise((r) => setTimeout(r, 200));
if (!(await probe())) { console.error("web server did not start"); process.exit(2); }
const PLANETS = ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies", "architect",
  "mnemosyne", "abyssia", "terminus", "lumen", "thalassia", "meteora", "nyx"];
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

async function shellChecks(browser) {
  // 1) the loader shows, reports progress, then removes itself once the engine runs
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 720 } });
  const page = await ctx.newPage();
  const errors = [];
  page.on("console", (m) => { if (m.type() === "error" && !BENIGN.some((r) => r.test(m.text()))) errors.push(m.text()); });
  page.on("pageerror", (e) => errors.push(String(e)));
  try {
    await page.goto(BASE, { waitUntil: "domcontentloaded" });
    await page.waitForSelector("#shell .title", { timeout: 10000 });
    await page.waitForTimeout(700);
    await page.screenshot({ path: path.join(outDir, "00-shell.png") });
    const gl = await page.evaluate(() => window.__shellGL === true);
    if (!gl) failures.push("shell: WebGL2 nebula canvas missing");
    await page.waitForFunction(() => window.__shell && window.__shell.state === "ready", null, { timeout: 120000 });
    await page.waitForFunction(() => !document.getElementById("shell"), null, { timeout: 5000 });
    console.log("ok   00-shell (loader shown, then removed)");
  } catch (e) {
    failures.push(`shell: ${e.message.split("\n")[0]}`);
    console.log("FAIL 00-shell");
  }
  if (errors.length) failures.push(`shell: console errors:\n    ${errors.slice(0, 8).join("\n    ")}`);
  await ctx.close();
  // 2) failures show an error card (never a blank or frozen page) and raise no uncaught errors:
  //    the engine script is missing, or it throws while starting
  const cases = [
    ["missing engine script", (r) => r.abort(), null],
    ["engine throws on start", (r) => r.fulfill({ contentType: "text/javascript",
      body: "window.Engine = function () { throw new Error('engine init failed'); }; window.Engine.getMissingFeatures = function () { return []; };" }), "engine init failed"],
  ];
  for (const [label, handler, expect] of cases) {
    const c = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
    const pg = await c.newPage();
    const uncaught = [];
    pg.on("pageerror", (e) => uncaught.push(String(e)));
    await pg.route(/\/index\.js(\?|$)/, handler);   // the loader URL carries ?v=<build>
    try {
      await pg.goto(BASE, { waitUntil: "domcontentloaded" });
      await pg.waitForSelector("#shell-notice:not([hidden])", { timeout: 20000 });
      const msg = (await pg.textContent("#shell-notice-text")) || "";
      if (!msg.trim()) throw new Error("error card has no message");
      if (expect && !msg.includes(expect)) throw new Error(`error card says "${msg}"`);
      await pg.waitForTimeout(800);
      if (uncaught.length) throw new Error(`uncaught: ${uncaught[0]}`);
      if (!expect) await pg.screenshot({ path: path.join(outDir, "00-shell-error-mobile.png") });
      console.log(`ok   00-shell-error (${label})`);
    } catch (e) {
      failures.push(`shell error card (${label}): ${e.message.split("\n")[0]}`);
      console.log(`FAIL 00-shell-error (${label})`);
    }
    await c.close();
  }
}

const browser = await chromium.launch({ args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--autoplay-policy=no-user-gesture-required"] });
try {
  const webDir = path.join(root, "build", "web");
  if (!PACKS_ONLY && !UI_ONLY) {
    await shellChecks(browser);
    await pwaChecks(browser, { base: BASE, outDir, failures, overlay, benign: BENIGN, webDir });
  }
  if (!UI_ONLY) await packChecks(browser, { base: BASE, port: PORT, outDir, failures, benign: BENIGN, webDir, root, overlay });
  if (!SHELL_ONLY && !PACKS_ONLY && !UI_ONLY) await mainChecks(browser);
  if (!SHELL_ONLY && !PACKS_ONLY) await uiChecks(browser, { run, game: GAME, outDir, waitScene });
} finally {
  await browser.close();
  server.kill();
}
if (failures.length) {
  console.log("\nSMOKE FAILED\n" + failures.join("\n"));
  process.exit(1);
}
console.log("\nSMOKE PASSED");

async function mainChecks(browser) {
  await run(browser, "01-intro", GAME, "intro", "", { settle: 6000 }, async (page) => {
    await page.mouse.click(640, 360);
    await page.keyboard.press("Escape");
    await waitScene(page, "title", "", 60000);
    await page.waitForTimeout(1500);
    await page.screenshot({ path: path.join(outDir, "02-title.png") });
  });
  for (const p of PLANETS) {
    await run(browser, `planet-${p}`, `${GAME}&planet=${p}&skip_intro=1`, "world", p);
  }
  await run(browser, "cave-glacies", `${GAME}&planet=glacies&cave=1&skip_intro=1`, "cave", "glacies");
  await run(browser, "market", `${GAME}&planet=novaterra&skip_intro=1&pose=0,40,180,-4`, "world", "novaterra");
  await run(browser, "night-aether", `${GAME}&planet=aether&skip_intro=1&time=night&seed=7`, "world", "aether");
  await run(browser, "seeded-mnemosyne", `${GAME}&planet=mnemosyne&skip_intro=1&seed=42&time=dusk`, "world", "mnemosyne");
  await run(browser, "academy", `${GAME}&planet=novaterra&skip_intro=1&terminal=academy`, "terminal", "academy");
  await run(browser, "mobile-academy", `${GAME}&planet=novaterra&skip_intro=1&quality=low&terminal=academy`, "terminal", "academy",
    { context: { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true } });
  await run(browser, "mobile-aether", `${GAME}&planet=aether&skip_intro=1&quality=low`, "world", "aether",
    { context: { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true } });
  await run(browser, "mobile-title", `${GAME}&skip_intro=1`, "title", "",
    { context: { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true } });
}
