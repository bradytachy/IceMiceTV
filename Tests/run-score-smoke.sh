#!/bin/bash
# Run without arguments for a live check, or pass --fixture for an offline check.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/icemicetv-score-smoke.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun swiftc -swift-version 5 -module-cache-path "$work/modules" \
  Sources/GameSheetScores.swift Sources/GameSheetFinals.swift Sources/RinkChooser.swift Sources/RinkScores.swift \
  Tests/LiveScoresSmoke.swift -o "$work/check-scores"
if [[ $# -gt 0 ]]; then
  [[ $# -eq 1 && "$1" == "--fixture" ]] || { echo 'Usage: Tests/run-score-smoke.sh [--fixture]' >&2; exit 1; }
  "$work/check-scores" --fixture
else
  scoreboard=0
  widget=0
  "$work/check-scores" --scoreboard || scoreboard=$?
  "$work/check-scores" --widget || widget=$?
  if (( scoreboard != 0 || widget != 0 )); then
    echo "Live checks incomplete (scoreboard $scoreboard, widget $widget). 0=passed, 2=connection or WebKit, 3=unexpected data, 4=no matching final." >&2
    exit 1
  fi
  echo "PASS: Both live GameSheet paths returned team results."
fi
