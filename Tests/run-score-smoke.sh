#!/bin/bash
# Run without arguments for a live check, or pass --fixture for an offline check.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/icemicetv-score-smoke.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
shared=(Sources/GameSheetScores.swift Sources/GameSheetFinals.swift Sources/RinkChooser.swift)
xcrun swiftc -swift-version 5 -module-cache-path "$work/modules" \
  "${shared[@]}" Sources/RinkScores.swift \
  Tests/LiveScoresSmoke.swift -o "$work/check-scores"
xcrun swiftc -swift-version 5 -module-cache-path "$work/modules" \
  "${shared[@]}" Sources/ScoreFavorites.swift Sources/GameSheetTeamSchedule.swift Sources/CrossbarSchedule.swift \
  Sources/ScheduledRinkResolver.swift Sources/WatchScheduleLookup.swift Tests/NextGameScoresSmoke.swift -o "$work/check-next-game"
if [[ $# -gt 0 ]]; then
  [[ $# -eq 1 && "$1" == "--fixture" ]] || { echo 'Usage: Tests/run-score-smoke.sh [--fixture]' >&2; exit 1; }
  "$work/check-scores" --fixture
  "$work/check-next-game" --fixture
else
  scoreboard=0
  widget=0
  next_game=0
  "$work/check-next-game" || next_game=$?
  "$work/check-scores" --scoreboard || scoreboard=$?
  "$work/check-scores" --widget || widget=$?
  if (( next_game != 0 || scoreboard != 0 || widget != 0 )); then
    echo "Live checks incomplete (Next Game $next_game, scoreboard $scoreboard, widget $widget). 0=passed, 1=Next Game lookup failed, 2=connection or WebKit, 3=unexpected data, 4=no matching final." >&2
    exit 1
  fi
  echo "PASS: Both live GameSheet paths returned team results."
fi
