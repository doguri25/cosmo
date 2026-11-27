// Copies the single-file build to game/web_shell.html and checks the Godot placeholders survived.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const src = path.join(here, "..", "dist", "index.html");
const dst = path.join(here, "..", "..", "game", "web_shell.html");
const html = fs.readFileSync(src, "utf8");
for (const ph of ["$GODOT_URL", "$GODOT_CONFIG", "$GODOT_HEAD_INCLUDE", "$GODOT_THREADS_ENABLED"]) {
  if (!html.includes(ph)) {
    console.error(`missing Godot placeholder ${ph} in the built shell`);
    process.exit(1);
  }
}
if (/<script[^>]+src="\.?\/?assets\//.test(html) || /<link[^>]+href="\.?\/?assets\//.test(html)) {
  console.error("built shell still references external assets — expected a single file");
  process.exit(1);
}
fs.writeFileSync(dst, html);
console.log(`wrote ${path.relative(process.cwd(), dst)} (${(html.length / 1024).toFixed(1)} KiB)`);
