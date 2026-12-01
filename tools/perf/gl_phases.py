"""GL shader compiles / program links per phase of a perf probe run (spec v4.2 §8).

Build the shim once:  gcc -shared -fPIC -O2 -o /tmp/glshim.so tools/perf/glshim.c -ldl
Run a probe under it:
  GLSHIM_LOG=/tmp/gl.log xvfb-run -a env LD_PRELOAD=/tmp/glshim.so tools/perf_probe.sh use aether high laser out.jsonl > probe.out
Then:  python3 tools/perf/gl_phases.py /tmp/gl.log probe.out
The probe prints "PROBE_T <phase> <unix ms>" at the start of each phase (load_start, load_end,
first_frames_end, action); every compile / link is counted in the phase it fell in.
"""
import sys


def main(log_path: str, out_path: str) -> None:
    marks = []
    for line in open(out_path, errors="ignore"):
        if line.startswith("PROBE_T"):
            _, name, t = line.split()[:3]
            marks.append((float(t), name))
    marks.sort()
    rows = [line.split() for line in open(log_path) if line.strip()]
    bounds = [(-1.0, "before_load")] + marks + [(float("inf"), "end")]
    print("%-20s %8s %10s %8s %10s" % ("phase", "links", "link ms", "compiles", "compile ms"))
    for i in range(len(bounds) - 1):
        lo, name = bounds[i]
        hi = bounds[i + 1][0]
        sel = [r for r in rows if lo <= float(r[1]) < hi]
        links = [float(r[2]) for r in sel if r[0] == "L"]
        comps = [float(r[2]) for r in sel if r[0] == "C"]
        print("%-20s %8d %10.0f %8d %10.0f" % (name, len(links), sum(links), len(comps), sum(comps)))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    main(sys.argv[1], sys.argv[2])
