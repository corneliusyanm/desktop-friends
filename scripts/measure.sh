#!/bin/bash
# Measures the app's CPU and memory with the dog held in one state. Each case shows the dog
# on screen. Build first with `make measure-build` (optimized, still reads DF_* switches).
# Usage: scripts/measure.sh [seconds per case]
#
# CPU: average of `top` samples (2 s apart) after a 6 s warm-up.
# Memory: physical footprint from `footprint`, the number Activity Monitor shows as Memory.
# Not included: WindowServer's work to composite the overlay.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BIN="$ROOT/build/DesktopFriends.app/Contents/MacOS/DesktopFriends"
SECS=${1:-20}

measure() {
  local label=$1; shift
  env "$@" DF_AUTOQUIT_SECONDS=$((SECS + 10)) "$BIN" >/dev/null 2>&1 &
  local pid=$!
  sleep 6
  local cpu
  cpu=$(top -l $((SECS / 2 + 1)) -s 2 -pid "$pid" -stats pid,cpu 2>/dev/null \
    | awk -v p="$pid" '$1 == p { print $2 }' | tail -n +2 \
    | awk '{ s += $1; n++; if ($1 > m) m = $1 } END { if (n) printf "%.1f%% avg, %.1f%% peak", s / n, m }')
  local mem
  mem=$(footprint "$pid" 2>/dev/null | grep -o 'Footprint: [0-9.]* [KMG]*B' | head -1 || true)
  printf "%-26s CPU %-26s %s\n" "$label" "$cpu" "$mem"
  wait "$pid" 2>/dev/null || true
}

echo "Desktop Friends, three dogs, $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string)"
measure "walking (30 fps)" DF_FORCE_STATE=wander
measure "idle (15 fps)" DF_FORCE_STATE=idle
measure "sitting (15 fps)" DF_FORCE_STATE=sit
measure "lying (10 fps)" DF_FORCE_STATE=lie
measure "sleeping (6 fps)" DF_FORCE_STATE=sleep
