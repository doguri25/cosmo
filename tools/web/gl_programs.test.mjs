// Shader programs made ahead and handed to the engine (web/src/gl/programs.ts, recipes.ts):
// node --test tools/web/gl_programs.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { frontPrograms, prepareAll } from "../../web/src/gl/programs.ts";
import { filterState } from "../../web/src/gl/state.ts";
import { openRecipes } from "../../web/src/gl/recipes.ts";
import { fakeGl } from "./fake_gl.mjs";
import { packRecipes } from "./shader_recipes.mjs";

const VS = "#version 300 es\nblock SceneData { a b c d e f }\nuniform mat4 world;\nvoid main() {}", FS = "#version 300 es\nblock Light { x y }\nuniform sampler2D tex;\nuniform vec3 pal[8];\nvoid main() {}";
const V = 35633, F = 35632;

/** What Godot's shader_gles3.cpp does for a program. */
function build(gl, vs, fs, feedback = null) {
  const p = gl.createProgram();
  const [v, f] = [[V, vs], [F, fs]].map(([t, src]) => { const x = gl.createShader(t); gl.shaderSource(x, src); gl.compileShader(x); assert.equal(gl.getShaderParameter(x, 35713), true); return x; });
  gl.attachShader(p, f); gl.attachShader(p, v);
  if (feedback) gl.transformFeedbackVaryings(p, feedback, 35980);
  gl.linkProgram(p);
  return { p, ok: gl.getProgramParameter(p, 35714) };
}
const asks = (c) => ["compileShader", "linkProgram", "getActiveUniform", "getActiveUniforms", "getUniformLocation", "getUniformBlockIndex", "getProgramParameter", "getShaderParameter"].reduce((n, k) => n + (c[k] || 0), 0);
const front = () => { const f = fakeGl(); const st = filterState(f.gl); return { f, gl: f.gl, fr: frontPrograms(f.gl, st) }; };
const recipe = (vs, fs, tf = null) => ({ vs, fs, tf, mode: tf ? 35980 : 0 });

test("a program made ahead is handed over: nothing is compiled or asked when the engine wants it", async () => {
  const { f, gl, fr } = front();
  await prepareAll(fr, [recipe(VS, FS)], { wait: async () => {} });
  const before = asks(f.calls);
  const { p, ok } = build(gl, VS, FS);
  assert.equal(ok, true);
  const n = gl.getProgramParameter(p, 35718);
  assert.equal(n, 3, "only what the engine can set: no members of the uniform blocks");
  assert.deepEqual(Array.from({ length: n }, (_, i) => gl.getActiveUniform(p, i).name).sort(), ["pal[0]", "tex", "world"]);
  const world = gl.getUniformLocation(p, "world");
  assert.ok(world && gl.getUniformLocation(p, "tex") && gl.getUniformLocation(p, "pal") && gl.getUniformLocation(p, "pal[0]"));
  assert.equal(gl.getUniformLocation(p, "nowhere"), null);
  assert.equal(gl.getUniformLocation(p, "a"), null, "a block's member has no location");
  assert.equal(gl.getUniformBlockIndex(p, "Light"), 1);
  assert.equal(gl.getUniformBlockIndex(p, "Other"), 4294967295);
  assert.equal(asks(f.calls), before, "not one question went to the graphics process");
  gl.useProgram(p); gl.uniform1i(gl.getUniformLocation(p, "tex"), 3); gl.drawArrays(4, 0, 3);
  assert.match(f.log.pop(), /"uni":\{"tex":\[3\]\}/);
  assert.deepEqual({ ...fr.stats, ms: 0 }, { ready: 1, used: 1, late: 0, made: 0, failed: 0, ms: 0 });
});

test("another source, another feedback and a second copy are made as ever", async () => {
  const { f, gl, fr } = front();
  await prepareAll(fr, [recipe(VS, FS), recipe(VS, FS, ["out_a"])], { wait: async () => {} });
  const had = f.calls.linkProgram;
  build(gl, VS, FS.replace("vec3", "vec4"));
  build(gl, VS, FS, ["out_b"]);
  assert.equal(f.calls.linkProgram, had + 2);
  build(gl, VS, FS); build(gl, VS, FS, ["out_a"]);
  assert.equal(f.calls.linkProgram, had + 2, "each of the two that were made ahead");
  const { p } = build(gl, VS, FS);
  assert.equal(f.calls.linkProgram, had + 3, "a program has its own uniforms: it is not shared");
  assert.ok(gl.getUniformLocation(p, "world"));
  assert.equal(fr.stats.used, 2); assert.equal(fr.stats.made, 3);
});

test("a program that is not made ahead asks for what it can set only", () => {
  const { f, gl } = front();
  const { p } = build(gl, VS.replace("{ a b", `{ ${Array.from({ length: 600 }, (_, i) => `m${i}`).join(" ")} b`), FS);
  for (let i = 0; i < gl.getProgramParameter(p, 35718); i++) gl.getActiveUniform(p, i);
  assert.equal(f.calls.getActiveUniform, 3);
});

test("a broken shader is told as one, made ahead or not", async () => {
  const { gl, fr } = front();
  await prepareAll(fr, [recipe(VS, "BROKEN"), recipe(VS, FS)], { wait: async () => {} });
  assert.equal(fr.stats.failed, 1); assert.equal(fr.stats.ready, 1);
  const { p, ok } = build(gl, VS, "BROKEN");
  assert.equal(ok, false);
  assert.match(gl.getProgramInfoLog(p), /BROKEN/);
});

test("few are under way at a time, and the engine can start before all are made", async () => {
  const { gl, fr, f } = front();
  const list = Array.from({ length: 20 }, (_, i) => recipe(VS, `${FS}\n// ${i}`));
  let most = 0, done = 0, halfway = null;
  const raw = gl.getProgramParameter;
  const run = prepareAll(fr, list, { inFlight: () => 4, wait: async () => { most = Math.max(most, fr.underWay()); }, onProgress: (n, all) => { done = n; assert.equal(all, 20); if (n === 8 && !halfway) halfway = build(gl, VS, `${FS}\n// 19`); } });
  await run;
  assert.equal(done, 20);
  assert.ok(most <= 4, `${most} at once`);
  assert.equal(halfway.ok, true);
  assert.equal(raw && f.calls.linkProgram, 20, "what the engine has made itself meanwhile is not made again");
});

test("while the game is played none is started; it goes on afterwards", async () => {
  const { gl, fr } = front();
  let most = 0, turns = 0;
  const paused = [];
  const run = prepareAll(fr, Array.from({ length: 6 }, (_, i) => recipe(VS, `${FS}\n// ${i}`)), {
    inFlight: () => most,
    wait: async (idle) => { paused.push(idle); if (++turns === 5) { assert.equal(fr.stats.ready + fr.underWay(), 0); most = 2; } },
  });
  await run;
  assert.equal(fr.stats.ready, 6);
  assert.deepEqual(paused.slice(0, 6), [true, true, true, true, true, false], "a slow turn while there is nothing to do");
  assert.equal(build(gl, VS, `${FS}\n// 3`).ok, true);
});

test("recipes: many long sources that are nearly the same pack small and come back letter for letter", () => {
  const body = Array.from({ length: 1500 }, (_, i) => `	float line_${i} = ${i}.0 * x;`);
  const list = Array.from({ length: 30 }, (_, i) => recipe([`#define A${i}`, ...body, ""].join("\n"), [`#define B${i}`, ...body.slice(i), "// 끝"].join("\n"), i % 7 ? null : ["a", "b"]));
  const text = JSON.stringify(packRecipes(list));
  assert.ok(text.length < 120_000, `${text.length} characters for ${list.reduce((n, r) => n + r.vs.length + r.fs.length, 0)}`);
  assert.equal(JSON.parse(text).first, 30, "all of them belong to the first visit when nothing else is said");
  assert.equal(packRecipes(list, 12).first, 12);
  const back = openRecipes(JSON.parse(text));
  assert.equal(back.length, 30);
  back.forEach((r, i) => assert.deepEqual(r(), list[i]));
});

test("recipes: a device with small uniform blocks (an iPhone) gets the sources Godot writes there", () => {
  const vs = "#version 300 es\n#define MAX_LIGHTS 256\nvoid main() {}", file = () => packRecipes([recipe(vs, "x")]);
  assert.equal(openRecipes(file(), 65536)[0]().vs, vs);
  assert.equal(openRecipes(file(), 16384)[0]().vs, vs.replace("256", "64"));
});
