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
  const from = [];   // the Range header of each request ("" without one)
  const answers = new Map(files.map((f) => [f.spec.url, () => new Response(chunked(f.bytes))]));
  const warnings = [];
  const net = createFiles({
    caches: store, part: PART, retryMs: 1, stallMs: 200, storeWaitMs: 100, warn: (m) => warnings.push(m),
    fetch: async (url, init) => {
      asked.push(url.slice(BASE.length));
      from.push(new Headers(init?.headers).get("Range") || "");
      const a = answers.get(url);
      return a ? a(from.at(-1)) : new Response("no", { status: 404 });
    },
    ...env,
  }, CACHE);
  return { store, asked, from, answers, warnings, net };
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
  for (const n of [v47, v47 + "?part=0", v47 + "?part=1", "old.1.pck.gz", "old.1.pck.gz?part=0", "half.1.pck.gz?part=0"]) await files.put(BASE + n, new Response("x"));
  const shell = await store.open("exolens-4.8.0-abc");
  await shell.put(BASE + "index.html", new Response("page"));
  await shell.put(BASE + "index.0123456789.wasm", new Response("engine an old release kept with its shell"));
  await (await store.open("another-app")).put(BASE + "x.pck", new Response("theirs"));
  await net.prune([f.spec.url]);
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
  assert.equal(await b.net.prune([f.spec.url]), 0);   // (v4.8 took them for leftovers here)
  await b.net.drop([f.spec.url]);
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

// ------------------------------------------------------------------ v4.8.1: a cut download goes on where it was
/** Sends `bytes` and breaks off after `n` of them, as a lost connection does. */
const broken = (bytes, n, step = 137) => new ReadableStream({
  start(c) {
    for (let i = 0; i < Math.min(n, bytes.length); i += step) c.enqueue(bytes.slice(i, Math.min(i + step, n)));
    if (n < bytes.length) setTimeout(() => c.error(new TypeError("network error")), 5);
    else c.close();
  },
});
/** A server that answers Range requests, as GitHub Pages does. `link.cut`: nothing after that byte of the file comes through. */
const ranged = (f, link = {}) => (range) => {
  const at = Number(/^bytes=(\d+)-$/.exec(range)?.[1] || 0);
  const size = f.bytes.length;
  if (at >= size) return new Response("", { status: 416, headers: { "Content-Range": `bytes */${size}` } });
  const body = broken(f.bytes.slice(at), (link.cut ?? Infinity) - at);
  return range ? new Response(body, { status: 206, headers: { "Content-Range": `bytes ${at}-${size - 1}/${size}` } }) : new Response(body);
};
const partsOf = (store, name) => store.names().filter((n) => n.startsWith(`${name}?part=`)).length;
/** A device on which an earlier visit got `f` as far as byte `cut`, and a new page on it. */
async function cutBefore(f, cut, others = [], env = {}) {
  const first = setup([f]);
  first.answers.set(f.spec.url, ranged(f, { cut }));
  await assert.rejects(first.net.get(f.spec, { deliver: true }));
  const again = setup([f, ...others], { caches: first.store, ...env });
  again.answers.set(f.spec.url, ranged(f));
  return again;
}
const finished = async (t, f) => {   // stored, and what is stored is the file
  await settled(() => t.store.names().includes(f.spec.name));
  const n = t.asked.length;
  same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.equal(t.asked.length, n, "from the store");
};

test("a cut download goes on from the byte it had reached", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = setup([f]);
  const link = { cut: 4321 };
  t.answers.set(f.spec.url, (range) => { const a = ranged(f, link)(range); link.cut = undefined; return a; });
  const seen = [];
  const got = await t.net.get(f.spec, { deliver: true, onProgress: (n) => seen.push(n) });
  same(got.buffer, f.data);
  assert.deepEqual(t.from, ["", "bytes=4321-"]);
  assert.equal(got.net, f.spec.gz, "no byte came twice");
  assert.deepEqual(seen, [...seen].sort((a, b) => a - b), "the bar never goes back");
  await finished(t, f);
});

for (const deliver of [true, false]) {
  test(`the next visit goes on from the last whole part (${deliver ? "for the player" : "fetched ahead"})`, async () => {
    const f = file("a.1.pck.gz", 9000);
    const t = await cutBefore(f, 4321);
    assert.equal(partsOf(t.store, "a.1.pck.gz"), 4);
    assert.deepEqual(await t.net.stored([f.spec.url]), [], "a part of a file is no stored file");
    assert.equal(await t.net.prune([f.spec.url]), 0, "this build's: it stays");
    const seen = [];
    const got = await t.net.get(f.spec, { deliver, onProgress: (...p) => seen.push(p) });
    if (deliver) same(got.buffer, f.data);
    assert.deepEqual(t.from, ["bytes=4000-"]);
    assert.deepEqual(seen[0], [4000, f.spec.gz], "the bar starts at what is here");
    assert.equal(got.net, f.spec.gz - 4000);
    await finished(t, f);
  });
}

test("a whole answer zipped otherwise than the page was told: what it decodes to decides", async () => {
  const f = file("a.1.pck.gz", 9000);
  for (const off of [-7, 7]) {
    const t = setup([f]);
    t.answers.set(f.spec.url, () => new Response(chunked(f.bytes), { headers: { "Content-Length": String(f.bytes.length) } }));
    same((await t.net.get({ ...f.spec, gz: f.spec.gz + off }, { deliver: true })).buffer, f.data);
    assert.equal(t.asked.length, 1);
    await finished(t, f);
  }
});

test("an answer that ends early without an error is a cut one", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = setup([f]);
  t.answers.set(f.spec.url, (range) => (range ? ranged(f)(range) : new Response(chunked(f.bytes.slice(0, 4321)), { headers: { "Content-Length": String(f.spec.gz) } })));
  same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.deepEqual(t.from, ["", "bytes=4321-"]);
  await finished(t, f);
});

test("a file called off keeps its parts, and the player's request goes on from them", async () => {
  const f = file("planet.1.pck.gz", 9000);
  const t = setup([f], { stallMs: 5000 });
  const slow = halfway(f);
  t.answers.set(f.spec.url, slow.answer);
  const stop = new AbortController();
  const ahead = t.net.get(f.spec, { deliver: false, signal: stop.signal });
  await slow.half;
  t.answers.set(f.spec.url, ranged(f));
  stop.abort();
  const needed = t.net.get(f.spec, { deliver: true });
  await assert.rejects(ahead, /cancelled/);
  same((await needed).buffer, f.data);
  assert.deepEqual(t.from, ["", "bytes=5000-"]);
  assert.deepEqual(t.warnings, []);
  await finished(t, f);
});

test("called off while its parts are being read, a file asks for nothing and keeps them", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = await cutBefore(f, 4321);
  const c = await t.store.open(CACHE);
  const stop = new AbortController();
  const match = c.match.bind(c);
  let read = 0;   // (once to see what is there, once for the decoder)
  c.match = async (r) => { if (String(r).endsWith("part=3") && ++read === 2) stop.abort(); return match(r); };
  await assert.rejects(t.net.get(f.spec, { deliver: true, signal: stop.signal }), /cancelled/);
  assert.deepEqual(t.asked, []);
  assert.equal(partsOf(t.store, "a.1.pck.gz"), 4);
});

test("a page that went away with every part here, but no index entry, needs no request", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = setup([f]);
  await t.net.get(f.spec, { deliver: false });
  await (await t.store.open(CACHE)).delete(f.spec.url);
  same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.equal(t.asked.length, 1);
  await finished(t, f);
});

test("a server without Range sends the whole file: it starts over with that answer", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = await cutBefore(f, 4321);
  t.answers.set(f.spec.url, () => new Response(chunked(f.bytes)));
  const got = await t.net.get(f.spec, { deliver: true });
  same(got.buffer, f.data);
  assert.deepEqual(t.from, ["bytes=4000-"], "its answer is used, not asked for again");
  await finished(t, f);
});

const misfit = {
  "from another byte": (f) => new Response(chunked(f.bytes.slice(4001)), { status: 206, headers: { "Content-Range": `bytes 4001-${f.spec.gz - 1}/${f.spec.gz}` } }),
  "of another size": (f) => new Response(chunked(f.bytes.slice(4000)), { status: 206, headers: { "Content-Range": `bytes 4000-${f.spec.gz}/${f.spec.gz + 1}` } }),
  "without a Content-Range": (f) => new Response(chunked(f.bytes.slice(4000)), { status: 206 }),
  "that the browser would unzip": (f) => new Response(chunked(f.bytes.slice(4000)), { status: 206, headers: { "Content-Range": `bytes 4000-${f.spec.gz - 1}/${f.spec.gz}`, "Content-Encoding": "gzip" } }),
  "416": (f) => new Response("", { status: 416, headers: { "Content-Range": `bytes */${f.spec.gz}` } }),
};
for (const [what, answer] of Object.entries(misfit)) {
  test(`an answer that does not fit (${what}): the parts go, the file starts over`, async () => {
    const f = file("a.1.pck.gz", 9000);
    const t = await cutBefore(f, 4321);
    let left = -1;
    t.answers.set(f.spec.url, (range) => {
      if (range) return answer(f);
      left = partsOf(t.store, "a.1.pck.gz");
      return new Response(chunked(f.bytes));
    });
    same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
    assert.deepEqual(t.from, ["bytes=4000-", ""]);
    assert.equal(left, 0, "nothing to mix with");
    await finished(t, f);
  });
}

test("parts a host had unzipped are no part of the shipped file", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = setup([f]);
  t.answers.set(f.spec.url, () => new Response(broken(f.data, 4321)));
  await assert.rejects(t.net.get(f.spec, { deliver: true }));
  assert.deepEqual(t.from, ["", "", "", "", ""], "the first got further than any before, then four that did not");
  assert.deepEqual(t.store.names(), [], "cut: nothing to go on from");
  // left by a page that went away in the middle
  for (const n of [2, 9]) {
    const c = await t.store.open(CACHE);
    for (let i = 0; i < n; i++) await c.put(`${f.spec.url}?part=${i}`, new Response(f.data.slice(i * PART, (i + 1) * PART)));
    t.answers.set(f.spec.url, ranged(f));
    t.from.length = 0;
    await t.net.get(f.spec, { deliver: false });
    assert.deepEqual(t.from, [""]);
    await finished(t, f);
    assert.equal(partsOf(t.store, "a.1.pck.gz"), Math.ceil(f.spec.gz / PART), "none of the old ones is left behind");
    await t.net.drop([f.spec.url]);
  }
});

test("a damaged part: the file starts over instead of failing for good", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = await cutBefore(f, 4321);
  await (await t.store.open(CACHE)).put(`${f.spec.url}?part=2`, new Response(new Uint8Array(PART)));
  same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.deepEqual(t.from, ["bytes=4000-", ""]);
  await finished(t, f);
});

test("a gap in the parts: only what lies before it counts", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = await cutBefore(f, 4321);
  await (await t.store.open(CACHE)).delete(`${f.spec.url}?part=1`);
  same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.deepEqual(t.from, ["bytes=1000-"]);
  await finished(t, f);
});

test("a link that breaks every few parts still brings the file", async () => {
  const f = file("a.1.pck.gz", 12000);
  const t = setup([f]);
  t.answers.set(f.spec.url, (range) => ranged(f, { cut: Number(/\d+/.exec(range)?.[0] || 0) + 1500 })(range));
  same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.ok(t.asked.length > 4, `${t.asked.length} pieces`);
  await finished(t, f);
});

test("one that breaks as often on a server without Range is given up after four tries", async () => {
  const f = file("a.1.pck.gz", 12000);
  const t = setup([f]);
  t.answers.set(f.spec.url, () => { if (t.asked.length > 50) throw new Error("no end"); return new Response(broken(f.bytes, t.asked.length % 2 ? 1500 : 300)); });
  await assert.rejects(t.net.get(f.spec, { deliver: true }));
  assert.ok(t.asked.length <= 9, `${t.asked.length} requests`);
});

test("a server in trouble (503) leaves the parts alone", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = await cutBefore(f, 4321);
  t.answers.set(f.spec.url, () => new Response("busy", { status: 503 }));
  await assert.rejects(t.net.get(f.spec, { deliver: true }), /HTTP 503/);
  assert.equal(partsOf(t.store, "a.1.pck.gz"), 4);
  t.answers.set(f.spec.url, ranged(f));
  same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.equal(t.from.at(-1), "bytes=4000-");
});

test("a way to the server that fails every Range request does not shut the player out", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = await cutBefore(f, 4321);
  t.answers.set(f.spec.url, (range) => { if (range) throw new TypeError("Failed to fetch"); return new Response(chunked(f.bytes)); });
  same((await t.net.get(f.spec, { deliver: true })).buffer, f.data);
  await finished(t, f);
});

test("offline the parts stay", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = await cutBefore(f, 4321);
  t.answers.set(f.spec.url, () => { throw new TypeError("Failed to fetch"); });
  await assert.rejects(t.net.get(f.spec, { deliver: true }), /Failed to fetch/);
  assert.equal(partsOf(t.store, "a.1.pck.gz"), 4);
});

test("a file the store has refused leaves nothing behind when its link breaks too", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = setup([f], { quota: 2500 });
  t.answers.set(f.spec.url, ranged(f, { cut: 6000 }));
  await assert.rejects(t.net.get(f.spec, { deliver: true }));
  assert.deepEqual(t.store.names(), [], "the saves need the room");
});

test("parts that leave the saves too little room do not stay", async () => {
  const f = file("a.1.pck.gz", 9000);
  const t = setup([f], { estimate: async () => ({ quota: 50e6, usage: 20e6 }) });
  t.answers.set(f.spec.url, ranged(f, { cut: 4321 }));
  await assert.rejects(t.net.get(f.spec, { deliver: true }));
  assert.deepEqual(t.store.names(), []);
});

test("fetching ahead counts what is here already as room it does not need", async () => {
  const f = file("a.1.pck.gz", 9000);
  const head = 40 * 1024 * 1024;
  const t = await cutBefore(f, 4321, [], { estimate: async () => ({ quota: head + f.spec.gz - 4000, usage: 0 }) });
  await t.net.get(f.spec, { deliver: false });
  assert.deepEqual(t.from, ["bytes=4000-"]);
});

test("parts of a file make room before any whole file", async () => {
  const [f, whole, next] = [file("half.2.pck.gz", 6000), file("whole.2.pck.gz", 5000, 2), file("next.2.pck.gz", 5000, 3)];
  const t = await cutBefore(f, 4321, [whole, next]);
  await t.net.keep([f, whole, next].map((x) => x.spec.url));
  await t.net.get(whole.spec, { deliver: false });
  t.store.quota = t.store.used() + 1500;
  await t.net.get(next.spec, { deliver: false });
  assert.equal(partsOf(t.store, "half.2.pck.gz"), 0);
  assert.deepEqual((await t.net.stored([whole.spec.url, next.spec.url])).length, 2, String(t.store.names()));
});

test("prune keeps this build's parts and drops an older build's", async () => {
  const f = file("a.2.pck.gz", 9000);
  const t = await cutBefore(f, 4321);
  const c = await t.store.open(CACHE);
  await c.put(`${BASE}a.1.pck.gz?part=0`, new Response("x"));
  assert.equal(await t.net.prune([f.spec.url]), 1);
  assert.ok(t.store.names().every((n) => n.startsWith("a.2.pck.gz?part=")) && partsOf(t.store, "a.2.pck.gz") === 4, String(t.store.names()));
});

test("the parts of a tab that is still storing are not another's to go on from; those of one that is gone are", async () => {
  const f = file("planet.1.pck.gz", 9000);
  const locks = new FakeLocks();
  const { a, b, slow } = twoTabs(f, locks);
  b.answers.set(f.spec.url, ranged(f));
  const stop = new AbortController();
  const first = a.net.get(f.spec, { deliver: false, signal: stop.signal });
  await slow.half;
  same((await b.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.deepEqual(b.from, [""]);
  stop.abort();
  await assert.rejects(first, /cancelled/);
  await settled(() => locks.held.size === 0);
  same((await b.net.get(f.spec, { deliver: true })).buffer, f.data);
  assert.deepEqual(b.from, ["", "bytes=5000-"]);
});

test("while an older shell starts offline its files stay, and those of builds before it go", async () => {
  const f = file("core.4.pck.gz", 3000);
  const { net, store } = setup([f]);
  await net.get(f.spec, { deliver: false });
  const c = await store.open(CACHE);
  const put = async (n) => { for (const u of [`${n}?part=0`, n]) await c.put(BASE + u, new Response(new Uint8Array(700))); };
  for (const n of ["core.1.pck.gz", "core.2.pck.gz", "packs/sky.2.pck.gz", "core.3.pck.gz", "index.3.wasm.gz"]) await put(n);
  await c.put(`${BASE}packs/ship.2.pck.gz?part=0`, new Response("half of it: of no use offline"));
  const own = await store.open("exolens-4.3.0-abc");   // v4.3 kept them with its shell
  await own.put(`${BASE}core.2.pck.gz`, new Response("x"));
  await own.put(`${BASE}core.1.pck.gz`, new Response("x"));
  const old = ["core.2.pck.gz", "packs/sky.2.pck.gz", "packs/ship.2.pck.gz"].map((n) => BASE + n);
  await net.prune([f.spec.url], old);
  const left = [...new Set(store.names().map((n) => n.split("?")[0]))];
  assert.deepEqual(left, ["core.2.pck.gz", "core.4.pck.gz", "packs/sky.2.pck.gz"]);
  assert.deepEqual(store.names("exolens-4.3.0-abc"), ["core.2.pck.gz"]);
  // they are still the first whole files to make room
  const next = file("next.4.pck.gz", 1500, 2);
  const t = setup([next], { caches: store });
  await t.net.prune([f.spec.url, next.spec.url], old);
  store.quota = store.used() + 500;
  await t.net.get(next.spec, { deliver: false });
  assert.deepEqual(await t.net.stored([f.spec.url, next.spec.url]), [f.spec.url, next.spec.url]);
  assert.ok(!store.names().includes("core.2.pck.gz"), String(store.names()));
  await net.prune([f.spec.url]);
  assert.ok(store.names().every((n) => n.startsWith("core.4")), String(store.names()));
});
