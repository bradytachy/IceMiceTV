import AppKit

@main struct RinkScoresChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "org.icemicetv.tests.scores." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let links = RinkTeamLinks(defaults: defaults)
        let season = "https://www.gamesheetinc.com/stats?seasonId=17096-sun-prairie-tournament&title=Groundhog"
        precondition(RinkTeam.seasonID(season) == 17096)
        precondition(RinkTeam.seasonID("https://www.gamesheetinc.com/stats") == nil)
        precondition(RinkTeam.seasonID("https://gamesheetstats.com/leagues/9/games") == nil)
        precondition(RinkTeam.seasonID("https://unrelated.example/seasons/17096/games") == nil)
        precondition(RinkTeam(season: 0, name: "SHAW") == nil && RinkTeam(season: 17096, name: " ") == nil)
        precondition(RinkTeam(season: 9, name: "A\nB") == nil)
        let shaw = RinkTeam(season: 17096, name: " SHAW ", division: " Pee Wee ")!
        precondition(shaw.name == "SHAW" && shaw.division == "Pee Wee")
        func query(_ team: RinkTeam) -> [String: String] {
            let items = URLComponents(url: team.gamesURL, resolvingAgainstBaseURL: false)!.queryItems!
            return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value!) })
        }
        precondition(query(shaw) == ["filter[query]": "SHAW", "filter[status]": "completed"])
        let literal = RinkTeam(season: 17096, name: "A+B & C")!
        precondition(query(literal)["filter[query]"] == "A+B & C" && literal.gamesURL.absoluteString.contains("%2B"))
        let onlyTeamID = RinkTeam(season: 17096, name: "SHAW", teamID: 15)!
        precondition(query(onlyTeamID)["filter[team]"] == "15" && query(onlyTeamID)["filter[query]"] == nil)
        precondition(RinkTeam.teamID(onlyTeamID.gamesURL.absoluteString) == 15)
        precondition(RinkTeam.teamID("https://gamesheetstats.com/seasons/17096/teams/15") == 15)
        precondition(RinkTeam.teamID(season) == nil)
        let game = "https://gamesheetstats.com/seasons/17096/games/8"
        precondition(shaw.boxScore(game)?.absoluteString == game)
        for host in ["next.gamesheetstats.com", "www.gamesheetstats.com"] {
            precondition(shaw.boxScore("https://\(host)/seasons/17096/games/8")?.host == host)
        }
        precondition(shaw.boxScore("https://gamesheetstats.com/seasons/8/games/8") == nil)
        precondition(shaw.boxScore("https://example.org/seasons/17096/games/8") == nil)
        precondition(links.team(for: 1830)?.name == "Sun Prairie" && links.team(for: 1831)?.season == 17096)
        precondition(links.team(for: 2517) == shaw)
        precondition(links.team(for: 860) == nil)
        links.save(shaw, for: 860)
        links.save(nil, for: 1830)
        let reopened = RinkTeamLinks(defaults: UserDefaults(suiteName: suite)!)
        precondition(reopened.team(for: 860) == shaw && reopened.team(for: 1830) == nil && reopened.team(for: 1831) != nil)

        let editor = RinkTeamEditor(rink: "Example rink", team: nil, currentPage: GameSheetScores.sunPrairie)
        precondition(editor.link.stringValue.contains("17096") && !editor.alert.buttons[0].isEnabled)
        editor.name.stringValue = "SHAW"
        editor.division.stringValue = "Pee Wee"
        editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        precondition(editor.alert.buttons[0].isEnabled && editor.selection == shaw)
        editor.link.stringValue = "https://example.org"
        editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        precondition(!editor.alert.buttons[0].isEnabled && editor.selection == nil)
        let existing = RinkTeamEditor(rink: "Example rink", team: shaw, currentPage: nil)
        precondition(existing.selection == shaw && existing.alert.buttons.last?.title == "Unlink Team")

        let rinkA = Surface(id: 860, label: "Rink one", location: nil)
        let rinkB = Surface(id: 1830, label: "Rink two", location: nil)
        var opened: [URL] = []
        var pending: [CheckedContinuation<[GameSheetFinals.Row], Error>] = []
        let panel = RinkScoresView(links: reopened, loadFinals: { team in
            precondition(team == shaw)
            return try await withCheckedThrowingContinuation { pending.append($0) }
        }) { opened.append($0) }
        func waitFor(_ condition: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 2)
            while !condition() && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
            precondition(condition())
        }
        let finals = [
            GameSheetFinals.Row(away: "SHAW", home: "Sun Prairie", awayScore: 0, homeScore: 7,
                                date: "Dec 5, 2026", url: game, awayDivision: "Pee Wee", homeDivision: "Pee Wee"),
            GameSheetFinals.Row(away: "Dubuque", home: "SHAW", awayScore: 3, homeScore: 6,
                                date: "", url: "", awayDivision: "", homeDivision: "")
        ]
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func button(_ title: String) -> NSButton? {
            views(panel).compactMap { $0 as? NSButton }.first { $0.title == title && !$0.isHidden }
        }
        func text(_ value: String) -> Bool {
            views(panel).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains(value) }
        }
        let selector = views(panel).compactMap { $0 as? NSSegmentedControl }.first!
        panel.setRinks([nil, rinkA])
        precondition(selector.selectedSegment == 1 && text("SHAW · Pee Wee"))
        button("Team Games")!.performClick(nil)
        precondition(opened == [shaw.gamesURL])
        waitFor { !pending.isEmpty }
        pending.removeFirst().resume(returning: finals)
        waitFor { text("Dubuque 3 – 6 SHAW") }
        button("SHAW 0 – 7 Sun Prairie   ·   Pee Wee   ·   Dec 5, 2026")!.performClick(nil)
        precondition(text("Dubuque 3 – 6 SHAW") && opened.last?.absoluteString == game)
        panel.reload()
        waitFor { !pending.isEmpty }
        panel.setRinks([rinkA, rinkB])
        precondition(selector.selectedSegment == 1 && button("Link Team…")?.isEnabled == true && !text("Dubuque"))
        pending.removeFirst().resume(returning: finals)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        precondition(!text("Dubuque") && button("Team Games") == nil)
        selector.selectedSegment = 0
        _ = selector.sendAction(selector.action, to: selector.target)
        precondition(text("SHAW · Pee Wee") && button("Team Games") != nil)
        waitFor { !pending.isEmpty }
        pending.removeFirst().resume(returning: [])
        waitFor { text("No published finals for SHAW") }
        panel.reload()
        waitFor { !pending.isEmpty }
        pending.removeFirst().resume(throwing: URLError(.cannotConnectToHost))
        waitFor { text("Open Team Games") }
        panel.setRinks([rinkA, rinkB], preferredPane: 1)
        precondition(selector.selectedSegment == 1 && button("Team Games") == nil)
        panel.setRinks([rinkA, rinkB], preferredPane: 0)
        precondition(selector.selectedSegment == 0 && text("SHAW · Pee Wee") && button("Team Games") != nil)
        waitFor { !pending.isEmpty }
        pending.removeFirst().resume(returning: [])
        panel.setRinks([nil, nil])
        precondition(button("Link Team…")?.isEnabled == false && text("Choose a rink in Watch"))
        print("PASS · Team links, fallback filters, saved associations, per-rink selection, finals, box scores and clearing.")
    }
}
