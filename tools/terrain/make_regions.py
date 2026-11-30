"""Regions (v4 spec §7): every wild planet has three maps, Nova Terra two. The first region,
"main", is the planet's map from make_layout.py / world_layout.json and stays as it is; this
tool makes the other regions.

Writes game/data/region_layout.json ({"regions": {planet: {region: layout}}}) and bakes each
region with the planet baker (bake_planets.bake) into game/assets/terrain/
<planet>__<region>_h.bin / _biome.bin / _map.png / _meta.json — maps of the same size as the
main ones, so landing in a region costs the same as landing on a planet.

A region is one of three hand-authored region templates (a coast, a basin, a ridge), rotated
and optionally mirrored, with its own seed, height amplitude, sea level, sea and lake size,
extra peaks, craters and volcanoes, hazard zones, crossings and ruins. Caves (and so cores)
stay in "main": regions have none. The game's region data (names, hazards, species, weather,
speciality) is game/data/regions.gd; its "layout" summary must match this file
(test_regions_v4.gd checks it).

Usage: python3 tools/terrain/make_regions.py [planet[:region] ...]   (no args: all regions)
"""
import json
import math
import pathlib
import random
import sys

import numpy as np

import bake_planets as bp
import landforms as lf
from make_layout import auto_ramps, rot

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "data" / "region_layout.json"

# ---------------------------------------------------------------- region templates
# Template coordinates (metres, landing at the origin). Every river runs from high ground at the
# border down to its sea; "arch" / "ford" are river control points where a natural crossing fits.
TEMPLATES = {
    # a long coast: the sea fills one side of the map, the river comes down from the hills
    "coast": {
        "ocean": {"c": [-640, 120], "r": 430},
        "lake": {"c": [310, 380], "r": 60},
        "river": {"points": [[540, -400], [430, -260], [300, -150], [160, -100], [40, -165], [-80, -140], [-170, -60], [-250, 20], [-330, 90]],
                  "width": 18, "depth": 4.5,
                  "crossings": [[300, -150, "bridge"], [40, -165, "stones"], [-170, -60, "bridge"]]},
        "arch": [430, -260], "ford": [160, -100],
        "craters": [{"c": [260, 430], "r": 55, "depth": 10}],
        "peaks": [{"c": [470, 70], "r": 160, "h": 62}, {"c": [190, -540], "r": 130, "h": 50}, {"c": [-60, 500], "r": 110, "h": 40}],
        "pois": [{"type": "arch", "c": [-110, 210]}, {"type": "ruin", "c": [330, 160]}, {"type": "pillars", "c": [120, 300]},
                 {"type": "ruin", "c": [-30, -330]}],
    },
    # a wide basin ringed by peaks, a big lake, a small sea in one corner
    "basin": {
        "ocean": {"c": [540, 540], "r": 250},
        "lake": {"c": [-230, 130], "r": 125},
        "river": {"points": [[-580, -260], [-440, -235], [-290, -265], [-140, -225], [20, -150], [170, -20], [280, 150], [380, 320], [450, 420]],
                  "width": 18, "depth": 4.5,
                  "crossings": [[-290, -265, "bridge"], [20, -150, "stones"], [280, 150, "bridge"]]},
        "arch": [-440, -235], "ford": [170, -20],
        "craters": [{"c": [-380, 430], "r": 80, "depth": 14}],
        "peaks": [{"c": [-560, -530], "r": 150, "h": 60}, {"c": [560, -420], "r": 150, "h": 56}, {"c": [-540, 520], "r": 140, "h": 50},
                  {"c": [0, -570], "r": 140, "h": 46}],
        "pois": [{"type": "arch", "c": [120, 260]}, {"type": "ruin", "c": [-60, -330]}, {"type": "pillars", "c": [330, -200]},
                 {"type": "ruin", "c": [-400, -40]}],
    },
    # highlands: big peaks near the landing, a deep valley river, a corner sea
    "ridge": {
        "ocean": {"c": [-580, -580], "r": 240},
        "lake": {"c": [270, -300], "r": 70},
        "river": {"points": [[580, 220], [440, 270], [300, 240], [180, 300], [40, 330], [-120, 285], [-260, 180], [-380, 20], [-470, -150], [-510, -330], [-520, -430]],
                  "width": 18, "depth": 4.5,
                  "crossings": [[300, 240, "bridge"], [40, 330, "stones"], [-260, 180, "bridge"]]},
        "arch": [440, 270], "ford": [-120, 285],
        "craters": [{"c": [-140, 540], "r": 60, "depth": 10}],
        "peaks": [{"c": [310, -80], "r": 150, "h": 74}, {"c": [-250, -170], "r": 160, "h": 70}, {"c": [20, -430], "r": 170, "h": 80},
                  {"c": [500, 520], "r": 120, "h": 50}],
        "pois": [{"type": "arch", "c": [160, 140]}, {"type": "ruin", "c": [-150, 60]}, {"type": "pillars", "c": [420, -330]},
                 {"type": "ruin", "c": [-330, 420]}],
    },
}

# ---------------------------------------------------------------- regions
# Per region: template, rot (deg), mirror, seed, amp, water_level, and optional
#   ocean_scale / lake_scale / peak_scale, open_sea (flood all low ground: islands),
#   no_river, extra_peaks / extra_craters / volcanoes (template coords), dunes,
#   tidal_lock + sun_az + tidal_offset, zones, crossings ("arch" / "ford"), ruins / horror,
#   floating (count), plain (map colour of open ground).
def Z(t, c, r, **kw):
    return dict({"type": t, "c": c, "r": r}, **kw)


def ring(n, r0, r1, seed, kind="impact"):
    """n craters scattered around the landing (template coords), seeded."""
    rnd = random.Random(seed)
    out = []
    for i in range(n):
        a = i / n * math.tau + rnd.uniform(-0.25, 0.25)
        d = rnd.uniform(r0, r1)
        out.append({"c": [round(math.cos(a) * d, 1), round(math.sin(a) * d, 1)],
                    "r": round(rnd.uniform(22, 48), 1), "depth": round(rnd.uniform(5, 11), 1)})
    return out


REGIONS = {
    "novaterra": {
        "outskirts": {"template": "basin", "rot": 40, "seed": 17, "amp": 22, "water_level": -2.4, "no_river": True,
                      "lake_scale": 0.8, "plain": "#5f8a4f"},
    },
    "aether": {
        "tidal": {"template": "coast", "rot": 30, "seed": 1101, "amp": 12, "water_level": -1.4, "ocean_scale": 1.3, "peak_scale": 0.5,
                  "crossings": ["ford"], "plain": "#3b6b5c"},
        "highland": {"template": "ridge", "rot": 110, "seed": 1102, "amp": 40, "water_level": -3.0, "peak_scale": 1.25,
                     "zones": [Z("crystal_discharge", [150, -200], 80), Z("crystal_discharge", [-300, -40], 70), Z("crystal_discharge", [380, 120], 60)],
                     "plain": "#2c5560"},
    },
    "verdant": {
        "swamp": {"template": "basin", "rot": 160, "seed": 2201, "amp": 10, "water_level": 3.6, "open_sea": True, "lake_scale": 1.5,
                  "peak_scale": 0.6, "crossings": ["ford"], "plain": "#294d2c"},
        "canopy": {"template": "ridge", "rot": 250, "mirror": True, "seed": 2202, "amp": 36, "water_level": -2.6,
                   "plain": "#2b6b3a"},
    },
    "solaris": {
        "dunes": {"template": "coast", "rot": 200, "seed": 3301, "amp": 18, "water_level": -7.5, "ocean_scale": 0.7, "dunes": True,
                  "crossings": ["arch"], "zones": [Z("quicksand", [-120, 140], 45), Z("quicksand", [230, 260], 40), Z("quicksand", [380, -60], 40),
                                                     Z("quicksand", [-260, -260], 45)],
                  "plain": "#cf9a5c"},
        "salt": {"template": "basin", "rot": 300, "seed": 3302, "amp": 7, "water_level": -3.2, "lake_scale": 1.7, "peak_scale": 0.7,
                 "crossings": ["arch"], "plain": "#d8d2c4"},
    },
    "pyro": {
        "caldera": {"template": "basin", "rot": 70, "seed": 4401, "amp": 30, "water_level": -3.0, "lake_scale": 0.6,
                    "volcanoes": [{"c": [-300, 230], "r": 150, "depth": -55}],
                    # v4: paths out of the lava lake's walled shore (world coords, after rotation)
                    "ramps": [{"a": [-240.0, -180.0], "b": [-282.0, -42.0], "w": 22.0},
                              {"a": [-174.0, -204.0], "b": [-96.0, -168.0], "w": 22.0},
                              {"a": [-162.0, -156.0], "b": [-144.0, -186.0], "w": 22.0}],
                    "zones": [Z("fumarole", [-120, 260], 30), Z("fumarole", [-420, 90], 28), Z("fumarole", [-200, 420], 28),
                              Z("fumarole", [80, 120], 25)],
                    "plain": "#46261f"},
        "ashfield": {"template": "coast", "rot": 340, "mirror": True, "seed": 4402, "amp": 16, "water_level": -2.6, "peak_scale": 0.7,
                     "volcanoes": [{"c": [420, 60], "r": 90, "depth": -30}],
                     "zones": [Z("acid_pool", [-90, 330], 35), Z("acid_pool", [250, -330], 30)],
                     "plain": "#5a514c"},
    },
    "glacies": {
        "icefall": {"template": "ridge", "rot": 20, "seed": 5501, "amp": 42, "water_level": -3.0, "peak_scale": 1.3,
                    "zones": [Z("crevasse", [120, 120], 60, len=110, angle=20), Z("crevasse", [-150, 380], 55, len=100, angle=-35),
                              Z("crevasse", [380, -220], 55, len=95, angle=70)],
                    "plain": "#b8cfe0"},
        "aurora": {"template": "basin", "rot": 210, "seed": 5502, "amp": 12, "water_level": -2.0, "lake_scale": 1.3,
                   "zones": [Z("geyser", [160, 180], 20), Z("geyser", [-120, -330], 18), Z("geyser", [360, -120], 22),
                             Z("thin_ice", [-230, 130], 90), Z("thin_ice", [430, 330], 60)],
                   "plain": "#cfe0ec"},
    },
    "architect": {
        "spire": {"template": "ridge", "rot": 300, "seed": 6601, "amp": 34, "water_level": -2.5,
                  "zones": [Z("gravity_anomaly", [150, 150], 60), Z("gravity_anomaly", [-200, 380], 55)],
                  "plain": "#40296a"},
        "rift": {"template": "basin", "rot": 130, "mirror": True, "seed": 6602, "amp": 26, "water_level": -2.8,
                 "extra_craters": [{"c": [180, 200], "r": 70, "depth": 16}, {"c": [-120, -380], "r": 60, "depth": 14}],
                 "zones": [Z("gravity_anomaly", [150, 330], 70), Z("gravity_anomaly", [-300, -100], 60), Z("gravity_anomaly", [380, -200], 55),
                           Z("gravity_anomaly", [-60, 420], 55), Z("gravity_anomaly", [100, -320], 50)],
                 "plain": "#30204f"},
    },
    "mnemosyne": {
        "tideflat": {"template": "coast", "rot": 150, "seed": 7701, "amp": 10, "water_level": -1.6, "ocean_scale": 1.25, "peak_scale": 0.55,
                     "crossings": ["ford"], "zones": [Z("ground_collapse", [-60, 260], 30), Z("ground_collapse", [250, -310], 30)],
                     "ruins": [{"type": "aqueduct", "c": [180, 220]}, {"type": "mural", "c": [-160, 300]}],
                     "plain": "#9c8a66"},
        "mesa": {"template": "ridge", "rot": 60, "mirror": True, "seed": 7702, "amp": 33, "water_level": -3.2, "peak_scale": 0.9, "dunes": True,
                 "crossings": ["arch"], "zones": [Z("ground_collapse", [130, 120], 30), Z("ground_collapse", [-200, 400], 32)],
                 "ruins": [{"type": "mural", "c": [-90, 90]}, {"type": "mural", "c": [140, -200]}, {"type": "mural", "c": [-330, 300]},
                           {"type": "mural", "c": [250, 380]}, {"type": "mural", "c": [-100, -260]}, {"type": "statue", "c": [60, 190]},
                           {"type": "observatory", "c": [380, -120]}],
                 "plain": "#b39466"},
    },
    "abyssia": {
        "ossuary": {"template": "basin", "rot": 250, "seed": 8801, "amp": 24, "water_level": -2.6,
                    "horror": [{"type": "rib_fossil", "c": c} for c in ([-150, -100], [150, 120], [310, -230], [-60, -390], [-380, 260], [230, 380], [420, 60], [-260, -320])],
                    "plain": "#33274f"},
        "shore": {"template": "coast", "rot": 90, "mirror": True, "seed": 8802, "amp": 20, "water_level": -1.8, "ocean_scale": 1.35,
                  "crossings": ["ford"], "horror": [{"type": "rib_fossil", "c": [200, 220]}, {"type": "rib_fossil", "c": [330, -250]}],
                  "plain": "#241a3b"},
    },
    "terminus": {
        "dayside": {"template": "coast", "rot": 270, "seed": 9901, "amp": 20, "water_level": -8.0, "ocean_scale": 0.65, "dunes": True,
                    "tidal_lock": True, "sun_az": 180, "tidal_offset": 1.0, "crossings": ["arch"], "plain": "#a8714d"},
        "nightside": {"template": "basin", "rot": 20, "seed": 9902, "amp": 26, "water_level": -2.6, "tidal_lock": True, "sun_az": 180,
                      "tidal_offset": -1.0, "crossings": ["arch"], "plain": "#c9d3dc"},
    },
    "lumen": {
        "crystal": {"template": "basin", "rot": 0, "seed": 10101, "amp": 18, "water_level": -2.5, "lake_scale": 1.4, "peak_scale": 0.7, "floating": 5,
                    "zones": [Z("gravity_anomaly_lumen", [140, 170], 65), Z("gravity_anomaly_lumen", [-320, -120], 60)],
                    "plain": "#2a4a80"},
        "pulsar": {"template": "ridge", "rot": 180, "seed": 10102, "amp": 36, "water_level": -3.0, "peak_scale": 1.15, "floating": 6,
                   "ruins": [{"type": "observatory", "c": [-120, 120]}],
                   "plain": "#28396b"},
    },
    # Lyra (planet data and the main maps come with the Lyra worlds; colours from the v4 plan)
    "thalassia": {
        "reef": {"template": "coast", "rot": 60, "seed": 11101, "amp": 15, "water_level": 9.5, "open_sea": True, "ocean_scale": 1.15,
                 "peak_scale": 0.45, "extra_peaks": [{"c": [-300, -320], "r": 70, "h": 16}, {"c": [-420, 280], "r": 60, "h": 14},
                                                      {"c": [260, 380], "r": 70, "h": 15}, {"c": [380, -120], "r": 60, "h": 18}],
                 "crossings": ["ford"], "plain": "#4f8f6a"},
        "abyss": {"template": "coast", "rot": 230, "mirror": True, "seed": 11102, "amp": 34, "water_level": 1.5, "ocean_scale": 1.45,
                  "peak_scale": 1.2, "plain": "#2f6b5a"},
    },
    "meteora": {
        "ring": {"template": "basin", "rot": 90, "seed": 12101, "amp": 18, "water_level": -4.0, "lake_scale": 0.7,
                 "extra_craters": ring(12, 130, 520, 12101), "plain": "#776a60"},
        "vents": {"template": "ridge", "rot": 330, "seed": 12102, "amp": 28, "water_level": -3.5,
                  "volcanoes": [{"c": [260, -200], "r": 95, "depth": -36}, {"c": [-280, -60], "r": 85, "depth": -32},
                                {"c": [60, 420], "r": 80, "depth": -30}],
                  "plain": "#5a4f4a"},
    },
    "nyx": {
        "strider": {"template": "ridge", "rot": 140, "seed": 13101, "amp": 44, "water_level": -3.5, "peak_scale": 1.35,
                    "extra_peaks": [{"c": [-80, 200], "r": 45, "h": 55}, {"c": [220, 60], "r": 40, "h": 60}, {"c": [-300, 340], "r": 45, "h": 58}],
                    "plain": "#3d2346"},
        "sanctum": {"template": "basin", "rot": 280, "mirror": True, "seed": 13102, "amp": 22, "water_level": -2.6,
                    "ruins": [{"type": "mural", "c": [-120, 80]}, {"type": "mural", "c": [160, -160]}, {"type": "statue", "c": [80, 180]},
                              {"type": "aqueduct", "c": [-260, -120]}],
                    "plain": "#2a1830"},
    },
}


# v4.2 landforms per region (spec v4.2 §5, landforms.py), in the spirit of each region's name
LANDFORMS = {
    "novaterra": {"outskirts": {"terraces": {"n": 3}, "sinkholes": {"n": 2, "wet": True}}},
    "aether": {"tidal": {"terraces": {"n": 2, "river": True}, "sinkholes": {"n": 2, "wet": True}},
               "highland": {"mesas": {"n": 2, "buttes": 3}, "canyons": {"n": 1}}},
    "verdant": {"swamp": {"sinkholes": {"n": 3, "wet": True}, "karst": {"groups": 2, "h": (24, 40)}},
                "canopy": {"karst": {"groups": 3}, "terraces": {"n": 1}}},
    "solaris": {"dunes": {"dune_sea": {"r": 600, "h": 20.0, "wind": 25.0, "wl": 170.0, "c": [0, 0]}, "mesas": {"n": 0, "buttes": 3}},
                "salt": {"mesas": {"n": 3, "buttes": 4}, "canyons": {"n": 1}}},
    "pyro": {"caldera": {"columns": {"n": 2}},
             "ashfield": {"sinkholes": {"n": 3}, "columns": {"n": 1}}},
    "glacies": {"icefall": {"canyons": {"n": 2}, "mesas": {"n": 1, "buttes": 2}},
                "aurora": {"terraces": {"n": 2}, "sinkholes": {"n": 2}}},
    "architect": {"spire": {"karst": {"groups": 4}},
                  "rift": {"canyons": {"n": 2}, "terraces": {"n": 1}}},
    "mnemosyne": {"tideflat": {"terraces": {"n": 2, "river": True}, "sinkholes": {"n": 2, "wet": True}},
                  "mesa": {"mesas": {"n": 4, "buttes": 4}, "canyons": {"n": 1}}},
    "abyssia": {"ossuary": {"sinkholes": {"n": 3}, "columns": {"n": 1}},
                "shore": {"columns": {"n": 2}, "terraces": {"n": 1}}},
    "terminus": {"dayside": {"dune_sea": {"r": 560, "h": 16.0, "wind": 95.0, "wl": 150.0}, "mesas": {"n": 2, "buttes": 3}},
                 "nightside": {"canyons": {"n": 2}, "mesas": {"n": 1, "buttes": 2}}},
    "lumen": {"crystal": {"karst": {"groups": 4, "h": (26, 44)}},
              "pulsar": {"mesas": {"n": 2, "buttes": 2}, "columns": {"n": 1}}},
    "thalassia": {"reef": {"sinkholes": {"n": 3, "wet": True, "r": (14, 22)}},
                  "abyss": {"columns": {"n": 2}, "terraces": {"n": 1}}},
    "meteora": {"ring": {"terraces": {"n": 2}, "columns": {"n": 1}},
                "vents": {"columns": {"n": 2}, "sinkholes": {"n": 2}}},
    "nyx": {"strider": {"canyons": {"n": 2}, "sinkholes": {"n": 2}},
            "sanctum": {"terraces": {"n": 2}, "sinkholes": {"n": 2, "wet": True}}},
}


def tf(p, cfg):
    """Template point -> world point (mirror x, then rotate)."""
    x = -p[0] if cfg.get("mirror") else p[0]
    return rot([x, p[1]], cfg["rot"])


def floating(seed, n):
    rnd = random.Random(seed)
    out = []
    for i in range(n):
        a = i / n * math.tau + rnd.uniform(-0.3, 0.3)
        r = rnd.uniform(120, 460)
        out.append({"type": "floating_rock", "c": [round(math.cos(a) * r, 1), round(math.sin(a) * r, 1)],
                    "h": round(rnd.uniform(16, 44), 1), "s": round(rnd.uniform(0.8, 1.6), 2)})
    return out


def region_layout(pid, rid, cfg, auto=None):
    """auto: {map: ramps} from auto_ramps.py (None: the stored file)."""
    t = TEMPLATES[cfg["template"]]
    r = cfg["rot"]
    mirror = bool(cfg.get("mirror"))
    if cfg.get("no_river"):
        river = {"points": [], "width": 0, "depth": 0, "crossings": []}
    else:
        extra = [t[k] + [k] for k in cfg.get("crossings", [])]
        river = {"points": [tf(p, cfg) for p in t["river"]["points"]], "width": t["river"]["width"], "depth": t["river"]["depth"],
                 "crossings": [tf(c[:2], cfg) + [c[2]] for c in t["river"]["crossings"] + extra]}
    zones = []
    for z in cfg.get("zones", []):
        zz = dict(z, c=tf(z["c"], cfg))
        if "angle" in zz:
            zz["angle"] = round((180 - zz["angle"] if mirror else zz["angle"]) + r, 1)
        zones.append(zz)
    ps = cfg.get("peak_scale", 1.0)
    peaks = [{"c": tf(p["c"], cfg), "r": p["r"], "h": round(p["h"] * ps, 1)} for p in t["peaks"]]
    peaks += [{"c": tf(p["c"], cfg), "r": p["r"], "h": p["h"]} for p in cfg.get("extra_peaks", [])]
    # volcanoes first: creatures of the "volcano" zone gather around the first crater (CreatureSpawner)
    craters = [{"c": tf(c["c"], cfg), "r": c["r"], "depth": c["depth"]} for c in cfg.get("volcanoes", []) + t["craters"] + cfg.get("extra_craters", [])]
    out = {
        "region": rid, "template": cfg["template"], "rot": r, "mirror": mirror,
        "seed": cfg["seed"], "amp": cfg["amp"], "water_level": cfg["water_level"],
        "landing": [0, 0],
        "ocean": {"c": tf(t["ocean"]["c"], cfg), "r": round(t["ocean"]["r"] * cfg.get("ocean_scale", 1.0), 1)},
        "lake": {"c": tf(t["lake"]["c"], cfg), "r": round(t["lake"]["r"] * cfg.get("lake_scale", 1.0), 1)},
        "river": river,
        "cave": {},   # caves and cores stay in the main region
        "craters": craters,
        "peaks": peaks,
        "pois": [{"type": p["type"], "c": tf(p["c"], cfg)} for p in t["pois"]],
        "hazard_zones": zones,
        "dunes": cfg.get("dunes", False),
        "volcano": bool(cfg.get("volcanoes")),
        "tidal_lock": cfg.get("tidal_lock", False),
        "open_sea": cfg.get("open_sea", False),
        "plain": cfg["plain"],
    }
    for key in ("ruins", "horror"):
        if key in cfg:
            out[key] = [dict(x, c=tf(x["c"], cfg)) for x in cfg[key]]
    if cfg.get("floating"):
        out["floating"] = floating(cfg["seed"], cfg["floating"])
    ramps = cfg.get("ramps", []) + (auto_ramps() if auto is None else auto).get(stem(pid, rid), [])
    if ramps:
        out["ramps"] = ramps   # escape ramps, already in world coords (hand-placed, then automatic)
    if out["tidal_lock"]:
        out["sun_az"] = cfg["sun_az"]
        out["tidal_offset"] = cfg.get("tidal_offset", 0.0)
    spec = LANDFORMS.get(pid, {}).get(rid)
    if spec:   # v4.2
        ctx = {"landing": [0, 0], "cave": None, "ocean": dict(t["ocean"], r=t["ocean"]["r"] * cfg.get("ocean_scale", 1.0)),
               "lake": dict(t["lake"], r=t["lake"]["r"] * cfg.get("lake_scale", 1.0)),
               "rivers": [] if cfg.get("no_river") else [(t["river"]["points"], t["river"]["width"] * 3.0)],
               "craters": cfg.get("volcanoes", []) + t["craters"] + cfg.get("extra_craters", []),
               "pois": [p["c"] for p in t["pois"]], "zones": cfg.get("zones", []),
               "avoid": [(x["c"], 30.0) for k in ("ruins", "horror") for x in cfg.get(k, [])]}
        out.update(lf.transform(lf.generate(spec, cfg["seed"], ctx), lambda p: tf(p, cfg), r, mirror))
    return out


def all_layouts(auto=None):
    auto = auto_ramps() if auto is None else auto
    return {pid: {rid: region_layout(pid, rid, cfg, auto) for rid, cfg in regs.items()} for pid, regs in REGIONS.items()}


def stem(pid, rid):
    return f"{pid}__{rid}"


def save(pid, rid, L, res):
    name = stem(pid, rid)
    bp.OUT.mkdir(parents=True, exist_ok=True)
    (bp.OUT / f"{name}_h.bin").write_bytes(res["h16"].astype("<f2").tobytes())
    (bp.OUT / f"{name}_biome.bin").write_bytes(res["biome"].tobytes())
    bp.write_png(bp.OUT / f"{name}_map.png", bp.colour_map(res, bp.hex_rgb(L["plain"])))
    meta = {"water_level": res["water_level"], "river_line": res["river_line"], "probe": res["probe"], "size": bp.SIZE, "n": bp.N}
    (bp.OUT / f"{name}_meta.json").write_text(json.dumps(meta), encoding="utf-8")


def main(args):
    data = {"world_size": 1536, "resolution": 513, "regions": all_layouts()}
    OUT.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
    print("wrote", OUT)
    for pid, regs in data["regions"].items():
        for rid, L in regs.items():
            if args and pid not in args and f"{pid}:{rid}" not in args:
                continue
            res = bp.bake(pid, L)
            save(pid, rid, L, res)
            water = float(np.mean(res["h"] < L["water_level"]))
            print(f"{pid}:{rid}: h {res['h'].min():.1f}..{res['h'].max():.1f}, water {water:.0%}, river pts {len(res['river_line'])}")


if __name__ == "__main__":
    main(sys.argv[1:])
