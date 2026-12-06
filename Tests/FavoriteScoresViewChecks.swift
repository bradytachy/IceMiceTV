import AppKit
import WebKit

@main struct FavoriteScoresViewChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "org.icemicetv.tests.favorites-view." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ScoreFavorites(defaults: defaults)
        var pending: [String: CheckedContinuation<[GameSheetFinals.Row], Error>] = [:]
        var schedule: CheckedContinuation<[ScheduledTeamGame], Error>?
        var scheduleRequests = 0
        var asOf = Date()
        var opened: [URL] = []
        var tickers: [URL] = []
        var searched = false
        let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
        let catalog = try! Data(contentsOf: resources.appendingPathComponent("data/catalog.js"))
        let surfaces = try! JSONDecoder().decode([Surface].self, from: Data(contentsOf: resources.appendingPathComponent("surfaces.json")))
        let scheduledRinks = ScheduledRinkResolver(surfaces: surfaces, catalogData: catalog)
        let view = FavoriteScoresView(store: store, scheduledRinks: scheduledRinks, loadFinals: { favorite in
            try await withCheckedThrowingContinuation { pending[favorite.name] = $0 }
        }, loadSchedule: { favorite, now in
            precondition(favorite.kind == .team && schedule == nil)
            asOf = now
            scheduleRequests += 1
            return try await withCheckedThrowingContinuation { schedule = $0 }
        }, openClub: { opened.append($0) }, requestTicker: { _, url in tickers.append(url) },
           openURL: { opened.append($0) }, searchDirectory: { _ in searched = true })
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
        precondition(cup.alert.buttons[0].isEnabled && cup.division.isHidden && cup.clubLink.isHidden && cup.clubZone.isHidden)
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
        precondition(!teamEditor.clubLink.isHidden && teamEditor.clubZone.isHidden)
        teamEditor.clubLink.stringValue = "https://club.example.org/account"
        teamEditor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        precondition(!teamEditor.alert.buttons[0].isEnabled)
        teamEditor.clubLink.stringValue = "https://club.example.org/team/12"
        teamEditor.clubZone.selectItem(withTitle: "America/Chicago")
        teamEditor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        precondition(!teamEditor.clubZone.isHidden && teamEditor.alert.buttons[0].isEnabled)
        view.finishEditing(teamEditor, original: nil, response: .alertFirstButtonReturn)
        let team = store.all[1]
        precondition(team.kind == .team && team.gamesURL.absoluteString.contains("team%5D=7") && changes == 2)
        var linked = team
        linked.additional = [ScoreFavorite.Registration(url: URL(string: "https://gamesheetstats.com/seasons/222/teams/33")!, title: "Example second cup")!]
        precondition(linked.tickerEntries.map { $0.url.path } == ["/seasons/12345/ticker", "/seasons/222/ticker"])
        precondition(linked.tickerEntries.last?.title == "Example second cup" && league.tickerEntries.isEmpty)
        view.activate()
        until { pending.count == 2 && schedule != nil }
        let savedEditor = ScoreFavoriteEditor(favorite: team, page: nil)
        precondition(savedEditor.clubLink.stringValue == team.clubScheduleURL!.absoluteString)
        precondition(savedEditor.clubZone.titleOfSelectedItem == "America/Chicago")
        savedEditor.useFoundLink(.init(url: teamPage, name: "Published team name", division: "Pee Wee"))
        precondition(savedEditor.selection?.clubScheduleURL == team.clubScheduleURL)
        savedEditor.useFoundLink(.init(url: URL(string: "https://gamesheetstats.com/seasons/12345/teams/8")!,
                                       name: "Different team", division: "Squirt"))
        precondition(savedEditor.selection?.clubScheduleURL == nil && savedEditor.clubLink.stringValue.isEmpty)
        button("Club schedule ↗")!.performClick(nil)
        precondition(opened.last == team.clubScheduleURL)
        let url = "https://gamesheetstats.com/seasons/12345/games/123"
        let game = GameSheetFinals.Row(away: "SHAW", home: "Sun Prairie", awayScore: 0, homeScore: 7,
                                       date: "Dec 5, 2026", url: url, awayDivision: "Pee Wee", homeDivision: "Pee Wee")
        let title = "SHAW 0 – 7 Sun Prairie"
        pending.removeValue(forKey: "SHAW")!.resume(returning: [game])
        until { labels().contains(title) }
        precondition(tickers.isEmpty)
        button("Show score ticker")!.performClick(nil)
        precondition(tickers.last?.path == "/seasons/12345/ticker" && tickers.last?.query?.contains("=7") == true)
        precondition(descendants(view).compactMap { $0 as? WKWebView }.count == 1 && labels().contains(title))
        button("Retry ticker")!.performClick(nil)
        precondition(tickers.count == 2 && descendants(view).compactMap { $0 as? WKWebView }.count == 1)
        button("Official schedule and box scores ↗")!.performClick(nil)
        precondition(opened.last?.path == "/seasons/12345/games")
        button("Hide score ticker")!.performClick(nil)
        precondition(descendants(view).compactMap { $0 as? WKWebView }.isEmpty)
        let preference = defaults.dictionary(forKey: "scores.tickers.v1")?[team.id] as? [String: Any]
        precondition(preference?["expanded"] as? Bool == false)
        precondition(labels().contains("Next scheduled game") && labels().contains("Recent finals") && labels().contains("Checking schedule…"))
        var watchRequests: [(String, ScheduledTeamGame, Int)] = []
        view.watchGame = { watchRequests.append(($0.id, $1, $2)) }
        let next = ScheduledTeamGame(id: "cup-game", opponent: "Bears", startsAt: asOf.addingTimeInterval(3600),
                                     location: "Sun Prarie", address: "Sun Prairie WI", status: .scheduled, sourceURL: URL(string: url))
        schedule!.resume(returning: [next])
        schedule = nil
        until { labels().contains("vs. Bears") }
        let zone = team.clubTimeZone!.abbreviation(for: next.startsAt!)!
        precondition(labels().contains { $0.contains("Sun Prairie Ice Arena") && $0.contains("Sheet TBD") && $0.contains(zone) })
        button("View on GameSheet")!.performClick(nil)
        precondition(opened.last?.absoluteString == url && scheduleRequests == 1)
        button("Watch on Rink A")!.performClick(nil)
        button("Watch on Rink B")!.performClick(nil)
        precondition(watchRequests.map { $0.2 } == [0, 1] && watchRequests.allSatisfy { $0.0 == team.id && $0.1 == next })
        precondition(scheduleRequests == 1, "Watch should receive the already displayed fixture")
        precondition(labels().contains("Favorite teams") && labels().contains("Favorite leagues and tournaments"))
        precondition(labels().contains("Spring Cup") && labels().contains("SHAW") && labels().contains("Pee Wee"))
        precondition(labels().contains { $0.hasPrefix("Pee Wee · Dec 5, 2026 · Season ") })
        let detail = button("Box score")!
        precondition(detail.accessibilityLabel()?.contains(title) == true)
        detail.performClick(nil)
        precondition(opened.last?.absoluteString == url)
        pending.removeValue(forKey: "Spring Cup")!.resume(throwing: URLError(.cannotConnectToHost))
        until { labels().contains("Detailed statistics unavailable. Try Reload or open All Games.") }
        view.layoutSubtreeIfNeeded()
        let scroll = descendants(view).compactMap { $0 as? NSScrollView }.first!
        precondition(scroll.documentView!.frame.width > 600 && scroll.documentView!.frame.height > 40)
        precondition(scroll.frame.maxY <= view.bounds.height && scroll.frame.minX >= 0)
        let card = descendants(view).compactMap { $0 as? NSBox }.first { $0.accessibilityLabel() == "SHAW" }!
        let scoreboard = descendants(view).compactMap { $0 as? NSTextField }.first { $0.stringValue == title }!
        let scoreFrame = scoreboard.convert(scoreboard.bounds, to: card)
        let boxFrame = detail.convert(detail.bounds, to: card)
        precondition(card.frame.width > 600 && card.frame.height > 90)
        precondition(scoreFrame.minX > 8 && scoreFrame.maxX <= boxFrame.minX && boxFrame.maxX <= card.bounds.maxX)
        view.reload()
        until { pending.count == 2 && schedule != nil }
        let day = DateInterval(start: asOf.addingTimeInterval(86_400), duration: 86_400)
        let tbd = ScheduledTeamGame(id: "club", opponent: "TBD", startsAt: nil, location: "", address: nil,
                                    status: .scheduled, scheduledDay: day, sourceURL: team.clubScheduleURL)
        schedule!.resume(returning: [tbd])
        schedule = nil
        until { labels().contains { $0.contains("Time TBD") && $0.contains("Rink TBD") } }
        precondition(labels().contains("Loading scores…"))
        button("View on Crossbar ↗")!.performClick(nil)
        precondition(opened.last == team.clubScheduleURL)
        view.deactivate()
        pending.removeValue(forKey: "SHAW")!.resume(returning: [game])
        pending.removeValue(forKey: "Spring Cup")!.resume(returning: [])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        precondition(button("Box score") == nil)
        view.activate()
        until { pending.count == 2 && schedule != nil }
        schedule!.resume(throwing: URLError(.notConnectedToInternet))
        schedule = nil
        until { labels().contains("Schedule unavailable. Try Reload.") }
        pending.removeValue(forKey: "SHAW")!.resume(returning: [game])
        pending.removeValue(forKey: "Spring Cup")!.resume(returning: [])
        until { labels().contains(title) }
        view.reload()
        until { pending.count == 2 && schedule != nil }
        let competing = ScheduledTeamGame(id: "other", opponent: "Coyotes", startsAt: next.startsAt, location: "South Ice",
                                          address: nil, status: .scheduled)
        schedule!.resume(returning: [next, competing])
        schedule = nil
        until { labels().contains("The schedules list different games at the same time.") }
        precondition(!labels().contains("vs. Bears") && !labels().contains("vs. Coyotes"))
        pending.removeValue(forKey: "SHAW")!.resume(returning: [])
        pending.removeValue(forKey: "Spring Cup")!.resume(returning: [])
        until { labels().contains("No completed games yet.") }
        view.reload()
        until { pending.count == 2 && schedule != nil }
        view.deactivate()
        schedule!.resume(returning: [next])
        schedule = nil
        pending.removeValue(forKey: "SHAW")!.resume(returning: [])
        pending.removeValue(forKey: "Spring Cup")!.resume(returning: [])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        precondition(!labels().contains("vs. Bears"))

        let edit = ScoreFavoriteEditor(favorite: league, page: nil)
        precondition(edit.alert.buttons.last?.title == "Remove Favorite")
        edit.name.stringValue = "Spring League"
        view.finishEditing(edit, original: league, response: .alertFirstButtonReturn)
        let reopened = ScoreFavorites(defaults: UserDefaults(suiteName: suite)!)
        precondition(reopened.all.map(\.name) == ["Spring League", "SHAW"])
        view.finishEditing(edit, original: reopened.all[0], response: .alertThirdButtonReturn)
        view.finishEditing(teamEditor, original: team, response: .alertThirdButtonReturn)
        precondition(!view.hasFavorites && changes == 5)
        for index in 1...12 {
            store.save(ScoreFavorite(kind: .team, name: "Club \(index)", link: "https://gamesheetstats.com/seasons/12345/teams/\(index)")!)
        }
        let many = FavoriteScoresView(store: store, loadFinals: { _ in [] }, loadSchedule: { _,_ in [] }, openURL: { _ in }, searchDirectory: { _ in })
        many.frame.size = NSSize(width: 720, height: 400)
        many.activate()
        until { descendants(many).compactMap { $0 as? NSTextField }.filter { $0.stringValue == "No completed games yet." }.count == 12 }
        until { descendants(many).compactMap { $0 as? NSTextField }.filter { $0.stringValue == "No upcoming game in the next four weeks." }.count == 12 }
        many.layoutSubtreeIfNeeded()
        let scroller = descendants(many).compactMap { $0 as? NSScrollView }.first!
        let last = descendants(many).compactMap { $0 as? NSBox }.first { $0.accessibilityLabel() == "Club 12" }!
        let document = scroller.documentView!
        let lastFrame = last.convert(last.bounds, to: document)
        precondition(document.frame.height > 2 * scroller.frame.height && !document.visibleRect.intersects(lastFrame))
        last.scrollToVisible(last.bounds)
        precondition(document.visibleRect.intersects(lastFrame))
        many.deactivate()
        print("PASS · Favorites, box scores, ticker lifecycle and preferences, responsive cards, scrolling and canceled results.")
    }
}
