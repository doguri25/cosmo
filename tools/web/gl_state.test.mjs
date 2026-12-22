// The layer that drops WebGL calls that change nothing (web/src/gl/state.ts):
// node --test tools/web/gl_state.test.mjs
// What a draw, a clear or an upload works with must be what it would be without the layer.
import assert from "node:assert/strict";
import { test } from "node:test";
import { filterState } from "../../web/src/gl/state.ts";
import { fakeGl, T } from "./fake_gl.mjs";

function rng(seed) { let x = seed >>> 0 || 1; return (n) => { x ^= x << 13; x >>>= 0; x ^= x >>> 17; x ^= x << 5; x >>>= 0; return x % n; }; }

/** The same random calls on a plain and on a filtered context. */
function run(seed, steps, filtered) {
  const f = fakeGl(), gl = f.gl, r = rng(seed);
  const stats = filtered ? filterState(gl) : null;
  const some = (make, n) => Array.from({ length: n }, make);
  const ids = new Map();   // (the objects' ids differ between the two runs: names are by order of making)
  const name = (o) => { if (!ids.has(o.id)) ids.set(o.id, ids.size + 1); return o; };
  const vaos = some(() => name(gl.createVertexArray()), 5), bufs = some(() => name(gl.createBuffer()), 6), texs = some(() => name(gl.createTexture()), 6);
  const progs = some(() => name(gl.createProgram()), 3), fbos = some(() => name(gl.createFramebuffer()), 3);
  const locs = progs.map((p) => ["a", "b", "c", "m", "arr[0]", "arr[1]"].map((n) => gl.location(p, n)));
  let prog = -1;
  const pick = (a) => a[r(a.length)], or0 = (a) => (r(4) ? pick(a) : null);
  const heap = new Float32Array(64);
  const ops = [
    () => gl.bindVertexArray(or0(vaos)), () => gl.bindVertexArray(or0(vaos)), () => gl.enableVertexAttribArray(r(4)), () => gl.disableVertexAttribArray(r(4)), () => gl.vertexAttribDivisor(r(4), r(2)),
    () => gl.vertexAttribPointer(r(4), 3, 5126, false, 12, r(3) * 4), () => gl.vertexAttribIPointer(r(4), 4, 5125, 16, r(3) * 4),
    () => gl.bindBuffer(T.ARRAY, or0(bufs)), () => gl.bindBuffer(T.ARRAY, or0(bufs)), () => gl.bindBuffer(T.ELEMENT, or0(bufs)), () => gl.bindBuffer(T.UNIFORM, or0(bufs)), () => gl.bindBuffer(T.FEEDBACK, or0(bufs)),
    () => gl.bindBufferBase(T.UNIFORM, r(3), or0(bufs)), () => gl.bindBufferRange(T.UNIFORM, r(3), pick(bufs), r(2) * 256, 64), () => gl.bindBufferBase(T.FEEDBACK, 0, or0(bufs)),
    () => gl.bufferData(pick([T.ARRAY, T.ELEMENT, T.UNIFORM]), r(9)), () => gl.bufferSubData(pick([T.ARRAY, T.UNIFORM]), 0, r(9)), () => gl.getBufferSubData(T.ARRAY, r(3)),
    () => gl.activeTexture(33984 + r(4)), () => gl.bindTexture(pick([T.TEX2D, T.CUBE, T.TEXARR]), or0(texs)), () => gl.texParameteri(T.TEX2D, 10241, r(3)), () => gl.texImage2D(T.TEX2D, 0), () => gl.generateMipmap(T.TEX2D),
    () => { prog = r(4) - 1; gl.useProgram(prog < 0 ? null : progs[prog]); },
    () => prog >= 0 && gl.uniform1i(locs[prog][0], r(2)), () => prog >= 0 && gl.uniform1ui(locs[prog][1], r(2)), () => prog >= 0 && gl.uniform4f(locs[prog][2], r(2), 0, 0, 1),
    () => { if (prog < 0) return; heap.fill(r(2), 0, 16); gl.uniformMatrix4fv(locs[prog][3], false, heap, 0, 16); },
    () => { if (prog < 0) return; heap.fill(r(3), 16, 24); gl.uniform4fv(locs[prog][4], heap, 16, r(2) ? 4 : 8); }, () => { if (prog < 0) return; heap.fill(r(3), 16, 20); gl.uniform4fv(locs[prog][5], heap, 16, 4); },
    () => gl.bindFramebuffer(pick([36160, 36008, 36009]), or0(fbos)), () => gl.enable(pick([3042, 2929, 3089])), () => gl.disable(pick([3042, 2929, 3089])),
    () => gl.viewport(0, 0, r(2), 1), () => gl.scissor(0, 0, r(2), 1), () => gl.depthMask(!r(2)), () => gl.depthFunc(r(2)), () => gl.colorMask(true, true, true, !r(2)), () => gl.cullFace(r(2)), () => gl.clearColor(r(2), 0, 0, 1), () => gl.clearDepth(r(2)),
    () => gl.blendFunc(r(2), 1), () => gl.blendFuncSeparate(r(2), 1, r(2), 1), () => gl.blendEquation(r(2)), () => gl.blendEquationSeparate(r(2), r(2)), () => gl.polygonOffset(r(2), 1), () => gl.pixelStorei(3317, r(2)),
    () => gl.drawArrays(4, 0, 3), () => gl.drawElements(4, 3, 5123, 0), () => gl.drawArraysInstanced(4, 0, 3, 2), () => gl.drawElementsInstanced(4, 3, 5123, 0, 2), () => gl.clear(r(3)), () => gl.blitFramebuffer(), () => gl.beginTransformFeedback(0),
    () => { const i = r(bufs.length); if (r(6)) return; gl.deleteBuffer(bufs[i]); bufs[i] = name(gl.createBuffer()); }, () => { const i = r(texs.length); if (r(6)) return; gl.deleteTexture(texs[i]); texs[i] = name(gl.createTexture()); },
    () => { const i = r(fbos.length); if (r(6)) return; gl.deleteFramebuffer(fbos[i]); fbos[i] = name(gl.createFramebuffer()); }, () => { const i = r(vaos.length); if (r(6)) return; gl.deleteVertexArray(vaos[i]); vaos[i] = name(gl.createVertexArray()); },
    () => f.log.push(`asked ${ids.get(gl.getParameter(36006)?.id) || 0} ${ids.get(gl.getParameter(35725)?.id) || 0} ${ids.get(gl.getParameter(34964)?.id) || 0} ${gl.getParameter(34016)} ${!!gl.getParameter(3089)} ${gl.isEnabled(3042)}`),
  ];
  for (let i = 0; i < steps; i++) ops[r(ops.length)]();
  const plain = f.log.map((l) => l.replace(/("(?:b|elem|prog|draw|read)":|^(?:data|sub|get) \d+ |^(?:param|image|mips|feedback|blit) |^clear \d+ |\/\d+":\[?|(?<=^blit \d+ ))(\d+)/g, (m, a, b) => a + (ids.get(Number(b)) || 0)));
  return { log: plain, total: f.total(), stats };
}

test("random calls: every draw, clear, upload and answer is the same as without the layer", () => {
  let without = 0, with_ = 0;
  for (let seed = 1; seed <= 300; seed++) {
    const a = run(seed, 1500, false), b = run(seed, 1500, true);
    assert.equal(b.log.length, a.log.length, `seed ${seed}`);
    for (let i = 0; i < a.log.length; i++) assert.equal(b.log[i], a.log[i], `seed ${seed}, entry ${i}`);
    without += a.total; with_ += b.total;
  }
  assert.ok(with_ < without * 0.85, `${with_} of ${without} calls are left`);
});

test("a skinned body's output buffer is let go before the next body is skinned", () => {
  const f = fakeGl(), gl = f.gl;
  filterState(gl);
  const out = gl.createBuffer();
  gl.bindBuffer(T.ARRAY, out); gl.bufferData(T.ARRAY, 64); gl.bindBuffer(T.ARRAY, null);
  gl.bindBufferBase(T.FEEDBACK, 0, out);
  gl.beginTransformFeedback(0);
  assert.match(f.log.at(-1), / ok$/);
});

test("what the engine does for a run of instanced draws sends the draws and little more", () => {
  const f = fakeGl(), gl = f.gl;
  filterState(gl);
  const vao = gl.createVertexArray(), buf = gl.createBuffer(), p = gl.createProgram(), at = gl.location(p, "world"), m = new Float32Array(16);
  const frame = () => {
    for (let n = 0; n < 100; n++) {
      gl.useProgram(p); gl.bindVertexArray(vao); gl.bindBuffer(T.ARRAY, buf);
      for (let i = 12; i < 16; i++) { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, 4, 5126, false, 64, (i - 12) * 16); gl.vertexAttribDivisor(i, 1); }
      gl.uniformMatrix4fv(at, false, m, 0, 16);
      gl.drawElementsInstanced(4, 6, 5123, 0, 5);
      for (let i = 12; i < 16; i++) gl.disableVertexAttribArray(i);
      gl.bindBuffer(T.ARRAY, null); gl.bindVertexArray(null); gl.useProgram(null);
    }
  };
  frame();
  const before = f.total();
  frame();
  assert.equal(f.calls.drawElementsInstanced, 200);
  assert.ok(f.total() - before <= 105, `${f.total() - before} calls for 100 equal draws`);
});

test("no question waits for the graphics process: scissor test, framebuffer, fences", () => {
  const f = fakeGl(), gl = f.gl;
  const stats = filterState(gl);
  gl.enable(3089);
  const fbo = gl.createFramebuffer();
  gl.bindFramebuffer(36160, fbo);
  const asked = f.calls.getParameter || 0;
  assert.equal(gl.getParameter(3089), true);
  assert.equal(gl.getParameter(36006), fbo);
  assert.equal(f.calls.getParameter || 0, asked);
  const s = gl.fenceSync(37143, 0);
  assert.equal(gl.getSyncParameter(s, 37140), 37144, "just made: the buffers behind it are in use");
  stats.frame += 1;
  assert.equal(gl.getSyncParameter(s, 37140), 37144);
  stats.frame += 1;
  assert.equal(gl.getSyncParameter(s, 37140), 37145, "two frames later they are free");
  gl.deleteSync(s);
  assert.equal(f.calls.fenceSync || 0, 0);
  assert.equal(f.calls.getSyncParameter || 0, 0);
});
