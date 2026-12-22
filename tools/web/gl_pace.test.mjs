// node --test tools/web/gl_pace.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { LONGEST_HOLD_MS, MOST_BEHIND, pace } from "../../web/src/gl/pace.ts";

const SIGNALED = 37145, UNSIGNALED = 37144;

/** A GPU that finishes frames only when told, and a browser whose animation frames come when told. */
function machine({ lost = false } = {}) {
  const fences = [], deleted = [];
  let asked = 0, flushed = 0, queue = [], now = 0;
  const gl = {
    fenceSync: () => { if (lost) return null; const f = { done: false }; fences.push(f); return f; },
    getSyncParameter: (f) => { asked++; return lost ? null : f.done ? SIGNALED : UNSIGNALED; },
    deleteSync: (f) => { deleted.push(f); }, flush: () => { flushed++; },
  };
  const raf = (f) => { queue.push(f); return queue.length; };
  const step = (ms = 16) => { now += ms; const q = queue; queue = []; for (const f of q) f(now); };
  return { gl, raf, step, fences, deleted, get asked() { return asked; }, get flushed() { return flushed; }, lose() { lost = true; } };
}
/** The engine: asks for its next frame first, then draws. */
function engine(next) {
  const drawn = [];
  const frame = (t) => { next(frame); drawn.push(t); };
  next(frame);
  return drawn;
}

test("a GPU that keeps up is never waited for", () => {
  const m = machine(), p = pace(m.gl, m.raf, false), drawn = engine(p.next);
  for (let i = 0; i < 30; i++) { m.step(); m.fences.forEach((f) => { f.done = true; }); }
  assert.equal(drawn.length, 30);
  assert.equal(p.stats.held, 0);
  assert.ok(m.fences.length - m.deleted.length <= MOST_BEHIND, "fences are given back");
  assert.equal(m.flushed, 30, "without a flush a fence of a frame that shows nothing would never pass");
});

test("a GPU that falls behind holds the next frame up, not a queue of frames", () => {
  const m = machine(), p = pace(m.gl, m.raf, false), drawn = engine(p.next);
  for (let i = 0; i < 20; i++) m.step();
  assert.equal(drawn.length, MOST_BEHIND);
  m.fences[0].done = true;
  m.step(); m.step();
  assert.equal(drawn.length, MOST_BEHIND + 1, "one finished: one more");
  assert.ok(p.stats.held > 10);
});

test("a fence that never passes does not stop the game", () => {
  const m = machine(), p = pace(m.gl, m.raf, false), drawn = engine(p.next);
  for (let t = 0; t < LONGEST_HOLD_MS + 500; t += 100) m.step(100);
  assert.ok(drawn.length > MOST_BEHIND);
});

test("a lost context does not stop the game either (the engine finds out itself)", () => {
  const m = machine(), p = pace(m.gl, m.raf, false), drawn = engine(p.next);
  for (let i = 0; i < 10; i++) m.step();
  m.lose();
  for (let i = 0; i < 10; i++) m.step();
  assert.equal(drawn.length, MOST_BEHIND + 10);
});

test("a browser that waits for its GPU itself is not asked", () => {
  const m = machine(), p = pace(m.gl, m.raf, true), drawn = engine(p.next);
  for (let i = 0; i < 10; i++) m.step();
  assert.equal(drawn.length, 10);
  assert.equal(m.asked + m.fences.length + m.flushed, 0);
});

test("each frame drawn is told, one held up is not", () => {
  const m = machine(), told = [], p = pace(m.gl, m.raf, false, (t) => told.push(t)), drawn = engine(p.next);
  for (let i = 0; i < 10; i++) m.step();
  assert.deepEqual(told, drawn);
});
