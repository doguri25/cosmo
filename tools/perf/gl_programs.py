"""Which GL programs a perf probe run compiled, per phase, by material and specialization (spec v4.2 §8, T7b).

Needs the shim's sources (GLSHIM_DUMP) next to its log (tools/perf/glshim.c):
  GLSHIM_LOG=gl.log GLSHIM_DUMP=dump/ LD_PRELOAD=glshim.so tools/perf_probe.sh load novaterra high 1 out.jsonl > probe.out
  python3 tools/perf/gl_programs.py gl.log probe.out dump/ [--detail PHASE] [--vs OTHER_GL_LOG]

Phases are the probe's "PROBE_T <name> <unix ms>" stamps plus the loading stages' own stamps
("stages[].t" in the PERF_LOAD line). For each phase: the programs linked, grouped by kind (scene
material, canvas, sky, other), and per material its specializations (the #define lines Godot puts
in front of a scene shader: which lights, fog, radiance map, shadow splits, base / additive pass) and
variants (colour, depth, instancing). --vs: also lists the programs of this run that the other run
never linked (e.g. what a title-screen warm-up compiled that the world did not reuse).
"""
import hashlib
import json
import os
import re
import sys
from collections import Counter, defaultdict

SKIP_SPEC = {"USE_GLES_OVER_GL", "USE_HALF2FLOAT", "MATERIAL_UNIFORMS_USED", "VERTEX_CODE_USED", "FRAGMENT_CODE_USED"}
SPEC_SHORT = {"DISABLE_LIGHTMAP": "", "DISABLE_LIGHT_AREA": "", "DISABLE_REFLECTION_PROBE": "",
              "DISABLE_LIGHT_DIRECTIONAL": "-dir", "DISABLE_LIGHT_OMNI": "-omni", "DISABLE_LIGHT_SPOT": "-spot",
              "DISABLE_FOG": "-fog", "USE_RADIANCE_MAP": "rad", "BASE_PASS": "base", "USE_ADDITIVE_LIGHTING": "add",
              "APPLY_TONEMAPPING": "tonemap", "SHADOW_MODE_PCF_5": "pcf5", "SHADOW_MODE_PCF_13": "pcf13",
              "LIGHT_USE_PSSM2": "pssm2", "LIGHT_USE_PSSM4": "pssm4", "LIGHT_USE_PSSM_BLEND": "blend",
              "ADDITIVE_OMNI": "+omni", "ADDITIVE_SPOT": "+spot", "USE_DEPTH_FOG": "dfog"}
VARIANT = re.compile(r"^#define (MODE_\w+|USE_INSTANCING|RENDER_SHADOWS\w*|USE_MULTIVIEW|USE_SKELETON\w*|USE_BLEND_SHAPES)\s*$")

_src = {}


def source(dump: str, h: str) -> str:
    if h not in _src:
        p = os.path.join(dump, h + ".glsl")
        _src[h] = open(p, errors="ignore").read() if os.path.exists(p) else ""
    return _src[h]


def describe(dump: str, shaders: list) -> dict:
    srcs = [source(dump, h) for h in shaders]
    fs = next((s for s in srcs if "gl_Position" not in s), srcs[-1] if srcs else "")
    vs = next((s for s in srcs if "gl_Position" in s), "")
    out = {"kind": "other", "mat": "?", "label": "", "spec": "", "variant": ""}
    if not fs:
        return out
    lines = fs.split("\n")
    if "MAX_ROUGHNESS_LOD" in fs:
        out["kind"] = "scene"
        spec = []
        for ln in lines[1:]:
            if ln.startswith("#define MAX_GLOBAL_SHADER_UNIFORMS"):
                break
            if ln.startswith("#define "):
                name = ln.split()[1]
                if name not in SKIP_SPEC:
                    short = SPEC_SHORT.get(name, name)
                    if short:
                        spec.append(short)
        out["spec"] = " ".join(spec)
        out["variant"] = " ".join(ln.split()[1] for ln in lines if VARIANT.match(ln)) or "color"
    elif "canvas" in fs.lower() and "MAX_LIGHTS" in fs:
        out["kind"] = "canvas"
    elif "radiance" in fs.lower() and ("sky" in fs.lower()):
        out["kind"] = "sky"
    cut = fs.find("#define samplerExternalOES")
    body = fs[cut:] if cut >= 0 else fs
    vcut = vs.find("#define samplerExternalOES")
    vbody = vs[vcut:] if vcut >= 0 else vs
    out["mat"] = hashlib.md5((body + "|" + vbody).encode()).hexdigest()[:8]
    m = re.search(r"uniform MaterialUniforms \{[^}]*\}", fs)
    if m:
        names = re.findall(r"\bm_(\w+);", m.group(0))
        out["label"] = ",".join(names[:4]) + ("…" if len(names) > 4 else "")
    else:
        u = re.findall(r"^uniform \w+ (?:\w+ )?(\w+);", fs, re.M)
        out["label"] = ",".join(u[:3])
    return out


def phases(out_path: str) -> list:
    marks = []
    for line in open(out_path, errors="ignore"):
        if line.startswith("PROBE_T"):
            _, name, t = line.split()[:3]
            marks.append((float(t), name))
        elif line.startswith("PERF_LOAD") or line.startswith("PERF_USE_RESULT"):
            try:
                d = json.loads(line.split(" ", 1)[1])
            except ValueError:
                continue
            for st in d.get("stages", []):
                if "t" in st:   # the stage ended at t: what follows belongs to the next stage
                    marks.append((float(st["t"]), "after:" + st["name"]))
    marks.sort()
    return [(-1.0, "before_load")] + marks + [(float("inf"), "end")]


def links(log_path: str) -> list:
    rows = []
    for line in open(log_path, errors="ignore"):
        p = line.split()
        if p and p[0] == "L":
            rows.append({"t": float(p[1]), "ms": float(p[2]), "prog": p[3], "shaders": p[4:]})
    return rows


def main(argv: list) -> None:
    if len(argv) < 4:
        print(__doc__)
        sys.exit(2)
    log_path, out_path, dump = argv[1], argv[2], argv[3]
    detail = argv[argv.index("--detail") + 1] if "--detail" in argv else None
    other = argv[argv.index("--vs") + 1] if "--vs" in argv else None
    rows = links(log_path)
    bounds = phases(out_path)
    total = Counter()
    for i in range(len(bounds) - 1):
        lo, name = bounds[i]
        hi = bounds[i + 1][0]
        sel = [r for r in rows if lo <= r["t"] < hi]
        if not sel:
            continue
        kinds = Counter()
        for r in sel:
            r.update(describe(dump, r["shaders"]))
            kinds[r["kind"]] += 1
        total.update(kinds)
        print("%-26s %4d programs (%s), link %.0f ms" % (name, len(sel), ", ".join("%s %d" % kv for kv in sorted(kinds.items())), sum(r["ms"] for r in sel)))
        if detail and (detail == "all" or detail == name):
            by = defaultdict(list)
            for r in sel:
                by[(r["kind"], r["mat"], r["label"])].append(r)
            for (kind, mat, label), rs in sorted(by.items(), key=lambda kv: -len(kv[1])):
                print("    %-6s %s %-40s %2d  %s" % (kind, mat, label[:40], len(rs), "; ".join(sorted(set("%s [%s]" % (x["variant"], x["spec"]) for x in rs)))[:220]))
    print("total %d programs (%s)" % (sum(total.values()), ", ".join("%s %d" % kv for kv in sorted(total.items()))))
    if other:
        mine = {r["prog"] for r in rows}
        theirs = {r["prog"] for r in links(other)}
        print("programs here, never linked in %s: %d; there, never here: %d" % (other, len(mine - theirs), len(theirs - mine)))


if __name__ == "__main__":
    main(sys.argv)
