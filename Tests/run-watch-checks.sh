#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# == 1 && "$1" != --live ) ]]; then
  echo "Usage: $0 [--live]" >&2
  exit 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/icemicetv-watch-check.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
model=(Sources/GameSheetScores.swift Sources/GameSheetFinals.swift Sources/ScoreFavorites.swift)
schedule=("${model[@]}" Sources/GameSheetTeamSchedule.swift)
club=("${schedule[@]}" Sources/CrossbarSchedule.swift)
picker=(Sources/RinkChooser.swift Sources/WatchTeamShortcuts.swift)
resolver=(Sources/ScheduledRinkResolver.swift)
providers=("${club[@]}" Sources/RinkChooser.swift "${resolver[@]}" Sources/WatchScheduleLookup.swift)
editor=("${providers[@]}" Sources/GameSheetTeamSearch.swift Sources/GameSheetTeamCatalog.swift
        Sources/GameSheetFavoriteFinder.swift Sources/GameSheetGoalies.swift Sources/FavoriteScoresView.swift)
build_check() {
  local test="$1"
  shift
  xcrun swiftc -swift-version 5 -module-cache-path "$work/modules" "$@" "Tests/$test.swift" -o "$work/$test"
}
check() {
  build_check "$@"
  "$work/$1"
}

check GameSheetTeamScheduleChecks "${schedule[@]}"
check CrossbarScheduleChecks "${club[@]}"
check ScheduledRinkResolverChecks Sources/RinkChooser.swift "${resolver[@]}"
check RinkChooserChecks Sources/RinkChooser.swift
check WatchTeamShortcutsChecks "${model[@]}" "${picker[@]}"
check WatchLayoutChecks Sources/WatchBoard.swift Sources/WatchPane.swift
check WatchScheduleJourneyChecks "${providers[@]}" Sources/WatchTeamShortcuts.swift
check ScoreFavoritesChecks "${model[@]}"
check FavoriteScoresViewChecks "${editor[@]}"

if [[ ${1:-} == --live ]]; then
  build_check LiveTeamScheduleChecks "${schedule[@]}"
  "$work/LiveTeamScheduleChecks" 2026-12-05T21:19:00Z 17096:604602 16881:602127 16881:602129
  build_check LiveCrossbarScheduleChecks "${club[@]}"
  "$work/LiveCrossbarScheduleChecks" America/Chicago \
    https://www.shawhockey.org/team/255707/games https://www.shawhockey.org/team/255714/games
fi
