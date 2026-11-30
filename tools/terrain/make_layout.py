"""Generate game/data/world_layout.json — the single source of truth for where
things are on each planet (spec §4.2). Read by tools/terrain/bake_planets.py and
by the game (game/data/layout.gd).

All wild planets share one hand-authored template, rotated per planet so each
world feels different, plus per-planet hazard zones and terrain params.
World coordinates are metres, origin at the map centre, range -768..768.
The river is placed so the cave lies on the far side from the landing site:
reaching the core always means crossing the dangerous river.
"""
import json
import math
import pathlib

import landforms as lf

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "data" / "world_layout.json"
# v4.1: escape ramps found by auto_ramps.py ({map: [ramp, ...]}), appended to a layout's "ramps"
AUTO_RAMPS = pathlib.Path(__file__).resolve().with_name("auto_ramps.json")


def auto_ramps():
    return json.loads(AUTO_RAMPS.read_text(encoding="utf-8")) if AUTO_RAMPS.exists() else {}

TEMPLATE = {
    "landing": [0, 0],
    "ocean": {"c": [-430, 340], "r": 300},
    "lake": {"c": [-320, -330], "r": 85},
    "river": {
        "points": [[480, -420], [400, -260], [310, -60], [170, 110], [0, 195], [-150, 235], [-265, 300], [-330, 360]],
        "width": 18, "depth": 4.5,
        "crossings": [[310, -60, "bridge"], [0, 195, "stones"], [-150, 235, "bridge"]],
    },
    "cave": {"entrance": [330, 360]},
    "craters": [{"c": [-180, -560], "r": 70, "depth": 12}],
    "peaks": [{"c": [520, 120], "r": 140, "h": 60}, {"c": [-560, -120], "r": 150, "h": 55}, {"c": [150, -560], "r": 120, "h": 45}],
    "pois": [
        {"type": "arch", "c": [-220, -110]}, {"type": "arch", "c": [260, 240]},
        {"type": "ruin", "c": [120, -300]}, {"type": "ruin", "c": [-80, 420]},
        {"type": "pillars", "c": [-360, 40]}, {"type": "pillars", "c": [420, -120]},
    ],
}

# v3: Architect ruins (murals, statue, obelisks, stone observatory, aqueduct) in template coordinates
RUINS_MNEMOSYNE = [
    {"type": "mural", "c": [-150, -40]}, {"type": "mural", "c": [40, 90]}, {"type": "mural", "c": [210, -170]}, {"type": "mural", "c": [-60, 300]},
    {"type": "statue", "c": [-250, -60]},
    {"type": "obelisk", "c": [90, -70]}, {"type": "obelisk", "c": [-120, 90]}, {"type": "obelisk", "c": [260, 60]},
    {"type": "observatory", "c": [150, 320]},
    {"type": "aqueduct", "c": [-330, -200]},
]
FOSSILS_ABYSSIA = [{"type": "rib_fossil", "c": c} for c in ([-200, -100], [180, 260], [320, -250], [-80, -380])]

# Natural crossings added to the template's bridges and stepping stones (spec §4.5), on river
# control points (template coords): a rock arch near the source, a shallow ford mid-river.
# Only where they fit: arches over dry wadis and desert canyons, fords in rivers safe to wade.
ARCH = [400, -260, "arch"]
FORD = [170, 110, "ford"]

# A second, small river (spec §4.5 '용암 강 / 황산 개울(파이로)'): a pH 1 volcanic spring on the
# western ridge running down its valley to the lava sea (like Ijen's acid river), west of the
# pillars. Narrow and shallow; template coords, source -> mouth, downhill all the way.
PYRO_ACID_CREEK = {"points": [[-410, 8], [-408, 40], [-405, 70], [-403, 100], [-400, 126]],
                   "width": 7, "depth": 1.4, "kind": "acid", "name": "황산 개울", "note": "acid"}


def floating_islands(seed, n=12):
    import random
    rnd = random.Random(seed)
    out = []
    for i in range(n):
        a = i / n * math.tau + rnd.uniform(-0.2, 0.2)
        r = rnd.uniform(110, 460)
        out.append({"type": "floating_rock", "c": [round(math.cos(a) * r, 1), round(math.sin(a) * r, 1)],
                    "h": round(rnd.uniform(16, 46), 1), "s": round(rnd.uniform(0.8, 1.7), 2)})
    return out


def _seg_dist(p, a, b):
    ax, az = a
    bx, bz = b
    dx, dz = bx - ax, bz - az
    l2 = dx * dx + dz * dz or 1.0
    u = max(0.0, min(1.0, ((p[0] - ax) * dx + (p[1] - az) * dz) / l2))
    return math.hypot(p[0] - ax - u * dx, p[1] - az - u * dz)


def river_dist(p):
    pts = TEMPLATE["river"]["points"]
    return min(_seg_dist(p, pts[i], pts[i + 1]) for i in range(len(pts) - 1))


def _clear_of_template(c, r, landing=70, cave=60, river=25):
    """True when a feature of radius r at template point c keeps clear of the landing site, the
    cave mouth and the river (so the pad stays flat and the channel stays carved)."""
    return (math.hypot(*c) > r + landing and math.hypot(c[0] - TEMPLATE["cave"]["entrance"][0], c[1] - TEMPLATE["cave"]["entrance"][1]) > r + cave
            and river_dist(c) > r + river and math.hypot(c[0], c[1]) < 640 - r)   # radial: stays inside after rotation


# v4 — Lyra (spec v4 §6). Template coordinates; wild() rotates them with the planet.
def archipelago(seed):
    """Thalassia: the sea covers most of the map; islands rise where the noise is high and where
    the game needs ground — the landing island, the cave island, a chain between them (the walk
    to the cave crosses the strait on the template's stepping stones), both banks of the strait
    (the river), the three peaks and every ruin. The rest sinks to the sea floor."""
    import random
    rnd = random.Random(seed)
    cave = TEMPLATE["cave"]["entrance"]
    islands = [{"c": [0, 0], "r": 175}, {"c": cave, "r": 120}]
    a, b = [10, 215], [cave[0] - 40, cave[1] - 10]
    for k in range(6):   # tombolo chain from the stepping stones to the cave island
        t = k / 5
        islands.append({"c": [round(a[0] + (b[0] - a[0]) * t, 1), round(a[1] + (b[1] - a[1]) * t, 1)], "r": 70})
    for pk in TEMPLATE["peaks"]:
        islands.append({"c": pk["c"], "r": round(pk["r"] * 0.85)})
    for poi in TEMPLATE["pois"]:
        islands.append({"c": poi["c"], "r": 48})
    for _ in range(9):   # scattered islets
        c = [round(rnd.uniform(-560, 560), 1), round(rnd.uniform(-560, 560), 1)]
        islands.append({"c": c, "r": round(rnd.uniform(30, 70))})
    return {"sea_floor": -9.0, "strait_band": 62, "noise_keep": 0.62, "islands": islands}


def impact_craters(seed, n=16, small=28):
    """Meteora: simple bowls and, above 60 m radius, complex craters with a central peak, then a
    scatter of small fresh ones; none on the landing site, the cave mouth, the river, the sea or the
    lake, and only light overlaps between the big ones."""
    import random
    rnd = random.Random(seed)
    out = []
    oc, lk = TEMPLATE["ocean"], TEMPLATE["lake"]
    volcano = TEMPLATE["craters"][0]["c"]

    def dry(c, r):
        return (math.hypot(c[0] - oc["c"][0], c[1] - oc["c"][1]) > oc["r"] + r * 0.6
                and math.hypot(c[0] - lk["c"][0], c[1] - lk["c"][1]) > lk["r"] + r * 0.8
                and math.hypot(c[0] - volcano[0], c[1] - volcano[1]) > r + 150)
    tries = 0
    while len(out) < n and tries < 6000:
        tries += 1
        r = round(rnd.uniform(22, 85))
        c = [round(rnd.uniform(-560, 560), 1), round(rnd.uniform(-560, 560), 1)]
        if not _clear_of_template(c, r) or not dry(c, r):
            continue
        if any(math.hypot(c[0] - o["c"][0], c[1] - o["c"][1]) < (r + o["r"]) * 0.85 for o in out):
            continue
        cr = {"c": c, "r": r, "depth": round(r * rnd.uniform(0.2, 0.28), 1)}
        if r > 60:
            cr["peak"] = True
        out.append(cr)
    big = len(out)
    tries = 0
    while len(out) < big + small and tries < 6000:
        tries += 1
        r = round(rnd.uniform(8, 18))
        c = [round(rnd.uniform(-580, 580), 1), round(rnd.uniform(-580, 580), 1)]
        if not _clear_of_template(c, r, landing=55, cave=45, river=18) or not dry(c, r):
            continue
        if any(math.hypot(c[0] - o["c"][0], c[1] - o["c"][1]) < (r + o["r"]) * 1.05 for o in out):
            continue
        out.append({"c": c, "r": r, "depth": round(r * rnd.uniform(0.25, 0.35), 1)})
    return out


def formations(seed, groups=6, per=6):
    """Nyx: clusters of tall, thin spires — the strange formations of the living ground."""
    import random
    rnd = random.Random(seed)
    out = []
    tries = 0
    while len(out) < groups * per and tries < 4000:
        tries += 1
        g = [rnd.uniform(-520, 520), rnd.uniform(-520, 520)]
        if not _clear_of_template(g, 45, landing=90, cave=80, river=40):
            continue
        for _ in range(per):
            c = [round(g[0] + rnd.uniform(-38, 38), 1), round(g[1] + rnd.uniform(-38, 38), 1)]
            r = round(rnd.uniform(7, 14), 1)
            if _clear_of_template(c, r, landing=80, cave=70, river=30):
                out.append({"c": c, "r": r, "h": round(rnd.uniform(14, 34), 1)})
        if len(out) >= groups * per:
            break
    return out[:groups * per]


HEAVE_NYX = [{"type": "ground_heave", "c": c, "r": r} for c, r in (([-230, -120], 42), ([220, -340], 38), ([-120, 380], 40),
                                                                   ([420, 160], 36), ([-430, -330], 44))]


PLANETS = {
    "aether": {"rot": 0, "seed": 101, "amp": 26, "water_level": -2.2, "crossings": [FORD],
               "zones": [{"type": "crystal_discharge", "c": [380, -380], "r": 90}, {"type": "crystal_discharge", "c": [-80, -450], "r": 60}]},
    "verdant": {"rot": 72, "seed": 202, "amp": 30, "water_level": -2.1, "zones": [], "crossings": [FORD], "ruins": [{"type": "mural", "c": [-150, -40]}]},
    "solaris": {"rot": 144, "seed": 303, "amp": 22, "water_level": -6.0, "dunes": True, "crossings": [ARCH],
                "zones": [{"type": "quicksand", "c": [-180, -160], "r": 40}, {"type": "quicksand", "c": [250, -320], "r": 35},
                          {"type": "quicksand", "c": [-420, -60], "r": 45}], "ruins": [{"type": "mural", "c": [60, -200]}]},
    "pyro": {"rot": 216, "seed": 404, "amp": 34, "water_level": -2.8, "volcano": True,
             "zones": [{"type": "fumarole", "c": [200, -250], "r": 30}, {"type": "fumarole", "c": [-150, -300], "r": 25},
                       {"type": "fumarole", "c": [380, 60], "r": 28}, {"type": "acid_pool", "c": [-250, -120], "r": 35}],
             "creek": PYRO_ACID_CREEK},
    "glacies": {"rot": 288, "seed": 505, "amp": 30, "water_level": -2.2,
                "zones": [{"type": "geyser", "c": [220, -260], "r": 20}, {"type": "geyser", "c": [-120, -330], "r": 18},
                          {"type": "geyser", "c": [330, 40], "r": 22},
                          {"type": "crevasse", "c": [-60, -200], "r": 60, "len": 110, "angle": 35},
                          {"type": "crevasse", "c": [150, 430], "r": 50, "len": 90, "angle": -20},
                          {"type": "thin_ice", "c": [-320, -330], "r": 70}]},
    "architect": {"rot": 36, "seed": 606, "amp": 28, "water_level": -2.5,
                  "zones": [{"type": "gravity_anomaly", "c": [200, -200], "r": 70}, {"type": "gravity_anomaly", "c": [-250, -150], "r": 60},
                            {"type": "gravity_anomaly", "c": [100, 430], "r": 55}]},
    # v3 — Corvus sector
    "mnemosyne": {"rot": 108, "seed": 707, "amp": 30, "water_level": -2.4, "dunes": True, "ruins": RUINS_MNEMOSYNE, "crossings": [ARCH, FORD],
                  "zones": [{"type": "ground_collapse", "c": [-40, -200], "r": 30}, {"type": "ground_collapse", "c": [-200, 10], "r": 35},
                            {"type": "ground_collapse", "c": [100, -380], "r": 30}]},
    "abyssia": {"rot": 180, "seed": 808, "amp": 26, "water_level": -2.6, "zones": [], "crossings": [FORD], "horror": FOSSILS_ABYSSIA},
    "terminus": {"rot": 252, "seed": 909, "amp": 24, "water_level": -3.0, "tidal_lock": True, "sun_az": 180, "zones": [], "crossings": [ARCH],
                 # v4: an icy hollow in the night-side corner gets a gentle way out (world coords)
                 "ramps": [{"a": [-636.0, -636.0], "b": [-654.0, -588.0], "w": 14.0}]},
    "lumen": {"rot": 324, "seed": 1010, "amp": 32, "water_level": -2.5, "floating": floating_islands(1010),
              "zones": [{"type": "gravity_anomaly_lumen", "c": [200, -200], "r": 70}, {"type": "gravity_anomaly_lumen", "c": [-250, -150], "r": 60},
                        {"type": "gravity_anomaly_lumen", "c": [100, 430], "r": 55}]},
    # v4 — Lyra sector
    "thalassia": {"rot": 54, "seed": 1111, "amp": 24, "water_level": -2.4, "zones": [], "crossings": [FORD],
                  "archipelago": archipelago(1111)},
    "meteora": {"rot": 126, "seed": 1212, "amp": 20, "water_level": -3.5, "zones": [], "crossings": [ARCH], "volcano": True,
                "impact_craters": impact_craters(1212)},
    "nyx": {"rot": 198, "seed": 1313, "amp": 28, "water_level": -2.6, "zones": HEAVE_NYX, "crossings": [ARCH], "veins": True,
            "formations": formations(1313)},
}


# v4.2 landforms per planet (spec v4.2 §5; landforms.py places them, the baker shapes them), chosen
# for each world's geology: dune seas and mesas in the sandstone desert, basalt column steps on the
# lava plateau, gorges in the ice, karst towers and cenotes in the limestone jungle, ...
LANDFORMS_MAIN = {
    "novaterra": {"terraces": {"n": 2}, "sinkholes": {"n": 2, "wet": True}},
    "aether": {"canyons": {"n": 1}, "terraces": {"n": 2, "river": True}},
    "verdant": {"karst": {"groups": 3}, "sinkholes": {"n": 3, "wet": True}},
    "solaris": {"dune_sea": {"r": 560, "h": 18.0, "wind": 62.0, "wl": 160.0}, "mesas": {"n": 2, "buttes": 3}},
    "pyro": {"columns": {"n": 2}, "mesas": {"n": 1, "buttes": 2}},
    "glacies": {"canyons": {"n": 2}, "terraces": {"n": 1}},
    "architect": {"terraces": {"n": 3, "step": (2.6, 3.4)}, "columns": {"n": 1}},
    "mnemosyne": {"mesas": {"n": 3, "buttes": 3}, "terraces": {"n": 2, "river": True}},
    "abyssia": {"columns": {"n": 2}, "canyons": {"n": 1}},
    "terminus": {"canyons": {"n": 2}, "mesas": {"n": 2, "buttes": 2}},
    "lumen": {"karst": {"groups": 2, "h": (26, 44)}, "terraces": {"n": 2}},
    "thalassia": {"columns": {"n": 2, "r": (40, 60)}, "sinkholes": {"n": 2, "wet": True, "r": (14, 20)}},
    "meteora": {"terraces": {"n": 2}, "columns": {"n": 1}},
    "nyx": {"sinkholes": {"n": 3}, "canyons": {"n": 1}},
}


def landform_ctx(t, cfg):
    """The places a main map's landforms keep clear of, in template coordinates."""
    craters = [dict(c) for c in t["craters"]] + cfg.get("impact_craters", [])
    if cfg.get("volcano"):
        craters[0] = {"c": t["craters"][0]["c"], "r": 110, "depth": -40}
    rivers = [(t["river"]["points"], t["river"]["width"] * 3.0)]
    if "creek" in cfg:
        rivers.append((cfg["creek"]["points"], cfg["creek"]["width"] * 2.5))
    avoid = [(f["c"], f["r"] * 4.0) for f in cfg.get("formations", [])]
    return {"landing": t["landing"], "cave": t["cave"]["entrance"], "rivers": rivers, "ocean": t["ocean"], "lake": t["lake"],
            "craters": craters, "pois": [p["c"] for p in t["pois"]], "zones": cfg.get("zones", []), "avoid": avoid}


def rot(p, deg):
    a = math.radians(deg)
    x, z = p[0], p[1]
    return [round(x * math.cos(a) - z * math.sin(a), 1), round(x * math.sin(a) + z * math.cos(a), 1)]


def wild(pid, cfg, auto=None):
    """auto: {map: ramps} from auto_ramps.py (None: the stored file)."""
    r = cfg["rot"]
    t = TEMPLATE
    river = {
        "points": [rot(p, r) for p in t["river"]["points"]],
        "width": t["river"]["width"], "depth": t["river"]["depth"],
        "crossings": [rot(c[:2], r) + [c[2]] for c in t["river"]["crossings"] + cfg.get("crossings", [])],
    }
    zones = []
    for z in cfg["zones"]:
        zz = dict(z)
        zz["c"] = rot(z["c"], r)
        if "angle" in zz:
            zz["angle"] = zz["angle"] + r
        zones.append(zz)
    cave_c = rot(t["cave"]["entrance"], r)
    # entrance faces the landing site
    facing = math.degrees(math.atan2(-cave_c[0], -cave_c[1]))
    out = {
        "seed": cfg["seed"], "amp": cfg["amp"], "water_level": cfg["water_level"],
        "landing": t["landing"],
        "ocean": {"c": rot(t["ocean"]["c"], r), "r": t["ocean"]["r"]},
        "lake": {"c": rot(t["lake"]["c"], r), "r": t["lake"]["r"]},
        "river": river,
        "cave": {"entrance": cave_c, "facing_deg": round(facing, 1)},
        "craters": [{"c": rot(c["c"], r), "r": c["r"], "depth": c["depth"]} for c in t["craters"]],
        "peaks": [{"c": rot(p["c"], r), "r": p["r"], "h": p["h"]} for p in t["peaks"]],
        "pois": [{"type": p["type"], "c": rot(p["c"], r)} for p in t["pois"]],
        "hazard_zones": zones,
        "dunes": cfg.get("dunes", False),
        "volcano": cfg.get("volcano", False),
        "tidal_lock": cfg.get("tidal_lock", False),
    }
    for key in ("ruins", "horror", "floating", "formations"):
        if key in cfg:
            out[key] = [dict(x, c=rot(x["c"], r)) for x in cfg[key]]
    ramps = cfg.get("ramps", []) + (auto_ramps() if auto is None else auto).get(pid, [])
    if ramps:
        out["ramps"] = ramps   # escape ramps, already in world coords (hand-placed, then automatic)
    if "impact_craters" in cfg:
        out["craters"] += [dict(x, c=rot(x["c"], r)) for x in cfg["impact_craters"]]
    if "archipelago" in cfg:
        a = cfg["archipelago"]
        out["archipelago"] = dict(a, islands=[dict(x, c=rot(x["c"], r)) for x in a["islands"]])
    if cfg.get("veins"):
        out["veins"] = True
    if "creek" in cfg:
        out["creek"] = dict(cfg["creek"], points=[rot(p, r) for p in cfg["creek"]["points"]])
    if out["tidal_lock"]:
        # the fixed sun's azimuth (same as the planet's sky "sun_az" in game/data/planets.gd):
        # the baker bands the biomes into day side / terminator belt / night side along it
        out["sun_az"] = cfg["sun_az"]
    if out["volcano"]:
        out["craters"][0]["r"] = 110
        out["craters"][0]["depth"] = -40  # negative depth = cone with caldera
    spec = LANDFORMS_MAIN.get(pid)
    if spec:   # v4.2
        out.update(lf.transform(lf.generate(spec, cfg["seed"], landform_ctx(t, cfg)), lambda p: rot(p, r), r))
    return out


def build(auto=None):
    """The whole world_layout.json as a dict; auto as in wild()."""
    auto = auto_ramps() if auto is None else auto
    data = {
        "world_size": 1536, "resolution": 513,
        "planets": {
            "novaterra": {
                "seed": 7, "amp": 16, "water_level": -2.4,
                "landing": [0, 90],
                "city": {"c": [0, 0], "r": 130},
                "ocean": {"c": [-430, 340], "r": 300},
                "lake": {"c": [-320, -330], "r": 85},
                "river": {"points": [], "width": 0, "depth": 0, "crossings": []},
                "cave": {},
                "craters": [], "peaks": [{"c": [520, 120], "r": 160, "h": 50}, {"c": [-560, -120], "r": 150, "h": 45}],
                "pois": [], "hazard_zones": [], "dunes": False, "volcano": False,
            }
        },
    }
    nt = data["planets"]["novaterra"]
    nt.update(lf.generate(LANDFORMS_MAIN["novaterra"], nt["seed"],
                          {"landing": nt["landing"], "city": nt["city"], "cave": None, "rivers": [], "ocean": nt["ocean"],
                           "lake": nt["lake"], "craters": [], "pois": [], "zones": []}))
    if auto.get("novaterra"):
        data["planets"]["novaterra"]["ramps"] = auto["novaterra"]
    for pid, cfg in PLANETS.items():
        data["planets"][pid] = wild(pid, cfg, auto)
    return data


def main():
    OUT.write_text(json.dumps(build(), ensure_ascii=False, indent=1), encoding="utf-8")
    print("wrote", OUT)


if __name__ == "__main__":
    main()
