#!/bin/bash
# Converts every source model into Resources/Models/<name>/ (model.json + model.bin)
# with headless Blender.
# Usage: tools/convert_all.sh            (uses /Applications/Blender.app)
#        BLENDER=/path/to/Blender tools/convert_all.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BLENDER=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
SRC="$ROOT/assets-src/quaternius-ultimate-animals"

convert() {  # convert <source file> <output folder name> [extra args...]
  local input=$1 name=$2; shift 2
  rm -rf "$ROOT/Resources/Models/$name"
  "$BLENDER" -b --factory-startup -noaudio --python "$ROOT/tools/convert_pet.py" -- \
    --input "$input" --out-dir "$ROOT/Resources/Models/$name" "$@" 2>&1 | grep "convert_pet"
}

# One base model. The breeds are recolors of it (see Resources/Pets/*/pet.json).
# Smooth shading plus one subdivision level: the "smooth and round" look (status item 5C).
convert "$SRC/ShibaInu.glb" quaternius-shiba --smooth --subdivide 1
