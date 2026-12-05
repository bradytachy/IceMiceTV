import AppKit

@main struct FavoriteScoresViewChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "org.icemicetv.tests.favorites-view." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ScoreFavorites(defaults: defaults)
        var pending: [String: CheckedContinuation<[GameSheetFinals.Row], Error>] = [:]
        var opened: [URL] = []
        var searched = false
        let view = FavoriteScoresView(store: store, loadFinals: { favorite in
            try await withCheckedThrowingContinuation { pending[favorite.name] = $0 }
        }, openURL: { opened.append($0) }, searchDirectory: { _ in searched = true })
        func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
        func button(_ title: String) -> NSButton? {
            descendants(view).compactMap { $0 as? NSButton }.first { $0.title == title }
        }
        func labels() -> [String] { descendants(view).compactMap { ($0 as? NSTextField)?.stringValue } }
        func until(_ condition: () -> Bool) {
            let end = Date(timeIntervalSinceNow: 3)
            while !condition(), Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.015)) }
            precondition(condition())
        }
        view.frame.size = NSSize(width: 720, height: 400)
        view.activate()
        precondition(!view.hasFavorites && pending.isEmpty && button("Edit…") == nil)
        button("Find Scores")!.performClick(nil)
        precondition(searched)

        let shared = URL(string: "https://www.gamesheetinc.com/stats?seasonId=12345-spring-cup&title=Spring%20Cup")!
        let cup = ScoreFavoriteEditor(favorite: nil, page: shared)
        precondition(cup.kind.selectedSegment == 1 && cup.name.stringValue == "Spring Cup")
        precondition(cup.alert.buttons[0].isEnabled && cup.division.isHidden)
        view.deactivate()
        var changes = 0
        view.didChangeFavorites = { changes += 1 }
        view.finishEditing(cup, original: nil, response: .alertSecondButtonReturn)
        precondition(!view.hasFavorites && changes == 0)
        view.finishEditing(cup, original: nil, response: .alertFirstButtonReturn)
        let league = store.all[0]
        precondition(league.kind == .league && league.gamesURL.path == "/seasons/12345/games")

        let blank = ScoreFavoriteEditor(favorite: nil, page: GameSheetScores.directory)
        precondition(blank.kind.selectedSegment == 0 && blank.link.stringValue.isEmpty && !blank.alert.buttons[0].isEnabled)
        cup.kind.selectedSegment = 0
        _ = cup.kind.sendAction(cup.kind.action, to: cup.kind.target)
        precondition(!cup.division.isHidden && cup.name.stringValue.isEmpty && !cup.alert.buttons[0].isEnabled)
        cup.kind.selectedSegment = 1
        _ = cup.kind.sendAction(cup.kind.action, to: cup.kind.target)
        precondition(cup.division.isHidden && cup.alert.buttons[0].isEnabled && cup.selection == league)
        let teamPage = URL(string: "https://gamesheetstats.com/seasons/12345/teams/7")!
        let teamEditor = ScoreFavoriteEditor(favorite: nil, page: teamPage)
        precondition(teamEditor.kind.selectedSegment == 0 && !teamEditor.alert.buttons[0].isEnabled)
        teamEditor.name.stringValue = "SHAW"
        teamEditor.division.stringValue = "Pee Wee"
        teamEditor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        precondition(teamEditor.alert.buttons[0].isEnabled && !teamEditor.division.isHidden)
        view.finishEditing(teamEditor, original: nil, response: .alertFirstButtonReturn)
        let team = store.all[1]
        precondition(team.kind == .team && team.gamesURL.absoluteString.contains("team%5D=7") && changes == 2)
        view.activate()
        until { pending.count == 2 }
        let url = "https://gamesheetstats.com/seasons/12345/games/123"
        let game = GameSheetFinals.Row(away: "SHAW", home: "Sun Prairie", awayScore: 0, homeScore: 7,
                                       date: "Dec 5, 2026", url: url, awayDivision: "Pee Wee", homeDivision: "Pee Wee")
        let title = "SHAW 0 – 7 Sun Prairie   ·   Pee Wee · Dec 5, 2026"
        pending.removeValue(forKey: "SHAW")!.resume(returning: [game])
        until { button(title) != nil }
        precondition(labels().contains("Spring Cup") && labels().contains("SHAW · Pee Wee"))
        button(title)!.performClick(nil)
        precondition(opened.last?.absoluteString == url)
        pending.removeValue(forKey: "Spring Cup")!.resume(throwing: URLError(.cannotConnectToHost))
        until { labels().contains("Scores unavailable. Try Reload or open All Games.") }
        view.layoutSubtreeIfNeeded()
        let scroll = descendants(view).compactMap { $0 as? NSScrollView }.first!
        precondition(scroll.documentView!.frame.width > 600 && scroll.documentView!.frame.height > 40)
        precondition(scroll.frame.maxY <= view.bounds.height && scroll.frame.minX >= 0)
        view.reload()
        until { pending.count == 2 }
        view.deactivate()
        pending.removeValue(forKey: "SHAW")!.resume(returning: [game])
        pending.removeValue(forKey: "Spring Cup")!.resume(returning: [])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        precondition(button(title) == nil)

        let edit = ScoreFavoriteEditor(favorite: league, page: nil)
        precondition(edit.alert.buttons.last?.title == "Remove Favorite")
        edit.name.stringValue = "Spring League"
        view.finishEditing(edit, original: league, response: .alertFirstButtonReturn)
        let reopened = ScoreFavorites(defaults: UserDefaults(suiteName: suite)!)
        precondition(reopened.all.map(\.name) == ["Spring League", "SHAW"])
        view.finishEditing(edit, original: reopened.all[0], response: .alertThirdButtonReturn)
        view.finishEditing(teamEditor, original: team, response: .alertThirdButtonReturn)
        precondition(!view.hasFavorites && changes == 5)
        print("PASS · Empty favorites, add/edit/remove, persistence, type selection, distinct team and league groups, partial failures, box scores, responsive layout and canceled results.")
    }
}
