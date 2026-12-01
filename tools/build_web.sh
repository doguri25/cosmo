#!/usr/bin/env bash
# Build the web (WebGL 2) version into build/web/.
# Requires Godot 4.7.2 + web export templates (see README). Optional: PRETENDARD_DIR to re-subset fonts.
#   index.pck         preset "Web": desktop textures (S3TC/BPTC), with index.html/js/wasm
#   index.mobile.pck  preset "Web Mobile": phone textures (ETC2/ASTC), large ones one mip level smaller
# then tools/web/finish_web.py adds the build version, the service worker, manifest and icons, and
# checks both packs (formats, sizes, same build).
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${PRETENDARD_DIR:-}" ]]; then
  python3 tools/font/subset_font.py "$PRETENDARD_DIR" game/assets/fonts
fi
tools/godot.sh --headless --path game --import
rm -rf build/web
mkdir -p build/web
tools/godot.sh --headless --path game --export-release "Web" ../build/web/index.html
tools/godot.sh --headless --path game --export-pack "Web Mobile" ../build/web/index.mobile.pck
python3 tools/web/finish_web.py build/web
ls -la build/web
