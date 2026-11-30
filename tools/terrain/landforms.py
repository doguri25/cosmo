"""v4.2 landforms: where mesas, canyons, terraces, sinkholes, karst towers, dune seas and basalt
column steps go on a map (spec v4.2 §5). make_layout.py and make_regions.py call generate() with a
map's own seed, its landform spec and the places to keep clear (landing, cave, river, seas,
craters, POIs, hazard zones), all in template coordinates; they then rotate (and mirror) the
result like every other layout point. The baker (bake_planets.landforms) shapes the ground.

A spec is {kind: params}, e.g. {"mesas": {"n": 3, "buttes": 4}, "canyons": {"n": 1}}; every kind
has defaults (DEFAULTS). Placement is seeded, so a layout is the same every time it is made.
"""
import math
import random

LIMIT = 560.0   # features stay within LIMIT m of the centre (any turn of the map keeps them off the border mountains)
SOFT = 0.6      # share of a feature's radius that must clear the fixed places (the rest may fade out)

DEFAULTS = {
    "mesas": {"n": 3, "r": (80, 140), "h": (30, 46), "buttes": 3},
    "canyons": {"n": 1, "len": (320, 460), "w": (9, 14), "d": (18, 28)},
    "terraces": {"n": 2, "r": (120, 170), "step": (3.0, 4.5), "river": False},
    "sinkholes": {"n": 3, "r": (18, 32), "d": (10, 17), "wet": False},
    "karst": {"groups": 3, "per": (6, 9), "r": (9, 15), "h": (30, 52)},
    "dune_sea": {"r": 520, "h": 14.0, "wind": 30.0, "wl": 135.0, "c": None},
    "columns": {"n": 2, "r": (80, 115), "steps": 2, "step_h": (4.0, 5.5)},
}


def _seg_dist(p, a, b):
    ax, az = a
    bx, bz = b
    dx, dz = bx - ax, bz - az
    l2 = dx * dx + dz * dz or 1.0
    u = max(0.0, min(1.0, ((p[0] - ax) * dx + (p[1] - az) * dz) / l2))
    return math.hypot(p[0] - ax - u * dx, p[1] - az - u * dz)


def line_dist(p, pts):
    if len(pts) < 2:
        return 1e9
    return min(_seg_dist(p, pts[i], pts[i + 1]) for i in range(len(pts) - 1))


class Clear:
    """Clearance against a map's fixed places (template coordinates) and the landforms taken so
    far. The radii match bake_planets.protect_mask, plus the feature's own radius."""

    def __init__(self, ctx):
        self.c = ctx
        self.taken = []   # [(centre, radius)]

    def ok(self, p, r, gap=25.0):
        """True when a feature of radius r at p keeps clear. Only SOFT of its radius has to clear
        the fixed places: where its edge reaches into one, the baker's mask fades it out."""
        c = self.c
        x, z = p
        if math.hypot(x, z) > LIMIT - r * SOFT:
            return False
        rs = r * SOFT
        if math.hypot(x - c["landing"][0], z - c["landing"][1]) < rs + 150:
            return False
        if c.get("city") and math.hypot(x - c["city"]["c"][0], z - c["city"]["c"][1]) < rs + c["city"]["r"] * 1.6:
            return False
        if c.get("cave") and math.hypot(x - c["cave"][0], z - c["cave"][1]) < rs + 140:
            return False
        for line, w in c.get("rivers", []):
            if line_dist(p, line) < rs + w + 45:
                return False
        oc = c["ocean"]
        if math.hypot(x - oc["c"][0], z - oc["c"][1]) < oc["r"] * 1.12 + rs:
            return False
        lk = c["lake"]
        if math.hypot(x - lk["c"][0], z - lk["c"][1]) < lk["r"] * 1.3 + rs:
            return False
        for cr in c.get("craters", []):
            if cr["r"] < 20:   # small fresh craters: the mask keeps them, landforms may lie around them
                continue
            rr = cr["r"] * (2.4 if cr["depth"] < 0 else 1.25) * 1.1
            if math.hypot(x - cr["c"][0], z - cr["c"][1]) < rr + rs:
                return False
        for q in c.get("pois", []):
            if math.hypot(x - q[0], z - q[1]) < rs + 50:
                return False
        for zn in c.get("zones", []):
            if math.hypot(x - zn["c"][0], z - zn["c"][1]) < rs + zn["r"] + 35:
                return False
        for q, rr in c.get("avoid", []):
            if math.hypot(x - q[0], z - q[1]) < rs + rr:
                return False
        for q, rr in self.taken:
            if math.hypot(x - q[0], z - q[1]) < r + rr + gap:
                return False
        return True

    def take(self, p, r):
        self.taken.append((p, r))


def _r1(v):
    return round(float(v), 1)


def _spot(rnd, clear, r, tries=400, spread=LIMIT, **kw):
    for _ in range(tries):
        p = [rnd.uniform(-spread, spread), rnd.uniform(-spread, spread)]
        if clear.ok(p, r, **kw):
            return [_r1(p[0]), _r1(p[1])]
    return None


def mesas(rnd, clear, o):
    out = []
    for k in range(int(o["n"]) + int(o.get("buttes", 0))):
        butte = k >= int(o["n"])
        r = rnd.uniform(18, 30) if butte else rnd.uniform(*o["r"])
        e = rnd.uniform(0.75, 1.0) if butte else rnd.uniform(0.55, 0.9)
        p = _spot(rnd, clear, r * 1.55)
        if p is None:
            continue
        clear.take(p, r * 1.55)
        hh = rnd.uniform(o["h"][1], o["h"][1] * 1.25) if butte else rnd.uniform(*o["h"])
        out.append({"c": p, "r": _r1(r), "h": _r1(hh), "e": round(e, 2), "a": _r1(rnd.uniform(0, 180)),
                    "apron": round(rnd.uniform(0.3, 0.5) if not butte else rnd.uniform(0.6, 0.9), 2)})
    return out


def canyons(rnd, clear, o):
    """Winding gorges: a walk from a clear start, each 32 m leg turning a little and steering
    round anything it must keep clear of; kept when it reaches the minimum length."""
    out = []
    seg = 32.0
    for _ in range(int(o["n"])):
        for _try in range(400):
            w = rnd.uniform(*o["w"])
            d = rnd.uniform(*o["d"])
            ln = rnd.uniform(*o["len"])
            reach = w + d * 1.2
            start = _spot(rnd, clear, reach, tries=1)
            if start is None:
                continue
            head = rnd.uniform(0, math.tau)
            pts = [start]
            for _k in range(int(ln / seg)):
                bend = rnd.uniform(-0.45, 0.45)
                for turn in (bend, bend + 0.5, bend - 0.5, bend + 1.0, bend - 1.0):
                    q = [pts[-1][0] + math.cos(head + turn) * seg, pts[-1][1] + math.sin(head + turn) * seg]
                    if clear.ok(q, reach, gap=30):
                        head += turn
                        pts.append(q)
                        break
                else:
                    break
            if (len(pts) - 1) * seg >= o["len"][0] * 0.85:
                for q in pts:
                    clear.take(q, reach)
                out.append({"points": [[_r1(q[0]), _r1(q[1])] for q in pts], "w": _r1(w), "d": _r1(d)})
                break
    return out


def terraces(rnd, clear, o, rivers=()):
    out = []
    for _ in range(int(o["n"])):
        r = rnd.uniform(*o["r"])
        p = None
        if o.get("river") and rivers:
            # benches stepping up from a river valley: centred beside the channel, beyond its valley
            line, w = rivers[0]
            for _try in range(300):
                i = rnd.randrange(1, len(line) - 1)
                a, b = line[i - 1], line[i + 1]
                tx, tz = b[0] - a[0], b[1] - a[1]
                n = math.hypot(tx, tz) or 1.0
                side = rnd.choice((-1.0, 1.0))
                off = w + 65 + r * 0.55
                q = [line[i][0] - tz / n * off * side, line[i][1] + tx / n * off * side]
                # the bench area may reach toward the river (the baker's mask keeps the valley)
                if clear.ok(q, r * 0.5, gap=10):
                    p = [_r1(q[0]), _r1(q[1])]
                    break
        if p is None:
            p = _spot(rnd, clear, r * 0.6, gap=10)
        if p is None:
            continue
        clear.take(p, r * 0.6)
        out.append({"c": p, "r": _r1(r), "step": round(rnd.uniform(*o["step"]), 2)})
    return out


def sinkholes(rnd, clear, o, landing):
    out = []
    for _ in range(int(o["n"])):
        r = rnd.uniform(*o["r"])
        d = rnd.uniform(*o["d"])
        ln = d / 0.24 + r * 0.6 + 8
        for _try in range(300):
            p = _spot(rnd, clear, r + 6, tries=1)
            if p is None:
                continue
            # the walkable side faces the landing (where the explorer comes from), give or take
            a = math.atan2(landing[1] - p[1], landing[0] - p[0]) + rnd.uniform(-0.9, 0.9)
            q = [p[0] + math.cos(a) * (r + ln), p[1] + math.sin(a) * (r + ln)]
            # the whole walkable side keeps off the other landforms (no canyon across the ramp)
            along = [[p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t] for t in (0.35, 0.5, 0.65, 0.8)]
            if clear.ok(q, 10, gap=5) and all(clear.ok(m, 8, gap=5) for m in along):
                clear.take(p, r + 6)
                out.append({"c": p, "r": _r1(r), "d": _r1(d), "ramp_to": [_r1(q[0]), _r1(q[1])], "wet": bool(o.get("wet"))})
                break
    return out


def karst(rnd, clear, o):
    out = []
    for _ in range(int(o["groups"])):
        g = _spot(rnd, clear, 55)
        if g is None:
            continue
        clear.take(g, 55)
        for _k in range(rnd.randint(*o["per"])):
            r = rnd.uniform(*o["r"])
            c = [_r1(g[0] + rnd.uniform(-40, 40)), _r1(g[1] + rnd.uniform(-40, 40))]
            out.append({"c": c, "r": _r1(r), "h": _r1(rnd.uniform(*o["h"]))})
    return out


def dune_sea(rnd, clear, o):
    c = o.get("c")
    if c is None:
        c = [_r1(rnd.uniform(-200, 200)), _r1(rnd.uniform(-200, 200))]
    return [{"c": c, "r": float(o["r"]), "h": float(o["h"]), "wind": float(o["wind"]), "wl": float(o["wl"])}]


def columns(rnd, clear, o):
    out = []
    for _ in range(int(o["n"])):
        r = rnd.uniform(*o["r"])
        p = _spot(rnd, clear, r * 1.3)
        if p is None:
            continue
        clear.take(p, r * 1.3)
        out.append({"c": p, "r": _r1(r), "e": round(rnd.uniform(0.6, 0.95), 2), "a": _r1(rnd.uniform(0, 180)),
                    "steps": int(o["steps"]), "step_h": round(rnd.uniform(*o["step_h"]), 2)})
    return out


ORDER = ("dune_sea", "canyons", "mesas", "karst", "columns", "sinkholes", "terraces")


def generate(spec, seed, ctx):
    """{kind: [landform, ...]} in template coordinates for a map's spec (see DEFAULTS)."""
    rnd = random.Random(seed * 7919 + 42)
    clear = Clear(ctx)
    out = {}
    for kind in ORDER:   # big pieces first, terraces (which may lie anywhere between) last
        if kind not in spec:
            continue
        o = dict(DEFAULTS[kind], **spec[kind])
        if kind == "mesas":
            got = mesas(rnd, clear, o)
        elif kind == "canyons":
            got = canyons(rnd, clear, o)
        elif kind == "terraces":
            got = terraces(rnd, clear, o, ctx.get("rivers", []))
        elif kind == "sinkholes":
            got = sinkholes(rnd, clear, o, ctx["landing"])
        elif kind == "karst":
            got = karst(rnd, clear, o)
        elif kind == "dune_sea":
            got = dune_sea(rnd, clear, o)
        else:
            got = columns(rnd, clear, o)
        if got:
            out[kind] = got
    return out


def transform(lf, tf, rot_deg=0.0, mirror=False):
    """Landforms in world coordinates: tf maps a template point; angles turn with the map."""
    def ang(a):
        return round(((180.0 - a) if mirror else a) + rot_deg, 1)
    out = {}
    for kind, items in lf.items():
        res = []
        for f in items:
            g = dict(f)
            if "c" in g:
                g["c"] = tf(g["c"])
            if "points" in g:
                g["points"] = [tf(p) for p in g["points"]]
            if "ramp_to" in g:
                g["ramp_to"] = tf(g["ramp_to"])
            if "a" in g:
                g["a"] = ang(g["a"])
            if "wind" in g:
                g["wind"] = ang(g["wind"])
            res.append(g)
        out[kind] = res
    return out
