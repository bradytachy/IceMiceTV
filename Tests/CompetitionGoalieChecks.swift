import AppKit
import WebKit

@main enum CompetitionGoalieChecks {
    static func main() async throws {
        let club = "https://gamesheetstats.com/seasons"
        var peewee = ScoreFavorite(kind: .team, name: "SHAW Peewee A", link: "\(club)/1/teams/10")!
        let squirt = ScoreFavorite(kind: .team, name: "SHAW Squirt B", link: "\(club)/2/teams/20")!
        let entry = ScoreFavorite.Registration(url: URL(string: "\(club)/3/teams/30/preview")!, title: "Spring Cup")!
        precondition(ScoreFavorite.Registration(url: URL(string: "\(club)/3/games/30")!, title: "Not a team") == nil)
        let suite = "org.icemicetv.tests.season-history." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let favorites = ScoreFavorites(defaults: defaults)
        favorites.save(peewee)
        favorites.save(squirt)
        precondition(favorites.all == [peewee, squirt])
        peewee.additional = [entry]
        favorites.save(peewee)
        precondition(favorites.all == [peewee, squirt] && peewee.sources.count == 2)
        precondition(peewee.sourceIDs.isDisjoint(with: squirt.sourceIDs))
        var duplicate = squirt
        duplicate.additional = [entry]
        favorites.save(duplicate)
        precondition(favorites.all == [peewee, squirt])
        precondition(CatalogMatch.divisionConflicts(favorite: peewee.name, candidate: "SHAW", division: "Squirt B"))
        precondition(CatalogMatch.divisionConflicts(favorite: peewee.name, candidate: "SHAW", division: "12U B"))
        precondition(!CatalogMatch.divisionConflicts(favorite: peewee.name, candidate: "SHAW", division: "Pee Wee"))
        precondition(!CatalogMatch.divisionConflicts(favorite: peewee.name, candidate: "SHAW", division: ""))
        let kickoff = Date()
        func game(_ id: String, _ opponent: String, _ offset: Double) -> ScheduledTeamGame {
            ScheduledTeamGame(id: id, opponent: opponent, startsAt: kickoff.addingTimeInterval(offset),
                              location: "", address: nil, status: .scheduled)
        }
        let schedule = [game("sun", "Sun Prairie", 0), game("dub", "Dubuque", 3600)]
        precondition(WatchSchedules.evidence(schedule, [game("x", "Sun Prairie", 60), game("y", "Dubuque", 3600)]).count == 2)
        precondition(WatchSchedules.evidence(schedule, [game("x", "Eastview", 0), game("y", "Sun Prairie", 86400)]).isEmpty)
        let upcoming = try await WatchSchedules.games(peewee, kickoff, gameSheet: { source, _ in
            source.id == peewee.id ? [schedule[0]] : schedule
        }, club: { _, _ in fatalError("No club URL") })
        precondition(upcoming.count == 2)
        func payload(_ id: Int, _ day: Int, _ team: Int, _ opponent: String) -> [String: Any] {
            ["gameId": id, "status": "final", "timeStampZulu": String(format: "2026-12-%02dT16:00:00Z", day),
             "visitor": ["id": 55, "title": opponent, "goals": 2], "home": ["id": team, "title": "SHAW", "goals": 3]]
        }
        var requested: [String] = []
        let finals = try await peewee.recent { url in
            requested.append(url.lastPathComponent)
            let rows = url.lastPathComponent == "1" ? [payload(100, 1, 10, "Sun Prairie")] :
                      [payload(200, 1, 30, "Sun Prairie"), payload(201, 2, 30, "Dubuque"), payload(202, 3, 20, "Wrong team")]
            return try JSONSerialization.data(withJSONObject: ["data": rows])
        }
        precondition(requested == ["1", "3"] && finals.map(\.away) == ["Dubuque", "Sun Prairie"])
        precondition(finals.allSatisfy { $0.favoriteHome == true })
        try await goalieChecks()
        print("PASS: team identity, linked registrations, division conflicts, schedule evidence, deduplication and goalie lines.")
    }
}

extension CompetitionGoalieChecks {
    @MainActor static func goalieChecks() async throws {
        _ = NSApplication.shared
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
        let game = GameSheetFinals.Row(away: "Example Away", home: "Example Home", awayScore: 1, homeScore: 3,
                                       date: "", url: "", awayDivision: "", homeDivision: "", favoriteHome: false,
                                       awayID: 10, homeID: 11)
        let stats = """
        <h1>Final</h1><table aria-label="Shots"><thead><tr><th></th><th>1st</th><th>Total</th></tr></thead>
        <tbody><tr><td>Example Away</td><td>12</td><td>12</td></tr><tr><td>Example Home</td><td>30</td><td>30</td></tr></tbody></table>
        <table><thead><tr><th>Goalie</th><th>SA</th><th>GA</th><th>MIN</th></tr></thead>
        <tbody><tr><td><a href="/seasons/1/teams/10">#1</a></td><td>20</td><td>2</td><td>30:00</td></tr>
        <tr><td><a href="/seasons/1/teams/10">#2</a></td><td>10</td><td>0</td><td>14:00</td></tr>
        <tr><td><a href="/seasons/1/teams/11">#3</a></td><td>12</td><td>1</td><td>45:00</td></tr></tbody></table>
        """
        page.loadHTMLString(stats, baseURL: URL(string: "https://gamesheetstats.com"))
        var result: GameSheetGoalies.Snapshot?
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 100_000_000)
            result = try? await GameSheetGoalies.extract(page, game: game)
            if result != nil { break }
        }
        guard let result else { fatalError("The fixture box score did not load") }
        precondition(result.shots.first?.contains("for 12 · against 30") == true)
        precondition(result.goalies.count == 2 && result.goalies[0].contains("Saves 18") && result.goalies[0].contains("90.0%"))
        precondition(result.goalies[1].contains("Saves 10") && result.goalies[1].contains("Goals against 0"))
        _ = try await page.evaluateJavaScript("document.querySelectorAll('table')[1].remove()")
        let partial = try await GameSheetGoalies.extract(page, game: game)
        precondition(partial?.goalies.isEmpty == true && partial?.shots.contains("Team saves · 27 of 30 (90.0%)") == true)
        _ = try await page.evaluateJavaScript("document.querySelector('table').setAttribute('aria-label','Scoring')")
        let missing = try await GameSheetGoalies.extract(page, game: game)
        precondition(missing?.lines.isEmpty == true)
    }
}
