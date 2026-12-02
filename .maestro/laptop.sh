#!/usr/bin/env bash
# The runner's fake laptop between Maestro flows (omashu-dev.ts's DEV_CONTROL door, 127.0.0.1 only). Usage:
#   .maestro/laptop.sh state | reset | swaps-at-least <n>
set -euo pipefail
C="${CONTROL:-http://127.0.0.1:47881}"
case "${1:-}" in
  state) curl -sS --fail-with-body "$C/state"; echo ;;
  reset) curl -sS --fail-with-body -X POST "$C/set" -d '{"ah":true,"win":"improved","typing":false}'; echo ;;
  swaps-at-least)
    n=$(curl -sS --fail-with-body "$C/state" | jq .swaps)
    echo "swaps: $n"; [ "$n" -ge "$2" ] ;;
  *) echo "unknown command: ${1:-}"; exit 2 ;;
esac
