import Foundation

@main struct ScoreLinkChecks {
    static func main() {
        let shared = "https://www.gamesheetinc.com/stats?seasonId=17096-sun-prairie-squirt-a-peewee-a-groundhog-games-tournament-dec-5-6-2026&title=Sun%20Prairie%20-%20Squirt%20A%20%2F%20PeeWee%20A%20Groundhog%20Games%20Tournament%20-%20Dec%205-6%2C%202026"
        precondition(GameSheetScores.pastedLink("  " + shared + "\n") == GameSheetScores.sunPrairie)
        let backUp = GameSheetScores.alternatePage(for: GameSheetScores.sunPrairie)
        precondition(backUp?.absoluteString == shared)
        precondition(GameSheetScores.allowsNavigation(to: backUp!))
        precondition(GameSheetScores.pastedLink("https://gamesheetinc.com/fr/stats?leagueId=317-league")?.path == "/leagues/317/games")
        precondition(GameSheetScores.pastedLink(GameSheetScores.directory.absoluteString) == GameSheetScores.directory)
        for suffix in ["", "/", "/standings", "/schedule", "/scores"] {
            precondition(GameSheetScores.pastedLink("https://gamesheetstats.com/leagues/317" + suffix)?.path == "/leagues/317/games")
        }

        for link in [
            "https://gamesheetstats.com/seasons/317/games/2404169?tab=summary#period-1",
            "https://next.gamesheetstats.com/seasons/14780/games?filter%5Bstatus%5D=completed",
            "https://gamesheetstats.com/seasons/14876/teams/510002?filter%5Bstatus%5D=completed"
        ] {
            precondition(GameSheetScores.pastedLink(link)?.absoluteString == link)
            precondition(GameSheetScores.alternatePage(for: URL(string: link)!) == nil)
        }
        for link in [
            "", "not a URL", "file:///tmp/scores", "http://gamesheetstats.com/seasons/3",
            "https://gamesheetstats.com:444/seasons/3", "https://user@gamesheetinc.com/stats",
            "https://gamesheetstats.com.example.org/seasons/3", "https://notgamesheetinc.com/stats",
            "https://gamesheetinc.com/account", "https://known.example/https://gamesheetinc.com/stats",
            "https://gamesheetinc.com/stats?seasonId=not-numeric", "https://gamesheetinc.com/stats?seasonId=0",
            "https://gamesheetstats.com/seasons/-2/games", "https://gamesheetstats.com/seasons/3/games/name",
            "https://gamesheetstats.com/seasons/317/teams/no-team", "https://gamesheetstats.com/api"
        ] {
            precondition(GameSheetScores.pastedLink(link) == nil, link)
        }
        print("PASS · shared tournament, completed games, league links, team and box scores, provider fallback, trusted origins")
    }
}
