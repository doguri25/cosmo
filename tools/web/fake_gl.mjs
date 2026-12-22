// A WebGL2 context for tests: it keeps the state the real one keeps (vertex arrays, buffers, textures,
// programs, uniforms, framebuffers, caps) and writes down, at every draw, clear and upload, exactly
// what that call would work with. Two call sequences that leave the same log draw the same picture.
let next = 1;
const obj = (kind) => ({ kind, id: next++ });
export const T = { ARRAY: 34962, ELEMENT: 34963, UNIFORM: 35345, FEEDBACK: 35982, TEX2D: 3553, CUBE: 34067, TEX3D: 32879, TEXARR: 35866 };

export function fakeGl() {
  const vao0 = { kind: "vao0", id: 0, on: new Set(), div: {}, ptr: {}, elem: null };
  const s = { vao: vao0, buf: {}, base: {}, unit: 33984, tex: {}, prog: null, draw: null, read: null, caps: {}, misc: {} };
  const log = [];
  const calls = {};
  const id = (o) => (o ? o.id : 0);
  const pic = () => {
    const attrs = {};
    for (const i of [...s.vao.on].sort((a, b) => a - b)) attrs[i] = [s.vao.ptr[i] ? { ...s.vao.ptr[i] } : null, s.vao.div[i] || 0];
    return JSON.stringify({ attrs, elem: id(s.vao.elem), prog: id(s.prog), uni: s.prog ? s.prog.values : null, tex: Object.fromEntries(Object.entries(s.tex).filter(([, t]) => t).map(([k, t]) => [k, id(t)]).sort()),
      base: Object.fromEntries(Object.entries(s.base).filter(([, b]) => b && b.buffer).map(([k, b]) => [k, [id(b.buffer), b.offset, b.size]]).sort()), draw: id(s.draw), read: id(s.read),
      caps: Object.fromEntries(Object.entries(s.caps).filter(([, v]) => v).sort()), misc: Object.fromEntries(Object.entries(s.misc).sort()) });
  };
  const target = (t) => (t === T.ELEMENT ? s.vao.elem : s.buf[t]);
  const set = (loc, v) => {
    if (!loc) return;
    if (loc.program !== s.prog) throw new Error("INVALID_OPERATION: the location is not of the current program");
    loc.program.values[loc.name] = Array.from(v);
  };
  const setMany = (n) => (loc, data, off = 0, len = 0) => {
    const v = Array.from(data).slice(off, len ? off + len : undefined);
    if (v.length === n || !loc) return set(loc, v);
    if (loc.program !== s.prog) throw new Error("INVALID_OPERATION: the location is not of the current program");
    const [base, at] = [loc.name.replace(/\[\d+\]$/, ""), Number(/\[(\d+)\]$/.exec(loc.name)?.[1] || 0)];   // an array: one value per element
    for (let i = 0; i * n < v.length; i++) loc.program.values[`${base}[${at + i}]`] = v.slice(i * n, i * n + n);
  };
  const misc = (k) => (...a) => { s.misc[k] = a; };
  const gl = {
    canvas: { id: "canvas" },
    createVertexArray: () => ({ ...obj("vao"), on: new Set(), div: {}, ptr: {}, elem: null }),
    bindVertexArray: (v) => { s.vao = v || vao0; },
    deleteVertexArray: (v) => { if (s.vao === v) s.vao = vao0; },
    enableVertexAttribArray: (i) => { s.vao.on.add(i); },
    disableVertexAttribArray: (i) => { s.vao.on.delete(i); },
    vertexAttribDivisor: (i, d) => { s.vao.div[i] = d; },
    vertexAttribPointer: (i, size, type, norm, stride, off) => { s.vao.ptr[i] = { b: id(s.buf[T.ARRAY]), size, type, norm, stride, off }; },
    vertexAttribIPointer: (i, size, type, stride, off) => { s.vao.ptr[i] = { b: id(s.buf[T.ARRAY]), size, type, stride, off, int: true }; },
    createBuffer: () => obj("buffer"),
    bindBuffer: (t, b) => { if (t === T.ELEMENT) s.vao.elem = b; else s.buf[t] = b; },
    bindBufferBase: (t, i, b) => { s.base[`${t}/${i}`] = { buffer: b, offset: 0, size: 0 }; s.buf[t] = b; },
    bindBufferRange: (t, i, b, offset, size) => { s.base[`${t}/${i}`] = { buffer: b, offset, size }; s.buf[t] = b; },
    deleteBuffer: (b) => {
      for (const k in s.buf) if (s.buf[k] === b) s.buf[k] = null;
      for (const k in s.base) if (s.base[k] && s.base[k].buffer === b) s.base[k] = null;
      if (s.vao.elem === b) s.vao.elem = null;
      for (const i in s.vao.ptr) if (s.vao.ptr[i].b === b.id) s.vao.ptr[i] = { ...s.vao.ptr[i], b: 0 };
    },
    bufferData: (t, d) => { log.push(`data ${t} ${id(target(t))} ${d}`); },
    bufferSubData: (t, o, d) => { log.push(`sub ${t} ${id(target(t))} ${o} ${d}`); },
    getBufferSubData: (t, o) => { log.push(`get ${t} ${id(target(t))} ${o}`); },
    createTexture: () => obj("texture"),
    activeTexture: (u) => { s.unit = u; },
    bindTexture: (t, x) => { s.tex[`${s.unit}/${t}`] = x; },
    deleteTexture: (x) => { for (const k in s.tex) if (s.tex[k] === x) s.tex[k] = null; },
    texParameteri: (t, p, v) => { log.push(`param ${id(s.tex[`${s.unit}/${t}`])} ${p} ${v}`); },
    texImage2D: (t, l) => { log.push(`image ${id(s.tex[`${s.unit}/${t}`])} ${l}`); },
    generateMipmap: (t) => { log.push(`mips ${id(s.tex[`${s.unit}/${t}`])}`); },
    createShader: (type) => ({ ...obj("shader"), type, src: "", built: false }),
    shaderSource: (x, src) => { x.src = src; }, compileShader: (x) => { x.built = !/BROKEN/.test(x.src); },
    getShaderParameter: (x, p) => (p === 35713 ? x.built : p === 35663 ? x.type : null), getShaderInfoLog: (x) => (x.built ? "" : "ERROR: 0:1: 'BROKEN'"), getShaderSource: (x) => x.src,
    deleteShader: () => {}, isShader: () => true, detachShader: () => {}, getAttachedShaders: (p) => p.shaders, bindAttribLocation: () => {}, validateProgram: () => {}, isProgram: () => true,
    createProgram: () => ({ ...obj("program"), values: {}, shaders: [], uniforms: [], blocks: [], linked: false }),
    attachShader: (p, x) => { p.shaders.push(x); }, transformFeedbackVaryings: (p, names) => { p.tf = names; },
    linkProgram: (p) => {   // `uniform <type> <name>[n];` in a source, `block <Name> { a b c }` for a uniform block
      const src = p.shaders.map((x) => x.src).join("\n");
      p.linked = p.shaders.length === 2 && p.shaders.every((x) => x.built);
      p.blocks = [...src.matchAll(/block (\w+) \{([^}]*)\}/g)].map((m) => ({ name: m[1], members: m[2].trim().split(/\s+/) }));
      p.uniforms = [...p.blocks.flatMap((b, i) => b.members.map((name) => ({ name, size: 1, type: 5126, block: i }))),
        ...[...src.matchAll(/uniform (\w+) (\w+)(?:\[(\d+)\])?;/g)].map((m) => ({ name: m[3] ? `${m[2]}[0]` : m[2], size: Number(m[3] || 1), type: 5126, block: -1 }))];
    },
    getProgramParameter: (p, k) => ({ 35714: p.linked, 35718: p.uniforms.length, 35382: p.blocks.length, 37297: true, 35712: false })[k] ?? null,
    getProgramInfoLog: (p) => (p.linked ? "" : "link failed"),
    getActiveUniform: (p, i) => { const u = p.uniforms[i]; return { name: u.name, size: u.size, type: u.type }; }, getActiveUniforms: (p, ids) => ids.map((i) => p.uniforms[i].block),
    getUniformLocation: (p, name) => { const base = name.replace(/\[\d+\]$/, ""); return p.uniforms.some((u) => u.block < 0 && u.name.replace("[0]", "") === base) ? { program: p, name } : null; },
    getUniformBlockIndex: (p, name) => { const i = p.blocks.findIndex((b) => b.name === name); return i < 0 ? 4294967295 : i; }, getActiveUniformBlockName: (p, i) => p.blocks[i].name,
    uniformBlockBinding: () => {}, getActiveUniformBlockParameter: () => null, getActiveAttrib: () => null, getAttribLocation: () => -1, getFragDataLocation: () => -1, getUniformIndices: () => null, getTransformFeedbackVarying: () => null,
    getExtension: (n) => (n === "KHR_parallel_shader_compile" ? { COMPLETION_STATUS_KHR: 37297 } : null), isContextLost: () => false,
    useProgram: (p) => { s.prog = p; },
    deleteProgram: () => {},
    location: (program, name) => ({ program, name }),
    uniform1i: (l, v) => set(l, [v]), uniform1f: (l, v) => set(l, [v]), uniform1ui: (l, v) => set(l, [v]),
    uniform2f: (l, a, b) => set(l, [a, b]), uniform3f: (l, a, b, c) => set(l, [a, b, c]), uniform4f: (l, a, b, c, d) => set(l, [a, b, c, d]),
    uniform1iv: setMany(1), uniform1uiv: setMany(1), uniform1fv: setMany(1), uniform2fv: setMany(2), uniform3fv: setMany(3), uniform4fv: setMany(4),
    uniform2iv: setMany(2), uniform3iv: setMany(3), uniform4iv: setMany(4), uniform4uiv: setMany(4),
    uniformMatrix3fv: (l, t, d, o, n) => setMany(9)(l, d, o, n), uniformMatrix4fv: (l, t, d, o, n) => setMany(16)(l, d, o, n),
    createFramebuffer: () => obj("framebuffer"),
    bindFramebuffer: (t, f) => { if (t !== 36008) s.draw = f; if (t !== 36009) s.read = f; },
    deleteFramebuffer: (f) => { if (s.draw === f) s.draw = null; if (s.read === f) s.read = null; },
    enable: (c) => { s.caps[c] = true; }, disable: (c) => { s.caps[c] = false; }, isEnabled: (c) => !!s.caps[c],
    viewport: misc("viewport"), scissor: misc("scissor"), depthFunc: misc("depthFunc"), depthMask: misc("depthMask"), colorMask: misc("colorMask"), cullFace: misc("cullFace"),
    frontFace: misc("frontFace"), polygonOffset: misc("polygonOffset"), clearColor: misc("clearColor"), clearDepth: misc("clearDepth"), blendColor: misc("blendColor"),
    blendFunc: (a, b) => { s.misc.blend = [a, b, a, b]; }, blendFuncSeparate: misc("blend"),
    blendEquation: (a) => { s.misc.equation = [a, a]; }, blendEquationSeparate: misc("equation"),
    pixelStorei: (p, v) => { s.misc[`store${p}`] = [v]; },
    getParameter: (p) => ({ 36006: s.draw, 36010: s.read, 35725: s.prog, 34964: s.buf[T.ARRAY] || null, 34016: s.unit, 34229: s.vao === vao0 ? null : s.vao, 3089: !!s.caps[3089] })[p] ?? null,
    fenceSync: () => obj("sync"), getSyncParameter: () => 37145, deleteSync: () => {}, isSync: () => true,
    beginTransformFeedback: () => { const out = s.base[`${T.FEEDBACK}/0`]?.buffer; log.push(`feedback ${id(s.prog)} ${out && s.buf[T.ARRAY] === out ? "INVALID_OPERATION: the output is bound for vertices too" : "ok"}`); }, endTransformFeedback: () => {}, bindTransformFeedback: () => {},
    clear: (m) => { log.push(`clear ${m} ${id(s.draw)} ${JSON.stringify([s.misc.clearColor, s.misc.clearDepth, s.misc.colorMask, s.misc.depthMask, s.misc.scissor, s.caps[3089]])}`); },
    blitFramebuffer: () => { log.push(`blit ${id(s.read)} ${id(s.draw)}`); },
    drawArrays: (...a) => { log.push(`draw ${a} ${pic()}`); }, drawElements: (...a) => { log.push(`elements ${a} ${pic()}`); },
    drawArraysInstanced: (...a) => { log.push(`instanced ${a} ${pic()}`); }, drawElementsInstanced: (...a) => { log.push(`elementsInstanced ${a} ${pic()}`); },
    texParameterf: () => {}, texImage3D: () => {}, texSubImage2D: () => {}, texSubImage3D: () => {}, texStorage2D: () => {}, texStorage3D: () => {}, compressedTexImage2D: () => {},
    compressedTexSubImage2D: () => {}, compressedTexImage3D: () => {}, compressedTexSubImage3D: () => {}, copyTexImage2D: () => {}, copyTexSubImage2D: () => {}, copyTexSubImage3D: () => {}, getTexParameter: () => null,
    getBufferParameter: () => null, clientWaitSync: () => 37146, waitSync: () => {}, drawRangeElements: () => {}, getUniform: () => null, getVertexAttrib: () => null,
  };
  for (const k of Object.keys(gl)) if (typeof gl[k] === "function") { const f = gl[k]; gl[k] = (...a) => { calls[k] = (calls[k] || 0) + 1; return f(...a); }; }
  return { gl, log, calls, total: () => Object.values(calls).reduce((a, b) => a + b, 0) };
}
