#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  checkpoint)
    printf 'T283 PROBE: phase one completed\n'
    ;;
  failure)
    printf 'T283 PROBE: failure phase started\n'
    sleep 12
    printf 'error: intentional diagnostic probe at probe-fixture.rs:17:5\n' >&2
    exit 42
    ;;
  *) exit 64 ;;
esac
