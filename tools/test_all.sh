#!/usr/bin/env bash
# The whole Godot test suite over several processes at once (each with its own user:// folder):
#   tools/test_all.sh [processes, default 4] [log folder, default a temp folder]
# The files are shared out by the seconds they took in the last run (tools/.test_times, git-ignored; a file
# not in it counts as 5 s), the longest first, each to the process with the least so far. Prints every
# failure and the total; exit 1 when a test failed or a process ended without its result line.
# HEAVY=<wrapper>: a command each process runs under (a machine shared with other jobs).
set -uo pipefail
cd "$(dirname "$0")/.."
N="${1:-4}"
OUT="${2:-$(mktemp -d)}"
TIMES="$PWD/tools/.test_times"
mkdir -p "$OUT"
rm -f "$OUT"/shard_*.log "$OUT"/shard_*.txt
tools/godot.sh --headless --path game --import > "$OUT/import.log" 2>&1 || true
python3 - "$N" "$TIMES" "$OUT" <<'PY'
import glob, os, sys
n, times, out = int(sys.argv[1]), sys.argv[2], sys.argv[3]
took = {}
if os.path.exists(times):
    for line in open(times):
        name, sec = line.split()
        took[name] = float(sec)
files = sorted(os.path.basename(p) for p in glob.glob("game/tests/test_*.gd"))
files = [f for f in files if f not in ("test_case.gd", "test_logger.gd")]
files.sort(key=lambda f: -took.get(f, 5.0))
shards = [[0.0, []] for _ in range(n)]
for f in files:
    s = min(shards, key=lambda s: s[0])
    s[0] += took.get(f, 5.0)
    s[1].append(f)
for i, (_, names) in enumerate(shards):
    open(f"{out}/shard_{i}.txt", "w").write(",".join(names))
PY
for i in $(seq 0 $((N - 1))); do
  mkdir -p "$OUT/data_$i"
  XDG_DATA_HOME="$OUT/data_$i" TEST_TIMES=1 ${HEAVY:-} tools/godot.sh --headless --path game -s res://tests/run_tests.gd -- "$(cat "$OUT/shard_$i.txt")" > "$OUT/shard_$i.log" 2>&1 &
done
wait
cat "$OUT"/shard_*.log | sed -n 's/^TIME //p' > "$OUT/times"
[ -s "$OUT/times" ] && cp "$OUT/times" "$TIMES"
grep -h -A12 '^FAIL \|^LOAD FAIL ' "$OUT"/shard_*.log | grep -v '^TIME \|^TESTS ' || true
passed=0; bad=0
for i in $(seq 0 $((N - 1))); do
  line=$(grep '^TESTS ' "$OUT/shard_$i.log" | tail -1)
  case "$line" in
    "TESTS PASSED "*) passed=$((passed + ${line##* })) ;;
    "TESTS FAILED "*) bad=$((bad + $(echo "$line" | awk '{print $3}'))); passed=$((passed + $(echo "$line" | tr -dc '0-9 ' | awk '{print $2}'))) ;;
    *) echo "shard $i ended without a result ($OUT/shard_$i.log)"; bad=$((bad + 1)) ;;
  esac
done
echo "TOTAL passed $passed, failed $bad (logs: $OUT)"
[ "$bad" -eq 0 ]
