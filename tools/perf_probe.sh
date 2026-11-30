#!/usr/bin/env bash
# Runs game/tools/perf_probe.gd in a real render (xvfb + OpenGL 3), with every shader cache off so each
# run compiles its shaders like a fresh web session does (spec v4.2 §8). Results are appended to OUT.
#   tools/perf_probe.sh load <planet[,planet..]> <low|high> [repeats] OUT.jsonl
#   tools/perf_probe.sh use <planet> <low|high> <laser|capture|scanner|terminal|warp> OUT.jsonl
#   HEADLESS=1 tools/perf_probe.sh load ...   (the dummy renderer: CPU work only)
set -euo pipefail
cd "$(dirname "$0")/.."
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
rm -rf "$DATA/godot/app_userdata/EXO-LENS ARCADIA/shader_cache"
export MESA_SHADER_CACHE_DISABLE=true
OUT="${@: -1}"
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
ARGS=("${@:1:$#-1}" "$OUT")
if [[ "${HEADLESS:-0}" == "1" ]]; then
  exec tools/godot.sh --headless --path game -s res://tools/perf_probe.gd -- "${ARGS[@]}"
fi
exec xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/perf_probe.gd -- "${ARGS[@]}"
