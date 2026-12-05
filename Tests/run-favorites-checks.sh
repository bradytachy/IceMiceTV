#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
  ""|--live) ;;
  *) echo "Usage: $0 [--live]" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/icemicetv-favorites-check.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
check() {
  local test="$1"
  shift
  xcrun swiftc -swift-version 5 -module-cache-path "$work/modules" "$@" "Tests/$test.swift" -o "$work/$test"
  "$work/$test"
}
model=(Sources/GameSheetScores.swift Sources/GameSheetFinals.swift Sources/ScoreFavorites.swift)
search=(Sources/GameSheetTeamSearch.swift)
catalog=(Sources/GameSheetTeamCatalog.swift)
providers=(Sources/GameSheetTeamSchedule.swift Sources/CrossbarSchedule.swift Sources/RinkChooser.swift
           Sources/ScheduledRinkResolver.swift Sources/WatchScheduleLookup.swift)
editor=("${model[@]}" "${providers[@]}" "${search[@]}" "${catalog[@]}" Sources/GameSheetFavoriteFinder.swift Sources/GameSheetGoalies.swift Sources/FavoriteScoresView.swift)
check CompetitionGoalieChecks "${editor[@]}"
check ScoreFavoritesChecks "${model[@]}"
check GameSheetTeamSearchChecks Sources/GameSheetFinals.swift "${search[@]}"
check GameSheetTeamCatalogChecks "${catalog[@]}"
check GameSheetFavoriteFinderChecks "${editor[@]}"
check FavoriteScoresViewChecks "${editor[@]}"
check ScoresNavigationChecks "${editor[@]}" Sources/RinkScores.swift Sources/ScoresView.swift
# Bundle.main resolves a standalone test executable's resources beside the binary.
test_cache="$work/test-home/Library/Caches/IceMiceTV/GameSheet"
mkdir -p "$work/data" "$work/test-home/Library/Preferences" "$test_cache"
date +%s > "$test_cache/last-check"
cp Tests/fixtures/favorite-finder-journey.json "$work/data/gamesheet-teams.json"
CFFIXED_USER_HOME="$work/test-home" check FavoriteFinderJourneyChecks "${editor[@]}" Sources/RinkScores.swift Sources/ScoresView.swift
node Tests/GuideChecks.cjs
if [[ "${1:-}" == --live ]]; then
  check NextGameScoresSmoke "${model[@]}" "${providers[@]}"
  check LiveFavoriteScoresChecks "${model[@]}"
  check LiveFinderSmoke "${model[@]}" "${search[@]}"
fi
