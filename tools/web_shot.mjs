// Screenshot of the web build at a given URL query (README / release images).
// Usage: node tools/web_shot.mjs "<query>" <out.png> [settle_ms] [width] [height]
//   e.g. node tools/web_shot.mjs "planet=nyx&skip_intro=1&seed=7&pose=250,-330,-37,22" docs/shot.png 9000
// Serves build/web (tools/serve_web.py) on port 8766 (SHOT_PORT=... another) and waits for the world
// scene (SHOT_SCENE=title ... another).
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import path from "node:path";

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = require(path.join(process.env.NODE_PATH || "", "playwright"))); }

const [query, out, settleArg, wArg, hArg] = process.argv.slice(2);
if (!query || !out) { console.error("usage: node tools/web_shot.mjs <query> <out.png> [settle_ms] [width] [height]"); process.exit(2); }
const settle = Number(settleArg || 8000);
const width = Number(wArg || 1280);
const height = Number(hArg || 720);
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const PORT = Number(process.env.SHOT_PORT || 8766);
const BASE = `http://localhost:${PORT}/index.html`;
const probe = () => fetch(BASE).then(async (r) => { await r.arrayBuffer().catch(() => {}); return r.ok; }, () => false);
if (await probe()) { console.error(`port ${PORT} is already in use`); process.exit(2); }
const server = spawn("python3", [path.join(root, "tools/serve_web.py"), String(PORT)], { stdio: ["ignore", "pipe", "inherit"] });
process.on("exit", () => server.kill());
for (let i = 0; i < 50 && !(await probe()); i++) await new Promise((r) => setTimeout(r, 200));

const browser = await chromium.launch({ args: ["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"] });
const page = await (await browser.newContext({ viewport: { width, height } })).newPage();
page.on("pageerror", (e) => console.error("pageerror:", String(e)));
await page.goto(`${BASE}?${query}`);
await page.waitForFunction((s) => window.__exolens && window.__exolens.scene === s, process.env.SHOT_SCENE || "world", { timeout: 240000, polling: 500 });
await page.waitForTimeout(settle);
await page.screenshot({ path: out });
console.log("saved", out);
await browser.close();
process.exit(0);
