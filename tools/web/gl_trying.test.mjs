// node --test tools/web/gl_trying.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { trying } from "../../web/src/gl/trying.ts";

const store = () => { const m = new Map(); return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, v), removeItem: (k) => m.delete(k), size: () => m.size }; };

test("a page that ends while programs are made goes without them once", () => {
  const s = store();
  const first = trying(s);
  assert.equal(first.may, true);
  first.busy(true);
  assert.equal(trying(s).may, false, "it died: not this time");
  assert.equal(trying(s).may, true, "the next time again");
});

test("an app closed while nothing is made has not died of it", () => {
  const s = store();
  const t = trying(s);
  t.busy(true); t.busy(false);
  assert.equal(s.size(), 0);
  assert.equal(trying(s).may, true);
});

test("a page put away or reloaded after its graphics context was lost keeps the mark", () => {
  const s = store();
  const t = trying(s);
  t.busy(true);
  t.lost();
  t.busy(false);   // (the reload that follows says so)
  assert.equal(trying(s).may, false, "making them cost the context: not this time");
  const quiet = trying(s);
  quiet.lost();
  assert.equal(s.size(), 0, "a context lost while nothing is made is not their doing");
});

test("no storage, or one that throws: programs are made", () => {
  assert.equal(trying(null).may, true);
  const bad = trying({ getItem() { throw new Error("no"); }, setItem() { throw new Error("no"); }, removeItem() { throw new Error("no"); } });
  assert.equal(bad.may, true);
  bad.busy(true);
});
