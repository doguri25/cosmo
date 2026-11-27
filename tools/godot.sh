#!/usr/bin/env bash
# Wrapper around the Godot 4.7.2 binary. Override with GODOT_BIN.
GODOT_BIN="${GODOT_BIN:-/root/tools/Godot_v4.7.2-stable_linux.x86_64}"
exec "$GODOT_BIN" "$@"
