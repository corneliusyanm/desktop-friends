#!/bin/bash
# Turns the finished PNG frames into WhatsApp stickers and checks them: pack.sh <png folder> <pack folder>
# Rules: 512 x 512 WebP, at most 500 KB and 10 s each, 3 to 30 per pack, all animated, a 96 x 96 icon under 50 KB.
set -e
in=$1; out=$2; names=(hi love laugh wiggle cry angry shock judge sulk please what lick ok blep faint lazy sleep omw dance)
rm -rf "${out:?}/stickers"; mkdir -p "$out/stickers"
one() {
  for q in 82 76 70 63 56 48; do
    img2webp -loop 0 -lossy -q $q -m 4 -d "$(cat "$in/$2/ms.txt")" "$in/$2"/*.png -o "$out/stickers/$1_$2.webp" >/dev/null 2>&1
    [ "$(stat -f %z "$out/stickers/$1_$2.webp")" -le 470000 ] && break
  done
}
i=0; for n in "${names[@]}"; do i=$((i + 1)); one "$(printf %02d $i)" "$n" & while [ "$(jobs -r | wc -l)" -ge 6 ]; do sleep 0.1; done; done; wait

# The pack file for the Sticker Maker apps: a zip with the name, the author, the icon and the stickers.
ffmpeg -y -loglevel error -i "$in/hi/000.png" -vf "crop=452:452:0:24,scale=96:96:flags=lanczos" -frames:v 1 "$out/cover.png"
printf 'Byul the Corgi\n' > "$out/title.txt"; printf 'Desktop Friends\n' > "$out/author.txt"
rm -f "$out/Byul-the-Corgi.wastickers"; (cd "$out" && zip -q -j Byul-the-Corgi.wastickers title.txt author.txt cover.png stickers/*.webp && rm title.txt author.txt)

bad=0
for f in "$out"/stickers/*.webp; do
  info=$(webpinfo "$f"); size=$(stat -f %z "$f"); frames=$(grep -c "Duration:" <<< "$info"); ms=$(grep "Duration:" <<< "$info" | awk '{s += $2} END {print s}')
  ok=yes; grep -q "Canvas size 512 x 512" <<< "$info" && [ "$size" -le 500000 ] && [ "$frames" -gt 1 ] && [ "$ms" -le 10000 ] || { ok=NO; bad=1; }
  printf '%-18s %4d KB  %2d frames  %4.1f s  ok: %s\n' "$(basename "$f")" $((size / 1024)) "$frames" "$(bc <<< "scale=2; $ms / 1000")" "$ok"
done
echo "icon $(sips -g pixelWidth "$out/cover.png" | awk '/pixelWidth/ {print $2}') px, $(stat -f %z "$out/cover.png") B; pack $(ls "$out"/stickers/*.webp | wc -l | tr -d ' ') stickers, $(($(stat -f %z "$out/Byul-the-Corgi.wastickers") / 1024)) KB"
exit $bad
