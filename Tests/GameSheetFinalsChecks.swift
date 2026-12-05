import Foundation

@main
struct GameSheetFinalsChecks {
    typealias Game = [String: Any]

    static func team(_ name: String, _ id: Int, _ goals: Any, _ division: String = "Pee Wee") -> Game {
        ["id": id, "title": name, "goals": goals, "division": ["id": 42, "title": division]]
    }

    static func game(_ id: Int, _ utc: String, _ status: String, _ visitor: Game, _ home: Game) -> Game {
        ["gameId": String(id), "status": status, "date": "Dec 5, 2026", "time": "11:05 AM",
         "timeStampZulu": utc, "visitor": visitor, "home": home, "location": "Sun Prairie Ice Arena"]
    }

    static func payload(_ games: [Game], total: Int) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["status": "success", "data": games, "meta": ["total": total, "filtered": total]])
    }

    static func main() async throws {
        let away = team("SHAW", 1, 0), home = team("Sun Prairie", 2, "1"), other = team("Sun Prairie East", 3, 3)
        let group = [
            game(11, "2026-12-05T22:15:00Z", "in_progress", away, home),
            game(10, "2026-12-05T21:00:00Z", "final", away, other),
            game(9, "2026-12-05T20:15:00.123Z", "final", away, home),
            game(7, "2026-12-05T19:15:00Z", "final", home, away),
            game(8, "2026-12-05T19:15:00Z", "final", away, home),
            game(6, "2026-12-05T19:15:00Z", "final", home, away),
            game(5, "2026-12-04T18:00:00Z", "final", away, home)
        ]
        let now = ISO8601DateFormatter().date(from: "2026-12-05T22:00:00Z")!
        var offsets: [Int] = []
        let rows = try await GameSheetFinals.read(season: 17096, name: "sun prairie", division: "PeeWee", now: now, pageSize: 2) { url in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let params = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value!) })
            precondition(url.host == "gamesheetstats.com" && url.path == "/api/unified-games/17096")
            precondition(params["order"] == "desc" && params["gameSearch"] == "sun" && params["dateEnd"]! >= "2026-12-06")
            let offset = Int(params["offset"]!)!
            offsets.append(offset)
            return try payload(Array(group.dropFirst(offset).prefix(2)), total: group.count)
        }
        precondition(offsets == [0, 2, 4, 6])
        precondition(rows.map { $0.url.split(separator: "/").last! } == ["9", "8", "7"])
        precondition(rows.first!.awayScore == 0 && rows.first!.homeScore == 1 && rows.last!.away == "Sun Prairie")
        precondition(rows.first!.homeDivision == "Pee Wee" && rows.first!.date.contains("11:05 AM"))

        let filtered = try await GameSheetFinals.read(season: 17096, name: "Previous Team Name", teamID: 2) { url in
            precondition(URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.contains(URLQueryItem(name: "team", value: "2")))
            // A provider response may include an unrelated row or return the same game twice.
            return try payload([group[2], group[1], group[2]], total: 3)
        }
        precondition(filtered.count == 1 && filtered[0] == rows[0])
        let noMatch = try await GameSheetFinals.read(season: 17096, name: "Sun Prairie", division: "Squirt") { _ in
            try payload(group, total: group.count)
        }
        precondition(noMatch.isEmpty)

        var invalidGoal = group[2]
        invalidGoal["visitor"] = team("SHAW", 1, NSNull())
        for invalid in [invalidGoal, game(12, "", "final", away, home), game(12, "2026-12-05T19:00:00Z", "unknown", away, home)] {
            do {
                _ = try await GameSheetFinals.read(season: 17096, name: "Sun Prairie") { _ in try payload([invalid], total: 1) }
                fatalError("An uncertain final must use the widget")
            } catch GameSheetFinals.ReadError.incomplete {}
        }
        do {
            _ = try await GameSheetFinals.read(season: 17096, name: "Sun Prairie", pageSize: 1, maxPages: 1) { _ in
                try payload([group[0]], total: 99)
            }
            fatalError("A partial page is not a confirmed empty history")
        } catch GameSheetFinals.ReadError.incomplete {}
        do {
            _ = try await GameSheetFinals.read(season: 17096, name: "Sun Prairie", pageSize: 1) { _ in
                try payload([group[0]], total: 99)
            }
            fatalError("Repeated pages must trigger fallback")
        } catch GameSheetFinals.ReadError.incomplete {}
        let task = Task {
            try await GameSheetFinals.read(season: 17096, name: "Sun Prairie") { _ in
                try await Task.sleep(nanoseconds: 50_000_000)
                return try payload([], total: 0)
            }
        }
        task.cancel()
        do { _ = try await task.value; fatalError("Cancelled read returned a result") } catch is CancellationError {}
        print("GameSheet finals checks passed")
    }
}
