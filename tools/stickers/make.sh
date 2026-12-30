#!/bin/bash
# Builds the WhatsApp sticker pack of the Corgi: tools/stickers/make.sh  ->  stickers/Byul-the-Corgi.wastickers
# Needs `make dog-corgi` once (build/corgi-mesh.npz), a debug build of the app, and the webp tools (brew install webp).
set -e
cd "$(dirname "$0")/../.."
work=$PWD/build/stickers; out=$PWD/stickers; res=$work/res
mkdir -p "$res/Pets/sticker" "$work/raw" "$work/png" "$out"
python3 - "$res" <<'P'
import json, re, sys
d = json.load(open("Resources/Pets/corgi/pet.json")); names = re.findall(r'\("(\w+)", st_\w+, ', open("tools/stickers/poses.py").read())
d["id"] = d["model"] = "sticker"; d["quirks"] = []; d["sizes"] = {"Head": 1.28}                       # a slightly bigger head reads better when small
d["states"] = {k: {"clip": names[0]} for k in d["states"] if k != "pant"} | {n: {"clip": n} for n in names}
json.dump(d, open(sys.argv[1] + "/Pets/sticker/pet.json", "w"), indent=1)
P
CLIPS=$PWD/tools/stickers/poses.py DOG=corgi blender -b --factory-startup -noaudio --python-exit-code 1 --python tools/dogs/motion.py -- "$PWD/build/corgi-mesh.npz" "$res/Models/sticker" > "$work/motion.log" 2>&1 &
swiftc -O tools/stickers/sticker.swift -o "$work/sticker" &
swift build > "$work/build.log" 2>&1
wait
tools/stickers/render.sh "$res" "$work/raw"
for d in "$work"/raw/*/; do n=$(basename "$d"); rm -rf "${work:?}/png/$n"; "$work/sticker" "$work/raw" "$work/png" "$n" > /dev/null & done; wait
tools/stickers/pack.sh "$work/png" "$out"
