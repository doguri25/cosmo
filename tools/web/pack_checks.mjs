// v4.8 checks run by tools/smoke_test.mjs: the add-on packs (web/src/addons.ts, and in the game
// PlanetPacks and PackGate).
//   - the intro and the title run on the core pack alone
//   - a planet whose pack fails is never started: a card, a retry that works, a way back; another planet
//     while the first one is still on its way
//   - a host that sends *.gz with Content-Encoding (the page gets the decoded files)
//   - v4.7.1's big pack leaves the device, the save of a planet that is an add-on now goes on; with the
//     browser's data saver nothing is fetched ahead
//   - offline: a warp to a stored planet lands; one that is not on the device says so, and goes on
//     once the connection is back
import { spawn } from "node:child_process";
import path from "node:path";
import { DEVICES, HIDE_S3TC, buildInfo } from "./pwa_checks.mjs";

const FILES = "exolens-files";

export async function packChecks(browser, { base, port, outDir, failures, benign, webDir, root }) {
  const info = buildInfo(webDir);
  const need = (id) => (id === "ship" ? info.ship : info.planets[id]);
  /** Requests for one add-on, whichever kind of device. */
  const urlOf = (name) => new RegExp(`/packs/${name.replace(/\./g, "\\.")}(\\.mobile)?\\.[0-9a-f]{10}\\.pck\\.gz`);
  const NET = [/status of (404|503)/, /Failed to load resource/, /ERR_INTERNET_DISCONNECTED/];   // the failures a check makes

  const check = async (name, opts, body) => {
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
    await scene(page, "title");
    await page.waitForTimeout(1500);
    await press(page, "Enter");
    await scene(page, "world", "novaterra");
    await mountedOnly(page, ["novaterra"]);
    // a server in trouble, then well again: the retry (its button has the focus) goes on
    answer = 503;
    for (const r of waiting) await r.abort().catch(() => {});
    await page.reload();
    await gate(page, "pyro network");
    answer = 0;
    await page.waitForTimeout(500);
    await press(page, "Enter");
    await scene(page, "world", "pyro");
    await mountedOnly(page, ["pyro"]);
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
