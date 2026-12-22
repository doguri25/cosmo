// The page's questions to its loader worker (web/src/calls.ts): node --test tools/web/calls.test.mjs
// iOS can end a page's worker without a word when memory runs short; nobody may wait for its answer.
import assert from "node:assert/strict";
import { test } from "node:test";
import { startCalls } from "../../web/src/calls.ts";

const wait = (ms) => new Promise((r) => setTimeout(r, ms));
/** Workers a test can answer for, or let die. */
function makeWorkers({ failing = false } = {}) {
  const made = [];
  const make = () => {
    const w = { asked: [], pings: 0, dead: false, ended: false, onmessage: null, onerror: null,
      postMessage(m) {
        if (w.dead) return;
        if (m.type === "ping") { w.pings++; setTimeout(() => !w.dead && w.onmessage?.({ data: { type: "pong" } }), 0); } else w.asked.push(m);
      },
      say(m) { if (!w.dead) w.onmessage?.({ data: m }); },
      terminate() { w.dead = w.ended = true; } };
    if (failing) setTimeout(() => w.onerror?.({ message: "blocked", preventDefault() {} }), 1);
    made.push(w);
    return w;
  };
  return { made, make };
}

test("a question gets its answer, its progress and its error", async () => {
  const { made, make } = makeWorkers();
  const notes = [];
  const ask = startCalls(make, (m) => notes.push(m), { beatMs: 10 });
  const seen = [];
  const a = ask({ type: "get", n: 1 }, { onProgress: (l, t) => seen.push([l, t]) });
  const b = ask({ type: "get", n: 2 });
  const [qa, qb] = made[0].asked;
  made[0].say({ type: "warn", message: "hm" });
  made[0].say({ id: qa.id, type: "progress", loaded: 1, total: 2 });
  made[0].say({ id: qb.id, type: "error", message: "HTTP 404" });
  made[0].say({ id: qa.id, type: "done", value: 7 });
  assert.equal(await a, 7);
  await assert.rejects(b, /HTTP 404/);
  assert.deepEqual(seen, [[1, 2]]);
  assert.deepEqual(notes.map((m) => m.type), ["warn"]);
  await wait(40);
  assert.equal(made.length, 1);
});

test("a slow answer is no dead worker, and an idle page asks nothing", async () => {
  const { made, make } = makeWorkers();
  const ask = startCalls(make, () => {}, { beatMs: 5 });
  await wait(40);
  assert.equal(made[0]?.pings || 0, 0);
  const a = ask({ type: "get" });
  await wait(100);
  assert.equal(made.length, 1);
  assert.ok(made[0].pings > 5);
  made[0].say({ id: made[0].asked[0].id, type: "done", value: "late" });
  assert.equal(await a, "late");
});

test("a worker that died is replaced and asked again", async () => {
  const { made, make } = makeWorkers();
  const warnings = [];
  const ask = startCalls(make, (m) => warnings.push(m), { beatMs: 5 });
  const a = ask({ type: "get", file: "x" });
  await wait(12);
  made[0].dead = true;
  await wait(60);
  assert.equal(made.length, 2);
  assert.ok(made[0].ended, "the old one is ended for good");
  assert.equal(made[1].asked[0].file, "x");
  made[1].say({ id: made[1].asked[0].id, type: "done", value: "again" });
  assert.equal(await a, "again");
  const b = ask({ type: "get", file: "y" });
  assert.equal(made[1].asked[1].file, "y");
  made[1].say({ id: made[1].asked[1].id, type: "done", value: 1 });
  await b;
  assert.ok(warnings.some((m) => m.type === "warn"));
});

test("workers that keep failing are given up: the question fails and the next one may try", async () => {
  const { made, make } = makeWorkers({ failing: true });
  const ask = startCalls(make, () => {}, { beatMs: 5 });
  await assert.rejects(ask({ type: "get" }), /loader worker/);
  await wait(20);
  assert.equal(made.length, 3, "three tries, and none started for nobody");
  await assert.rejects(ask({ type: "get" }), /loader worker/);
});

test("stopping a question tells the worker", async () => {
  const { made, make } = makeWorkers();
  const ask = startCalls(make, () => {}, { beatMs: 5 });
  const stop = new AbortController();
  const a = ask({ type: "get" }, { signal: stop.signal });
  const id = made[0].asked[0].id;
  stop.abort();
  assert.deepEqual(made[0].asked[1], { type: "cancel", target: id });
  made[0].say({ id, type: "error", message: "x: cancelled" });
  await assert.rejects(a, /cancelled/);
});

const event = (page, type) => page.dispatchEvent(new Event(type));

test("a page put away ends its worker (its locks go with it) and asks again when it is back", async () => {
  const { made, make } = makeWorkers();
  const page = new EventTarget(), notes = [];
  const ask = startCalls(make, (m) => notes.push(m), { beatMs: 1000, page });
  const a = ask({ type: "get", n: 1 });
  event(page, "pagehide");
  assert.deepEqual([made.length, made[0].ended], [1, true]);
  event(page, "pageshow");
  assert.deepEqual(made[1].asked.map((m) => m.n), [1]);
  made[1].say({ id: made[1].asked[0].id, type: "done", value: "here" });
  assert.equal(await a, "here");
  assert.deepEqual(notes, [], "no worker was lost");
  event(page, "pageshow");
  assert.equal(made.length, 2, "nothing to do");
});

test("a page that goes on after pagehide without pageshow asks again all the same", async () => {
  const { made, make } = makeWorkers();
  const page = new EventTarget();
  const ask = startCalls(make, () => {}, { beatMs: 5, page });
  const a = ask({ type: "get", n: 1 });
  event(page, "pagehide");
  await wait(30);
  assert.deepEqual(made[1].asked.map((m) => m.n), [1], "the beat does");
  event(page, "pagehide");
  const b = ask({ type: "get", n: 2 });
  assert.deepEqual(made[2].asked.map((m) => m.n), [1, 2], "the next question does");
  for (const m of made[2].asked) made[2].say({ id: m.id, type: "done", value: m.n });
  assert.deepEqual([await a, await b], [1, 2]);
});

test("a question stopped while the page is away ends as stopped", async () => {
  const { made, make } = makeWorkers();
  const page = new EventTarget(), stop = new AbortController();
  const ask = startCalls(make, () => {}, { beatMs: 1000, page });
  const a = ask({ type: "get", n: 1 }, { signal: stop.signal });
  event(page, "pagehide");
  stop.abort();
  await assert.rejects(a, /cancelled/);
  assert.equal(made.flatMap((w) => w.asked).filter((m) => m.type === "get").length, 1);
});
