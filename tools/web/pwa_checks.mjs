// v4.3 web checks run by tools/smoke_test.mjs: which pack each device downloads, the game on the
// phone pack, the safe area, and the installable app (manifest, service worker, offline start,
// a new release after one reload, one pack in Cache Storage, saves kept offline). The engine and the
// pack are never answered by the service worker (Chrome ends worker events after 5 minutes); the page
// stores them. Releases on a bad day: an old worker that cannot store, an index.html that stalls
// mid-body, a new worker that never finishes installing.
// v4.4: the engine and the packs ship under content names and stay in exolens-files across releases
// (a release with the same engine does not download it again; a changed pack replaces the old one); a
// stale index.html (HTTP cache) whose files are gone reloads once into the new release; a full
// storage leaves no half-stored parts behind and the save still lands; an ETC2 GPU without ASTC still
// takes the phone pack (measured: the engine decodes the few ASTC panoramas to RGBA8).
// v4.8: the engine and the packs are gzip files (*.gz) and a build's pack is a core pack plus add-ons
// (packs/<name>); "the pack" below is the core pack. The add-ons' own checks are in pack_checks.mjs.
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
// an Android GPU with ETC2 but without ASTC (or S3TC)
export const HIDE_S3TC_ASTC = HIDE_S3TC.replace("rgtc))$/", "rgtc)|WEBGL_compressed_texture_astc)$/");
const PNG_SIZE = (buf) => [buf.readUInt32BE(16), buf.readUInt32BE(20)];
const FILES = "exolens-files";   // the engine and the pack by content name (web/src/store.ts)
/** The build info finish_web.py wrote into index.html: version, engine and pack files. */
export function buildInfo(webDir) {
  const html = fs.readFileSync(path.join(webDir, "index.html"), "utf8");
  return JSON.parse(html.match(/<script id="exo-build" type="application\/json">(.*?)<\/script>/s)[1]);
}

export async function pwaChecks(browser, { base, outDir, failures, overlay, benign, webDir }) {
  const origin = new URL(base).origin;
  const info = buildInfo(webDir);
  const ENGINE = info.engine.file;
  const DESKTOP = info.packs.desktop.file;
  const MOBILE = info.packs.mobile.file;
  const ok = (name, t0) => console.log(`ok   ${name}  (${((Date.now() - t0) / 1000).toFixed(1)}s)`);
  const fail = (name, e) => {
    failures.push(`${name}: ${String(e && e.message ? e.message : e).split("\n")[0]}`);
    console.log(`FAIL ${name}`);
  };
  const watch = (page, errors) => {
    page.on("console", (m) => { if (m.type() === "error" && !benign.some((r) => r.test(m.text()))) errors.push(m.text()); });
    page.on("pageerror", (e) => errors.push(String(e)));
  };
  // the packs a page downloads (the shell's loader worker fetches them; Playwright reports its requests)
  const trackPacks = (page) => {
    const got = [];
    page.on("response", (r) => { const n = new URL(r.url()).pathname; if (n.endsWith(".pck.gz")) got.push(/\/packs\//.test(n) ? `packs/${n.split("/").pop()}` : n.split("/").pop()); });
    return got;
  };
  const isCore = (n) => !n.startsWith("packs/");
  const addonsOf = (kind) => new Set(Object.values(info.packs[kind].addons).map((f) => f.file));
  const shellState = (page) => page.evaluate(() => window.__shell);
  const waitReady = (page, timeout = 180000) => page.waitForFunction(() => window.__shell && window.__shell.state === "ready", null, { timeout, polling: 250 });
  const waitScene = (page, scene, timeout = 180000) => page.waitForFunction((s) => window.__exolens && window.__exolens.scene === s, scene, { timeout, polling: 500 });

  // 1) pack choice: by GPU texture formats and touch, never by the user agent alone (fast: the pack
  //    request is recorded and aborted; ?sw=0 keeps the service worker out of the way)
  const choices = [
    ["desktop Chromium", DEVICES.desktop, false, DESKTOP],
    ["iPhone without S3TC", DEVICES.iphone, true, MOBILE],
    ["iPad with a Mac user agent, without S3TC", DEVICES.ipad, true, MOBILE],
    ["iPad with a Mac user agent and S3TC (M chip)", DEVICES.ipad, false, MOBILE],
    ["Android with ETC2 but no ASTC (decoded to RGBA8)", DEVICES.iphone, HIDE_S3TC_ASTC, MOBILE],
  ];
  for (const [label, device, hide, want] of choices) {
    const t0 = Date.now();
    const ctx = await browser.newContext(device);
    if (hide) await ctx.addInitScript(typeof hide === "string" ? hide : HIDE_S3TC);
    const page = await ctx.newPage();
    const asked = [];
    await page.route("**/*.pck.gz", (r) => { asked.push(new URL(r.request().url()).pathname.split("/").pop()); r.abort(); });
    try {
      await page.goto(`${base}?sw=0`, { waitUntil: "domcontentloaded" });
      await page.waitForFunction(() => window.__shell && window.__shell.packFile, null, { timeout: 30000 });
      for (let i = 0; i < 100 && asked.length === 0; i++) await page.waitForTimeout(100);
      const sh = await shellState(page);
      if (asked[0] !== want || sh.packFile !== want) throw new Error(`asked for ${asked.join(", ") || "nothing"} (${sh.packReason}), want ${want}`);
      if (asked.some((n) => n !== want)) throw new Error(`also asked for ${asked.join(", ")}`);
      // the game takes its phone path (InputMode) from the shell's one decision: phones and tablets yes, computers no
      const handheld = await page.evaluate(() => window.__exolens_handheld);
      if (handheld !== (device !== DEVICES.desktop)) throw new Error(`window.__exolens_handheld is ${handheld}`);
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
    const packs = trackPacks(page);
    const inset = { top: 47, bottom: 34, left: 0, right: 0 };
    const cdp = await ctx.newCDPSession(page);
    await cdp.send("Emulation.setSafeAreaInsetsOverride", { insets: { top: inset.top, topMax: inset.top, left: 0, leftMax: 0, bottom: inset.bottom, bottomMax: inset.bottom, right: 0, rightMax: 0 } });
    try {
      await page.goto(`${base}?planet=aether&skip_intro=1&quality=low`);
      await waitScene(page, "world");
      await page.waitForTimeout(4000);
      await page.screenshot({ path: path.join(outDir, "pwa-mobile-pack-aether.png") });
      const sh = await shellState(page);
      const mine = addonsOf("mobile");
      if (sh.packFile !== MOBILE || packs.filter(isCore).join() !== MOBILE || !packs.some((n) => !isCore(n)) || packs.some((n) => !isCore(n) && !mine.has(n))) throw new Error(`loaded ${packs.join(", ")}`);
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

  // helpers for one page: Cache Storage, polling, Godot's IndexedDB files, the big downloads
  const helpers = (page) => {
    const big = [];
    page.on("response", (r) => {
      const name = new URL(r.url()).pathname.split("/").pop();
      if (/\.(pck|wasm)(\.gz)?$/.test(name)) big.push({ name, addon: /\/packs\//.test(r.url()), sw: r.fromServiceWorker(), status: r.status() });
    });
    const cacheList = () => page.evaluate(async () => {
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
    const waitCached = (file, cache, timeout = 120000) => until(`${file} in Cache Storage`, () => page.evaluate(async ([f, only]) => {
      for (const k of await caches.keys()) {
        if (only && k !== only) continue;
        const hit = await (await caches.open(k)).match(f);
        if (hit && (await hit.blob()).size > 0) return true;
      }
      return false;
    }, [file, cache || null]), timeout);
    const waitController = (version, timeout = 30000) => until(`the ${version} worker in control`, () => page.evaluate((v) => {
      const c = navigator.serviceWorker.controller;
      return !!c && new URL(c.scriptURL).searchParams.get("v") === v;
    }, version), timeout);
    const storedShell = (cacheName) => page.evaluate(async (k) => {
      const hit = await (await caches.open(k)).match("index.html");
      return hit ? hit.text() : "";
    }, cacheName);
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
    // v4.4: each save file's saved_at (0 when it has none), to tell a newer save from a lost one
    const userSavedAt = () => page.evaluate(() => new Promise((resolve) => {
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
          if (v && v.contents && /\.json$/.test(String(cur.key))) {
            try { out[String(cur.key)] = Number(JSON.parse(new TextDecoder().decode(new Uint8Array(v.contents))).saved_at) || 0; } catch (e) { out[String(cur.key)] = 0; }
          }
          cur.continue();
        };
      };
    }));
    return { big, cacheList, until, waitCached, waitController, storedShell, userFiles, userSavedAt };
  };
  // where the shell says the engine and the desktop pack came from (store.ts): "cache" or "network"
  const sameSources = (got, where, pack = DESKTOP) => !!got && Object.keys(got).sort().join() === [pack, ENGINE].sort().join() && got[pack] === where && got[ENGINE] === where;
  // the big downloads since `from` must never be answered by a service worker: Chrome ends a worker's
  // event after 5 minutes, which kills a slow pack download that a worker is streaming (and storing)
  const noWorkerDownloads = (big, from, what) => {
    const bad = big.slice(from).filter((r) => r.sw);
    if (bad.length) throw new Error(`${what}: ${bad.map((r) => r.name).join(", ")} answered by the service worker`);
  };
  // a "new release" on the same origin: index.html and sw.js with the version bumped, and an engine
  // loader that names it (index.js is a plain <script> that runs before anything can wait for a worker)
  const publish = (version, next, swPrefix = "", newPack = "") => {
    for (const f of ["index.html", "sw.js"]) {
      let text = fs.readFileSync(path.join(webDir, f), "utf8");
      if (!text.includes(version)) throw new Error(`${f} does not name the build version`);
      if (newPack && f === "index.html") {
        // the desktop pack changed: its new content name (the same bytes, linked, stand in for it)
        text = text.split(DESKTOP).join(newPack);
        fs.symlinkSync(path.join(webDir, DESKTOP), path.join(overlay, newPack));
      }
      fs.writeFileSync(path.join(overlay, f), (f === "sw.js" ? swPrefix : "") + text.split(version).join(next));
    }
    fs.writeFileSync(path.join(overlay, "index.js"), fs.readFileSync(path.join(webDir, "index.js"), "utf8") + `\nwindow.__engineBuild = ${JSON.stringify(next)};\n`);
  };
  const clearOverlay = () => { for (const f of fs.readdirSync(overlay)) fs.rmSync(path.join(overlay, f), { force: true }); };

  // 3) the installable app, on one desktop browser profile from first visit to a new release
  const ctx = await browser.newContext(DEVICES.desktop);
  const page = await ctx.newPage();
  const errors = [];
  watch(page, errors);
  const h = helpers(page);
  let version = "";
  try {
    let t0 = Date.now();
    await page.goto(`${base}?planet=novaterra&skip_intro=1&quality=low`);
    await waitReady(page);
    let sh = await shellState(page);
    version = sh.version;
    if (!/^\d+\.\d+\.\d+-/.test(version)) throw new Error(`build version "${version}"`);
    await h.waitController(version);
    const sw = await page.evaluate(async () => { const r = await navigator.serviceWorker.ready; return r.active && r.active.state; });
    if (sw !== "activated") throw new Error(`worker ${sw}`);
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
      const [w, hh] = r.ok() ? PNG_SIZE(await r.body()) : [0, 0];
      if (`${w}x${hh}` !== sizes) bad.push(`${src} is ${w}x${hh}, listed as ${sizes}`);
    }
    if (head.touchSizes !== "180x180") bad.push("apple-touch-icon must be 180x180");
    if (bad.length) throw new Error(bad.join("; "));
    ok("manifest, iOS tags and icons", t0);

    // the page stores the engine and the chosen pack as it downloads them (one download each)
    t0 = Date.now();
    await waitScene(page, "world");
    await h.waitCached(DESKTOP, FILES);
    await h.waitCached(ENGINE, FILES);
    let c = await h.cacheList();
    if (JSON.stringify(Object.keys(c).sort()) !== JSON.stringify([`exolens-${version}`, FILES].sort())) throw new Error(`caches ${JSON.stringify(c)}`);
    if (c[FILES].some((n) => n === MOBILE)) throw new Error("the desktop profile stored the phone pack");
    if (c[`exolens-${version}`].some((n) => /\.(pck|wasm)(\.gz)?$/.test(n))) throw new Error("the shell cache holds the engine or a pack");
    sh = await shellState(page);
    if (sh.engineFile !== ENGINE) throw new Error(`engine ${sh.engineFile}, want the content name ${ENGINE}`);
    if (!sameSources(sh.sources, "network")) throw new Error(`first visit sources ${JSON.stringify(sh.sources)}`);
    for (const n of [ENGINE, DESKTOP]) if (h.big.filter((r) => r.name === n).length !== 1) throw new Error(`${n} downloaded ${h.big.filter((r) => r.name === n).length} times`);
    if (h.big.some((r) => /^index\.(wasm|pck|mobile\.pck)(\.gz)?$/.test(r.name))) throw new Error("a plain-named engine or pack was asked for");
    ok("engine and pack (content names) stored by the page on first use (one download each)", t0);

    // offline: the shell and the engine start from the cache, the save from the planet stays
    t0 = Date.now();
    // landing saved the game (save.json holds the progress, the quality and the sound settings)
    const saved = (files) => Object.keys(files).filter((k) => /\/(save|settings)[^/]*\.json$/.test(k));
    await h.until("the landing save in IndexedDB", async () => saved(await h.userFiles()).length > 0, 60000);
    const before = await h.userFiles();
    const beforeAt = await h.userSavedAt();
    await ctx.setOffline(true);
    await page.goto(base);
    await waitReady(page);
    await waitScene(page, "title");
    sh = await shellState(page);
    if (sh.version !== version) throw new Error(`offline start ran ${sh.version}`);
    if (!sameSources(sh.sources, "cache")) throw new Error(`offline sources ${JSON.stringify(sh.sources)}`);
    // v4.4: leaving the page saves again (pagehide) and the boot restores that newer copy, so a save
    // may be newer offline — never missing, never older; a file without saved_at stays as it was
    const after = await h.userFiles();
    const afterAt = await h.userSavedAt();
    for (const k of saved(before)) {
      if (!(k in after)) throw new Error(`${k} went missing offline`);
      if (beforeAt[k] > 0 ? !(afterAt[k] >= beforeAt[k]) : after[k] !== before[k]) throw new Error(`${k} went back or changed offline (saved_at ${beforeAt[k]} -> ${afterAt[k]})`);
    }
    await page.screenshot({ path: path.join(outDir, "pwa-offline-title.png") });
    await ctx.setOffline(false);
    ok(`offline start (shell, engine, title; kept ${saved(before).map((k) => k.split("/").pop()).join(", ")})`, t0);

    // a new release: one reload runs it, its files never come from the old worker, the old cache goes
    t0 = Date.now();
    const next = `${version}-next`;
    publish(version, next);
    const from = h.big.length;
    await page.reload();
    await waitReady(page);
    sh = await shellState(page);
    if (sh.version !== next) throw new Error(`after one reload: ${sh.version}`);
    const engineBuild = await page.evaluate(() => window.__engineBuild);
    if (engineBuild !== next) throw new Error(`after one reload the engine loader is the old release's (${engineBuild})`);
    noWorkerDownloads(h.big, from, "new release");
    // v4.4 #6: the same engine and pack under the same names: nothing downloaded again
    if (!sameSources(sh.sources, "cache")) throw new Error(`new release with the same files took ${JSON.stringify(sh.sources)}`);
    // (add-ons the first visit had not come round to are still fetched ahead; none twice)
    const again = h.big.slice(from).filter((r) => !r.addon || h.big.slice(0, from).some((b) => b.name === r.name && b.status === 200));
    if (again.length) throw new Error(`new release downloaded ${again.map((r) => r.name).join(", ")}`);
    await h.until("only the new release's shell cache and the files", async () => JSON.stringify(Object.keys(await h.cacheList()).sort()) === JSON.stringify([`exolens-${next}`, FILES].sort()), 30000);
    ok("new release after one reload (same engine and pack: no download), old shell cache deleted", t0);

    // a release with a changed pack: the new pack is downloaded, the stored engine stays, the old pack goes
    t0 = Date.now();
    clearOverlay();
    const next2 = `${version}-pack`;
    const newPack = DESKTOP.replace(/\.[0-9a-f]{10}\.pck\.gz$/, ".0123456789.pck.gz");
    publish(version, next2, "", newPack);
    const from3 = h.big.length;
    await page.reload();
    await waitReady(page);
    sh = await shellState(page);
    if (sh.version !== next2 || sh.packFile !== newPack) throw new Error(`after one reload: ${sh.version} ${sh.packFile}`);
    if (sh.sources[ENGINE] !== "cache" || sh.sources[newPack] !== "network") throw new Error(`changed pack: sources ${JSON.stringify(sh.sources)}`);
    noWorkerDownloads(h.big, from3, "changed pack");
    await h.waitCached(newPack, FILES);
    await h.until("one core pack and one engine in exolens-files", async () => {
      const files = [...new Set((await h.cacheList())[FILES] || [])].filter((n) => /^index\./.test(n));
      return files.sort().join() === [ENGINE, newPack].sort().join();
    }, 30000);
    ok("release with a changed pack: new pack downloaded, engine kept, old pack dropped", t0);

    // the phone pack on the same device replaces the desktop pack: never both in Cache Storage
    t0 = Date.now();
    const from2 = h.big.length;
    await page.goto(`${base}?pack=mobile&skip_intro=1`);
    await waitReady(page);
    await h.waitCached(MOBILE);
    noWorkerDownloads(h.big, from2, "phone pack under the worker");
    const phone = new Set([MOBILE, ...[...addonsOf("mobile")].map((n) => n.split("/").pop())]);
    await h.until("the phone packs alone", async () => {
      const all = [...new Set(Object.values(await h.cacheList()).flat().filter((n) => /\.pck(\.gz)?$/.test(n)))];   // a file is stored in parts
      return all.includes(MOBILE) && all.every((n) => phone.has(n));
    }, 30000);
    ok("one kind of packs in Cache Storage", t0);
  } catch (e) {
    fail("installable app", e);
    await page.screenshot({ path: path.join(outDir, "pwa-FAILED.png") }).catch(() => {});
  } finally {
    clearOverlay();
    await ctx.setOffline(false).catch(() => {});
  }
  if (errors.length) failures.push(`installable app: console errors:\n    ${errors.slice(0, 8).join("\n    ")}`);
  await ctx.close();

  // 4) releases on a bad day, each on a fresh profile that ran the build once
  const startOnce = async (label, swPrefix = "") => {
    const c2 = await browser.newContext(DEVICES.desktop);
    const p2 = await c2.newPage();
    const errs = [];
    watch(p2, errs);
    const h2 = helpers(p2);
    if (swPrefix) fs.writeFileSync(path.join(overlay, "sw.js"), swPrefix + fs.readFileSync(path.join(webDir, "sw.js"), "utf8"));
    await p2.goto(`${base}?skip_intro=1`);
    await waitReady(p2);
    const v = (await shellState(p2)).version;
    await h2.waitController(v);
    await h2.waitCached("index.html", `exolens-${v}`);
    return { c2, p2, h2, v, errs, label };
  };
  const finishCase = async (run, e) => {
    if (e) {
      fail(run.label, e);
      await run.p2.screenshot({ path: path.join(outDir, `pwa-${run.label.split(" ")[0]}-FAILED.png`) }).catch(() => {});
    }
    clearOverlay();
    if (run.errs.length) failures.push(`${run.label}: console errors:\n    ${run.errs.slice(0, 8).join("\n    ")}`);
    await run.c2.close();
  };

  // a) the old worker cannot store anything (a full phone): the new release still runs after one reload
  {
    const t0 = Date.now();
    const run = await startOnce("full-storage release",
      'Cache.prototype.put = function () { return Promise.reject(new DOMException("storage is full", "QuotaExceededError")); };\n');
    let err = null;
    try {
      const next = `${run.v}-b`;
      clearOverlay();
      publish(run.v, next);
      await run.p2.reload();
      await waitReady(run.p2);
      const sh = await shellState(run.p2);
      if (sh.version !== next) throw new Error(`the old worker kept serving ${sh.version}`);
      ok("new release while the old worker cannot store", t0);
    } catch (e) { err = e; }
    await finishCase(run, err);
  }

  // b) the page answers, then stalls mid-body: the worker falls back to its copy within its time limit
  {
    const t0 = Date.now();
    const run = await startOnce("stalled-page start");
    let err = null;
    try {
      fs.writeFileSync(path.join(overlay, "index.html.stall"), "40");
      const t1 = Date.now();
      await run.p2.reload({ waitUntil: "commit", timeout: 25000 });
      await run.p2.waitForFunction(() => window.__shell && window.__shell.version, null, { timeout: 25000 - (Date.now() - t1) });
      const sh = await shellState(run.p2);
      if (sh.version !== run.v) throw new Error(`stalled start ran ${sh.version}`);
      ok(`stalled index.html: the stored copy after ${((Date.now() - t1) / 1000).toFixed(1)} s`, t0);
    } catch (e) { err = e; }
    await finishCase(run, err);
  }

  // c) the new worker cannot finish installing (slow or broken link): the new shell must not run the
  //    old worker's engine or pack, and the old worker must not store the new release's files
  {
    const t0 = Date.now();
    const run = await startOnce("stuck-install release");
    let err = null;
    try {
      await run.h2.waitCached(DESKTOP, FILES);
      const next = `${run.v}-c`;
      publish(run.v, next, 'self.addEventListener("install", (e) => e.waitUntil(new Promise(() => {})));\n');
      const from = run.h2.big.length;
      await run.p2.reload();
      await waitReady(run.p2);
      const sh = await shellState(run.p2);
      if (sh.version !== next) throw new Error(`after one reload: ${sh.version}`);
      noWorkerDownloads(run.h2.big, from, "new shell under the old worker");
      // v4.4 #6: the new shell names the same content-named files: the stored ones are the right ones
      if (!sameSources(sh.sources, "cache")) throw new Error(`new shell took ${JSON.stringify(sh.sources)}`);
      const oldShell = await run.h2.storedShell(`exolens-${run.v}`);
      if (!oldShell.includes(`"version":"${run.v}"`)) throw new Error("the old worker stored the new release's index.html in its cache");
      ok("new release with a worker that cannot install: no old engine or pack", t0);
    } catch (e) { err = e; }
    await finishCase(run, err);
  }
  // d) v4.4 #6: a stale index.html (from the HTTP cache, max-age=600, on a load no worker controls)
  //    names an engine the new release no longer has: it reloads once into the new release and never
  //    starts the old shell on the new engine. v4.5 (v4.4 #3/#8): the same without the loader worker
  //    (&store=0, a browser without Cache Storage), where Godot's own loader reports only "Failed
  //    loading file" and the shell asks the server whether the file is gone.
  for (const [variant, extra] of [["loader", ""], ["no loader", "&store=0"]]) {
    const t0 = Date.now();
    const ctx2 = await browser.newContext(DEVICES.desktop);
    const p2 = await ctx2.newPage();
    const errs = [];
    watch(p2, errs);
    const gone = [];
    try {
      const oldHtml = fs.readFileSync(path.join(webDir, "index.html"), "utf8");
      const next = `${info.version}-stale`;
      const newEngine = ENGINE.replace(/\.[0-9a-f]{10}\.wasm\.gz$/, ".abcdef0123.wasm.gz");
      fs.writeFileSync(path.join(overlay, "index.html"), oldHtml.split(ENGINE).join(newEngine).split(info.version).join(next));
      fs.symlinkSync(path.join(webDir, ENGINE), path.join(overlay, newEngine));
      let served = 0;
      await p2.route(/\/index\.html(\?|$)/, (r) => (served++ === 0 ? r.fulfill({ status: 200, contentType: "text/html", body: oldHtml }) : r.fallback()));
      await p2.route(new RegExp(ENGINE.replace(/\./g, "\\.")), (r) => { gone.push(r.request().url()); r.fulfill({ status: 404, body: "gone" }); });
      await p2.goto(`${base}?sw=0&skip_intro=1${extra}`);
      await p2.waitForFunction((v) => window.__shell && (window.__shell.state === "error" || (window.__shell.state === "ready" && window.__shell.version === v)),
        next, { timeout: 180000, polling: 250 });
      const sh = await shellState(p2);
      if (sh.state !== "ready") throw new Error(`the stale page ended on the error card (version ${sh.version}), no reload`);
      if (sh.engineFile !== newEngine) throw new Error(`stale page ran ${sh.engineFile}`);
      if (gone.length < 1) throw new Error("the stale page never asked for its engine");
      ok(`stale index.html (${variant}): one reload into the new release (never the old shell on the new engine)`, t0);
    } catch (e) {
      fail(`stale page (${variant})`, e);
      await p2.screenshot({ path: path.join(outDir, `pwa-stale-${variant.replace(" ", "-")}-FAILED.png`) }).catch(() => {});
    }
    clearOverlay();
    // the 404 itself is the scenario; anything else is an error
    const other = errs.filter((m) => !/404|Failed to load resource|Failed loading file/.test(m));
    if (other.length) failures.push(`stale page (${variant}): console errors:\n    ${other.slice(0, 8).join("\n    ")}`);
    await ctx2.close();
  }
  // d2) v4.5: a file that stays gone (a broken release, not a stale page) reloads once, then shows the
  //     card: never a reload loop
  {
    const t0 = Date.now();
    const ctx2 = await browser.newContext(DEVICES.desktop);
    const p2 = await ctx2.newPage();
    const errs = [];
    watch(p2, errs);
    let loads = 0;
    try {
      p2.on("framenavigated", (f) => { if (f === p2.mainFrame()) loads++; });
      await p2.route(new RegExp(ENGINE.replace(/\./g, "\\.")), (r) => r.fulfill({ status: 404, body: "gone" }));
      await p2.goto(`${base}?sw=0&skip_intro=1&store=0`);
      await p2.waitForFunction(() => window.__shell && window.__shell.state === "error", null, { timeout: 180000, polling: 250 });
      await p2.waitForTimeout(3000);
      if (loads !== 2) throw new Error(`the page loaded ${loads} times (want 2: the first and one reload)`);
      ok("engine gone for good: one reload, then the error card (no loop)", t0);
    } catch (e) {
      fail("engine gone for good", e);
      await p2.screenshot({ path: path.join(outDir, "pwa-gone-FAILED.png") }).catch(() => {});
    }
    clearOverlay();
    await ctx2.close();
  }

  // e) v4.4: storage too small for the pack (a full phone; the quota is shared with the saves): the
  //    game still starts, no half-stored parts stay behind, and the landing save is written (v4.8: the
  //    planet's add-ons come all the same, and nothing is fetched ahead)
  {
    const t0 = Date.now();
    const ctx3 = await browser.newContext(DEVICES.desktop);
    const p3 = await ctx3.newPage();
    const errs = [];
    watch(p3, errs);
    const h3 = helpers(p3);
    try {
      const cdp = await ctx3.newCDPSession(p3);
      await cdp.send("Storage.overrideQuotaForOrigin", { origin, quotaSize: 60 * 1024 * 1024 });
      await p3.goto(`${base}?sw=0&planet=novaterra&skip_intro=1&quality=low`);
      await waitScene(p3, "world");
      // the engine (10 MB) fits, the 81 MB core pack cannot (80 MiB held it when it came first, and then the
      // engine did not fit): its parts must be gone again
      await h3.until("the stored engine", () => p3.evaluate(async (f) => {
        for (const k of await caches.keys()) if (await (await caches.open(k)).match(f)) return true;
        return false;
      }, ENGINE), 60000);
      const leftovers = async () => p3.evaluate(async () => {
        const out = [];
        for (const k of await caches.keys()) {
          const c = await caches.open(k);
          const keys = (await c.keys()).map((r) => new URL(r.url));
          const indexed = new Set(keys.filter((u) => !u.search).map((u) => u.pathname));
          for (const u of keys) if (u.search.startsWith("?part=") && !indexed.has(u.pathname)) out.push(u.pathname.split("/").pop() + u.search);
        }
        return out;
      });
      await h3.until("no half-stored parts", async () => (await leftovers()).length === 0, 30000);
      const saved = (files) => Object.keys(files).filter((k) => /\/(save|settings)[^/]*\.json$/.test(k));
      await h3.until("the landing save in IndexedDB", async () => saved(await h3.userFiles()).length > 0, 60000);
      ok(`full storage: game runs, no half-stored parts, save written (${((await p3.evaluate(() => navigator.storage.estimate())).usage / 1e6).toFixed(0)} MB used of 63)`, t0);
    } catch (e) {
      fail("full storage", e);
    }
    const other = errs.filter((m) => !/QuotaExceeded|not stored|quota/i.test(m));
    if (other.length) failures.push(`full storage: console errors:\n    ${other.slice(0, 8).join("\n    ")}`);
    await ctx3.close();
  }
  // f) v4.4: the page goes to the background (another app, the iOS home screen, closing the tab) on a
  //    phone played by touch alone (the canvas never had focus): the game saves (the web engine only
  //    reports the canvas's focus; WebHooks.watch_page turns visibilitychange into a focus loss)
  {
    const t0 = Date.now();
    const ctx4 = await browser.newContext(DEVICES.iphone);
    await ctx4.addInitScript(HIDE_S3TC);
    const p4 = await ctx4.newPage();
    const errs = [];
    watch(p4, errs);
    const h4 = helpers(p4);
    try {
      await p4.goto(`${base}?sw=0&planet=novaterra&skip_intro=1&quality=low`);
      await waitScene(p4, "world");
      await p4.evaluate(() => document.activeElement && document.activeElement.blur && document.activeElement.blur());
      const saves = async () => {
        const f = await h4.userFiles();
        return JSON.stringify(Object.keys(f).filter((k) => /\/save[^/]*\.json$/.test(k)).sort().map((k) => [k, f[k]]));
      };
      // the landing's own saves (and an autosave) settle first: the same save for 6 s
      let before = await saves();
      for (let quiet = Date.now(), end = Date.now() + 60000; Date.now() - quiet < 6000; ) {
        if (Date.now() > end) throw new Error("the save never settled");
        await p4.waitForTimeout(1000);
        const now = await saves();
        if (now !== before) { before = now; quiet = Date.now(); }
      }
      const hiddenAt = await p4.evaluate(() => Date.now() / 1000);
      await p4.evaluate(() => {
        Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" });
        Object.defineProperty(document, "hidden", { configurable: true, get: () => true });
        document.dispatchEvent(new Event("visibilitychange"));
      });
      // the hide saves at once and copies the slot into localStorage in the same call (v4.4 review M3: a
      // hidden page runs no frame, so IndexedDB may get it only later — the copy is what must be there
      // now; a slow CI runner missed an 8 s window waiting for IndexedDB)
      const copied = () => p4.evaluate(() => {
        for (let i = 0; i < localStorage.length; i++) {
          const k = localStorage.key(i);
          if (/^exolens-save:.*\/save[^/]*\.json$/.test(k)) {
            try { return JSON.parse(localStorage.getItem(k)).saved_at || 0; } catch { return 0; }
          }
        }
        return 0;
      });
      await h4.until("the save copied as the page hid", async () => (await copied()) >= hiddenAt - 1, 15000);
      await h4.until("that save in IndexedDB once a frame runs", async () => (await saves()) !== before, 60000);
      ok("page hidden (no canvas focus): the game saves", t0);
    } catch (e) {
      fail("hidden page save", e);
    }
    if (errs.length) failures.push(`hidden page save: console errors:\n    ${errs.slice(0, 8).join("\n    ")}`);
    await ctx4.close();
  }
  // g) v4.4 review M3: the page hides, runs no frame again (a hidden page has none; the engine writes
  //    IndexedDB only on its next frame) and is frozen, then discarded (iOS): the save made on hide
  //    survives (localStorage copy, WebHooks.restore_saves) — not just the last 5 s autosave
  {
    const t0 = Date.now();
    const os = await import("node:os");
    const profile = fs.mkdtempSync(path.join(os.tmpdir(), "exolens-discard-"));
    const launch = { ...DEVICES.iphone, args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"] };
    const noFrames = `(() => { const raf = window.requestAnimationFrame.bind(window);
      window.requestAnimationFrame = (cb) => raf((t) => { if (!window.__noFrames) cb(t); }); })();`;
    const savedAt = (pg) => pg.evaluate(() => new Promise((resolve) => {
      const open = indexedDB.open("/userfs");
      open.onerror = () => resolve(null);
      open.onsuccess = () => {
        const db = open.result;
        if (!db.objectStoreNames.contains("FILE_DATA")) { resolve(null); return; }
        const req = db.transaction("FILE_DATA").objectStore("FILE_DATA").openCursor();
        let found = null;
        req.onsuccess = () => {
          const cur = req.result;
          if (!cur) { resolve(found); return; }
          if (/\/save\.json$/.test(String(cur.key)) && cur.value && cur.value.contents) {
            try { found = JSON.parse(new TextDecoder().decode(cur.value.contents)).saved_at; } catch { found = -1; }
          }
          cur.continue();
        };
      };
    }));
    let c5 = null;
    try {
      c5 = await browser.browserType().launchPersistentContext(profile, launch);
      await c5.addInitScript(HIDE_S3TC);
      await c5.addInitScript(noFrames);
      let p5 = c5.pages()[0] || await c5.newPage();
      await p5.goto(`${base}?sw=0&planet=pyro&skip_intro=1&quality=low`);
      await waitScene(p5, "world");
      // Pyro drains the oxygen: an autosave every 5 s; one on disk first
      let s1 = await savedAt(p5);
      for (let i = 0; i < 60; i++) { await p5.waitForTimeout(500); const s = await savedAt(p5); if (s && s !== s1) { s1 = s; break; } }
      await p5.waitForTimeout(1500);
      s1 = await savedAt(p5);
      await p5.evaluate(() => {
        window.__noFrames = true;
        Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" });
        Object.defineProperty(document, "hidden", { configurable: true, get: () => true });
        document.dispatchEvent(new Event("visibilitychange"));
      });
      const cdp5 = await c5.newCDPSession(p5);
      await cdp5.send("Page.setWebLifecycleState", { state: "frozen" });
      await p5.waitForTimeout(1500);
      await c5.close();   // discarded
      c5 = await browser.browserType().launchPersistentContext(profile, launch);
      await c5.addInitScript(HIDE_S3TC);
      p5 = c5.pages()[0] || await c5.newPage();
      await p5.goto(`${base}?sw=0&skip_intro=1`);
      await waitScene(p5, "title");
      let s2 = null;
      for (let i = 0; i < 20 && !(s2 > s1); i++) { await p5.waitForTimeout(500); s2 = await savedAt(p5); }
      if (!(s1 && s2 > s1)) throw new Error(`after the discard the save is from ${s2}, the last autosave ${s1}: the hide-time save was lost`);
      ok(`hidden, frozen and discarded: the hide-time save survives (${(s2 - s1).toFixed(1)} s newer than the last autosave)`, t0);
    } catch (e) {
      fail("discarded page save", e);
    }
    await c5?.close().catch(() => {});
    fs.rmSync(profile, { recursive: true, force: true });
  }
  return { origin, version };
}
