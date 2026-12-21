#!/usr/bin/env bash
# Watches a UI test run's log for the app not going idle, and samples the app's process while it
# doesn't, so a stall on CI leaves its main thread's stacks behind (docs/testing.md, "Known
# flakes": Settings keeping the app busy as it opens). Run it in the background beside the tests.
#   scripts/watch-ui-stalls.sh <test log> <output folder>
# A stall is XCTest's "Wait for … to idle" step being the log's last line for STALL_SECONDS: a
# step normally ends in a second or two. Each stall is sampled at most once a minute, and the
# run at most MAX_SAMPLES times, so a run full of slow steps doesn't spend its time sampling.
set -uo pipefail
log=${1:?usage: scripts/watch-ui-stalls.sh <test log> <output folder>}
out=${2:?usage: scripts/watch-ui-stalls.sh <test log> <output folder>}
STALL_SECONDS=${STALL_SECONDS:-15}
MAX_SAMPLES=${MAX_SAMPLES:-3}
APP=${APP:-Terminator}

taken=0
last=0
while [ "$taken" -lt "$MAX_SAMPLES" ]; do
  sleep 5
  [ -f "$log" ] || continue
  now=$(date +%s)
  quiet=$(( now - $(stat -f %m "$log") ))
  [ "$quiet" -ge "$STALL_SECONDS" ] || continue
  [ $(( now - last )) -ge 60 ] || continue
  tail -n 1 "$log" | grep -q "to idle" || continue
  pid=$(pgrep -x "$APP" | tail -n 1)
  [ -n "$pid" ] || continue
  mkdir -p "$out"
  file="$out/stall-$(date +%H%M%S).txt"
  {
    echo "The app ($pid) not idle for ${quiet}s, at:"
    tail -n 20 "$log"
    echo
  } > "$file"
  # 10 seconds of the app's threads; sample needs no root for a process of the same user.
  sample "$pid" 10 -file "$file.sample" > /dev/null 2>&1
  cat "$file.sample" >> "$file" 2>/dev/null && rm -f "$file.sample"
  echo "::warning::The app didn't go idle for ${quiet}s: sampled into $file"
  taken=$(( taken + 1 ))
  last=$now
done
