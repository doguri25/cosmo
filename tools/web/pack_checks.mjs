// v4.8 checks run by tools/smoke_test.mjs: the add-on packs (web/src/addons.ts, and in the game
// PlanetPacks and PackGate).
//   - the intro and the title run on the core pack alone
//   - a planet whose pack fails is never started: a card, a retry that works, a way back; another planet
//     while the first one is still on its way
//   - a loader worker that dies without a word is replaced; a pack that cannot be mounted is fetched anew
//   - a host that sends *.gz with Content-Encoding (the page gets the decoded files)
//   - v4.7.1's big pack leaves the device, the save of a planet that is an add-on now goes on; with the
//     browser's data saver nothing is fetched ahead
//   - v4.7.1's files stay as long as its shell is what an offline start shows; those of builds before it go
//   - v4.8.1: a download that is cut off goes on where it was, in the same visit and after a reload under
//     the service worker; what is stored then is the file
// SMOKE_ONLY=<regular expression>: only the checks whose name matches.
//   - offline: a warp to a stored planet lands; one that is not on the device says so, and goes on
//     once the connection is back
import { spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { gzipSync } from "node:zlib";
import { DEVICES, HIDE_S3TC, buildInfo } from "./pwa_checks.mjs";

const FILES = "exolens-files";

export async function packChecks(browser, { base, port, outDir, failures, benign, webDir, root, overlay }) {
  const info = buildInfo(webDir);
  const need = (id) => (id === "ship" ? info.ship : info.planets[id]);
  /** Requests for one add-on, whichever kind of device. */
  const urlOf = (name) => new RegExp(`/packs/${name.replace(/\./g, "\\.")}(\\.mobile)?\\.[0-9a-f]{10}\\.pck\\.gz`);
  const NET = [/status of (404|503)/, /Failed to load resource/, /ERR_INTERNET_DISCONNECTED/];   // the failures a check makes

  const check = async (name, opts, body) => {
    if (process.env.SMOKE_ONLY && !new RegExp(process.env.SMOKE_ONLY).test(name)) return;
    const t0 = Date.now();
    const ctx = await browser.newContext(opts.context || DEVICES.desktop);
    const page = await ctx.newPage();
    const errors = [];
    page.on("console", (m) => { if (m.type() === "error" && ![...benign, ...(opts.benign || [])].some((r) => r.test(m.text()))) errors.push(m.text()); });
    page.on("pageerror", (e) => errors.push(String(e)));
    try {
      await body(page, ctx);
      console.log(`ok   ${name}  (${((Date.now() - t0) / 1000).toFixed(1)}s)`);
    } catch (e) {
      failures.push(`${name}: ${String(e && e.message ? e.message : e).split("\n")[0]}`);
      console.log(`FAIL ${name}`);
      await page.screenshot({ path: path.join(outDir, `packs-${name.replace(/[^a-z0-9]+/gi, "-").slice(0, 40)}-FAILED.png`) }).catch(() => {});
    }
    if (errors.length) failures.push(`${name}: console errors:\n    ${errors.slice(0, 8).join("\n    ")}`);
    await ctx.close();
  };
  const until = async (page, what, fn, arg, timeout = 180000) => {
    try {
      await page.waitForFunction(fn, arg, { timeout, polling: 250 });
    } catch (e) {
      const at = await page.evaluate(() => JSON.stringify({ scene: window.__exolens, gate: window.__exolens_packs?.gate, shell: window.__shell?.state })).catch(() => "?");
      throw new Error(`${what}: ${String(e.message).split("\n")[0]} at ${at}`);
    }
  };
  const scene = (page, s, detail = "") => until(page, `scene ${s} ${detail}`, ([a, b]) => window.__exolens && window.__exolens.scene === a && (!b || window.__exolens.detail === b), [s, detail]);
  const gate = (page, text) => until(page, `gate "${text}"`, (t) => window.__exolens_packs && window.__exolens_packs.gate === t, text);
  const states = (page) => page.evaluate(() => Object.fromEntries(Object.entries(window.__exolens_packs.state).map(([k, e]) => [k, { state: e.state, stored: e.stored, net: e.net }])));
  const press = async (page, key) => { await page.evaluate(() => document.getElementById("canvas").focus()); await page.keyboard.press(key); };
  const where = (page) => page.evaluate(() => [window.__exolens?.scene, window.__exolens?.detail, window.__exolens_packs?.gate]);
  /** The title without a save: a click on its big button (nothing lies over the title: a cover would take
   *  it), then Enter from step to step until the game starts. */
  const newGame = async (page) => {
    await scene(page, "title");
    const first = (await where(page))[1];   // ("" until a step was opened, "home" after coming back)
    await page.waitForTimeout(1500);   // (its entrance)
    const { width, height } = page.viewportSize();
    const spots = [0.4, 0.45, 0.5, 0.55, 0.6, 0.65, 0.7, 0.75].flatMap((y) => [0.25, 0.5].map((x) => [x * width, y * height]));
    for (const [x, y] of spots) {
      await page.mouse.click(x, y);
      await page.waitForTimeout(400);
      if ((await where(page))[1] !== first) break;
    }
    if ((await where(page))[1] !== "mode") throw new Error(`no click reaches the title's button (${await where(page)})`);
    for (let last = "mode", i = 0; i < 6; i++) {
      await press(page, "Enter");
      const moved = await page.waitForFunction((d) => window.__exolens.scene !== "title" || window.__exolens.detail !== d, last, { timeout: 5000, polling: 100 }).then(() => true, () => false);
      const [scene, detail] = await where(page);
      if (!moved || scene !== "title") return;   // the last step: the game is on its way
      last = detail;
    }
  };
  const stored = (page, names) => until(page, `stored: ${names.join(", ")}`, (ns) => ns.every((n) => window.__exolens_packs.state[n].stored), names);
  const mountedOnly = async (page, planets) => {
    const st = await states(page);
    const want = new Set(planets.flatMap(need));
    const bad = [...want].filter((n) => st[n].state !== "mounted");
    if (bad.length) throw new Error(`${planets.join(", ")} without ${bad.join(", ")}`);
    const more = Object.keys(st).filter((n) => st[n].state === "mounted" && !want.has(n) && !info.ship.includes(n));
    if (more.length) throw new Error(`also mounted (memory): ${more.join(", ")}`);
  };

  await check("intro and title on the core pack alone", { context: DEVICES.iphone, benign: NET }, async (page) => {
    await page.addInitScript(HIDE_S3TC);
    const asked = [];
    await page.route("**/packs/*", (r) => { asked.push(r.request().url()); r.fulfill({ status: 503, body: "" }); });
    await page.goto(`${base}?sw=0`);
    await scene(page, "intro");
    await page.waitForTimeout(3000);
    await press(page, "Escape");
    await scene(page, "title");
    await page.waitForTimeout(3000);
    await page.screenshot({ path: path.join(outDir, "packs-title-core-only.png") });
    const st = await states(page);
    const there = Object.keys(st).filter((n) => ["mounted", "ready"].includes(st[n].state));
    if (there.length) throw new Error(`mounted ${there.join(", ")}`);
    // the first planet's packs were on their way during the intro
    const late = need("novaterra").filter((n) => !asked.some((u) => urlOf(n).test(u)));
    if (late.length) throw new Error(`not asked for behind the intro: ${late.join(", ")}`);
  });

  // v4.9: the shader programs recorded in web/shaders/ are those the game asks for (made while it was
  // downloading), and the page's own context is like the one the engine would have made
  for (const [name, opts, phone] of [["phone", { context: DEVICES.iphone, benign: NET }, true], ["desktop", { benign: NET }, false]]) {
    await check(`programs made ahead are the ones the game uses (${name})`, opts, async (page) => {
      if (phone) await page.addInitScript(HIDE_S3TC);
      await page.goto(`${base}?sw=0&planet=novaterra&skip_intro=1`);
      await scene(page, "world");
      await page.waitForTimeout(4000);
      const gl = await page.evaluate(() => window.__exolens_gl && window.__exolens_gl());
      if (!gl || gl.mode !== "on") throw new Error(`no layer: ${JSON.stringify(gl)}`);
      if (gl.attributes) throw new Error(`the context differs from the engine's: ${gl.attributes}`);
      // (not `fps`: rounded, it is 0 where a frame takes more than two seconds)
      if (!gl.calls) throw new Error("the engine does not ask the shell for its frames (web/src/gl/pace.ts)");
      const p = gl.programs;
      if (p.failed) throw new Error(`${p.failed} recorded programs do not link`);
      if (p.used + p.made < 80 || p.used < 0.75 * (p.used + p.made)) throw new Error(`${p.used} made ahead, ${p.made} not (of ${p.recipes} recorded): record again (tools/web/record_shaders.mjs)`);
      if (gl.dropped < gl.calls) throw new Error(`the layer drops ${gl.dropped} and sends ${gl.calls} calls a frame`);
      console.log(`     ${p.used} of ${p.used + p.made} programs made ahead; ${gl.calls} calls a frame, ${gl.dropped} dropped; ${gl.fps} frames in the last second`);
    });
  }

  await check("a planet whose pack fails: card, way back, another planet, a retry that works", { benign: NET }, async (page) => {
    const pack = need("pyro").find((n) => n.startsWith("planet."));
    let answer = 404;
    const waiting = [];
    await page.route(urlOf(pack), (r) => { if (answer < 0) waiting.push(r); else if (answer) r.fulfill({ status: answer, body: "" }); else r.continue(); });
    await page.goto(`${base}?sw=0&skip_intro=1&planet=pyro&quality=low`);
    await gate(page, "pyro gone");
    await page.waitForTimeout(700);
    await page.screenshot({ path: path.join(outDir, "packs-failed.png") });
    if (await page.evaluate(() => window.__exolens && window.__exolens.scene === "world")) throw new Error("the planet started without its data");
    await press(page, "Escape");   // back: from a page's first scene to the title
    await scene(page, "title");
    if (await page.evaluate(() => window.__exolens_packs.gate)) throw new Error("the card stayed over the title");
    // the server has it again, slowly: the wait shows; turning round leaves it, and a new game starts elsewhere
    answer = -1;
    await page.reload();
    await gate(page, "pyro waits");
    await page.waitForTimeout(4600);   // (the way back shows after 4 s)
    await page.screenshot({ path: path.join(outDir, "packs-waiting.png") });
    await press(page, "Escape");
    await newGame(page);
    await scene(page, "world", "novaterra");
    await mountedOnly(page, ["novaterra"]);
    // a server in trouble, then well again: the retry (its button has the focus) goes on
    answer = 503;
    for (const r of waiting) await r.abort().catch(() => {});
    // (the old page asks again a second later; a reload in that moment lifts the page's route, the real
    // server answers, and the new page finds the whole pack on the device: let its tries end first)
    await until(page, "the old page gives up", (n) => window.__exolens_packs.state[n].state === "error", pack);
    await page.reload();
    await gate(page, "pyro network");
    answer = 0;
    await page.waitForTimeout(500);
    await press(page, "Enter");
    await scene(page, "world", "pyro");
    await mountedOnly(page, ["pyro"]);
  });

  await check("a loader worker that dies, a pack that cannot be mounted: both come through", { benign: [...NET, /could not be mounted/, /at: push_warning/] }, async (page) => {
    await page.addInitScript(() => {
      const Real = window.Worker;
      window.__workers = [];
      window.Worker = class extends Real { constructor(...a) { super(...a); window.__workers.push(this); } };
    });
    const pack = need("aether").find((n) => n.startsWith("planet."));
    const entry = Object.values(info.packs).map((p) => p.addons[pack]);
    let answer = "hold";
    const asked = [];   // [what it was answered with, when]
    await page.route(urlOf(pack), (r) => {
      asked.push([answer, Date.now()]);
      if (answer === "hold") return;
      if (answer === "good") return r.continue();
      const { size } = entry.find((e) => r.request().url().endsWith(e.file));
      return r.fulfill({ status: 200, body: gzipSync(Buffer.alloc(size, 7)) });   // the right size, and no pack
    });
    await page.goto(`${base}?sw=0&skip_intro=1&planet=aether&quality=low`);
    await gate(page, "aether waits");
    answer = "bad";
    await page.evaluate(() => window.__workers.at(-1).terminate());   // (what iOS does to a page's worker)
    await gate(page, "aether network");
    // (once by the new worker; a pack that was no pack is then fetched ahead again, up to four times a
    // second apart, and left alone: how many of those are out by now is chance)
    const times = JSON.stringify(asked.map(([a, t]) => [a, t - asked[0][1]]));
    const bad = asked.filter(([a]) => a === "bad").length;
    if (asked.length - bad !== 1 || bad < 1 || bad > 5 || (await page.evaluate(() => window.__workers.length)) !== 2) throw new Error(`asked ${times}`);
    answer = "good";
    await page.waitForTimeout(500);
    await press(page, "Enter");   // 다시 시도
    await scene(page, "world", "aether");
    await mountedOnly(page, ["aether"]);
  });

  await check("a host that sends *.gz with Content-Encoding", {}, async (page) => {
    const server = spawn("python3", [path.join(root, "tools/serve_web.py"), String(port + 1), "--gz-encoding"], { stdio: ["ignore", "ignore", "inherit"] });
    try {
      const at = `http://localhost:${port + 1}/index.html`;
      const up = () => fetch(at).then(async (r) => { await r.arrayBuffer(); return r.ok; }, () => false);
      for (let i = 0; i < 50 && !(await up()); i++) await new Promise((r) => setTimeout(r, 200));
      await page.goto(`${at}?sw=0&skip_intro=1&planet=aether&quality=low`);
      await scene(page, "world", "aether");
      await mountedOnly(page, ["aether"]);
    } finally {
      server.kill();
    }
  });

  await check("a device with v4.7.1: its big pack goes, its save goes on; data saver", { context: DEVICES.iphone }, async (page, ctx) => {
    await ctx.addInitScript(HIDE_S3TC);
    await ctx.addInitScript(() => Object.defineProperty(navigator, "connection", { configurable: true, value: { saveData: true, effectiveType: "4g", addEventListener() {} } }));
    await page.goto(new URL("manifest.webmanifest", base).href);
    await page.evaluate(async (files) => {
      const c = await caches.open(files);
      for (const [f, parts] of [["index.mobile.040bf006cd.pck", 21], ["index.fc74679e3b.wasm", 5]]) {
        for (let i = 0; i < parts; i++) await c.put(`${f}?part=${i}`, new Response(new Uint8Array(200000)));
        await c.put(f, new Response(JSON.stringify({ parts }), { headers: { "Content-Type": "application/x-exolens-parts+json" } }));
      }
      localStorage.setItem("exolens-save:user://save.json", JSON.stringify({ version: 4, mode: "free", role_id: "researcher", credits: 1234, science: 300,
        current_planet: "lumen", current_region: "main", visited: ["novaterra", "lumen"], visited_regions: ["novaterra:main", "lumen:main"],
        discovered: [], intro_seen: true, quality: "low", saved_at: Date.now() / 1000 }));
    }, FILES);
    await page.goto(`${base}?sw=0`);
    await scene(page, "title");
    const old = await page.evaluate(async (files) => (await (await caches.open(files)).keys()).map((r) => r.url).filter((u) => /\.(pck|wasm)(\?|$)/.test(u)), FILES);
    if (old.length) throw new Error(`still on the device: ${old.length} entries of v4.7.1`);
    await page.waitForTimeout(1500);
    await press(page, "Enter");   // continue
    await scene(page, "world", "lumen");
    await mountedOnly(page, ["lumen"]);
    await page.waitForTimeout(3000);
    const st = await states(page);
    const more = Object.keys(st).filter((n) => st[n].net > 0 && !need("lumen").includes(n));
    if (more.length) throw new Error(`fetched ahead with the data saver on: ${more.join(", ")}`);
    const why = await page.evaluate(() => window.__exolens_packs.resting());
    if (why !== "data saver") throw new Error(`resting: "${why}"`);
  });

  await check("v4.7.1's files stay until the new shell is stored", { context: DEVICES.iphone }, async (page, ctx) => {
    await ctx.addInitScript(HIDE_S3TC);
    // a page closed before its service worker is installed
    await ctx.addInitScript(() => { if (localStorage.getItem("no-worker")) navigator.serviceWorker.register = () => new Promise(() => {}); });
    await page.goto(new URL("manifest.webmanifest", base).href);
    await page.evaluate(async ([files, shell]) => {
      localStorage.setItem("no-worker", "1");
      const c = await caches.open(files);
      for (const f of ["index.mobile.040bf006cd.pck", "index.fc74679e3b.wasm"]) {
        await c.put(`${f}?part=0`, new Response(new Uint8Array(200000)));
        await c.put(f, new Response(JSON.stringify({ parts: 1 }), { headers: { "Content-Type": "application/x-exolens-parts+json" } }));
      }
      await (await caches.open(shell)).put("index.html", new Response("v4.7.1"));
    }, [FILES, "exolens-4.7.1-7b1c5c4657"]);
    const old = () => page.evaluate(async ([files, shell]) => [(await (await caches.open(files)).keys()).filter((r) => /\.(pck|wasm)(\?|$)/.test(r.url)).length, await caches.has(shell)],
      [FILES, "exolens-4.7.1-7b1c5c4657"]);
    await page.goto(`${base}?title=1`);
    await scene(page, "title");
    if (String(await old()) !== "4,true") throw new Error(`before the new shell is stored: ${await old()}`);
    await page.evaluate(() => localStorage.removeItem("no-worker"));
    await page.goto(`${base}?title=1`);
    await scene(page, "title");
    for (let i = 0; i < 60 && String(await old()) !== "0,false"; i++) await page.waitForTimeout(500);
    if (String(await old()) !== "0,false") throw new Error(`after it: ${await old()}`);
  });

  await check("of several older builds the one an offline start shows stays", { context: DEVICES.iphone }, async (page, ctx) => {
    await ctx.addInitScript(HIDE_S3TC);
    await ctx.addInitScript(() => { navigator.serviceWorker.register = () => new Promise(() => {}); });
    await page.goto(new URL("manifest.webmanifest", base).href);
    const old = { version: "4.8.0-0123456789", engine: { file: "index.0000000048.wasm.gz" }, planets: {}, ship: [],
      packs: { mobile: { file: "index.mobile.0000000048.pck.gz", addons: { ship: { file: "packs/ship.mobile.0000000048.pck.gz" } } } } };
    await page.evaluate(async ([files, info]) => {
      const c = await caches.open(files);
      for (const f of ["index.mobile.040bf006cd.pck", "index.fc74679e3b.wasm", "packs/ship.mobile.0000000047.pck.gz", "index.0000000048.wasm.gz", "index.mobile.0000000048.pck.gz", "packs/ship.mobile.0000000048.pck.gz"]) {
        await c.put(`${f}?part=0`, new Response(new Uint8Array(200000)));
        await c.put(f, new Response(JSON.stringify({ parts: 1 }), { headers: { "Content-Type": "application/x-exolens-parts+json" } }));
      }
      await (await caches.open(`exolens-${info.version}`)).put("index.html", new Response(`<script id="exo-build" type="application/json">${JSON.stringify(info)}</script>`));
      await caches.open("exolens-4.8.05-abcdef0123");   // (a worker that failed to install left this one)
    }, [FILES, old]);
    await page.goto(`${base}?title=1`);
    await scene(page, "title");
    const mine = new Set([info.engine.file, info.packs.mobile.file, ...Object.values(info.packs.mobile.addons).map((f) => f.file), info.shaders.mobile.file]);
    const left = (await page.evaluate(async (files) => (await (await caches.open(files)).keys()).filter((r) => !new URL(r.url).search).map((r) => r.url), FILES))
      .map((u) => u.slice(new URL(".", base).href.length)).filter((n) => !mine.has(n)).sort();
    const want = [old.engine.file, old.packs.mobile.file, old.packs.mobile.addons.ship.file].sort();
    if (String(left) !== String(want)) throw new Error(`older files on the device: ${left}`);
  });

  await check("a cut download goes on: in the same visit, and after a reload", { benign: [...NET, /of \d+ bytes|network error/] }, async (page) => {
    const file = info.packs.desktop;
    const PART = 8 * 1024 * 1024;
    const marker = path.join(overlay, `${file.file}.cut`);
    const asked = [];   // [first byte asked for, status]
    page.on("response", (r) => { if (r.url().endsWith(file.file)) asked.push([Number(/\d+/.exec(r.request().headers().range || "")?.[0] || 0), r.status()]); });
    const shell = () => page.evaluate(() => window.__shell);
    const parts = () => page.evaluate(async ([files, name]) => (await (await caches.open(files)).keys()).map((r) => new URL(r.url)).filter((u) => u.pathname.endsWith(name)).map((u) => u.search || "index"), [FILES, file.file]);
    try {
      // the link breaks after 25 MB and is back at the second try (what the browser had not handed over yet
      // is lost with the connection: it goes on a little before that byte)
      const CUT = 25e6;
      fs.writeFileSync(marker, String(CUT));
      const second = page.waitForRequest((r) => r.url().endsWith(file.file) && r.headers().range, { timeout: 60000 });
      await page.goto(`${base}?title=1`);
      await second;
      fs.rmSync(marker);
      await until(page, "the game starts", () => window.__shell?.state === "ready");
      if (asked[0][0] !== 0 || asked[0][1] !== 200 || asked.length < 2 || asked.slice(1).some(([at, status]) => at < CUT / 2 || at > CUT || status !== 206)) throw new Error(`asked for ${JSON.stringify(asked)}`);
      if ((await shell()).net[file.file] !== file.gz) throw new Error(`${(await shell()).net[file.file]} bytes for a file of ${file.gz}`);
      await page.waitForFunction(() => !!navigator.serviceWorker.controller, null, { timeout: 60000, polling: 250 });
      // it breaks for good at the end of the third part: the card
      await page.evaluate(async ([files, name]) => { const c = await caches.open(files); for (const r of await c.keys()) if (new URL(r.url).pathname.endsWith(name)) await c.delete(r); }, [FILES, file.file]);
      fs.writeFileSync(marker, String(CUT));
      await page.reload();
      await until(page, "the card", () => window.__shell?.state === "error", null, 60000);
      const left = await parts();
      if (String(left.sort()) !== "?part=0,?part=1") throw new Error(`the store holds ${left}`);
      fs.rmSync(marker);
      asked.length = 0;
      await page.evaluate(() => document.getElementById("shell-retry").click());   // 다시 시도: a reload
      await page.waitForFunction(() => window.__shell && window.__shell.state === "loading" && window.__shell.progress > 0, null, { timeout: 60000, polling: 20 });
      const from = (await shell()).progress;
      await until(page, "the game starts", () => window.__shell?.state === "ready");
      if (JSON.stringify(asked) !== JSON.stringify([[2 * PART, 206]])) throw new Error(`after the reload: asked for ${JSON.stringify(asked)}`);
      if ((await shell()).net[file.file] !== file.gz - 2 * PART) throw new Error(`after the reload: ${(await shell()).net[file.file]} bytes`);
      if (from < (2 * PART) / (file.gz + info.engine.gz) - 0.01) throw new Error(`the bar began at ${from}`);
      for (let i = 0; i < 60 && !(await parts()).includes("index"); i++) await page.waitForTimeout(500);
      // put together from two visits it is the file (the decoder checks its sum)
      await page.reload();
      await until(page, "the game starts", () => window.__shell?.state === "ready");
      if ((await shell()).sources[file.file] !== "cache") throw new Error("not read from the store");
    } finally {
      fs.rmSync(marker, { force: true });
    }
  });

  await check("offline: a warp to a stored planet, a card for one that is not here", { benign: NET }, async (page, ctx) => {
    const at = `${base}?skip_intro=1&quality=low`;
    await page.goto(`${at}&planet=novaterra`);
    await scene(page, "world", "novaterra");
    await stored(page, [...need("novaterra"), ...need("ship"), ...need("aether")]);
    await until(page, "a worker in control", () => !!navigator.serviceWorker.controller);
    await page.waitForFunction(async () => {
      for (const k of await caches.keys()) if (k !== "exolens-files" && (await (await caches.open(k)).match("index.html"))) return true;
      return false;
    }, null, { timeout: 60000, polling: 500 });
    await ctx.setOffline(true);
    await page.goto(`${at}&planet=novaterra&perf=warp`);   // (PerfDrive warps to the next open planet: Aether)
    await scene(page, "world", "novaterra");
    await scene(page, "world", "aether");
    await mountedOnly(page, ["novaterra", "aether"]);
    await page.waitForTimeout(3000);
    await page.screenshot({ path: path.join(outDir, "packs-offline-warp.png") });
    // Nyx is not on the device
    const gone = need("nyx").find((n) => n.startsWith("planet."));
    await page.evaluate(async ([files, name]) => {
      const c = await caches.open(files);
      for (const r of await c.keys()) if (new URL(r.url).pathname.includes(`/packs/${name}.`)) await c.delete(r);
    }, [FILES, gone]);
    await page.goto(`${at}&planet=nyx`);
    await gate(page, "nyx offline");
    await page.waitForTimeout(700);
    await page.screenshot({ path: path.join(outDir, "packs-offline-card.png") });
    await ctx.setOffline(false);
    await press(page, "Enter");
    await scene(page, "world", "nyx");
  });
}
