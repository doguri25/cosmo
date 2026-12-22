// The add-on packs on the page's side (web/src/addons.ts) with a loader that does as a test says:
// node --test tools/web/addons.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";

const listeners = {};
let online = true;
globalThis.window = { location: { href: "https://example.test/game/index.html", search: "" }, localStorage: { length: 0, getItem: () => null, setItem() {}, key: () => null },
  addEventListener: (name, f) => { (listeners[name] ||= []).push(f); } };
Object.defineProperty(globalThis, "navigator", { configurable: true, value: { get onLine() { return online; } } });
const { startAddons } = await import("../../web/src/addons.ts");

const NAMES = ["planet.nova", "planet.pyro", "planet.aether", "sky.a", "ship"];
const MANIFEST = { addons: Object.fromEntries(NAMES.map((n) => [n, { file: `packs/${n}.1.pck.gz`, size: 10, gz: 5 }])),
  planets: { novaterra: ["planet.nova"], pyro: ["planet.pyro", "sky.a"], aether: ["planet.aether"] }, ship: ["ship"] };
const tick = () => new Promise((r) => setTimeout(r, 2));

function setup(have = []) {
  online = true;
  const calls = [];     // {name, deliver, signal, done(), fail(message)}
  const copied = [];
  const dropped = [];
  const stored = new Set(have);
  const nameOf = (url) => url.replace(/^.*\/packs\/(.*)\.1\.pck\.gz$/, "$1");
  const loader = {
    get: (f, opt) => new Promise((resolve, reject) => {
      const c = { name: nameOf(f.url), deliver: opt.deliver, signal: opt.signal, onProgress: opt.onProgress, over: false,
        // (`kept` false: it came past the store, as when the page before this one still has the file's lock)
        done: (kept = true) => { c.over = true; if (kept) { stored.add(c.name); addons.onStored(f.url); } resolve({ buffer: opt.deliver ? new ArrayBuffer(10) : null, source: "network", net: 5 }); return tick(); },
        fail: (m) => { c.over = true; reject(new Error(m)); return tick(); } };
      opt.signal?.addEventListener("abort", () => c.fail("cancelled"));
      calls.push(c);
    }),
    stored: async (urls) => urls.filter((u) => stored.has(nameOf(u))),
    drop: async (urls) => { for (const u of urls) { dropped.push(nameOf(u)); stored.delete(nameOf(u)); } },
    prune: async () => 0, keep: async () => {},
  };
  const engine = Promise.resolve({ copyToFS: (p) => copied.push(p) });
  const addons = startAddons(MANIFEST, "desktop", loader, [], engine);
  return { addons, api: addons.api, calls, copied, dropped, stored, last: () => calls[calls.length - 1] };
}
/** Started, Nova Terra and the ship are in memory; Aether is on its way ahead. */
async function underWay(have) {
  const s = setup(have);
  const begun = s.addons.begin();
  await tick();
  await s.last().done();   // novaterra
  await s.last().done();   // ship
  await begun;
  s.api.want("planet.aether,planet.pyro,sky.a");
  await tick();
  return s;
}

test("what the player asks for stops what is fetched ahead, and that goes on afterwards", async () => {
  const { api, calls, last } = await underWay();
  const ahead = last();
  assert.deepEqual([ahead.name, ahead.deliver], ["planet.aether", false]);
  api.request("planet.pyro,sky.a");
  await tick();
  assert.ok(ahead.signal?.aborted, "stopped");
  const mine = calls.filter((c) => !c.over);
  assert.deepEqual(mine.map((c) => [c.name, c.deliver]), [["planet.pyro", true], ["sky.a", true]]);
  await mine[0].done();
  assert.equal(calls.filter((c) => !c.over).length, 1, "not yet: the player still waits for one");
  await mine[1].done();
  assert.deepEqual([last().name, last().deliver, last().over], ["planet.aether", false, false], "taken up again");
  assert.equal(api.resting(), "");
});

test("a pack on its way ahead that the player asks for starts over as the player's", async () => {
  const { api, calls, last } = await underWay();
  const ahead = last();
  ahead.onProgress(3, 5);
  api.request("planet.aether");
  await tick();
  assert.ok(ahead.signal?.aborted);
  assert.deepEqual([last().name, last().deliver], ["planet.aether", true]);
  assert.equal(JSON.parse(api.status("planet.aether")).error, "");
  await last().done();
  assert.equal(JSON.parse(api.status("planet.aether")).ready, true);
});

test("a pack that is on the device needs no connection: nothing is stopped for it", async () => {
  const { api, last } = await underWay(["planet.pyro", "sky.a"]);
  const ahead = last();
  assert.equal(ahead.name, "planet.aether");
  api.request("planet.pyro,sky.a");
  await tick();
  assert.ok(!ahead.signal?.aborted);
});

test("a pack that cannot be mounted is fetched anew when it is asked for again", async () => {
  const { api, calls, dropped, last } = await underWay();
  api.request("planet.pyro");
  await tick();
  await calls.find((c) => c.name === "planet.pyro" && !c.over).done();
  assert.equal(JSON.parse(api.status("planet.pyro")).ready, true);
  api.unmountable("planet.pyro");
  await tick();
  let st = JSON.parse(api.status("planet.pyro"));
  assert.deepEqual([st.ready, st.stored, st.loaded], [false, false, 0]);
  assert.deepEqual(dropped, ["planet.pyro"], "the stored copy is as bad");
  api.request("planet.pyro");
  await tick();
  assert.deepEqual([last().name, last().deliver, last().over], ["planet.pyro", true, false]);
  await last().done();
  assert.equal(JSON.parse(api.status("planet.pyro")).ready, true);
  online = false;
  api.unmountable("planet.pyro");
  await tick();
  assert.equal(dropped.length, 1, "offline the stored copy is all there is");
});

test("a file another tab stored counts once the connection is gone", async () => {
  const { api, last, stored } = await underWay();
  await last().fail("planet.aether.1.pck.gz: another tab is fetching it");
  assert.equal(last().name, "planet.pyro", "on to the next");
  stored.add("planet.aether");
  online = false;
  for (const f of listeners.offline || []) f();
  await tick();
  assert.equal(JSON.parse(api.status("planet.aether")).stored, true);
});

test("a pack that came past the store is stored afterwards, before the packs of other planets", async () => {
  const { api, calls, last } = await underWay();
  api.request("planet.pyro");
  await tick();
  await calls.find((c) => c.name === "planet.pyro").done(false);
  api.mounted("planet.pyro");
  assert.deepEqual([last().name, last().deliver, last().onProgress], ["planet.pyro", false, undefined], "(its bar is full already)");
  await last().done();
  assert.deepEqual([last().name, last().deliver], ["planet.aether", false], "then the others");
  assert.equal(JSON.parse(api.status("planet.pyro")).loaded, 5);
});

test("a file that is still locked is tried once more after the others, and then no more", async () => {
  const { api, calls, last } = await underWay();
  api.request("planet.pyro");
  await tick();
  await calls.find((c) => c.name === "planet.pyro").done(false);
  await last().fail("planet.pyro: another tab is fetching it");
  const later = [];
  while (!last().over) {
    later.push(last().name);
    await (last().name === "planet.pyro" ? last().fail("planet.pyro: another tab is fetching it") : last().done());
  }
  assert.deepEqual(later, ["planet.aether", "sky.a", "planet.pyro"]);
  api.want("planet.aether");
  await tick();
  assert.ok(last().over, "nothing left to do");
});

test("a pack on its way into the store that the player's next one stops keeps its turn", async () => {
  const { api, calls, last } = await underWay();
  api.request("planet.pyro");
  await tick();
  await calls.find((c) => c.name === "planet.pyro").done(false);
  assert.equal(last().name, "planet.pyro");
  api.request("sky.a");
  await tick();
  await last().done();
  assert.deepEqual([last().name, last().deliver, last().over], ["planet.pyro", false, false]);
});
