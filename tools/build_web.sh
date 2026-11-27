#!/usr/bin/env bash
# Build the web (WebGL 2) version into build/web/.
# Requires Godot 4.7.2 + web export templates (see README). Optional: PRETENDARD_DIR to re-subset fonts.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${PRETENDARD_DIR:-}" ]]; then
  python3 tools/font/subset_font.py "$PRETENDARD_DIR" game/assets/fonts
fi
tools/godot.sh --headless --path game --import
mkdir -p build/web
tools/godot.sh --headless --path game --export-release "Web" ../build/web/index.html
ls -la build/web
