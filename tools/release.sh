#!/usr/bin/env bash
# Publish a GitHub release for the version in VERSION, once (CI, on main).
# Attaches build/web as a zip; notes from docs/releases/v<version>.md (or generated).
set -euo pipefail
cd "$(dirname "$0")/.."
VER="v$(tr -d '[:space:]' < VERSION)"
if gh release view "$VER" >/dev/null 2>&1; then
  echo "$VER is already released"
  exit 0
fi
ZIP="exolens-web-$VER.zip"
(cd build/web && zip -qr "../../$ZIP" .)
NOTES="docs/releases/$VER.md"
if [[ -f "$NOTES" ]]; then
  gh release create "$VER" "$ZIP" --target "${GITHUB_SHA:-$(git rev-parse HEAD)}" --title "EXO-LENS ARCADIA $VER" --notes-file "$NOTES"
else
  gh release create "$VER" "$ZIP" --target "${GITHUB_SHA:-$(git rev-parse HEAD)}" --title "EXO-LENS ARCADIA $VER" --generate-notes
fi
echo "released $VER"
