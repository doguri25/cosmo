// v4.9 P1: shader programs made ahead. A phone's first visit builds about 200 programs while the intro
// plays, and Godot waits for each: it asks whether the shaders compiled, then asks about every active
// uniform, 700 a program, most of them members of uniform blocks that have no location to set. A browser
// answers each question from another process.
//
// Here the engine gets stand-ins for its shaders and programs. What it links is looked up by its sources
// among the programs the shell made while the game was downloading (prepareAll, from recipes.ts); one that
// is there is handed over with the answers to all it will ask. One that is not is made then, as ever, and
// is asked about its own uniforms only.

import type { GlStats } from "./state";

export interface Recipe {
  vs: string;
  fs: string;
  /** transform feedback: the names captured and how they are laid out */
  tf: string[] | null;
  mode: number;
}

export interface ProgramStats {
  /** made ahead so far, and taken by the engine */
  ready: number;
  used: number;
  /** taken before it was finished: the engine waited for the rest */
  late: number;
  /** made when the engine asked, and how long the engine waited for those and the late ones */
  made: number;
  ms: number;
  failed: number;
}

type Any = any;   // eslint-disable-line
const VERTEX = 35633, COMPILE_STATUS = 35713, SHADER_TYPE = 35663, DELETE_STATUS = 35712;
const LINK_STATUS = 35714, ACTIVE_UNIFORMS = 35718, ACTIVE_UNIFORM_BLOCKS = 35382, UNIFORM_BLOCK_INDEX = 35386, INVALID_INDEX = 4294967295;

class StandInShader {
  src = "";
  type: number;
  constructor(type: number) { this.type = type; }
}

/** What the engine can ask of a program. */
interface Answers {
  ok: boolean;
  uniforms: { name: string; size: number; type: number }[];
  places: Map<string, WebGLUniformLocation>;
  blocks: Map<string, number>;
}

interface Made {
  real: WebGLProgram;
  shaders: WebGLShader[];
  answers: Answers | null;
}

class StandInProgram {
  shaders: StandInShader[] = [];
  tf: string[] | null = null;
  mode = 0;
  made: Made | null = null;
}

export interface ProgramFront {
  stats: ProgramStats;
  /** Starts a program; it is not waited for. */
  prepare(r: Recipe): Made;
  /** Whether it is finished (true where a browser cannot tell). */
  finished(m: Made): boolean;
  /** Reads the answers of a finished program and puts it where the engine finds it. */
  settle(r: string, m: Made): void;
  key(r: Recipe): string;
  underWay(): number;
  /** Whether the engine has made this one itself, before its turn came (each is told once). */
  had(k: string): boolean;
  /** &gl=record: the sources of everything the engine links, in order, and the scene it was in */
  recorded: (Recipe & { scene: string })[] | null;
}

/** 53 bits of a text (cyrb53): with the length, two sources never share it by chance. */
export function digest(text: string): string {
  let a = 0xdeadbeef, b = 0x41c6ce57;
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    a = Math.imul(a ^ c, 2654435761);
    b = Math.imul(b ^ c, 1597334677);
  }
  a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909);
  b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909);
  return `${text.length}.${(4294967296 * (2097151 & b) + (a >>> 0)).toString(36)}`;
}

export function frontPrograms(gl: WebGL2RenderingContext, _state: GlStats | null, record = false): ProgramFront {
  const g = gl as Any;
  const raw = (k: string): Any => g[k].bind(gl);
  const stats: ProgramStats = { ready: 0, used: 0, late: 0, made: 0, ms: 0, failed: 0 };
  const parallel = gl.getExtension("KHR_parallel_shader_compile") as { COMPLETION_STATUS_KHR: number } | null;
  const r = Object.fromEntries(["createShader", "shaderSource", "compileShader", "deleteShader", "getShaderParameter", "getShaderInfoLog", "createProgram", "attachShader", "transformFeedbackVaryings", "linkProgram",
    "getProgramParameter", "getProgramInfoLog", "getActiveUniform", "getActiveUniforms", "getUniformLocation", "getActiveUniformBlockName", "useProgram", "deleteProgram", "getParameter"].map((k) => [k, raw(k)])) as Record<string, Any>;
  const stock = new Map<string, Made[]>();
  const pending = new Map<string, Made[]>();
  const own = new Map<string, number>();   // what the engine made itself, by key
  let under = 0;

  const keyOf = (vs: string, fs: string, tf: string[] | null, mode: number) => `${digest(vs)}/${digest(fs)}/${tf ? `${mode}:${tf.join()}` : ""}`;

  function make(vs: string, fs: string, tf: string[] | null, mode: number): Made {
    const real = r.createProgram() as WebGLProgram;
    const shaders = [[VERTEX, vs], [35632, fs]].map(([type, src]) => {
      const x = r.createShader(type);
      r.shaderSource(x, src);
      r.compileShader(x);
      r.attachShader(real, x);
      return x as WebGLShader;
    });
    if (tf) r.transformFeedbackVaryings(real, tf, mode);
    r.linkProgram(real);
    return { real, shaders, answers: null };
  }

  /** Waits for the program if it has to, then learns all about it in as few questions as there are. */
  function answers(m: Made): Answers {
    if (m.answers) return m.answers;
    const ok = !!r.getProgramParameter(m.real, LINK_STATUS);
    const a: Answers = { ok, uniforms: [], places: new Map(), blocks: new Map() };
    if (ok) {
      const n = r.getProgramParameter(m.real, ACTIVE_UNIFORMS) as number;
      const of = n ? (r.getActiveUniforms(m.real, Array.from({ length: n }, (_, i) => i), UNIFORM_BLOCK_INDEX) as number[] | null) : [];
      for (let i = 0; i < n; i++) {
        if (of && of[i] >= 0) continue;   // (a member of a block: the engine writes the whole block)
        const u = r.getActiveUniform(m.real, i) as WebGLActiveInfo | null;
        if (!u) continue;
        const place = r.getUniformLocation(m.real, u.name) as WebGLUniformLocation | null;
        if (!place) continue;
        a.uniforms.push({ name: u.name, size: u.size, type: u.type });
        a.places.set(u.name, place);
        if (u.name.endsWith("[0]")) a.places.set(u.name.slice(0, -3), place);
      }
      const blocks = r.getProgramParameter(m.real, ACTIVE_UNIFORM_BLOCKS) as number;
      for (let i = 0; i < blocks; i++) a.blocks.set(r.getActiveUniformBlockName(m.real, i), i);
      for (const x of m.shaders) r.deleteShader(x);   // (the program keeps what it needs)
      m.shaders = [];
    }
    return (m.answers = a);
  }

  const front: ProgramFront = {
    stats,
    recorded: record ? [] : null,
    key: (x) => keyOf(x.vs, x.fs, x.tf, x.mode),
    prepare(x) {
      const m = make(x.vs, x.fs, x.tf, x.mode);
      const k = front.key(x);
      if (!pending.has(k)) pending.set(k, []);
      pending.get(k)!.push(m);
      under++;
      return m;
    },
    finished: (m) => !!m.answers || !parallel || !!r.getProgramParameter(m.real, parallel.COMPLETION_STATUS_KHR),
    settle(k, m) {
      const waiting = pending.get(k), i = waiting ? waiting.indexOf(m) : -1;
      if (i < 0) return;   // (the engine has taken it meanwhile)
      waiting!.splice(i, 1);
      if (!waiting!.length) pending.delete(k);
      under--;
      if (!answers(m).ok) { stats.failed++; drop(m); return; }
      stats.ready++;
      if (!stock.has(k)) stock.set(k, []);
      stock.get(k)!.push(m);
    },
    underWay: () => under,
    had(k) {
      const n = own.get(k) || 0;
      if (n) own.set(k, n - 1);
      return n > 0;
    },
  };
  const drop = (m: Made) => { for (const x of m.shaders) r.deleteShader(x); r.deleteProgram(m.real); };
  const take = (from: Map<string, Made[]>, k: string): Made | null => {
    const list = from.get(k);
    if (!list) return null;
    const m = list.shift()!;
    if (!list.length) from.delete(k);
    return m;
  };

  // --- what the engine sees ---------------------------------------------------------------------------
  g.createShader = (type: number) => new StandInShader(type);
  g.shaderSource = (x: StandInShader, src: string) => { x.src = src; };
  g.compileShader = () => {};
  // (a shader that does not compile makes a program that does not link: told there, with its own log)
  g.getShaderParameter = (x: StandInShader, p: number) => (p === COMPILE_STATUS ? true : p === SHADER_TYPE ? x.type : p === DELETE_STATUS ? false : null);
  g.getShaderInfoLog = () => "";
  g.getShaderSource = (x: StandInShader) => x.src;
  g.deleteShader = () => {};
  g.isShader = (x: unknown) => x instanceof StandInShader;
  g.createProgram = () => new StandInProgram();
  g.isProgram = (p: unknown) => p instanceof StandInProgram;
  g.attachShader = (p: StandInProgram, x: StandInShader) => { p.shaders.push(x); };
  g.detachShader = (p: StandInProgram, x: StandInShader) => { p.shaders = p.shaders.filter((y) => y !== x); };
  g.getAttachedShaders = (p: StandInProgram) => p.shaders.slice();
  g.transformFeedbackVaryings = (p: StandInProgram, names: string[], mode: number) => { p.tf = Array.from(names); p.mode = mode; };
  g.linkProgram = (p: StandInProgram) => {
    const vs = p.shaders.find((x) => x.type === VERTEX)?.src || "", fs = p.shaders.find((x) => x.type !== VERTEX)?.src || "";
    front.recorded?.push({ vs, fs, tf: p.tf, mode: p.mode, scene: (globalThis as Any).__exolens?.scene ?? "" });
    const k = keyOf(vs, fs, p.tf, p.mode);
    let m = take(stock, k);
    if (m) stats.used++;
    else if ((m = take(pending, k))) { under--; stats.used++; stats.late++; } else { m = make(vs, fs, p.tf, p.mode); stats.made++; own.set(k, (own.get(k) || 0) + 1); }
    p.made = m;
    for (const x of p.shaders) x.src = "";
  };
  const known = (p: StandInProgram): Answers => {
    const m = p.made!;
    if (m.answers) return m.answers;
    const t = performance.now();
    const a = answers(m);
    stats.ms += performance.now() - t;
    return a;
  };
  g.getProgramParameter = (p: StandInProgram, k: number) => {
    if (!p.made) return k === LINK_STATUS ? false : null;
    if (k === LINK_STATUS) return known(p).ok;
    if (k === ACTIVE_UNIFORMS) return known(p).uniforms.length;
    if (k === ACTIVE_UNIFORM_BLOCKS) return known(p).blocks.size;
    return r.getProgramParameter(p.made.real, k);
  };
  g.getProgramInfoLog = (p: StandInProgram) => (p.made ? [...p.made.shaders.map((x) => r.getShaderInfoLog(x)), r.getProgramInfoLog(p.made.real)].filter(Boolean).join("\n") : "");
  g.getActiveUniform = (p: StandInProgram, i: number) => known(p).uniforms[i] ?? null;
  g.getUniformLocation = (p: StandInProgram, name: string) => {
    if (!p.made) return null;
    const a = known(p), at = a.places.get(name);
    if (at) return at;
    const m = /^(.*)\[\d+\]$/.exec(name);   // an element of an array: remembered like the others (one object a place)
    if (!m || !a.places.has(m[1])) return null;
    const place = r.getUniformLocation(p.made.real, name) as WebGLUniformLocation | null;
    if (place) a.places.set(name, place);
    return place;
  };
  g.getUniformBlockIndex = (p: StandInProgram, name: string) => known(p).blocks.get(name) ?? INVALID_INDEX;
  g.useProgram = (p: StandInProgram | null | undefined) => r.useProgram(p && p.made ? p.made.real : null);
  g.deleteProgram = (p: StandInProgram | null) => { if (p && p.made) { drop(p.made); p.made = null; } };
  // the rest of what takes a program goes to the real one
  for (const k of ["uniformBlockBinding", "getActiveUniformBlockName", "getActiveUniformBlockParameter", "getActiveUniforms", "getUniformIndices", "getActiveAttrib", "getAttribLocation", "getFragDataLocation",
    "getTransformFeedbackVarying", "getUniform", "validateProgram"]) {
    const f = raw(k);
    g[k] = (p: StandInProgram, ...a: Any[]) => (p && p.made ? f(p.made.real, ...a) : null);
  }
  g.bindAttribLocation = () => {};   // (Godot's shaders name theirs with layout(location))
  return front;
}

export interface PrepareOptions {
  /** programs the browser works on at a time: asked before each. 0: none is started for now */
  inFlight?: () => number;
  /** resolves when it may go on: a turn of the event loop in the page, a second when there is nothing to do */
  wait?: (idle: boolean) => Promise<void>;
  onProgress?: (done: number, all: number) => void;
  /** true: no more are started */
  stopped?: () => boolean;
}

/** Makes the programs of `list` one after another, a few at a time, without holding the page up. */
export async function prepareAll(front: ProgramFront, list: (Recipe | (() => Recipe))[], o: PrepareOptions = {}): Promise<void> {
  const most = o.inFlight ?? (() => 4), wait = o.wait ?? ((idle: boolean) => new Promise<void>((done) => setTimeout(done, idle ? 1000 : 8)));
  const under: { key: string; made: Made }[] = [];
  let next = 0, done = 0;
  while (next < list.length || under.length) {
    while (under.length < most() && next < list.length && !o.stopped?.()) {
      const x = list[next++];
      const recipe = typeof x === "function" ? x() : x;
      const key = front.key(recipe);
      if (front.had(key)) o.onProgress?.(++done, list.length);
      else under.push({ key, made: front.prepare(recipe) });
    }
    if (o.stopped?.()) next = list.length;
    await wait(!under.length && next < list.length);
    while (under.length && front.finished(under[0].made)) {
      const u = under.shift()!;
      front.settle(u.key, u.made);
      o.onProgress?.(++done, list.length);
    }
  }
}
