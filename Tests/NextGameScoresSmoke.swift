import Foundation

/// Checks the two data paths a team card uses, with archived sample rows or the public service.
@main private enum NextGameScoresSmoke {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func main() async {
        do { try await run() }
        catch {
            fputs("Next Game score check failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func checkVenueSpecificity() throws {
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        func game(_ id: String, _ location: String) -> ScheduledTeamGame {
            ScheduledTeamGame(id: id, opponent: "Visitors", startsAt: time, location: location,
                              address: nil, status: .scheduled)
        }
        let short = "Sun Prairie", full = "Sun Prairie Ice Arena – Cardinal Rink"
        for (registered, club, expected) in [(short, full, full), (full, short, full),
            ("SUN-PRAIRIE", full, full), ("Lake", "Lakeland Arena", "Lake"),
            ("Arena · Sheet A", "Arena · Sheet B", "Arena · Sheet A"), ("  ", full, full), (full, "", full)] {
            let games = WatchSchedules.reconcile([game("registered", registered)], [game("club", club)])
            guard games.count == 1, games[0].location == expected else {
                throw Failure("Paired venue names \(registered) and \(club) did not yield \(expected).")
            }
        }
    }

    private static func run() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args == [] || args == ["--fixture"] else { throw Failure("Usage: NextGameScoresSmoke [--fixture]") }
        let fixture = !args.isEmpty
        try checkVenueSpecificity()
        let stamp = ISO8601DateFormatter()
        let now = fixture ? stamp.date(from: "2026-12-05T21:19:00Z")! : Date()
        for (season, team, label) in [(17096, 604602, "SHAW Pee Wee"), (16881, 602127, "SHAW Squirt B")] {
            let favorite = ScoreFavorite(kind: .team, name: label, link: "https://gamesheetstats.com/seasons/\(season)/teams/\(team)/preview")!
            let games: [ScheduledTeamGame], finals: [GameSheetFinals.Row]
            if fixture {
                func row(_ id: Int, _ start: String, _ status: String, _ opponentID: Int, _ opponent: String, _ goals: [Int], _ location: String) -> [String: Any] {
                    ["gameId": id, "status": status, "timeStampZulu": start, "location": location,
                     "home": ["id": opponentID, "title": opponent, "goals": goals[1]],
                     "visitor": ["id": team, "title": "SHAW", "goals": goals[0]]]
                }
                let rows = season == 17096
                    ? [row(3224064, "2026-12-05T14:00:00Z", "final", 604601, "Sun Prairie", [0, 7], "Sun Prairie Ice Arena Rink A - Cardinal Rink")]
                    : [row(3213315, "2026-12-06T02:45:00Z", "scheduled", 602130, "Litchfield Dassel Cokato", [0, 0], "New Richmond Sports Center"),
                       row(3213308, "2026-12-05T18:00:00Z", "final", 602133, "Eastview", [1, 9], "New Richmond Sports Center")]
                let data = try JSONSerialization.data(withJSONObject: ["data": rows, "meta": ["filtered": rows.count]])
                games = try await GameSheetTeamSchedule.read(favorite, now: now) { _ in data }
                finals = try await favorite.recent { _ in data }
            } else {
                async let schedule = WatchSchedules.games(favorite, now)
                async let scores = favorite.recent()
                (games, finals) = try await (schedule, scores)
            }
            guard !finals.isEmpty, finals.allSatisfy({ $0.url.hasPrefix("https://gamesheetstats.com/seasons/\(season)/games/") }) else {
                throw Failure("\(label) did not return its recent published box scores.")
            }
            let available = games.filter { $0.status == .live || $0.status == .scheduled }
            switch WatchSchedules.featured(in: games, now: now) {
            case .empty:
                guard available.isEmpty, !fixture || season == 17096 else { throw Failure("A published upcoming game was missed.") }
                print("PASS · \(label) · no live or upcoming game · \(finals.count) recent final(s).")
            case .game(let game):
                guard [.scheduled, .live].contains(game.status), let source = game.sourceURL,
                      !finals.contains(where: { $0.url == source.absoluteString }),
                      !game.opponent.isEmpty, !fixture || (game.id == "16881/3213315" && game.location == "New Richmond Sports Center") else {
                    throw Failure("\(label) featured the wrong game or reused a final as its next game.")
                }
                print("PASS · \(label) · next vs \(game.opponent) at \(game.location) · \(finals.count) separate recent final(s).")
            case .conflicting:
                guard !fixture, available.contains(where: { a in
                    a.startsAt != nil && available.contains { $0.id != a.id && $0.startsAt == a.startsAt }
                }) else { throw Failure("No simultaneous published games explain a schedule conflict.") }
                print("PASS · \(label) · schedule conflict shown separately from \(finals.count) recent final(s).")
            }
        }
    }
}
