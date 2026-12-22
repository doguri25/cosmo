// What an offline start would still need of older builds (web/src/pwa.ts offlineNeeds), without a browser:
// node --test tools/web/pwa.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { offlineNeeds } from "../../web/src/pwa.ts";

const BASE = "https://example.test/cosmo/";
const page = (info) => `<html><script id="exo-build" type="application/json">${JSON.stringify(info)}</script><script>var a = "</scr" + "ipt>";</script></html>`;
const V48 = { version: "4.8.0-aaaaaaaaaa", engine: { file: "index.1.wasm.gz", size: 9, gz: 5 },
  packs: { desktop: { file: "index.1.pck.gz", addons: { ship: { file: "packs/ship.1.pck.gz" } } }, mobile: { file: "index.mobile.1.pck.gz", addons: { ship: { file: "packs/ship.mobile.1.pck.gz" } } } } };
const V47 = { version: "4.7.1-bbbbbbbbbb", engine: { file: "index.0.wasm", size: 9 }, packs: { desktop: { file: "index.0.pck", size: 9 }, mobile: { file: "index.mobile.0.pck", size: 9 } } };
const FILES48 = ["index.1.wasm.gz", "index.1.pck.gz", "packs/ship.1.pck.gz", "index.mobile.1.pck.gz", "packs/ship.mobile.1.pck.gz"];
const FILES47 = ["index.0.wasm", "index.0.pck", "index.mobile.0.pck"];

/** A browser with these shell caches (name -> index.html, null: an empty cache) and this active worker. */
function browser(shells, active) {
  const names = ["exolens-files", "another-app", ...Object.keys(shells)];
  globalThis.window = { location: { href: `${BASE}index.html?planet=nyx` } };
  globalThis.caches = {
    keys: async () => names,
    match: async (url, { cacheName }) => (url === `${BASE}index.html` && typeof shells[cacheName] === "string" ? new Response(shells[cacheName]) : undefined),
  };
  Object.defineProperty(globalThis, "navigator", { configurable: true, value: { serviceWorker: {
    getRegistration: async () => (active ? { active: { scriptURL: `${BASE}sw.js?v=${active}` } } : undefined) } } });
}
const short = (urls) => urls && urls.map((u) => u.slice(BASE.length)).sort();

test("nothing, once this build's shell is stored or there is no older one", async () => {
  browser({}, null);
  assert.deepEqual(await offlineNeeds("4.8.1-c"), []);
  browser({ "exolens-4.8.0-aaaaaaaaaa": page(V48), "exolens-4.8.1-c": page({ version: "4.8.1-c" }) }, V48.version);
  assert.deepEqual(await offlineNeeds("4.8.1-c"), []);
});

test("the files of the shell whose worker is active, both kinds of packs", async () => {
  browser({ "exolens-4.8.0-aaaaaaaaaa": page(V48), "exolens-4.8.1-c": null }, V48.version);
  assert.deepEqual(short(await offlineNeeds("4.8.1-c")), [...FILES48].sort());
  // (a build before v4.8, with a newer shell beside it whose worker never came to be active)
  browser({ "exolens-4.7.1-bbbbbbbbbb": page(V47), "exolens-4.8.0-aaaaaaaaaa": page(V48) }, V47.version);
  assert.deepEqual(short(await offlineNeeds("4.8.1-c")), [...FILES47].sort());
});

test("without an active worker to go by: every older shell's", async () => {
  browser({ "exolens-4.7.1-bbbbbbbbbb": page(V47), "exolens-4.8.0-aaaaaaaaaa": page(V48), "exolens-4.7.9-d": null }, null);
  assert.deepEqual(short(await offlineNeeds("4.8.1-c")), [...FILES47, ...FILES48].sort());
});

test("a shell that cannot be read: nobody knows", async () => {
  for (const text of ["v4.7.1", page({ version: "4.3.0-e", packs: { desktop: { file: "index.pck" }, mobile: { file: "index.mobile.pck" } } }), page("x").replace('"x"', "{"), null]) {
    browser({ "exolens-4.3.0-e": text }, "4.3.0-e");
    assert.equal(await offlineNeeds("4.8.1-c"), null, String(text));
  }
  browser({ "exolens-4.8.0-aaaaaaaaaa": page(V48), "exolens-4.3.0-e": "?" }, null);
  assert.equal(await offlineNeeds("4.8.1-c"), null);
});

// The old build's page, opened from its cache on a slow link, swept what the new build had downloaded.
test("beside a newer build's shell: nothing is swept", async () => {
  browser({ "exolens-4.8.0-aaaaaaaaaa": page(V48), "exolens-4.8.1-c": null }, V48.version);
  assert.equal(await offlineNeeds(V48.version), null);
  browser({ "exolens-4.9.0-a": page(V47), "exolens-4.10.0-c": null }, "4.9.0-a");
  assert.equal(await offlineNeeds("4.9.0-a"), null, "4.10 is newer than 4.9");
});
