#!/usr/bin/env bash
# install-autoload.sh — copy godot_pack_channel.gd into a target Godot project.
#
# Copies the autoload to <TARGET>/addons/godot_pack/ and prints the exact
# project.godot line the user needs to add to register it. Does NOT auto-patch
# project.godot — manual registration is safer and more predictable than
# sed/awk against Godot's custom INI-ish format, and the user can see what
# they're agreeing to.

set -eu

GODOT_PACK_RUN_DIR="$(cd "$(dirname "$0")" && pwd)"
AUTOLOAD_SRC="$GODOT_PACK_RUN_DIR/test-fixture/autoloads/godot_pack_channel.gd"

if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  cat <<USAGE
Usage: install-autoload.sh TARGET_PROJECT_DIR

Copies godot_pack_channel.gd into TARGET_PROJECT_DIR/addons/godot_pack/
and prints the autoload registration line to add to project.godot.

Example:
  bash install-autoload.sh ~/my-godot-project
USAGE
  exit 1
fi

TARGET="$1"
TARGET_PROJECT_GODOT="$TARGET/project.godot"
TARGET_AUTOLOAD_DIR="$TARGET/addons/godot_pack"
TARGET_AUTOLOAD_FILE="$TARGET_AUTOLOAD_DIR/godot_pack_channel.gd"

if [ ! -f "$TARGET_PROJECT_GODOT" ]; then
  echo "Error: $TARGET is not a Godot project (no project.godot found)" >&2
  exit 1
fi

if [ ! -f "$AUTOLOAD_SRC" ]; then
  echo "Error: godot_pack_channel.gd not found at $AUTOLOAD_SRC" >&2
  echo "       (expected it to live alongside this install script)" >&2
  exit 1
fi

mkdir -p "$TARGET_AUTOLOAD_DIR"
cp "$AUTOLOAD_SRC" "$TARGET_AUTOLOAD_FILE"
echo "Installed: $TARGET_AUTOLOAD_FILE"
echo ""

if grep -q 'res://addons/godot_pack/godot_pack_channel.gd' "$TARGET_PROJECT_GODOT"; then
  echo "Autoload is already registered in project.godot. Done."
  exit 0
fi

cat <<INSTRUCTIONS
Autoload file is in place. Now register it in project.godot.

Add this line under the [autoload] section:

  GodotPackChannel="*res://addons/godot_pack/godot_pack_channel.gd"

If project.godot has no [autoload] section yet, add this whole block:

  [autoload]

  GodotPackChannel="*res://addons/godot_pack/godot_pack_channel.gd"

The leading * makes it a singleton (loaded globally on every scene).

After editing, verify:
  godot-pack-run launch --project $TARGET

The "ready" marker should print within ~2 seconds.
INSTRUCTIONS
