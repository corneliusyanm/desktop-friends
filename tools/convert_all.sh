#!/bin/bash
# Converts every source model into Resources/Pets/<id>/ with headless Blender.
# Usage: tools/convert_all.sh            (uses /Applications/Blender.app)
#        BLENDER=/path/to/Blender tools/convert_all.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BLENDER=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
SRC="$ROOT/assets-src/quaternius-ultimate-animals"

convert() {  # convert <source file> <output folder name> [extra args...]
  local input=$1 name=$2; shift 2
  "$BLENDER" -b --factory-startup -noaudio --python "$ROOT/tools/convert_pet.py" -- \
    --input "$input" \
    --output "$ROOT/Resources/Models/$name/model.usdz" \
    --clips-out "$ROOT/Resources/Models/$name/model.json" "$@" 2>&1 | grep "convert_pet"
}

# One base model for now. The breeds are recolors of it (see Resources/Pets/*/pet.json).
convert "$SRC/ShibaInu.glb" quaternius-shiba
