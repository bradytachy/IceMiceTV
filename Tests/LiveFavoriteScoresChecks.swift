import Foundation

// Optional network test. Compile alongside GameSheetScores, GameSheetFinals and ScoreFavorites.
@main
struct LiveFavoriteScoresChecks {
    private struct CheckFailure: LocalizedError {
        let description: String
        var errorDescription: String? { description }
        init(_ message: String) { description = message }
    }

    private static let base = "https://gamesheetstats.com"
    private static let sampleSeason = 17096

    private static func positiveID(_ value: Any?) -> Int? {
        guard let value, let id = Int(String(describing: value)), id > 0 else { return nil }
        return id
    }

    private static func check(_ favorite: ScoreFavorite, scope: String) async throws {
        let games: [GameSheetFinals.Row]
        do {
            games = try await favorite.recent()
        } catch {
            throw CheckFailure("\(scope) favorite could not load its public results: \(error.localizedDescription)")
        }
        guard (1...3).contains(games.count), Set(games.map(\.url)).count == games.count else {
            throw CheckFailure("\(scope) favorite returned \(games.count) results or duplicate games.")
        }
        var previous = Date.distantFuture
        for game in games {
            guard let box = GameSheetScores.pastedLink(game.url), box.host == "gamesheetstats.com",
                  let date = game.playedAt, date <= previous,
                  !game.home.isEmpty, !game.away.isEmpty, game.awayScore >= 0, game.homeScore >= 0 else {
                throw CheckFailure("\(scope) favorite returned an invalid or unsorted final.")
            }
            let path = box.pathComponents
            guard path.count == 5, path[1] == "seasons", positiveID(path[2]) != nil,
                  path[3] == "games", positiveID(path[4]) != nil else {
                throw CheckFailure("\(scope) final is missing its public box-score link.")
            }
            if favorite.kind == .team {
                let teams = [game.away, game.home].map(GameSheetFinals.nameKey)
                guard path[2] == String(sampleSeason), teams.contains(where: { $0 == "shaw" || $0 == "shawpeewee" }) else {
                    throw CheckFailure("A team favorite returned another team's game or season.")
                }
            }
            previous = date
        }
        print("PASS · \(scope) favorite returned \(games.count) dated finals with box-score links.")
    }

    private static func run() async throws {
        guard let team = ScoreFavorite(kind: .team, name: "SHAW", link: "\(base)/seasons/\(sampleSeason)/games", division: "Pee Wee") else {
            throw CheckFailure("Unable to create the test team favorite.")
        }
        try await check(team, scope: "Team")
        let infoURL = URL(string: "\(base)/api/season-info/\(sampleSeason)")!
        let data = try await GameSheetFinals.publicData(infoURL)
        let info = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let rows = info?["data"] as? [[String: Any]],
              let sample = rows.first(where: { positiveID($0["id"]) == sampleSeason }) else {
            throw CheckFailure("Public season metadata could not be read.")
        }
        let parentLeague = positiveID((sample["league"] as? [String: Any])?["id"]) ?? positiveID(sample["leagueId"])
        // Standalone tournaments can omit a parent league. GameSheet documents 1148418
        // as a public league in its Scores, Schedule, Standings, and Stats embedding guide.
        let leagueID = parentLeague ?? 1148418
        guard let league = ScoreFavorite(kind: .league, name: "League", link: "\(base)/leagues/\(leagueID)/games") else {
            throw CheckFailure("Unable to create the test league favorite.")
        }
        print("Checking public league \(leagueID)…")
        try await check(league, scope: "League")
    }

    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("FAIL · \(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}
