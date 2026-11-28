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

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "data" / "world_layout.json"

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
    "terminus": {"rot": 252, "seed": 909, "amp": 24, "water_level": -3.0, "tidal_lock": True, "sun_az": 180, "zones": [], "crossings": [ARCH]},
    "lumen": {"rot": 324, "seed": 1010, "amp": 32, "water_level": -2.5, "floating": floating_islands(1010),
              "zones": [{"type": "gravity_anomaly_lumen", "c": [200, -200], "r": 70}, {"type": "gravity_anomaly_lumen", "c": [-250, -150], "r": 60},
                        {"type": "gravity_anomaly_lumen", "c": [100, 430], "r": 55}]},
}


def rot(p, deg):
    a = math.radians(deg)
    x, z = p[0], p[1]
    return [round(x * math.cos(a) - z * math.sin(a), 1), round(x * math.sin(a) + z * math.cos(a), 1)]


def wild(pid, cfg):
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
    for key in ("ruins", "horror", "floating"):
        if key in cfg:
            out[key] = [dict(x, c=rot(x["c"], r)) for x in cfg[key]]
    if "creek" in cfg:
        out["creek"] = dict(cfg["creek"], points=[rot(p, r) for p in cfg["creek"]["points"]])
    if out["tidal_lock"]:
        # the fixed sun's azimuth (same as the planet's sky "sun_az" in game/data/planets.gd):
        # the baker bands the biomes into day side / terminator belt / night side along it
        out["sun_az"] = cfg["sun_az"]
    if out["volcano"]:
        out["craters"][0]["r"] = 110
        out["craters"][0]["depth"] = -40  # negative depth = cone with caldera
    return out


def main():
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
    for pid, cfg in PLANETS.items():
        data["planets"][pid] = wild(pid, cfg)
    OUT.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
    print("wrote", OUT)


if __name__ == "__main__":
    main()
