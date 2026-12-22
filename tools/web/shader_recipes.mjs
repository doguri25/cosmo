// The phone's shader sources in one small file (record_shaders.mjs writes it, web/src/gl/recipes.ts
// reads it): the lines of all sources once, and each source as runs of line numbers.

/** list: [{vs, fs, tf, mode}] in the order of first use; `first`: how many of them a first visit needs. */
export function packRecipes(list, first = list.length) {
  const at = new Map(), lines = [], shaders = [], ids = new Map();
  const shader = (src) => {
    if (ids.has(src)) return ids.get(src);
    const runs = [];
    for (const line of src.split("\n")) {
      let i = at.get(line);
      if (i === undefined) { i = lines.length; at.set(line, i); lines.push(line); }
      const n = runs.length;
      if (n && runs[n - 2] + runs[n - 1] === i) runs[n - 1]++; else runs.push(i, 1);
    }
    ids.set(src, shaders.length);
    shaders.push(runs);
    return shaders.length - 1;
  };
  const programs = list.map((r) => (r.tf ? [shader(r.vs), shader(r.fs), r.tf, r.mode] : [shader(r.vs), shader(r.fs)]));
  return { format: 1, first, lines, shaders, programs };
}
