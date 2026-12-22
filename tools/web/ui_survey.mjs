// Screenshots of the web build on phones, tablets and desktops (v4.4 B1 bug hunt), with the console
// of each page. One page load per device: the HUD (touch controls shown by a tap on touch screens),
// every terminal tab, the map (also at 2×), the help and the settings, by keyboard; then the cave HUD
// and the title's steps (v4.8).
// Usage: node tools/web/ui_survey.mjs <out_dir> [device,device...] [--planet=pyro] [--jpg]
// Devices are standalone web apps (the page fills the screen) with the notch / home-indicator safe
// areas of each phone (Chromium's safe-area override), like an app started from the home screen.
// Serves build/web on SURVEY_PORT (default 8767). Writes <out_dir>/<device>__<screen>.png and
// <out_dir>/console.json (console errors and warnings per device).
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }

const IPHONE_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1";
const IPAD_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15";
const ANDROID_UA = "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36";
const phone = (w, h, dpr, ua, inset) => ({ context: { viewport: { width: w, height: h }, deviceScaleFactor: dpr, isMobile: true, hasTouch: true, userAgent: ua }, inset });
export const SURVEY_DEVICES = {
  "iphone-se-portrait": phone(375, 667, 2, IPHONE_UA, null),
  "iphone-se-landscape": phone(667, 375, 2, IPHONE_UA, null),
  "iphone14-portrait": phone(390, 844, 3, IPHONE_UA, { top: 47, bottom: 34, left: 0, right: 0 }),
  "iphone14-landscape": phone(844, 390, 3, IPHONE_UA, { top: 0, bottom: 21, left: 47, right: 47 }),
  "iphone-promax-portrait": phone(430, 932, 3, IPHONE_UA, { top: 59, bottom: 34, left: 0, right: 0 }),
  "iphone-promax-landscape": phone(932, 430, 3, IPHONE_UA, { top: 0, bottom: 21, left: 59, right: 59 }),
  "ipad-portrait": phone(820, 1180, 2, IPAD_UA, { top: 24, bottom: 20, left: 0, right: 0 }),
  "ipad-landscape": phone(1180, 820, 2, IPAD_UA, { top: 24, bottom: 20, left: 0, right: 0 }),
  "android-portrait": phone(412, 915, 2.625, ANDROID_UA, null),
  "android-landscape": phone(915, 412, 2.625, ANDROID_UA, null),
  // v4.4 review: near-square screens (foldables, split views) and a Galaxy Z Fold outer screen in landscape
  "fold-inner": phone(673, 731, 2.625, ANDROID_UA, null),
  "near-square-1.2": phone(690, 828, 2, ANDROID_UA, null),
  "square-tablet": phone(800, 800, 2, IPAD_UA, null),
  "fold-outer-landscape": phone(653, 280, 2.625, ANDROID_UA, null),
  "desktop-1280": { context: { viewport: { width: 1280, height: 720 } } },
  "desktop-1920": { context: { viewport: { width: 1920, height: 1080 } } },
  "desktop-narrow": { context: { viewport: { width: 1024, height: 768 } } },
};
const TABS = ["shop", "codex", "mission", "academy", "planet", "warp"];

const args = process.argv.slice(2);
const outDir = args.find((a) => !a.startsWith("--")) || "ui-survey";
const pick = (args.filter((a) => !a.startsWith("--"))[1] || "").split(",").filter(Boolean);
const planet = (args.find((a) => a.startsWith("--planet=")) || "--planet=pyro").split("=")[1];
const asJpg = args.includes("--jpg");
fs.mkdirSync(outDir, { recursive: true });
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..", "..");
const PORT = Number(process.env.SURVEY_PORT || 8767);
const BASE = `http://localhost:${PORT}/index.html`;
const probe = () => fetch(BASE).then(async (r) => { await r.arrayBuffer().catch(() => {}); return r.ok; }, () => false);
if (await probe()) { console.error(`port ${PORT} is already in use`); process.exit(2); }
const server = spawn("python3", [path.join(root, "tools/serve_web.py"), String(PORT)], { stdio: ["ignore", "pipe", "inherit"] });
process.on("exit", () => server.kill());
for (let i = 0; i < 50 && !(await probe()); i++) await new Promise((r) => setTimeout(r, 200));

const BENIGN = [/GPU stall due to ReadPixels/, /AudioContext was not allowed/, /favicon/];
const logs = {};
const browser = await chromium.launch({ args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--autoplay-policy=no-user-gesture-required"] });
const shot = async (page, dev, name) => {
  const file = path.join(outDir, `${dev}__${name}.${asJpg ? "jpg" : "png"}`);
  await page.screenshot(asJpg ? { path: file, type: "jpeg", quality: 80 } : { path: file });
  console.log("  ", path.basename(file));
};
const waitScene = (page, scene, timeout = 240000) => page.waitForFunction((s) => window.__exolens && window.__exolens.scene === s, scene, { timeout, polling: 500 });

async function open(dev, query) {
  const d = SURVEY_DEVICES[dev];
  const ctx = await browser.newContext(d.context);
  const page = await ctx.newPage();
  if (d.inset) {
    const cdp = await ctx.newCDPSession(page);
    const i = d.inset;
    await cdp.send("Emulation.setSafeAreaInsetsOverride", { insets: { top: i.top, topMax: i.top, left: i.left, leftMax: i.left, bottom: i.bottom, bottomMax: i.bottom, right: i.right, rightMax: i.right } });
  }
  const list = (logs[dev] = logs[dev] || []);
  page.on("console", (m) => { if ((m.type() === "error" || m.type() === "warning") && !BENIGN.some((r) => r.test(m.text()))) list.push(`${m.type()}: ${m.text()}`); });
  page.on("pageerror", (e) => list.push(`pageerror: ${e}`));
  await page.goto(`${BASE}?sw=0&${query}`);
  return { ctx, page };
}

// a tap on an empty spot of the game view (left third, a little above the middle) shows the touch controls
const tapView = async (page) => {
  const vp = page.viewportSize();
  await page.touchscreen.tap(Math.round(vp.width * 0.3), Math.round(vp.height * 0.55));
};

// the map's 2배 확대: at the bottom, left of 표시 지우기 (beside the map on a wide screen)
const zoomSpot = (page) => {
  const { width: w, height: h } = page.viewportSize();
  return w >= h * 1.25 ? [Math.round((h + w) / 2 - (w - h) * 0.25), h - 50] : [Math.round(w * 0.25), h - 58];
};

const devices = pick.length ? pick : Object.keys(SURVEY_DEVICES);
for (const dev of devices) {
  const t0 = Date.now();
  const touch = !!SURVEY_DEVICES[dev].context.hasTouch;
  console.log(dev);
  try {
    let { ctx, page } = await open(dev, `planet=${planet}&skip_intro=1&quality=low&seed=7&time=noon`);
    await waitScene(page, "world");
    await page.waitForTimeout(5000);
    await shot(page, dev, "hud");
    if (touch) {
      await tapView(page);
      await page.waitForTimeout(800);
      await shot(page, dev, "hud-touch");
    }
    await page.keyboard.press("t");
    await waitScene(page, "terminal", 30000);
    const first = await page.evaluate(() => window.__exolens.detail);   // v4.8: the tab looked at last
    for (let i = TABS.indexOf(first); i > 0; i--) await page.keyboard.press("q");
    for (let i = 0; i < TABS.length; i++) {
      await page.waitForTimeout(900);
      await shot(page, dev, `terminal-${TABS[i]}`);
      await page.keyboard.press("e");
    }
    await page.keyboard.press("Escape");
    await page.waitForTimeout(500);
    await page.keyboard.press("m");
    await page.waitForTimeout(1200);
    await shot(page, dev, "map");
    if (!touch) await page.keyboard.press("Enter");   // (the zoom button has the focus)
    else await page.touchscreen.tap(...zoomSpot(page));
    await page.waitForTimeout(500);
    await shot(page, dev, "map-2x");
    await page.keyboard.press("m");
    await page.waitForTimeout(400);
    await page.keyboard.press("h");
    await page.waitForTimeout(900);
    await shot(page, dev, "help");
    await page.keyboard.press("h");
    await page.waitForTimeout(400);
    await page.keyboard.press("o");
    await page.waitForTimeout(900);
    await shot(page, dev, "settings");
    await ctx.close();
    ({ ctx, page } = await open(dev, `planet=glacies&cave=1&skip_intro=1&quality=low&seed=7`));
    await waitScene(page, "cave");
    await page.waitForTimeout(4000);
    if (touch) await tapView(page);
    await page.waitForTimeout(600);
    await shot(page, dev, "cave");
    await ctx.close();
    ({ ctx, page } = await open(dev, "skip_intro=1"));
    await waitScene(page, "title");
    await page.waitForTimeout(2500);
    await shot(page, dev, "title");
    for (const step of ["mode", "role", "planet"]) {
      await page.keyboard.press("Enter");
      await page.waitForFunction((s) => window.__exolens.detail === s, step, { timeout: 15000 });
      await page.waitForTimeout(600);
      await shot(page, dev, `title-${step}`);
    }
    await ctx.close();
    console.log(`   ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  } catch (e) {
    console.log(`FAIL ${dev}: ${String(e.message || e).split("\n")[0]}`);
    (logs[dev] = logs[dev] || []).push(`survey: ${e}`);
  }
}
fs.writeFileSync(path.join(outDir, "console.json"), JSON.stringify(logs, null, 1));
await browser.close();
server.kill();
process.exit(0);
