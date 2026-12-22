#!/bin/bash
# public-check.sh pr <number> <base> <head> | release <version> <zip>
# Optional extra check a maintainer keeps outside this repository. It is off unless this clone has the setting:
#   git config hmunmawi.publicCheck /path/to/check     (an executable; exit 0 = go on, anything else = stop)
# When the setting is there but the check is missing or fails, the merge or release stops.
set -euo pipefail
cd "$(dirname "$0")/.."
check="$(git config --get hmunmawi.publicCheck || true)"
[ -n "$check" ] || exit 0
if [ ! -f "$check" ] || [ ! -x "$check" ]; then
  echo "public-check: hmunmawi.publicCheck is set, but that check is missing or not executable; stopping" >&2
  exit 2
fi
"$check" "$@" || { echo "public-check: the check did not pass; stopping" >&2; exit 1; }
