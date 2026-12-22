#!/usr/bin/env bash
# Runs game/tools/perf_probe.gd in a real render (xvfb + OpenGL 3), with every shader cache off so each
# run compiles its shaders like a fresh web session does (spec v4.2 §8). Results are appended to OUT.
#   tools/perf_probe.sh load <planet[,planet..]> <low|high> [repeats] OUT.jsonl
#   tools/perf_probe.sh use <planet> <low|high> <laser|capture|scanner|terminal|warp> OUT.jsonl
#   HEADLESS=1 tools/perf_probe.sh load ...   (the dummy renderer: CPU work only)
#   HEADLESS=1 tools/perf_probe.sh scripts <planet> <low|high> OUT.jsonl   (v4.8: each script's ms a frame)
set -euo pipefail
cd "$(dirname "$0")/.."
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
rm -rf "$DATA/godot/app_userdata/EXO-LENS ARCADIA/shader_cache"
# a first session: no terrain AO files from earlier runs (KEEP_CACHE=1: a later session)
[[ "${KEEP_CACHE:-0}" == "1" ]] || rm -rf "$DATA/godot/app_userdata/EXO-LENS ARCADIA/cache"
export MESA_SHADER_CACHE_DISABLE=true
# Godot's own program cache off for the run (override.cfg is read at start-up), so a second load in the
# same run compiles what it must, like the web build (no program binaries in WebGL)
if [[ ! -e game/override.cfg ]]; then
  printf '[rendering]\nshader_compiler/shader_cache/enabled=false\n' > game/override.cfg
  trap 'rm -f game/override.cfg' EXIT
fi
OUT="${@: -1}"
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
ARGS=("${@:1:$#-1}" "$OUT")
if [[ "${HEADLESS:-0}" == "1" ]]; then
  tools/godot.sh --headless --path game -s res://tools/perf_probe.gd -- "${ARGS[@]}"
  exit
fi
xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/perf_probe.gd -- "${ARGS[@]}"
