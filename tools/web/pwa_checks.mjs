// v4.3 web checks run by tools/smoke_test.mjs: which pack each device downloads, the game on the
// phone pack, the safe area, and the installable app (manifest, service worker, offline start,
// a new release after one reload, one pack in Cache Storage, saves kept offline).
import fs from "node:fs";
import path from "node:path";

const IPHONE_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1";
// iPadOS Safari asks for desktop sites: a Mac user agent, but touch and a coarse pointer
const IPAD_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15";
export const DEVICES = {
  desktop: { viewport: { width: 1280, height: 720 } },
  iphone: { viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true, userAgent: IPHONE_UA },
  ipad: { viewport: { width: 820, height: 1180 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, userAgent: IPAD_UA },
};
// Apple GPUs before the M chips have no S3TC/BPTC/RGTC: hide them from WebGL (Godot sees the same)
export const HIDE_S3TC = `(() => {
  const hidden = /^(WEBGL_compressed_texture_s3tc(_srgb)?|EXT_texture_compression_(bptc|rgtc))$/;
  for (const C of [self.WebGLRenderingContext, self.WebGL2RenderingContext]) {
    if (!C) continue;
    const p = C.prototype, ge = p.getExtension, gs = p.getSupportedExtensions;
    p.getExtension = function (n) { return hidden.test(n) ? null : ge.call(this, n); };
    p.getSupportedExtensions = function () { return (gs.call(this) || []).filter((n) => !hidden.test(n)); };
  }
})();`;
const PNG_SIZE = (buf) => [buf.readUInt32BE(16), buf.readUInt32BE(20)];

export async function pwaChecks(browser, { base, outDir, failures, overlay, benign, webDir }) {
  const origin = new URL(base).origin;
  const ok = (name, t0) => console.log(`ok   ${name}  (${((Date.now() - t0) / 1000).toFixed(1)}s)`);
  const fail = (name, e) => {
    failures.push(`${name}: ${String(e && e.message ? e.message : e).split("\n")[0]}`);
    console.log(`FAIL ${name}`);
  };
  const watch = (page, errors) => {
    page.on("console", (m) => { if (m.type() === "error" && !benign.some((r) => r.test(m.text()))) errors.push(m.text()); });
    page.on("pageerror", (e) => errors.push(String(e)));
  };
  const packsRequested = (page) => page.evaluate(() => performance.getEntriesByType("resource").map((e) => new URL(e.name).pathname.split("/").pop()).filter((n) => n.endsWith(".pck")));
  const shellState = (page) => page.evaluate(() => window.__shell);
  const waitReady = (page, timeout = 180000) => page.waitForFunction(() => window.__shell && window.__shell.state === "ready", null, { timeout, polling: 250 });
  const waitScene = (page, scene, timeout = 180000) => page.waitForFunction((s) => window.__exolens && window.__exolens.scene === s, scene, { timeout, polling: 500 });

  // 1) pack choice: by GPU texture formats and touch, never by the user agent alone (fast: the pack
  //    request is recorded and aborted; ?sw=0 keeps the service worker out of the way)
  const choices = [
    ["desktop Chromium", DEVICES.desktop, false, "index.pck"],
    ["iPhone without S3TC", DEVICES.iphone, true, "index.mobile.pck"],
    ["iPad with a Mac user agent, without S3TC", DEVICES.ipad, true, "index.mobile.pck"],
    ["iPad with a Mac user agent and S3TC (M chip)", DEVICES.ipad, false, "index.mobile.pck"],
  ];
  for (const [label, device, hide, want] of choices) {
    const t0 = Date.now();
    const ctx = await browser.newContext(device);
    if (hide) await ctx.addInitScript(HIDE_S3TC);
    const page = await ctx.newPage();
    const asked = [];
    await page.route("**/*.pck", (r) => { asked.push(new URL(r.request().url()).pathname.split("/").pop()); r.abort(); });
    try {
      await page.goto(`${base}?sw=0`, { waitUntil: "domcontentloaded" });
      await page.waitForFunction(() => window.__shell && window.__shell.packFile, null, { timeout: 30000 });
      for (let i = 0; i < 100 && asked.length === 0; i++) await page.waitForTimeout(100);
      const sh = await shellState(page);
      if (asked[0] !== want || sh.packFile !== want) throw new Error(`asked for ${asked.join(", ") || "nothing"} (${sh.packReason}), want ${want}`);
      if (asked.some((n) => n !== want)) throw new Error(`also asked for ${asked.join(", ")}`);
      ok(`pack ${want} on ${label}`, t0);
    } catch (e) {
      fail(`pack choice (${label})`, e);
    }
    await ctx.close();
  }

  // 2) the game on the phone pack (iPhone, S3TC hidden: ETC2/ASTC textures, SwiftShader decodes
  //    them), with a notch and a home indicator: the canvas stays inside the safe area
  {
    const t0 = Date.now();
    const ctx = await browser.newContext(DEVICES.iphone);
    await ctx.addInitScript(HIDE_S3TC);
    const page = await ctx.newPage();
    const errors = [];
    watch(page, errors);
    const inset = { top: 47, bottom: 34, left: 0, right: 0 };
    const cdp = await ctx.newCDPSession(page);
    await cdp.send("Emulation.setSafeAreaInsetsOverride", { insets: { top: inset.top, topMax: inset.top, left: 0, leftMax: 0, bottom: inset.bottom, bottomMax: inset.bottom, right: 0, rightMax: 0 } });
    try {
      await page.goto(`${base}?planet=aether&skip_intro=1&quality=low`);
      await waitScene(page, "world");
      await page.waitForTimeout(4000);
      await page.screenshot({ path: path.join(outDir, "pwa-mobile-pack-aether.png") });
      const sh = await shellState(page);
      const packs = await packsRequested(page);
      if (sh.packFile !== "index.mobile.pck" || packs.join() !== "index.mobile.pck") throw new Error(`loaded ${packs.join(", ")}`);
      const c = await page.evaluate(() => { const el = document.getElementById("canvas"); const r = el.getBoundingClientRect(); return { top: r.top, left: r.left, w: r.width, h: r.height, bw: el.width, bh: el.height, dpr: devicePixelRatio, iw: innerWidth, ih: innerHeight }; });
      const wantH = c.ih - inset.top - inset.bottom;
      if (c.top !== inset.top || c.left !== 0 || c.w !== c.iw || c.h !== wantH) throw new Error(`canvas at ${c.left},${c.top} ${c.w}x${c.h}, want 0,${inset.top} ${c.iw}x${wantH}`);
      // phones draw the canvas at most 2 device pixels per CSS pixel (a 3x iPhone: 4/9 of the full-screen passes)
      const scale = Math.min(c.dpr, 2);
      if (c.bw !== Math.floor(c.w * scale) || c.bh !== Math.floor(c.h * scale)) throw new Error(`canvas buffer ${c.bw}x${c.bh} for ${c.w}x${c.h} css at dpr ${c.dpr} (phone cap 2)`);
      ok("game on the phone pack, canvas inside the safe area", t0);
    } catch (e) {
      fail("phone pack game", e);
      await page.screenshot({ path: path.join(outDir, "pwa-mobile-pack-FAILED.png") }).catch(() => {});
    }
    if (errors.length) failures.push(`phone pack game: console errors:\n    ${errors.slice(0, 8).join("\n    ")}`);
    await ctx.close();
  }

  // 3) the installable app, on one desktop browser profile from first visit to a new release
  const ctx = await browser.newContext(DEVICES.desktop);
  const page = await ctx.newPage();
  const errors = [];
  watch(page, errors);
  const caches = () => page.evaluate(async () => {
    const out = {};
    for (const k of await caches.keys()) out[k] = (await (await caches.open(k)).keys()).map((r) => new URL(r.url).pathname.split("/").pop() || "/");
    return out;
  });
  // poll from here: page.evaluate awaits an async check, waitForFunction would take its promise as truthy
  const until = async (what, check, timeout) => {
    const end = Date.now() + timeout;
    while (!(await check())) {
      if (Date.now() > end) throw new Error(`timed out waiting for ${what}`);
      await page.waitForTimeout(500);
    }
  };
  const waitCached = (file, timeout = 90000) => until(`${file} in Cache Storage`, () => page.evaluate(async (f) => {
    for (const k of await caches.keys()) {
      const hit = await (await caches.open(k)).match(f);
      if (hit && (await hit.blob()).size > 0) return true;
    }
    return false;
  }, file), timeout);
  const userFiles = () => page.evaluate(() => new Promise((resolve) => {
    const open = indexedDB.open("/userfs");
    open.onerror = () => resolve({});
    open.onsuccess = () => {
      const db = open.result;
      if (!db.objectStoreNames.contains("FILE_DATA")) { resolve({}); return; }
      const out = {};
      const req = db.transaction("FILE_DATA").objectStore("FILE_DATA").openCursor();
      req.onsuccess = () => {
        const cur = req.result;
        if (!cur) { resolve(out); return; }
        const v = cur.value;
        if (v && v.contents) out[String(cur.key)] = Array.from(new Uint8Array(v.contents)).reduce((h, b) => (h * 31 + b) >>> 0, 7);
        cur.continue();
      };
    };
  }));
  let version = "";
  try {
    let t0 = Date.now();
    await page.goto(`${base}?planet=novaterra&skip_intro=1&quality=low`);
    await waitReady(page);
    let sh = await shellState(page);
    version = sh.version;
    if (!/^\d+\.\d+\.\d+-/.test(version)) throw new Error(`build version "${version}"`);
    if (sh.worker !== "controlled") throw new Error(`service worker: ${sh.worker}`);
    const sw = await page.evaluate(async () => { const r = await navigator.serviceWorker.ready; return { state: r.active && r.active.state, url: navigator.serviceWorker.controller && navigator.serviceWorker.controller.scriptURL }; });
    if (sw.state !== "activated" || !sw.url || !sw.url.includes(`v=${encodeURIComponent(version)}`)) throw new Error(`worker ${JSON.stringify(sw)}`);
    ok(`service worker ${version} active and in control`, t0);

    // manifest, iOS tags, icons
    t0 = Date.now();
    const head = await page.evaluate(() => {
      const meta = (n) => document.querySelector(`meta[name="${n}"]`)?.getAttribute("content");
      return {
        manifest: document.querySelector('link[rel="manifest"]')?.getAttribute("href"),
        touchIcon: document.querySelector('link[rel="apple-touch-icon"]')?.getAttribute("href"),
        touchSizes: document.querySelector('link[rel="apple-touch-icon"]')?.getAttribute("sizes"),
        capable: meta("apple-mobile-web-app-capable"), status: meta("apple-mobile-web-app-status-bar-style"),
        title: meta("apple-mobile-web-app-title"), viewport: meta("viewport"), theme: meta("theme-color"),
      };
    });
    const bad = [];
    if (head.capable !== "yes" || head.status !== "black-translucent" || !head.title) bad.push(`iOS tags ${JSON.stringify(head)}`);
    if (!/viewport-fit=cover/.test(head.viewport || "")) bad.push("viewport-fit=cover missing");
    const man = JSON.parse(fs.readFileSync(path.join(webDir, head.manifest || "manifest.webmanifest"), "utf8"));
    const res = await page.request.get(new URL(head.manifest, base).href);
    if (!/application\/manifest\+json/.test(res.headers()["content-type"] || "")) bad.push(`manifest served as ${res.headers()["content-type"]}`);
    if (!man.name || !man.short_name || !/[가-힣]/.test(man.description || "")) bad.push("name, short_name or a Korean description missing");
    if (man.display !== "fullscreen" || JSON.stringify(man.display_override) !== JSON.stringify(["fullscreen", "standalone"])) bad.push(`display ${man.display} / ${man.display_override}`);
    if (man.theme_color !== "#0B0F1A" || man.background_color !== "#0B0F1A") bad.push("theme/background colour");
    for (const k of ["start_url", "scope", "id"]) if (!man[k] || /^(\/|https?:)/.test(man[k])) bad.push(`${k} must be relative (GitHub Pages project path): ${man[k]}`);
    const icons = [...man.icons.map((i) => [i.src, i.sizes, i.purpose]), [head.touchIcon, head.touchSizes, "apple"]];
    for (const purpose of ["any", "maskable"]) if (!man.icons.some((i) => i.purpose === purpose)) bad.push(`no ${purpose} icon`);
    for (const size of ["192x192", "512x512"]) if (!man.icons.some((i) => i.sizes === size)) bad.push(`no ${size} icon`);
    for (const [src, sizes] of icons) {
      const r = await page.request.get(new URL(src, base).href);
      const [w, h] = r.ok() ? PNG_SIZE(await r.body()) : [0, 0];
      if (`${w}x${h}` !== sizes) bad.push(`${src} is ${w}x${h}, listed as ${sizes}`);
    }
    if (head.touchSizes !== "180x180") bad.push("apple-touch-icon must be 180x180");
    if (bad.length) throw new Error(bad.join("; "));
    ok("manifest, iOS tags and icons", t0);

    // the engine and the chosen pack are stored on first use
    t0 = Date.now();
    await waitScene(page, "world");
    await waitCached("index.pck");
    await waitCached("index.wasm");
    let c = await caches();
    if (JSON.stringify(Object.keys(c)) !== JSON.stringify([`exolens-${version}`])) throw new Error(`caches ${JSON.stringify(c)}`);
    if (c[`exolens-${version}`].some((n) => n === "index.mobile.pck")) throw new Error("the desktop profile stored the phone pack");
    ok("engine and pack stored on first use", t0);

    // offline: the shell and the engine start from the cache, the save from the planet stays
    t0 = Date.now();
    // landing saved the game (save.json holds the progress, the quality and the sound settings)
    const saved = (files) => Object.keys(files).filter((k) => /\/(save|settings)[^/]*\.json$/.test(k));
    await until("the landing save in IndexedDB", async () => saved(await userFiles()).length > 0, 60000);
    const before = await userFiles();
    await ctx.setOffline(true);
    await page.goto(base);
    await waitReady(page);
    await waitScene(page, "title");
    sh = await shellState(page);
    if (sh.version !== version) throw new Error(`offline start ran ${sh.version}`);
    const after = await userFiles();
    for (const k of saved(before)) if (after[k] !== before[k]) throw new Error(`${k} changed or went missing offline`);
    await page.screenshot({ path: path.join(outDir, "pwa-offline-title.png") });
    await ctx.setOffline(false);
    ok(`offline start (shell, engine, title; kept ${saved(before).map((k) => k.split("/").pop()).join(", ")})`, t0);

    // a new release: one reload runs it and the old cache is gone
    t0 = Date.now();
    const next = `${version}-next`;
    for (const f of ["index.html", "sw.js"]) {
      const text = fs.readFileSync(path.join(webDir, f), "utf8");
      if (!text.includes(version)) throw new Error(`${f} does not name the build version`);
      fs.writeFileSync(path.join(overlay, f), text.split(version).join(next));
    }
    // the engine loader is a plain <script> that runs before the page can wait for the new worker:
    // the old worker must not hand out its stored copy
    fs.writeFileSync(path.join(overlay, "index.js"), fs.readFileSync(path.join(webDir, "index.js"), "utf8") + `\nwindow.__engineBuild = ${JSON.stringify(next)};\n`);
    await page.reload();
    await waitReady(page);
    sh = await shellState(page);
    if (sh.version !== next || sh.worker !== "controlled") throw new Error(`after one reload: ${sh.version}, worker ${sh.worker}`);
    const engineBuild = await page.evaluate(() => window.__engineBuild);
    if (engineBuild !== next) throw new Error(`after one reload the engine loader is the old release's (${engineBuild})`);
    await waitCached("index.pck");
    c = await caches();
    if (JSON.stringify(Object.keys(c)) !== JSON.stringify([`exolens-${next}`])) throw new Error(`caches after the update ${JSON.stringify(Object.keys(c))}`);
    ok("new release after one reload, old cache deleted", t0);

    // the phone pack on the same device replaces the desktop pack: never both in Cache Storage
    t0 = Date.now();
    await page.goto(`${base}?pack=mobile&skip_intro=1`);
    await waitReady(page);
    await waitCached("index.mobile.pck");
    c = await caches();
    const stored = Object.values(c).flat().filter((n) => n.endsWith(".pck"));
    if (stored.join() !== "index.mobile.pck") throw new Error(`packs in Cache Storage: ${stored.join(", ")}`);
    ok("one pack in Cache Storage", t0);
  } catch (e) {
    fail("installable app", e);
    await page.screenshot({ path: path.join(outDir, "pwa-FAILED.png") }).catch(() => {});
  } finally {
    for (const f of ["index.html", "sw.js", "index.js"]) fs.rmSync(path.join(overlay, f), { force: true });
    await ctx.setOffline(false).catch(() => {});
  }
  if (errors.length) failures.push(`installable app: console errors:\n    ${errors.slice(0, 8).join("\n    ")}`);
  await ctx.close();
  return { origin, version };
}
