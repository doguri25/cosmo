// The page's file loader (web/src/files.ts) without a browser: node --test tools/web/files.test.mjs
// Node runs the TypeScript as it is (22.18 or later); the cache and the network are small fakes.
import assert from "node:assert/strict";
import { test } from "node:test";
import { gzipSync } from "node:zlib";
import { createFiles } from "../../web/src/files.ts";

const BASE = "https://example.test/game/";
const CACHE = "exolens-files";
const PART = 1000;

class FakeCache {
  constructor(store) { this.store = store; this.map = new Map(); }
  key(r) { return typeof r === "string" ? r : r.url; }
  async match(r) { const e = this.map.get(this.key(r)); return e ? new Response(e.body, { headers: e.headers }) : undefined; }
  async put(r, res) {
    const body = new Uint8Array(await res.arrayBuffer());
    if (this.store.hang) await new Promise(() => {});
    if (this.store.used() + body.length > this.store.quota) throw new DOMException("full", "QuotaExceededError");
    this.map.set(this.key(r), { body, headers: [...res.headers] });
  }
  async delete(r) { return this.map.delete(this.key(r)); }
  async keys() { return [...this.map.keys()].map((url) => ({ url })); }
}
class FakeStore {
  constructor(quota = Infinity) { this.quota = quota; this.caches = new Map(); this.hang = false; }
  used() { let n = 0; for (const c of this.caches.values()) for (const e of c.map.values()) n += e.body.length; return n; }
  async open(n) { if (!this.caches.has(n)) this.caches.set(n, new FakeCache(this)); return this.caches.get(n); }
  async keys() { return [...this.caches.keys()]; }
  names(cache = CACHE) { return [...(this.caches.get(cache)?.map.keys() || [])].map((u) => u.slice(BASE.length)).sort(); }
}

// bytes that do not compress to nothing
const raw = (n, seed) => { const b = new Uint8Array(n); let x = seed + 1; for (let i = 0; i < n; i++) { x = (x * 1103515245 + 12345) & 0x7fffffff; b[i] = i % 3 ? x >> 16 : 7; } return b; };
function file(name, n, seed = 1) {
  const data = raw(n, seed);
  const gz = new Uint8Array(gzipSync(data));
  return { data, bytes: gz, spec: { name, url: BASE + name, size: n, gz: gz.length } };
}
const chunked = (bytes, step = 137) => new ReadableStream({
  start(c) { for (let i = 0; i < bytes.length; i += step) c.enqueue(bytes.slice(i, i + step)); c.close(); },
});
function setup(files, { quota, ...env } = {}) {
  const store = env.caches instanceof FakeStore ? env.caches : new FakeStore(quota);
  const asked = [];
  const answers = new Map(files.map((f) => [f.spec.url, () => new Response(chunked(f.bytes))]));
  const warnings = [];
  const net = createFiles({
    caches: store, part: PART, retryMs: 1, stallMs: 200, storeWaitMs: 100, warn: (m) => warnings.push(m),
    fetch: async (url) => { asked.push(url.slice(BASE.length)); const a = answers.get(url); return a ? a() : new Response("no", { status: 404 }); },
    ...env,
  }, CACHE);
  return { store, asked, answers, warnings, net };
}
const same = (buffer, data) => assert.deepEqual(Buffer.compare(Buffer.from(buffer), Buffer.from(data)), 0);
const settled = async (cond) => { for (let i = 0; i < 200 && !cond(); i++) await new Promise((r) => setTimeout(r, 2)); assert.ok(cond(), "settled"); };

test("a gzipped file arrives raw and is stored as it came, in parts", async () => {
  const f = file("a.1.pck.gz", 9000);
  const { net, store, asked } = setup([f]);
  const progress = [];
  const got = await net.get(f.spec, { deliver: true, onProgress: (n, t) => progress.push([n, t]) });
  same(got.buffer, f.data);
  assert.equal(got.source, "network");
  assert.equal(got.net, f.bytes.length);
  assert.deepEqual(progress.at(-1), [f.bytes.length, f.bytes.length]);
  await settled(() => store.names().includes("a.1.pck.gz"));
  assert.equal(store.names().length, Math.ceil(f.bytes.length / PART) + 1);
  const again = await net.get(f.spec, { deliver: true });
  same(again.buffer, f.data);
  assert.equal(again.source, "cache");
  assert.deepEqual(asked, ["a.1.pck.gz"], "the second time comes from the store");
});

test("a host that already undid the gzip works too", async () => {
  const f = file("a.1.pck.gz", 9000);
  const { net, store, answers } = setup([f]);
  answers.set(f.spec.url, () => new Response(chunked(f.data)));
  const progress = [];
  same((await net.get(f.spec, { deliver: true, onProgress: (n, t) => progress.push([n, t]) })).buffer, f.data);
  assert.deepEqual(progress.at(-1), [9000, 9000], "the progress counts what really comes");
  await settled(() => store.names().includes("a.1.pck.gz"));
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
});

test("the first bytes may come one at a time", async () => {
  const f = file("a.1.pck.gz", 500);
  const { net, answers } = setup([f]);
  answers.set(f.spec.url, () => new Response(chunked(f.bytes, 1)));
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
});

test("a cut or broken download is tried again and never handed over", async () => {
  const f = file("a.1.pck.gz", 9000);
  const { net, answers, asked, store } = setup([f]);
  let n = 0;
  const bad = f.bytes.slice(); bad[3000] ^= 0xff;
  answers.set(f.spec.url, () => new Response(chunked([f.bytes.slice(0, 4000), bad, f.bytes][n++])));
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.equal(asked.length, 3);
  await settled(() => store.names().includes("a.1.pck.gz"));
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.equal(asked.length, 3, "what is stored is the good one");
});

test("a missing file fails at once and can be asked for again", async () => {
  const f = file("a.1.pck.gz", 2000);
  const { net, answers, asked } = setup([f]);
  const ok = answers.get(f.spec.url);
  answers.delete(f.spec.url);
  await assert.rejects(net.get(f.spec, { deliver: true }), /HTTP 404/);
  assert.equal(asked.length, 1);
  answers.set(f.spec.url, ok);
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
});

test("a connection that goes silent is dropped", async () => {
  const f = file("a.1.pck.gz", 5000);
  const { net, answers, asked } = setup([f]);
  const ok = answers.get(f.spec.url);
  let n = 0;
  answers.set(f.spec.url, () => (n++ ? ok() : new Response(new ReadableStream({ start(c) { c.enqueue(f.bytes.slice(0, 500)); } }))));
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.equal(asked.length, 2);
});

test("a file fetched ahead is stored and not decoded; asking for it waits for that download", async () => {
  const f = file("a.1.pck.gz", 9000);
  const { net, asked } = setup([f]);
  const ahead = net.get(f.spec, { deliver: false });
  const now = net.get(f.spec, { deliver: true });
  assert.equal((await ahead).buffer, null);
  const got = await now;
  same(got.buffer, f.data);
  assert.equal(got.source, "cache");
  assert.equal(asked.length, 1);
  assert.deepEqual(await net.stored([f.spec.url, BASE + "b.pck.gz"]), [f.spec.url]);
});

test("a needed file pushes other planets' files out, not the protected ones", async () => {
  const [a, b, c] = [file("a.1.pck.gz", 5000, 1), file("b.1.pck.gz", 5000, 2), file("c.1.pck.gz", 5000, 3)];
  const { net, store } = setup([a, b, c], { quota: a.bytes.length + b.bytes.length + 900 });
  await net.get(a.spec, { deliver: false });
  await net.get(b.spec, { deliver: false });
  same((await net.get(c.spec, { deliver: true, protect: [a.spec.url] })).buffer, c.data);
  await settled(() => store.names().includes("c.1.pck.gz"));
  assert.ok(store.names().includes("a.1.pck.gz"), "protected");
  assert.ok(!store.names().some((n) => n.startsWith("b.1")), "made room");
});

test("a file fetched ahead that does not fit gives up and leaves nothing behind", async () => {
  const [a, b] = [file("a.1.pck.gz", 5000, 1), file("b.1.pck.gz", 9000, 2)];
  const { net, store, asked } = setup([a, b], { quota: a.bytes.length + 2500 });
  await net.get(a.spec, { deliver: false });
  await assert.rejects(net.get(b.spec, { deliver: false }), /not stored/);
  assert.equal(asked.filter((n) => n === "b.1.pck.gz").length, 1, "no second try");
  assert.ok(store.names().every((n) => n.startsWith("a.1")), String(store.names()));
});

test("nothing is fetched ahead into the space the saves need", async () => {
  const f = file("a.1.pck.gz", 5000);
  const { net, asked } = setup([f], { estimate: async () => ({ quota: 50e6, usage: 20e6 }) });
  await assert.rejects(net.get(f.spec, { deliver: false }), /not enough space/);
  assert.equal(asked.length, 0);
});

test("a needed file is handed over even when it cannot be stored", async () => {
  const f = file("a.1.pck.gz", 9000);
  const { net, store, warnings } = setup([f], { quota: 2500 });
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
  await settled(() => warnings.some((w) => /not stored/.test(w)) && store.names().length === 0);
});

test("a Cache Storage that hangs does not hold a needed file back", async () => {
  const f = file("a.1.pck.gz", 20000);
  const { net, store } = setup([f]);
  store.hang = true;
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
});

test("nor two of them, one behind the other", async () => {
  const a = file("a.1.pck.gz", 20000);
  const b = file("b.1.pck.gz", 20000, 2);
  const { net, store } = setup([a, b]);
  store.hang = true;
  const t0 = Date.now();
  await Promise.all([a, b].map(async (f) => same((await net.get(f.spec, { deliver: true })).buffer, f.data)));
  assert.ok(Date.now() - t0 < 250, `${Date.now() - t0} ms, the store gets 100`);
});

// v4.8: on a slow link the pack's download takes longer than Cache Storage may take for a part
test("a file waits its turn to be stored for as long as the one before it takes to arrive", async () => {
  const slow = file("slow.1.pck.gz", 9000);
  const fast = file("fast.1.pck.gz", 9000, 2);
  const { net, store, answers } = setup([slow, fast]);
  let sent = 0;
  answers.set(slow.spec.url, () => new Response(new ReadableStream({
    async pull(c) {
      if (sent > PART) await new Promise((r) => setTimeout(r, 60));   // (its first part is there at once: its turn)
      if (sent >= slow.bytes.length) return c.close();
      c.enqueue(slow.bytes.slice(sent, sent + 700));
      sent += 700;
    },
  })));
  await Promise.all([slow, fast].map((f) => net.get(f.spec, { deliver: true })));
  await settled(() => store.names().includes("slow.1.pck.gz") && store.names().includes("fast.1.pck.gz"));
});

test("a small file that has arrived is stored before a bigger one that has only begun", async () => {
  const slow = file("slow.1.pck.gz", 9000);
  const small = file("small.1.pck.gz", 700, 2);
  const { net, store, answers } = setup([slow, small]);
  let go = () => {};
  const gate = new Promise((r) => (go = r));
  answers.set(slow.spec.url, () => new Response(new ReadableStream({
    async start(c) { c.enqueue(slow.bytes.slice(0, 500)); await gate; c.enqueue(slow.bytes.slice(500)); c.close(); },
  })));
  const first = net.get(slow.spec, { deliver: true });
  await net.get(small.spec, { deliver: true });
  await settled(() => store.names().includes("small.1.pck.gz"));   // (a page closed now keeps it)
  go();
  await first;
  await settled(() => store.names().includes("slow.1.pck.gz"));
});

test("without Cache Storage files still arrive", async () => {
  const f = file("a.1.pck.gz", 3000);
  const { net } = setup([f], { caches: null });
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
  await assert.rejects(net.get(f.spec, { deliver: false }), /no Cache Storage/);
});

test("a stored file with a part missing is downloaded again", async () => {
  const f = file("a.1.pck.gz", 9000);
  const { net, store, asked } = setup([f]);
  await net.get(f.spec, { deliver: false });
  await (await store.open(CACHE)).delete(f.spec.url + "?part=1");
  same((await net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.equal(asked.length, 2);
});

test("prune leaves this build's files and the shell's, and nothing of v4.7's one big pack", async () => {
  const f = file("core.2.pck.gz", 3000);
  const { net, store } = setup([f]);
  await net.get(f.spec, { deliver: false });
  const files = await store.open(CACHE);
  const v47 = "index.mobile.040bf006cd.pck";
  for (const n of [v47, v47 + "?part=0", v47 + "?part=1", "old.1.pck.gz", "old.1.pck.gz?part=0", "half.2.pck.gz?part=0"]) await files.put(BASE + n, new Response("x"));
  const shell = await store.open("exolens-4.8.0-abc");
  await shell.put(BASE + "index.html", new Response("page"));
  await shell.put(BASE + "index.0123456789.wasm", new Response("engine an old release kept with its shell"));
  await (await store.open("another-app")).put(BASE + "x.pck", new Response("theirs"));
  await net.prune([f.spec.url, BASE + "half.2.pck.gz"]);
  assert.ok(store.names().length > 0 && store.names().every((n) => n.startsWith("core.2")), String(store.names()));
  assert.deepEqual(store.names("exolens-4.8.0-abc"), ["index.html"]);
  assert.deepEqual(store.names("another-app"), ["x.pck"]);
});

// ------------------------------------------------------------------ v4.8 review: two tabs, a stop, an older build
class FakeLocks {
  constructor() { this.held = new Set(); }
  async request(name, opt, work) {
    if (this.held.has(name)) { assert.ok(opt.ifAvailable, "no tab may wait for another"); return work(null); }
    this.held.add(name);
    try { return await work({ name }); } finally { this.held.delete(name); }
  }
}
/** A download that stops half way until go() (its second half) is called. */
function halfway(f, at = 5000) {
  let go = () => {};
  let reached = () => {};
  const gate = new Promise((r) => (go = r));
  const half = new Promise((r) => (reached = r));
  return { go, half, answer: () => new Response(new ReadableStream({
    async start(c) { c.enqueue(f.bytes.slice(0, at)); setTimeout(reached, 20); await gate; try { c.enqueue(f.bytes.slice(at)); c.close(); } catch { /* let go of */ } },
  })) };
}
function twoTabs(f, locks) {
  const a = setup([f], { stallMs: 5000, locks });
  const b = setup([f], { caches: a.store, stallMs: 5000, locks });
  const slow = halfway(f);
  a.answers.set(f.spec.url, slow.answer);
  return { a, b, slow };
}

test("a second tab leaves alone what the first is storing", async () => {
  const f = file("planet.1.pck.gz", 9000);
  const { a, b, slow } = twoTabs(f, new FakeLocks());
  const first = a.net.get(f.spec, { deliver: false });
  await slow.half;
  assert.equal(await b.net.prune([f.spec.url]), 0, "its parts have no index entry yet");
  await assert.rejects(b.net.get(f.spec, { deliver: false }), (e) => /another tab/.test(e.message) && !/not stored/.test(e.message));
  same((await b.net.get(f.spec, { deliver: true })).buffer, f.data);   // the player does not wait for the other tab
  slow.go();
  await first;
  assert.deepEqual(await a.net.stored([f.spec.url]), [f.spec.url]);
  b.answers.set(f.spec.url, () => { throw new TypeError("offline"); });
  same((await b.net.get(f.spec, { deliver: true })).buffer, f.data);
});

test("without locks a file whose parts another tab removed does not count as stored", async () => {
  const f = file("planet.1.pck.gz", 9000);
  const { a, b, slow } = twoTabs(f, undefined);
  const first = a.net.get(f.spec, { deliver: false });
  await slow.half;
  assert.ok(await b.net.prune([f.spec.url]) > 0);
  slow.go();
  await assert.rejects(first, /not stored/);
  assert.deepEqual(a.store.names(), [], "no index entry over missing parts");
  assert.deepEqual(await a.net.stored([f.spec.url]), []);
});

test("a stored file with a part missing is not called stored, and is fetched ahead again", async () => {
  const f = file("a.1.pck.gz", 9000);
  const { net, store, asked } = setup([f]);
  await net.get(f.spec, { deliver: false });
  await (await store.open(CACHE)).delete(f.spec.url + "?part=2");
  assert.deepEqual(await net.stored([f.spec.url]), []);
  await net.get(f.spec, { deliver: false });
  assert.equal(asked.length, 2);
  assert.deepEqual(await net.stored([f.spec.url]), [f.spec.url]);
});

test("a file fetched ahead can be stopped; asked for by the player it starts over at once", async () => {
  const f = file("planet.1.pck.gz", 9000);
  const { net, store, answers, asked, warnings } = setup([f], { stallMs: 5000 });
  const slow = halfway(f);
  const good = answers.get(f.spec.url);
  answers.set(f.spec.url, slow.answer);
  const stop = new AbortController();
  const ahead = net.get(f.spec, { deliver: false, signal: stop.signal });
  await slow.half;
  answers.set(f.spec.url, good);
  const t0 = Date.now();
  stop.abort();
  const needed = net.get(f.spec, { deliver: true });
  await assert.rejects(ahead, /cancelled/);
  same((await needed).buffer, f.data);
  assert.ok(Date.now() - t0 < 1000, `${Date.now() - t0} ms`);
  assert.equal(asked.length, 2, "stopped is not tried again");
  assert.deepEqual(warnings, []);
  await settled(() => store.names().includes("planet.1.pck.gz"));
  const late = new AbortController();
  late.abort();
  await assert.rejects(net.get({ ...f.spec, url: f.spec.url + "x" }, { deliver: false, signal: late.signal }), /cancelled/);
});

test("a stored file can be dropped, once its last parts are in", async () => {
  const f = file("a.1.pck.gz", 9000);
  const { net, store, asked } = setup([f]);
  await net.get(f.spec, { deliver: true });
  await net.drop([f.spec.url]);
  assert.deepEqual(store.names(), []);
  await net.get(f.spec, { deliver: true });
  assert.equal(asked.length, 2);
});

test("an older build's files make room before this build's", async () => {
  const [core, planet] = [file("core.2.pck.gz", 6000), file("planet.2.pck.gz", 6000, 2)];
  const { net, store } = setup([core, planet], { quota: 10010 + planet.spec.gz + 200 + core.spec.gz / 2 });
  const files = await store.open(CACHE);
  for (const n of ["core.1.pck.gz", "core.1.pck.gz?part=0", "core.1.pck.gz?part=1"]) await files.put(BASE + n, new Response(new Uint8Array(n.includes("?") ? 5000 : 10)));
  await net.keep([core.spec.url, planet.spec.url]);
  await net.get(planet.spec, { deliver: false });
  assert.ok(store.names().includes("core.1.pck.gz"), "there is room for both");
  await net.get(core.spec, { deliver: true, protect: [core.spec.url] });
  await settled(() => store.names().includes("core.2.pck.gz"));
  assert.ok(store.names().includes("planet.2.pck.gz") && !store.names().includes("core.1.pck.gz"), String(store.names()));
});

test("what is fetched ahead makes room among an older build's files, never among this build's", async () => {
  const [a, b] = [file("a.2.pck.gz", 3000), file("b.2.pck.gz", 3000, 2)];
  const old = ["core.1.pck.gz", "core.1.pck.gz?part=0"];
  const put = async (store) => { const c = await store.open(CACHE); for (const n of old) await c.put(BASE + n, new Response(new Uint8Array(5000))); };
  // the browser says how much room there is
  const MB = 1024 * 1024;
  let store = null;
  const one = setup([a, b], { estimate: async () => ({ quota: 100 * MB, usage: store.names().includes("core.1.pck.gz") ? 99 * MB : 0 }) });
  store = one.store;
  await put(store);
  await assert.rejects(one.net.get(a.spec, { deliver: false }), /not enough space/, "whose files these are nobody has said");
  await one.net.keep([a.spec.url, b.spec.url]);
  await one.net.get(a.spec, { deliver: false });
  assert.ok(store.names().every((n) => n.startsWith("a.2")), String(store.names()));
  // it says nothing: the store is full
  const two = setup([a, b], { quota: 10000 + a.spec.gz / 2 });
  await put(two.store);
  await two.net.keep([a.spec.url, b.spec.url]);
  await two.net.get(a.spec, { deliver: false });
  two.store.quota = two.store.used() + 100;
  await assert.rejects(two.net.get(b.spec, { deliver: false }), /not stored/);
  assert.deepEqual(await two.net.stored([a.spec.url]), [a.spec.url]);
});
