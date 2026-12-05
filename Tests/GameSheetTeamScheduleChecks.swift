import Foundation

@main private enum GameSheetTeamScheduleChecks {
    typealias Row = [String: Any]
    static let now = ISO8601DateFormatter().date(from: "2026-12-05T21:19:00Z")!
    static let site = "https://gamesheetstats.com/seasons/101"
    static let byID = ScoreFavorite(kind: .team, name: "My nickname", link: site + "/teams/42/preview")!
    static let named = ScoreFavorite(kind: .team, name: "Blues", link: site + "/games", division: "U12")!
    static let blues: Row = ["id": "42", "title": "Blues", "division": ["title": "U12"]]
    static let reds: Row = ["id": 19, "title": "Reds", "division": ["title": "U12"]]
    static func row(_ id: Int, _ delta: TimeInterval, status: String = "scheduled",
                    away: Row = blues, home: Row = reds, place: String = "Example Center") -> Row {
        ["gameId": String(id), "timeStampZulu": ISO8601DateFormatter().string(from: now.addingTimeInterval(delta)),
         "time": "untrusted local time", "status": status, "visitor": away, "home": home, "location": place]
    }

    static func response(_ rows: [Row], _ count: Int) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["data": rows, "meta": ["filtered": count]])
    }

    static func main() async throws {
        let six = 6 * 3600.0
        let future = row(2, 3_600, away: reds, home: blues, place: "  Example Center – North  ")
        var noRink = row(3, 7_200)
        noRink["location"] = NSNull()
        var fractional = row(1, -1_800, status: "in_progress")
        fractional["timeStampZulu"] = "2026-12-05T14:49:00.000-06:00"
        let other: Row = ["id": 65, "title": "Blues", "division": ["title": "U10"]]
        let unknown: Row = ["id": 0, "title": "TBD - winner of pool"]
        var bracket = row(9, 500, home: unknown)
        bracket["timeStampZulu"] = nil
        let all = [future, row(4, -5401), row(5, 100, status: "postponed"), row(6, 200, status: "canceled"),
                   row(7, 300, status: "Final/OT"), row(8, 400, away: unknown), bracket,
                   row(10, 600, away: other), row(11, -six-1, status: "live"), row(12, 29 * 86_400),
                   row(13, 3_600, status: "live"), noRink, fractional]
        var calls = 0
        func fetch(_ url: URL) throws -> Data {
            precondition(url.scheme == "https" && url.host == "gamesheetstats.com" && url.path == "/api/unified-games/101")
            let fields = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
            precondition(fields["dateEnd"] == "2027-01-03" && fields["order"] == "desc")
            precondition(fields["team"] == "42" || fields["gameSearch"] == "Blues")
            let from = Int(fields["offset"]!)!, size = Int(fields["limit"]!)!
            calls += 1
            return try response(Array(all.dropFirst(from).prefix(size)), all.count)
        }
        let byLink = try await GameSheetTeamSchedule.read(byID, now: now, pageSize: 3, fetch: fetch)
        precondition(calls == 5 && byLink.map(\.id) == ["101/1","101/2","101/3","101/5","101/6","101/7"])
        precondition(byLink[0].status == .live && byLink[0].startsAt == now.addingTimeInterval(-1800))
        precondition(byLink[1].opponent == "Reds" && byLink[1].location == "Example Center – North")
        precondition(byLink[1].sourceURL?.absoluteString == "https://gamesheetstats.com/seasons/101/games/2")
        precondition(byLink[2].location.isEmpty && byLink[2].address == nil)
        let byName = try await GameSheetTeamSchedule.read(named, now: now, fetch: fetch)
        precondition(byName == byLink)
        precondition(GameSheetTeamSchedule.next(in: byLink.reversed(), now: now) == byLink[0])
        precondition(GameSheetTeamSchedule.next(in: Array(byLink.dropFirst()), now: now.addingTimeInterval(3601)) == byLink[1])
        precondition(GameSheetTeamSchedule.next(in: Array(byLink.dropFirst()), now: now.addingTimeInterval(9001)) == byLink[2])
        precondition(GameSheetTeamSchedule.next(in: byLink, now: now.addingTimeInterval(25_000)) == nil)
        let done = ScheduledTeamGame(id: "2", opponent: "Owls", startsAt: now, location: "Old arena", address: nil, status: .final)
        precondition(GameSheetTeamSchedule.next(in: [done], now: now) == nil)
        let inactive = try await GameSheetTeamSchedule.read(byID, now: now) { _ in try response([row(14, -100, status: "final")], 1) }
        precondition(inactive.count == 1 && inactive[0].status == .final && GameSheetTeamSchedule.next(in: inactive, now: now) == nil)
        let day = DateInterval(start: now.addingTimeInterval(-7200), duration: 86400)
        let tbd = ScheduledTeamGame(id: "17", opponent: "Foxes", startsAt: nil, location: "TBD", address: nil,
                                    status: .scheduled, scheduledDay: day)
        let tomorrow = ScheduledTeamGame(id: "18", opponent: "Reds", startsAt: day.end, location: "Arena", address: nil, status: .scheduled)
        precondition(GameSheetTeamSchedule.next(in: [tomorrow, tbd], now: now) == tbd)
        precondition(GameSheetTeamSchedule.next(in: [tomorrow, tbd, byLink[1]], now: now) == byLink[1])
        precondition(GameSheetTeamSchedule.next(in: [tomorrow, tbd], now: day.end) == tomorrow)

        let duplicateName: Row = ["id": 88, "title": "Blues", "division": ["title":"U12"]]
        do {
            _ = try await GameSheetTeamSchedule.read(named, now: now) { _ in
                try response([future, row(15, 500, away: duplicateName)], 2)
            }
            fatalError("Two identically named/division registrations must not choose a rink")
        } catch GameSheetTeamSchedule.LookupError.ambiguousTeam { }
        let leagueOnly = ScoreFavorite(kind: .team, name: "Blues", link: "https://gamesheetstats.com/leagues/7/games")!
        do {
            _ = try await GameSheetTeamSchedule.read(leagueOnly, now: now) { _ in fatalError("League is too broad for a team schedule") }
            fatalError("Expected a season/team link request")
        } catch GameSheetTeamSchedule.LookupError.teamLinkRequired { }
        do {
            _ = try await GameSheetTeamSchedule.read(byID, now: now, pageSize: 2, maxPages: 1, fetch: fetch)
            fatalError("Truncated data was presented as a complete schedule")
        } catch GameSheetTeamSchedule.LookupError.incomplete { }
        do {
            _ = try await GameSheetTeamSchedule.read(byID, now: now, pageSize: 1) { _ in try response([future], 2) }
            fatalError("A repeated game page was accepted")
        } catch GameSheetTeamSchedule.LookupError.incomplete { }
        do {
            var bad = future
            bad["timeStampZulu"] = nil
            _ = try await GameSheetTeamSchedule.read(byID, now: now) { _ in try response([bad], 1) }
            fatalError("Unzoned or missing time was treated as an eligible game")
        } catch GameSheetTeamSchedule.LookupError.incomplete { }
        print("PASS · Scheduled/live team matching, both rink teams, explicit UTC, venue, future window, unassigned opponents, pagination and recoverable errors.")
    }
}
