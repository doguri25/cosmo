// What a page downloads and when, for the perf tools (tools/perf_first_run.mjs, tools/perf_mobile.mjs,
// tools/web/pack_memory.mjs): v4.8 ships the game in parts, so "how much before the title" and "how much
// before the first landing" are different numbers. Works on older builds too (one pack: the same number).

/** Every finished download of the page and its workers, with its time. Call before page.goto. */
export function trackTraffic(page) {
  const got = [];
  page.on("requestfinished", async (r) => {
    const at = Date.now();
    const res = await r.response().catch(() => null);
    if (!res || res.fromServiceWorker()) return;
    const bytes = Number(res.headers()["content-length"] || 0);
    if (/^https?:/.test(r.url()) && [200, 206].includes(res.status())) got.push({ at, name: new URL(r.url()).pathname.split("/").pop(), bytes });
  });
  return {
    got,
    /** MB that had arrived by `at` (Unix ms), whatever it was for. */
    mbBy: (at) => +(got.reduce((a, g) => a + (g.at <= at ? g.bytes : 0), 0) / 1e6).toFixed(1),
  };
}

/** In the page (page.evaluate): the MB this kind of device needs before the title and before a landing
 *  on `planet` (as shipped, from the build info in the page), and the MB of packs that lie in the
 *  engine's file system now (raw). Null for a build without build info. */
export function packNeeds(planet) {
  const el = document.getElementById("exo-build");
  const info = el ? JSON.parse(el.textContent) : null;
  const pack = info && info.packs && window.__shell ? info.packs[window.__shell.pack] : null;
  if (!pack) return null;
  const mb = (n) => +(n / 1e6).toFixed(1);
  const sent = (f) => f.gz || f.size;   // (before v4.8 the files went out as they are)
  const title = sent(info.engine) + sent(pack);
  if (!pack.addons) return { need_title_mb: mb(title), need_landing_mb: mb(title), memfs_mb: mb(pack.size) };
  const landing = (info.planets[planet] || []).reduce((a, n) => a + pack.addons[n].gz, title);
  const st = window.__exolens_packs.state;
  const there = Object.keys(st).filter((n) => st[n].state === "ready" || st[n].state === "mounted");
  return { need_title_mb: mb(title), need_landing_mb: mb(landing), memfs_mb: mb(there.reduce((a, n) => a + pack.addons[n].size, pack.size)),
    in_memfs: there, stored: Object.keys(st).filter((n) => st[n].stored).length };
}
