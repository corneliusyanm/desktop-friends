#!/bin/bash
# Renders the raw frames of every sticker: render.sh <resources> <out folder>
# Each line: name, turn toward the viewer (radians; -1.57 faces you), seconds, zoom, x shift
set -e
cd "$(dirname "$0")/../.."
one() {
  rm -rf "${2:?}/$3"; mkdir -p "$2/$3"
  DF_MOVIE_PLAIN=1 DF_RESOURCES=$1 DF_PET=sticker DF_SNAPSHOT=$2/$3 DF_MOVIE="$3@$4:$5" DF_MOVIE_ZOOM=$6 DF_MOVIE_X=${7:-0} \
    DF_MOVIE_SIZE=360x360 DF_MOVIE_LOWER=30 .build/debug/DesktopFriends >/dev/null 2>&1 || echo "failed: $3"
}
while read -r name yaw seconds zoom x; do
  [ -z "$name" ] && continue
  if [ -n "$ONLY" ] && [[ " $ONLY " != *" $name "* ]]; then continue; fi
  one "$1" "$2" "$name" "$yaw" "$seconds" "$zoom" "$x" &
  while [ "$(jobs -r | wc -l)" -ge 5 ]; do sleep 0.1; done
done <<'L'
hi -1.50 2.0 2.35
love -1.52 1.6 2.35
laugh -1.10 1.2 2.4
wiggle 1.25 1.2 2.3
cry -1.52 2.4 2.35
angry -1.52 1.2 2.35
shock -1.50 1.8 2.2
judge -1.50 3.2 2.35
sulk 1.30 3.6 2.35
please -1.48 1.6 2.35
what -1.50 2.8 2.35
lick -1.54 1.2 2.35
ok -1.48 1.6 2.35
blep -1.55 3.0 2.35
faint -1.45 2.6 2.1
lazy -1.35 3.6 2.6
sleep -0.80 3.2 2.6
omw -0.45 0.8667 2.2
dance -1.40 1.6 2.3
L
wait
