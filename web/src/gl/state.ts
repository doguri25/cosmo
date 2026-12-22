// v4.9 P1: a thin layer over the game's WebGL2 context. Godot's renderer sets its state anew for every
// draw (Nova Terra on a phone: 400 draws, 10,900 calls a frame, four fifths of the main thread's time);
// a browser hands each of those calls to another process, and the ones that ask wait for its answer.
// This keeps what the context's state is and
//   - drops a call that sets what is set already (attributes, buffers, textures, uniforms, caps ...),
//   - puts off a binding until something works with it (bind, unbind, bind the same again: nothing),
//   - answers from memory what it knows (the scissor test, the bound framebuffer, fences).
// What a draw, a clear or an upload works with stays exactly what it would be (tools/web/gl_state.test.mjs).
//
// The context's own methods are shadowed on the object itself; the prototype is left alone.

export interface GlStats {
  /** Frames so far (front.ts counts them): fences are answered by it. */
  frame: number;
  /** Calls sent on and calls dropped, of those this layer looks at. */
  sent: number;
  dropped: number;
  draws: number;
}

const ARRAY = 34962, ELEMENT = 34963, UNIFORM = 35345;
const FRAMEBUFFER = 36160, READ_FB = 36008;
const TEX0 = 33984, UNITS = 32;
const TARGETS: Record<number, number> = { 3553: 0, 34067: 1, 32879: 2, 35866: 3 };   // 2D, cube, 3D, 2D array
const SCISSOR_TEST = 3089, SIGNALED = 37145, UNSIGNALED = 37144, SYNC_STATUS = 37140;
/** Frames a fence counts as not passed. The engine keeps a set of 2D buffers (2 MB) for each: it would take
    up a set again after three frames whatever the answer is, and two is what a phone keeps in flight. */
export const FENCE_FRAMES = 2;

type Loc = WebGLUniformLocation & { v?: number; a?: Float64Array; e?: number };
type Prog = WebGLProgram & { epoch?: number };
type Any = any;   // eslint-disable-line

class Vao {
  want = 0;            // attributes on, as asked ...
  real = 0;            // ... and as sent
  elem: WebGLBuffer | null = null;
  div = new Int32Array(32);
  sentDiv = new Int32Array(32);
  late = 0;            // attributes whose divisor is not sent yet
  buf: (WebGLBuffer | null | undefined)[] = new Array(32).fill(undefined);
  fmt = new Float64Array(32 * 5);
  id: WebGLVertexArrayObject | null;
  constructor(id: WebGLVertexArrayObject | null) { this.id = id; }
}

export function filterState(gl: WebGL2RenderingContext): GlStats {
  const g = gl as Any;
  const stats: GlStats = { frame: 0, sent: 0, dropped: 0, draws: 0 };
  const raw = (k: string): Any => g[k].bind(gl);

  // --- vertex arrays and buffers -------------------------------------------------------------------
  const none = new Vao(null);
  const vaos = new WeakMap<object, Vao>();
  let vao = none, realVao = none;
  let arr: WebGLBuffer | null = null, realArr: WebGLBuffer | null = null;
  let ubo: WebGLBuffer | null = null, realUbo: WebGLBuffer | null = null;
  const baseBuf: (WebGLBuffer | null | undefined)[] = [], baseOff: number[] = [], baseSize: number[] = [];
  const rBindVao = raw("bindVertexArray"), rBind = raw("bindBuffer"), rOn = raw("enableVertexAttribArray"), rOff = raw("disableVertexAttribArray");
  const rDiv = raw("vertexAttribDivisor"), rPtr = raw("vertexAttribPointer"), rIPtr = raw("vertexAttribIPointer"), rBase = raw("bindBufferBase"), rRange = raw("bindBufferRange");
  const rNewVao = raw("createVertexArray"), rDelVao = raw("deleteVertexArray"), rDelBuf = raw("deleteBuffer");
  const flushVao = () => { if (realVao !== vao) { rBindVao(vao.id); realVao = vao; stats.sent++; } };
  const flushArr = () => { if (realArr !== arr) { rBind(ARRAY, arr); realArr = arr; stats.sent++; } };
  const flushUbo = () => { if (realUbo !== ubo) { rBind(UNIFORM, ubo); realUbo = ubo; stats.sent++; } };
  const flushFor = (target: number) => { if (target === ARRAY) flushArr(); else if (target === ELEMENT) flushVao(); else if (target === UNIFORM) flushUbo(); };

  g.createVertexArray = () => { const id = rNewVao(); if (id) vaos.set(id, new Vao(id)); return id; };
  g.bindVertexArray = (id: WebGLVertexArrayObject | null) => {
    vao = id ? vaos.get(id) || (vaos.set(id, new Vao(id)), vaos.get(id)!) : none;
    stats.dropped++;
  };
  g.deleteVertexArray = (id: WebGLVertexArrayObject | null) => {
    if (!id) return;
    const v = vaos.get(id);
    rDelVao(id);   // (the bound one: the default is bound from here on)
    if (v && realVao === v) realVao = none;
    if (v && vao === v) vao = none;
  };
  g.enableVertexAttribArray = (i: number) => { vao.want |= 1 << i; stats.dropped++; };
  g.disableVertexAttribArray = (i: number) => { vao.want &= ~(1 << i); stats.dropped++; };
  g.vertexAttribDivisor = (i: number, d: number) => {
    vao.div[i] = d;
    if (vao.sentDiv[i] === d) vao.late &= ~(1 << i); else vao.late |= 1 << i;
    stats.dropped++;
  };
  const point = (i: number, size: number, type: number, norm: number, stride: number, off: number): boolean => {
    const f = vao.fmt, k = i * 5;
    if (arr !== null && vao.buf[i] === arr && f[k] === size && f[k + 1] === type && f[k + 2] === norm && f[k + 3] === stride && f[k + 4] === off) { stats.dropped++; return false; }
    flushVao(); flushArr();
    vao.buf[i] = arr;
    f[k] = size; f[k + 1] = type; f[k + 2] = norm; f[k + 3] = stride; f[k + 4] = off;
    stats.sent++;
    return true;
  };
  g.vertexAttribPointer = (i: number, size: number, type: number, norm: boolean, stride: number, off: number) => { if (point(i, size, type, norm ? 1 : 0, stride, off)) rPtr(i, size, type, norm, stride, off); };
  g.vertexAttribIPointer = (i: number, size: number, type: number, stride: number, off: number) => { if (point(i, size, type, 2, stride, off)) rIPtr(i, size, type, stride, off); };
  g.bindBuffer = (target: number, name: WebGLBuffer | null | undefined) => {
    const b = name ?? null;   // (the engine's glue has undefined for "none" at times)
    if (target === ARRAY) { arr = b; stats.dropped++; } else if (target === UNIFORM) { ubo = b; stats.dropped++; } else if (target === ELEMENT) {
      if (vao.elem === b) { stats.dropped++; return; }
      flushVao(); rBind(ELEMENT, b); vao.elem = b; stats.sent++;
    } else { rBind(target, b); stats.sent++; }
  };
  g.bindBufferBase = (target: number, i: number, name: WebGLBuffer | null | undefined) => {
    const b = name ?? null;
    if (target === UNIFORM) {
      ubo = b;   // (the plain binding goes with it)
      if (b !== null && baseBuf[i] === b && baseSize[i] === 0) { stats.dropped++; return; }
      baseBuf[i] = b; baseOff[i] = 0; baseSize[i] = 0; realUbo = b;
    }
    rBase(target, i, b); stats.sent++;
  };
  g.bindBufferRange = (target: number, i: number, name: WebGLBuffer | null | undefined, off: number, size: number) => {
    const b = name ?? null;
    if (target === UNIFORM) {
      ubo = b;
      if (b !== null && baseBuf[i] === b && baseOff[i] === off && baseSize[i] === size) { stats.dropped++; return; }
      baseBuf[i] = b; baseOff[i] = off; baseSize[i] = size; realUbo = b;
    }
    rRange(target, i, b, off, size); stats.sent++;
  };
  g.deleteBuffer = (b: WebGLBuffer | null) => {
    if (!b) return;
    flushVao(); flushArr(); flushUbo();   // (what is bound loses it, what is not keeps it)
    rDelBuf(b);
    if (arr === b) arr = realArr = null;
    if (ubo === b) ubo = realUbo = null;
    for (let i = 0; i < baseBuf.length; i++) if (baseBuf[i] === b) baseBuf[i] = undefined;
    if (vao.elem === b) vao.elem = null;
    for (let i = 0; i < 32; i++) if (vao.buf[i] === b) vao.buf[i] = undefined;
  };
  for (const k of ["bufferData", "bufferSubData", "getBufferSubData", "getBufferParameter"]) {
    const r = raw(k);
    g[k] = (target: number, ...a: Any[]) => { flushFor(target); return r(target, ...a); };
  }

  // --- textures --------------------------------------------------------------------------------------
  let unit = TEX0, realUnit = TEX0;
  const bound: (WebGLTexture | null)[] = new Array(UNITS * 4).fill(null);
  const rActive = raw("activeTexture"), rTex = raw("bindTexture"), rDelTex = raw("deleteTexture");
  const flushUnit = () => { if (realUnit !== unit) { rActive(unit); realUnit = unit; stats.sent++; } };
  g.activeTexture = (u: number) => { unit = u; stats.dropped++; };
  g.bindTexture = (target: number, name: WebGLTexture | null | undefined) => {
    const t = name ?? null;
    const k = (unit - TEX0) * 4 + TARGETS[target];
    if (bound[k] === t) { stats.dropped++; return; }
    flushUnit(); rTex(target, t); bound[k] = t; stats.sent++;
  };
  g.deleteTexture = (t: WebGLTexture | null) => {
    if (!t) return;
    rDelTex(t);
    for (let i = 0; i < bound.length; i++) if (bound[i] === t) bound[i] = null;
  };
  for (const k of ["texParameteri", "texParameterf", "getTexParameter", "texImage2D", "texImage3D", "texSubImage2D", "texSubImage3D", "texStorage2D", "texStorage3D", "compressedTexImage2D",
    "compressedTexSubImage2D", "compressedTexImage3D", "compressedTexSubImage3D", "copyTexImage2D", "copyTexSubImage2D", "copyTexSubImage3D", "generateMipmap"]) {
    const r = raw(k);
    g[k] = (...a: Any[]) => { flushUnit(); return r(...a); };
  }

  // --- programs and uniforms ------------------------------------------------------------------------
  let prog: Prog | null = null, realProg: Prog | null = null;
  const rUse = raw("useProgram"), rDelProg = raw("deleteProgram");
  const flushProg = () => { if (realProg !== prog) { rUse(prog); realProg = prog; stats.sent++; } };
  g.useProgram = (p: Prog | null | undefined) => { prog = p ?? null; stats.dropped++; };
  g.deleteProgram = (p: Prog | null) => { flushProg(); rDelProg(p); };
  const fresh = (loc: Loc) => (loc.e || 0) === (prog!.epoch || 0);
  /** A write of several elements: what the locations of single ones remember no longer holds. */
  const many = () => { prog!.epoch = (prog!.epoch || 0) + 1; };
  for (const k of ["uniform1i", "uniform1ui", "uniform1f"]) {
    const r = raw(k);
    g[k] = (loc: Loc | null, x: number) => {
      if (!loc) { stats.dropped++; return; }
      if (loc.v === x && fresh(loc)) { stats.dropped++; return; }
      flushProg(); r(loc, x); loc.v = x; loc.a = undefined; loc.e = prog!.epoch || 0; stats.sent++;
    };
  }
  for (const k of ["uniform2f", "uniform3f", "uniform4f", "uniform2i", "uniform3i", "uniform4i", "uniform2ui", "uniform3ui", "uniform4ui"]) {
    if (!g[k]) continue;
    const r = raw(k);
    g[k] = (loc: Loc | null, ...x: number[]) => {
      if (!loc) { stats.dropped++; return; }
      flushProg(); r(loc, ...x); loc.v = undefined; loc.a = undefined; stats.sent++;
    };
  }
  const vector = (k: string, n: number, matrix: boolean) => {
    if (!g[k]) return;
    const r = raw(k);
    const set = (loc: Loc | null, transpose: boolean, data: ArrayLike<number>, off: number, len: number) => {
      if (!loc) { stats.dropped++; return; }
      const count = len || data.length - off;
      if (count !== n || transpose) {
        flushProg(); many(); stats.sent++;
      } else {
        const a = loc.a;
        if (a !== undefined && a.length === n && fresh(loc)) {
          let i = 0;
          while (i < n && a[i] === data[off + i]) i++;
          if (i === n) { stats.dropped++; return; }
          for (; i < n; i++) a[i] = data[off + i];
        } else {
          const b = loc.a = new Float64Array(n);
          for (let i = 0; i < n; i++) b[i] = data[off + i];
          loc.v = undefined;
          loc.e = prog!.epoch || 0;
        }
        flushProg(); stats.sent++;
      }
      if (matrix) r(loc, transpose, data, off, len); else r(loc, data, off, len);
    };
    g[k] = matrix ? (loc: Loc | null, t: boolean, d: ArrayLike<number>, o = 0, l = 0) => set(loc, t, d, o, l) : (loc: Loc | null, d: ArrayLike<number>, o = 0, l = 0) => set(loc, false, d, o, l);
  };
  for (const n of [1, 2, 3, 4]) for (const t of ["f", "i", "ui"]) vector(`uniform${n}${t}v`, n, false);
  for (const n of [2, 3, 4]) vector(`uniformMatrix${n}fv`, n * n, true);

  // --- framebuffers, caps and the rest of the fixed state ---------------------------------------------
  let drawFb: WebGLFramebuffer | null | undefined, readFb: WebGLFramebuffer | null | undefined;
  drawFb = readFb = null;
  const rFb = raw("bindFramebuffer"), rDelFb = raw("deleteFramebuffer"), rEnable = raw("enable"), rDisable = raw("disable"), rGet = raw("getParameter"), rIs = raw("isEnabled");
  g.bindFramebuffer = (target: number, name: WebGLFramebuffer | null | undefined) => {
    const f = name ?? null;
    if (target === FRAMEBUFFER ? drawFb === f && readFb === f : target === READ_FB ? readFb === f : drawFb === f) { stats.dropped++; return; }
    if (target !== READ_FB) drawFb = f;
    if (target === FRAMEBUFFER || target === READ_FB) readFb = f;
    rFb(target, f); stats.sent++;
  };
  g.deleteFramebuffer = (f: WebGLFramebuffer | null) => {
    if (!f) return;
    rDelFb(f);
    if (drawFb === f) drawFb = null;
    if (readFb === f) readFb = null;
  };
  const caps = new Map<number, boolean>();
  g.enable = (c: number) => { if (caps.get(c) === true) { stats.dropped++; return; } caps.set(c, true); rEnable(c); stats.sent++; };
  g.disable = (c: number) => { if (caps.get(c) === false) { stats.dropped++; return; } caps.set(c, false); rDisable(c); stats.sent++; };
  g.isEnabled = (c: number) => { const k = caps.get(c); return k === undefined ? rIs(c) : k; };
  /** Calls whose arguments are the whole state they set. `group`: calls that set the same. */
  const fixed = (k: string, n: number, last: number[] = new Array(n).fill(NaN), spread?: (a: number[]) => number[]) => {
    const r = raw(k);
    g[k] = (a: Any, b: Any, c: Any, d: Any) => {
      const x: number[] = spread ? spread([a, b, c, d]) : [a, b, c, d];
      let i = 0;
      while (i < last.length && last[i] === +x[i]) i++;
      if (i === last.length) { stats.dropped++; return; }
      for (i = 0; i < last.length; i++) last[i] = +x[i];
      stats.sent++;
      if (n === 1) r(a); else if (n === 2) r(a, b); else r(a, b, c, d);
    };
  };
  for (const k of ["viewport", "scissor", "colorMask", "clearColor", "blendColor"]) fixed(k, 4);
  for (const k of ["depthFunc", "depthMask", "cullFace", "frontFace", "clearDepth"]) fixed(k, 1);
  fixed("polygonOffset", 2);
  const blend = [NaN, NaN, NaN, NaN], equation = [NaN, NaN];
  fixed("blendFunc", 2, blend, (a) => [a[0], a[1], a[0], a[1]]);
  fixed("blendFuncSeparate", 4, blend);
  fixed("blendEquation", 1, equation, (a) => [a[0], a[0]]);
  fixed("blendEquationSeparate", 2, equation);
  const stores = new Map<number, number>();
  const rStore = raw("pixelStorei");
  g.pixelStorei = (p: number, v: number | boolean) => { if (stores.get(p) === +v) { stats.dropped++; return; } stores.set(p, +v); rStore(p, v); stats.sent++; };

  g.getParameter = (p: number) => {
    switch (p) {
      case 36006: return drawFb;             // FRAMEBUFFER_BINDING
      case 36010: return readFb;             // READ_FRAMEBUFFER_BINDING
      case 35725: return prog;               // CURRENT_PROGRAM
      case 34964: return arr;                // ARRAY_BUFFER_BINDING
      case 34016: return unit;               // ACTIVE_TEXTURE
      case 34229: return vao.id;             // VERTEX_ARRAY_BINDING
      case SCISSOR_TEST: { const k = caps.get(p); return k === undefined ? false : k; }
    }
    flushVao(); flushArr(); flushUbo(); flushUnit(); flushProg();   // (whatever else it asks: as it would be)
    return rGet(p);
  };

  // --- fences: the engine asks one only before it writes to a buffer of an earlier frame again, and a
  // write to a buffer in use is safe in WebGL whatever the answer is
  g.fenceSync = () => ({ frame: stats.frame });
  g.getSyncParameter = (s: { frame: number }, p: number) => (p === SYNC_STATUS ? (stats.frame - s.frame >= FENCE_FRAMES ? SIGNALED : UNSIGNALED) : null);
  g.deleteSync = () => {};
  g.isSync = (s: unknown) => !!s;
  g.clientWaitSync = () => 37146;   // ALREADY_SIGNALED
  g.waitSync = () => {};

  // --- draws ----------------------------------------------------------------------------------------
  const ready = () => {
    if (realProg !== prog) flushProg();
    if (realVao !== vao) flushVao();
    let d = vao.want ^ vao.real;
    while (d) {
      const i = 31 - Math.clz32(d);
      d &= ~(1 << i);
      if (vao.want & (1 << i)) rOn(i); else rOff(i);
      stats.sent++;
    }
    vao.real = vao.want;
    d = vao.late & vao.want;
    if (d) {
      vao.late &= ~d;
      while (d) {
        const i = 31 - Math.clz32(d);
        d &= ~(1 << i);
        rDiv(i, vao.div[i]);
        vao.sentDiv[i] = vao.div[i];
        stats.sent++;
      }
    }
    stats.draws++;
  };
  const rDA = raw("drawArrays"), rDE = raw("drawElements"), rDAI = raw("drawArraysInstanced"), rDEI = raw("drawElementsInstanced"), rDRE = raw("drawRangeElements"), rTF = raw("beginTransformFeedback");
  g.drawArrays = (m: number, f: number, n: number) => { ready(); rDA(m, f, n); };
  g.drawElements = (m: number, n: number, t: number, o: number) => { ready(); rDE(m, n, t, o); };
  g.drawArraysInstanced = (m: number, f: number, n: number, k: number) => { ready(); rDAI(m, f, n, k); };
  g.drawElementsInstanced = (m: number, n: number, t: number, o: number, k: number) => { ready(); rDEI(m, n, t, o, k); };
  g.drawRangeElements = (m: number, s: number, e: number, n: number, t: number, o: number) => { ready(); rDRE(m, s, e, n, t, o); };
  // (WebGL refuses an output buffer that is bound for vertices as well: what was unbound must be so by now)
  g.beginTransformFeedback = (m: number) => { flushVao(); flushArr(); flushProg(); rTF(m); };
  return stats;
}
