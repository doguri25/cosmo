// Records the shader programs a first visit links, for web/shaders/<kind>.json.gz (finish_web.py ships it,
// web/src/gl/ makes the programs while the game downloads).
// Usage: node tools/web/record_shaders.mjs <mobile|desktop> [part]
//   part: visit (the intro, the title, the first landing and a minute there), intro (the intro and the title
//   without what they warm up behind their pictures), or a planet's id (a landing there), with more of the page's query after a + (verdant+cave=1, novaterra+perf=warp)
//   without parts: puts the parts recorded before (build/shaders/<kind>.*.json) together and writes the file
// A phone's sources differ from a desktop's (quality, texture formats), not from one phone to the next: a
// source that differs after all is made as before v4.9.
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { createHash } from "node:crypto";
import { DEVICES, HIDE_S3TC } from "./pwa_checks.mjs";
import { packRecipes } from "./shader_recipes.mjs";

const { chromium } = createRequire(import.meta.url)("playwright");
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "../..");
const [kind, part] = process.argv.slice(2);
const dir = path.join(root, "build/shaders");
if (!["mobile", "desktop"].includes(kind)) { console.error("usage: node tools/web/record_shaders.mjs <mobile|desktop> [part]"); process.exit(2); }
fs.mkdirSync(dir, { recursive: true });

/** What the game's own shaders were when this was recorded (test_finish_web.py: a change asks for a new recording). */
function gameShaders() {
  const h = createHash("sha256");
  const all = fs.readdirSync(path.join(root, "game"), { recursive: true }).map((f) => f.split(path.sep).join("/")).filter((f) => /\.gdshader(inc)?$/.test(f) && !f.startsWith("tests/"));
  for (const f of all.sort()) h.update(`${f}\0${fs.readFileSync(path.join(root, "game", f), "utf8")}\0`);
  return h.digest("hex").slice(0, 16);
}

if (!part) {
  // first what a first visit cannot do without: the intro's own, the first landing's, what is seen there. Then
  // what the intro and the title warm up behind their pictures (with nothing drawn they get to all of it), and
  // what the other parts link beyond that (each as often as one part does)
  const have = new Map(), list = [];
  const add = (name, all) => {
    const seen = new Map();
    for (const { vs, fs, tf, mode } of all) {
      const k = JSON.stringify([vs, fs, tf, mode]);
      seen.set(k, (seen.get(k) || 0) + 1);
      if (seen.get(k) > (have.get(k) || 0)) { have.set(k, seen.get(k)); list.push({ vs, fs, tf, mode }); }
    }
    console.log(`${name}: ${list.length} programs so far`);
  };
  const read = (name) => JSON.parse(fs.readFileSync(path.join(dir, `${kind}.${name}.json`), "utf8"));
  const visited = read("visit");
  add("intro", read("intro"));
  add("novaterra", read("novaterra"));
  add("world", visited.filter((r) => r.scene === "world"));
  const first = list.length;
  add("warmed", visited);
  for (const f of fs.readdirSync(dir).filter((f) => f.startsWith(`${kind}.`)).sort()) add(f, read(f.split(".")[1]));
  const out = path.join(root, `web/shaders/${kind}.json.gz`);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  const text = JSON.stringify({ ...packRecipes(list, first), sources: gameShaders() });
  fs.writeFileSync(out, zlib.gzipSync(text, { level: 9 }));
  console.log(`${path.relative(root, out)}: ${list.length} programs, ${(text.length / 1e6).toFixed(2)} MB, ${(fs.statSync(out).size / 1e3).toFixed(0)} KB zipped`);
  process.exit(0);
}

const port = Number(process.env.PORT || 8931);
// WEB_DIR: another build than build/web (a copy, while a new one is made)
const web = path.resolve(process.env.WEB_DIR || path.join(root, "build/web"));
const server = spawn("python3", ["-c", "import sys, pathlib; sys.path.insert(0, sys.argv[1]); import serve_web as s; s.Server(('', int(sys.argv[2])), s.make_handler(pathlib.Path(sys.argv[3]))).serve_forever()", path.join(root, "tools"), String(port), web], { stdio: "ignore" });
process.on("exit", () => server.kill());
await new Promise((r) => setTimeout(r, 1500));
const browser = await chromium.launch({ args: ["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--autoplay-policy=no-user-gesture-required"] });
const ctx = await browser.newContext(kind === "mobile" ? DEVICES.iphone : DEVICES.desktop);
if (kind === "mobile") await ctx.addInitScript(HIDE_S3TC);
// only what is linked counts: nothing is drawn, so a planet takes seconds instead of minutes in software
await ctx.addInitScript(() => { for (const k of ["drawArrays", "drawElements", "drawArraysInstanced", "drawElementsInstanced", "drawRangeElements"]) WebGL2RenderingContext.prototype[k] = () => {}; });
const page = await ctx.newPage();
const scene = (s) => page.waitForFunction((s) => window.__exolens && window.__exolens.scene === s, s, { timeout: 420000, polling: 200 });
const visit = part === "visit", intro = part === "intro", [planet, extra] = part.split("+");
await page.goto(`http://localhost:${port}/index.html?sw=0&gl=record&seed=1234${visit ? "" : intro ? "&prewarm=0" : `&planet=${planet}&skip_intro=1${extra ? `&${extra}` : ""}`}`);
if (visit || intro) {
  await scene("title");
  await page.waitForTimeout(intro ? 3000 : 10000);
  for (let i = 0; visit && i < 60 && (await page.evaluate(() => window.__exolens.scene)) === "title"; i++) { await page.keyboard.press("Enter"); await page.waitForTimeout(1000); }
}
if (!intro) {
  await scene(/cave=1/.test(extra || "") ? "cave" : "world");
  await page.waitForTimeout(extra ? 25000 : 8000);
}
for (const key of intro ? [] : ["w", "d", "w", "a"]) { await page.keyboard.down(key); await page.waitForTimeout(4000); await page.keyboard.up(key); await page.waitForTimeout(1000); }
const list = await page.evaluate(() => window.__exolens_gl_recorded());
fs.writeFileSync(path.join(dir, `${kind}.${part.replace(/[^a-z0-9]+/g, "-")}.json`), JSON.stringify(list));
console.log(`${kind} ${part}: ${list.length} programs; ${JSON.stringify(await page.evaluate(() => window.__exolens_gl()))}`);
await browser.close();
process.exit(0);
