import Foundation

@main
struct ScoreFavoritesChecks {
    typealias Game = [String: Any]

    static func game(_ id: Int, day: Int, away: String, home: String, homeID: Int = 2, level: String = "Pee Wee",
                     status: String = "final") -> Game {
        let stamp = String(format: "2026-12-%02dT18:00:00Z", day)
        return ["gameId": id, "date": "Dec \(day), 2026", "timeStampZulu": stamp, "status": status,
                "visitor": ["title": away, "id": 1, "division": ["title": level], "goals": 0],
                "home": ["title": home, "id": homeID, "division": ["title": level], "goals": 3]]
    }

    static func main() async throws {
        let publicSite = "https://gamesheetstats.com"
        let publicLeague = "https://www.gamesheetinc.com/stats?leagueId=34-test&title=Youth%20League"
        let seasonURL = "\(publicSite)/seasons/412/games"
        let teamURL = "\(publicSite)/seasons/412/teams/22"
        let league = ScoreFavorite(kind: .league, name: "Youth League", link: publicLeague)!
        let tournament = ScoreFavorite(kind: .league, name: "Winter Tournament", link: seasonURL)!
        let team = ScoreFavorite(kind: .team, name: "  Tígers  ", link: seasonURL, division: "  Pee Wee ")!
        let same = ScoreFavorite(kind: .team, name: "TIGERS", link: seasonURL, division: "PeeWee")!
        let squirt = ScoreFavorite(kind: .team, name: "Tigers", link: seasonURL, division: "Squirt")!
        let byID = ScoreFavorite(kind: .team, name: "Local team", link: teamURL + "?unused=private-value#detail")!
        precondition(team.id == same.id && squirt.id != team.id && tournament.id != team.id && byID.id != team.id)
        precondition(byID.gamesURL.absoluteString.contains("22") && !byID.gamesURL.absoluteString.contains("private-value"))
        precondition(team.name == "Tígers" && team.division == "Pee Wee")
        precondition(league.gamesURL.path == "/leagues/34/games" && tournament.gamesURL.path == "/seasons/412/games")
        for value in ["https://example.com/seasons/5", "file:///seasons/4", "\(publicSite)/leagues/0",
                      "https://www.gamesheetinc.com/stats", "\(publicSite)/seasons/412/games?filter%5Bteam%5D=1,2"] {
            precondition(ScoreFavorite(kind: .team, name: "Tigers", link: value) == nil)
        }
        let suite = "org.icemicetv.test.favorites." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let favorites = ScoreFavorites(defaults: defaults)
        defaults.set(["unrelated rink"], forKey: "favorites")
        precondition(favorites.all.isEmpty)
        let clubLink = "https://club.example.com/team/45"
        let zone = TimeZone(identifier: "America/Chicago")!
        let fullSeason = ScoreFavorite(kind: .team, name: byID.name, link: teamURL, clubScheduleLink: clubLink, clubTimeZone: zone)!
        precondition(fullSeason.id == byID.id && fullSeason.clubScheduleURL?.absoluteString == clubLink + "/games")
        for bad in ["http://club.example.com/team/45", "https://user@club.example.com/team/45",
                    "https://127.0.0.1/team/45", "https://localhost/team/45", "https://club.example.com/team/45?token=private",
                    "https://club.example.com/team/45/roster", "https://club.example.com/team//45", "https://club.example.com/team/%35"] {
            precondition(ScoreFavorite.clubURL(bad) == nil)
        }
        favorites.save(fullSeason)
        precondition(ScoreFavorites(defaults: defaults).all == [fullSeason] && favorites.all.first?.clubTimeZone == zone)
        favorites.save(byID)
        precondition(favorites.all.first?.clubScheduleURL == nil)
        favorites.remove(byID.id)
        precondition(ScoreFavorite(kind: .league, name: "League", link: seasonURL, clubScheduleLink: clubLink) == nil)
        [league, team, byID, squirt, same].forEach { favorites.save($0) }
        let reopened = ScoreFavorites(defaults: UserDefaults(suiteName: suite)!)
        precondition(reopened.all == [league, same, byID, squirt])
        let renamed = ScoreFavorite(kind: .team, name: "New name", link: teamURL)!
        favorites.save(renamed, replacing: byID.id)
        precondition(reopened.all == [league, same, renamed, squirt])
        favorites.save(squirt, replacing: same.id)
        precondition(reopened.all == [league, squirt, renamed])
        favorites.remove(league.id)
        precondition(reopened.all == [squirt, renamed])
        for item in reopened.all { favorites.remove(item.id) }
        precondition(favorites.all.isEmpty && defaults.stringArray(forKey: "favorites") == ["unrelated rink"])

        let directory: [String: Any] = ["data": [
            ["id": 412, "end": "2027-02-20", "isPublic": true],
            ["id": "388", "end": "2026-12-06", "isPublic": 1],
            ["id": 412, "end": "2027-02-20"],
            ["id": 111, "end": "2020-01-31", "isPublic": true],
            ["id": 498, "end": "2027-09-30", "isPublic": false],
            ["id": 777, "start": "2200-01-01", "end": "2201-01-01", "isPublic": true]
        ]]
        let games = [
            412: [game(45, day: 5, away: "Tigers", home: "Lynx"), game(44, day: 4, away: "Bears", home: "Cats"),
                  game(18, day: 1, away: "Hawks", home: "Tigers", homeID: 22, level: "Squirt")],
            388: [game(49, day: 6, away: "Tigers", home: "Lions", status: "in_progress"),
                  game(42, day: 5, away: "Owls", home: "Tigers", homeID: 22),
                  game(41, day: 3, away: "Bees", home: "Birds")],
            111: []
        ]
        var requests: [URL] = []
        func fetch(_ url: URL) async throws -> Data {
            requests.append(url)
            if url.path == "/api/leagues/34/seasons" { return try JSONSerialization.data(withJSONObject: directory) }
            guard url.path.hasPrefix("/api/unified-games/"), let id = Int(url.lastPathComponent), let rows = games[id] else {
                fatalError("Incorrect season request \(url)")
            }
            return try JSONSerialization.data(withJSONObject: ["data": rows, "meta": ["filtered": rows.count]])
        }
        let leagueRows = try await league.recent(fetch: fetch)
        precondition(Set(leagueRows.map(\.url)) == Set(["\(publicSite)/seasons/412/games/45",
                                                        "\(publicSite)/seasons/388/games/42", "\(publicSite)/seasons/412/games/44"]))
        precondition(requests.map(\.path) == ["/api/leagues/34/seasons", "/api/unified-games/412", "/api/unified-games/388"])
        precondition(leagueRows[0].playedAt! >= leagueRows[1].playedAt! && leagueRows[1].playedAt! > leagueRows[2].playedAt!)
        precondition(requests.dropFirst().allSatisfy { !($0.query ?? "").contains("gameSearch") })
        requests.removeAll()
        let namedRows = try await team.recent(fetch: fetch)
        precondition(namedRows.count == 1 && namedRows[0].awayScore == 0 && namedRows[0].url.hasSuffix("/45"))
        precondition(requests.count == 1)
        let idRows = try await byID.recent(fetch: fetch)
        precondition(idRows.count == 1 && idRows[0].url.hasSuffix("/18"))
        let seasonRows = try await tournament.recent(fetch: fetch)
        precondition(seasonRows.count == 3 && seasonRows[0].url.hasSuffix("/45"))
        let empty = try await league.recent { _ in Data(#"{"data":[]}"#.utf8) }
        precondition(empty.isEmpty)
        do {
            _ = try await league.recent { _ in Data(#"{"status":"error","data":[]}"#.utf8) }
            fatalError("Server failure must stay distinct from empty results")
        } catch GameSheetFinals.ReadError.unavailable {}
        print("PASS · Favorites persist, deduplicate, edit and remove. Team, season and multi-season league finals are scoped and ordered correctly.")
    }
}
