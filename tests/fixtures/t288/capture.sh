#!/usr/bin/env bash
# Capture one unchanged official gate; no network upload from this script.
set -euo pipefail
out=$1
interval=$2
shift 2
test "$#" -gt 0
[[ "$interval" =~ ^[1-9][0-9]*$ ]]
mkdir -p "$out/samples"
test ! -e "$out/command.log"
printf '%q ' "$@" > "$out/command.txt"
printf '\n' >> "$out/command.txt"
sample() {
  local stamp
  stamp=$(date -u +%Y%m%dT%H%M%S.%NZ)
  {
    date -u +%FT%TZ
    free -h
    df -h .
    cat /proc/loadavg
    for f in /sys/fs/cgroup/memory.current /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory.events; do
      if [ -r "$f" ]; then printf '%s\n' "$f"; cat "$f"; fi
    done
    printf '\nLast output (up to 60 lines / 16 KiB):\n'
    tail -n 60 "$out/command.log" | tail -c 16384
  } > "$out/samples/$stamp.txt" 2>&1
}
: > "$out/command.log"
sample || true
(
  trap 'if [ -n "$sleeper" ]; then kill "$sleeper" 2>/dev/null || true; fi; exit 0' TERM INT
  sleeper=''
  while :; do
    sleep "$interval" & sleeper=$!
    wait "$sleeper" || exit 0
    sleeper=''
    sample || true
  done
) > /dev/null 2>&1 &
sampler=$!
stop_sampler() {
  kill "$sampler" 2>/dev/null || true
  wait "$sampler" 2>/dev/null || true
}
trap stop_sampler EXIT
set +e
"$@" 2>&1 | tee "$out/command.log"
codes=("${PIPESTATUS[@]}")
set -e
printf 'command=%s\ntee=%s\n' "${codes[0]}" "${codes[1]}" > "$out/status.txt"
stop_sampler
trap - EXIT
sample || true
# Keep the first error with surrounding context, or report that none was found.
sed -E 's/\x1B\[[0-?]*[ -\/]*[@-~]//g' "$out/command.log" | awk 'BEGIN{n=0; found=0} !found && /(^|[[:space:]])error(\[[^]]+\])?:|(^|[[:space:]])FAIL[[:space:]]/ {found=1;n=9} n>0 {print; n--} END {if(!found) print "No concrete error line detected; inspect command.log and status.txt."}' > "$out/error-summary.txt" || true
if [ "${codes[0]}" -ne 0 ]; then exit "${codes[0]}"; fi
exit "${codes[1]}"
