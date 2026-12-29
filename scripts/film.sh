#!/bin/bash
# Films a pet with the app's own renderer. Usage: scripts/film.sh <pet> <out.mp4> <states> [zoom] [WxH points] [start x] [lower]
# Example: scripts/film.sh corgi2 walk.mp4 "walk@-0.2:4" 2 600x300 -0.6
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
SIZE=${5:-600x300}; W=${SIZE%x*}; H=${SIZE#*x}
DF_RESOURCES="$ROOT/Resources" DF_PET=$1 DF_SNAPSHOT="$TMP" DF_MOVIE=$3 DF_MOVIE_ZOOM=${4:-2} DF_MOVIE_SIZE=$SIZE DF_MOVIE_X=${6:-0} DF_MOVIE_LOWER=${7:-0} \
  "$ROOT/.build/debug/DesktopFriends" 2>&1 | grep -v "^$" | tail -1
ffmpeg -y -loglevel error -f lavfi -i "color=0xC3D0DC:s=$((W*2))x$((H*2)):r=30" \
  -framerate 30 -i "$TMP/f%05d.png" -filter_complex "[0][1]overlay=shortest=1,format=yuv420p" -r 30 -c:v libx264 -crf 20 -movflags +faststart "$2"
