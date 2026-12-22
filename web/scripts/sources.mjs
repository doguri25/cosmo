// What the shell is built from, as one short hash. copy-shell.mjs writes it into game/web_shell.html (which
// is committed, and what tools/build_web.sh and the CI ship), and tools/web/shell_fresh.test.mjs compares it:
// a change in web/src that was never built does not get out unnoticed.
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const web = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");

export function sourcesHash() {
  const files = ["index.html", "vite.config.ts", "package-lock.json"];
  for (const e of fs.readdirSync(path.join(web, "src"), { recursive: true, withFileTypes: true })) {
    if (e.isFile()) files.push(path.relative(web, path.join(e.parentPath, e.name)).split(path.sep).join("/"));
  }
  const h = crypto.createHash("sha256");
  for (const f of files.sort()) h.update(f + "\0").update(fs.readFileSync(path.join(web, f))).update("\0");
  return h.digest("hex").slice(0, 16);
}
