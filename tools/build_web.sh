#!/usr/bin/env bash
# Build the web (WebGL 2) version into build/web/.
# Requires Godot 4.7.2 + web export templates (see README). Optional: PRETENDARD_DIR to re-subset fonts.
#   index.pck         preset "Web": desktop textures (S3TC/BPTC), with index.html/js/wasm
#   index.mobile.pck  preset "Web Mobile": phone textures (ETC2/ASTC), large ones one mip level smaller
# then tools/web/finish_web.py splits each into a core pack and add-ons (a planet, a creature, a sky ...,
# by the groups tools/pack_groups.gd reads from the game's data), gzips them and the engine, adds the
# build version, the service worker, manifest and icons, and checks what ships (nothing lost, every
# planet has all it needs, formats, sizes, same build).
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
tools/godot.sh --headless --path game -s res://tools/pack_groups.gd -- "$PWD/build/pack_groups.json"
python3 tools/web/finish_web.py build/web build/pack_groups.json
ls -la build/web
