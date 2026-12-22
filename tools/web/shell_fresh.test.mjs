// node --test tools/web/shell_fresh.test.mjs: the committed shell is the one web/src makes.
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import { sourcesHash } from "../../web/scripts/sources.mjs";

test("game/web_shell.html is built from web/src as it is", () => {
  const html = fs.readFileSync(new URL("../../game/web_shell.html", import.meta.url), "utf8");
  const built = /<meta name="exo-shell-sources" content="([0-9a-f]+)">/.exec(html)?.[1];
  assert.equal(built, sourcesHash(), "build the shell again and commit it: cd web && npm run build");
});
