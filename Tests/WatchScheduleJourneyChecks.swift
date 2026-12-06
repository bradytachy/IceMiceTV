import AppKit

/// Stops between issuing and receiving one public schedule request so a pane can change in flight.
private actor DelayedResponse {
    private var continuation: CheckedContinuation<Void, Never>?

    var isWaiting: Bool { continuation != nil }

    func wait() async {
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

@main @MainActor private enum WatchScheduleJourneyChecks {
    static func elements<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { elements(type, in: $0) }
    }

    static func button(_ title: String, in root: NSView) -> NSButton {
        guard let found = elements(NSButton.self, in: root).first(where: { $0.title == title }) else {
            fatalError("Missing \(title)")
        }
        return found
    }

    static func until(_ description: String, _ condition: () async -> Bool) async {
        let end = ProcessInfo.processInfo.systemUptime + 5
        while !(await condition()) {
            precondition(ProcessInfo.processInfo.systemUptime < end, description)
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    static func favorite(_ id: Int, _ name: String, division: String = "", club: Bool = false) -> ScoreFavorite {
        ScoreFavorite(kind: .team, name: name, link: "https://gamesheetstats.com/seasons/71/teams/\(id)",
                      division: division, clubScheduleLink: club ? "https://club.example.org/team/\(id)/games" : "",
                      clubTimeZone: TimeZone(identifier: "America/Chicago")!)!
    }

    static func checkRememberedSheet(_ resolver: ScheduledRinkResolver, surfaces: [Surface], now: Date) async {
        let suite = "test.icemicetv.sheet." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let team = favorite(40, "Blue"), other = favorite(41, "Blue")
        let chooser = RinkChooser(surfaces: surfaces)
        let table = elements(NSTableView.self, in: chooser.view).first!
        let remember = button("Remember this sheet for this team", in: chooser.view)
        var play: NSButton { button("Play on A", in: chooser.view) }
        var played: [Int] = []
        var lookup: WatchScheduleLookup?
        func open(_ favorite: ScoreFavorite, _ location: String) async {
            lookup?.cancel()
            // Start a fresh lookup with the same defaults to exercise restoration from disk-backed preferences.
            lookup = WatchScheduleLookup(resolver: resolver, preferences: defaults) { _, _ in
                [ScheduledTeamGame(id: "second-day", opponent: "Opponent TBD", startsAt: nil,
                                   location: location, address: "Sun Prairie, WI", status: .scheduled,
                                   scheduledDay: DateInterval(start: now, duration: 86400))]
            }
            var ready = false
            lookup?.start(favorite, now: now) { result in
                chooser.prepare(pane: 0, selected: nil, team: result) { id in
                    if let id { played.append(id) }
                }
                if case .loading = result.match { return }
                precondition(result.detail.contains("Sun Prairie Ice Arena") && result.detail.contains("Time TBD"))
                ready = true
            }
            await until("Sheet preference test never received the published fixture") { ready }
        }
        func select(_ text: String) {
            let row = (0..<table.numberOfRows).first { index in
                guard let cell = table.delegate?.tableView?(table, viewFor: table.tableColumns[0], row: index) ?? nil else { return false }
                return elements(NSTextField.self, in: cell).contains { $0.stringValue.contains(text) }
            }!
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }

        await open(team, "Sun Prairie")
        precondition(table.numberOfRows == 2 && table.selectedRow == -1 && !remember.isHidden && played.isEmpty)
        select("Tubbs")
        remember.performClick(nil)
        play.performClick(nil)
        precondition(played == [1831])
        await open(team, "Sun Prarie")
        precondition(table.numberOfRows == 2 && table.selectedRow >= 0 && remember.state == .on && play.isEnabled)
        precondition(played == [1831])
        play.performClick(nil)
        precondition(played == [1831, 1831])

        await open(other, "Sun Prairie")
        precondition(table.selectedRow == -1 && remember.state == .off)
        await open(team, "Sun Prairie Ice Arena · Cardinal Rink")
        precondition(table.numberOfRows == 1 && remember.isHidden && play.isEnabled)
        play.performClick(nil)
        precondition(played.last == 1830)
        await open(team, "Sun Prairie Ice Arena Rink 9")
        precondition(remember.isHidden && table.selectedRow == -1)
        await open(team, "Sun Prairie")
        select("Cardinal")
        play.performClick(nil)
        await open(team, "Sun Prairie")
        play.performClick(nil)
        precondition(played.suffix(2) == [1830, 1830])
        remember.performClick(nil)
        play.performClick(nil)
        await open(team, "Sun Prairie")
        precondition(table.selectedRow == -1 && remember.state == .off && !play.isEnabled)
        lookup?.cancel()
    }

    static func main() async throws {
        _ = NSApplication.shared
        let now = ISO8601DateFormatter().date(from: "2026-12-05T18:30:00Z")!
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
        let surfaces = try JSONDecoder().decode([Surface].self, from: Data(contentsOf: base.appendingPathComponent("surfaces.json")))
        let resolver = ScheduledRinkResolver(surfaces: surfaces, catalogData: try Data(contentsOf: base.appendingPathComponent("data/catalog.js")))
        let direct = WatchScheduleLookup(resolver: resolver) { _, _ in fatalError("Scores handoff must not reload a schedule") }
        let shown = ScheduledTeamGame(id: "shown", opponent: "Example opponent", startsAt: now,
            location: "Sun Prarie", address: "Sun Prairie, WI", status: .live, sheet: "Cardinal Rink")
        let context = direct.start(favorite(47, "Example team"), game: shown)
        let directChooser = RinkChooser(surfaces: surfaces)
        var panes: [Int?] = [2200, 2201]
        directChooser.prepare(pane: 1, selected: panes[1], team: context) { panes[1] = $0 }
        precondition(elements(NSSearchField.self, in: directChooser.view).first?.stringValue == "Sun Prairie Ice Arena · Rink A - Cardinal Rink")
        precondition(panes == [2200, 2201] && button("Play on B", in: directChooser.view).isEnabled)
        directChooser.cancel()
        button("Play on B", in: directChooser.view).performClick(nil)
        precondition(panes == [2200, 2201])
        directChooser.prepare(pane: 1, selected: panes[1], team: context) { panes[1] = $0 }
        button("Play on B", in: directChooser.view).performClick(nil)
        precondition(panes == [2200, 1830])
        direct.cancel()
        await checkRememberedSheet(resolver, surfaces: surfaces, now: now)
        let opponent = "Ice Cats"
        let fixture = ScheduledTeamGame(id: "registered", opponent: opponent, startsAt: now, location: "Ice Arena", address: nil, status: .scheduled)
        let dateOnlyFinal = ScheduledTeamGame(id: "club", opponent: opponent, startsAt: nil, location: "Ice Arena", address: nil,
                                              status: .final, scheduledDay: DateInterval(start: now.addingTimeInterval(-3600), duration: 86400))
        precondition(GameSheetTeamSchedule.next(in: WatchSchedules.reconcile([fixture], [dateOnlyFinal]), now: now) == nil)
        let secondGame = ScheduledTeamGame(id: "second", opponent: opponent, startsAt: now.addingTimeInterval(7200), location: "Other Arena", address: nil, status: .scheduled)
        precondition(WatchSchedules.reconcile([fixture, secondGame], [dateOnlyFinal]).count == 3)
        let delayed = DelayedResponse()
        let provider: WatchSchedules.Fetch = { selected, date in
            try await GameSheetTeamSchedule.read(selected, now: date) { url in
                precondition(url.host == "gamesheetstats.com" && url.path == "/api/unified-games/71")
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
                let id = Int(query.first(where: { $0.name == "team" })!.value!)!
                if id == 7 || id == 12 { throw URLError(.notConnectedToInternet) }
                if id == 8 { await delayed.wait() }
                if id == 9 { return Data(#"{"data":[],"meta":{"filtered":0}}"#.utf8) }
                let venues = [1: "Sun Prairie Ice Arena Rink A - Cardinal Rink", 2: "New Richmond Sports Center",
                              3: "Sun Prairie Ice Arena", 4: "Unlisted Winter Pavilion", 5: "Rink A",
                              6: "New Richmond Sports Center", 8: "New Richmond Sports Center",
                              10: "New Richmond Sports Center", 11: "Sun Prairie Ice Arena - Cardinal"]
                let row: [String: Any] = [
                    "gameId": id, "status": [6, 10].contains(id) ? "final" : "scheduled", "location": venues[id]!,
                    "timeStampZulu": id == 10 ? "2026-12-05T18:00:00Z" : "2026-12-05T20:30:00Z", "visitor": ["id": id, "title": "Competitive team"],
                    "home": ["id": 55, "title": "Ice Cats"]
                ]
                return try JSONSerialization.data(withJSONObject: ["data": [row], "meta": ["filtered": 1]])
            }
        }
        let club: WatchSchedules.Fetch = { favorite, _ in
            let page = favorite.clubScheduleURL!, zone = favorite.clubTimeZone!
            let time = ["Harriers": "TBD", "Badgers": "12:00 PM", "Panthers": "2:30 PM", "Otter Bay": "2:30 PM"][favorite.name]!
            let opponent = favorite.name == "Panthers" ? "Different Club" : "Ice Cats"
            let html = """
            <html><head><title>Club Games</title></head><body><h1>Regular Season 2026</h1><h3>Game Schedule</h3>
            <div class="row"><h1>Dec</h1><h1>5</h1><h2>vs. \(opponent)</h2><h3>\(time)</h3>
            <a href="https://www.google.com/maps/search/?q=450+Sports+Center+Rd,+New+Richmond,+WI+54017">New Richmond Sports Complex</a>
            </div></body></html>
            """
            return try CrossbarSchedule.read(Data(html.utf8), page: page, timeZone: zone)
        }
        let lookup = WatchScheduleLookup(resolver: resolver) { favorite, date in
            try await WatchSchedules.games(favorite, date, gameSheet: provider, club: club)
        }
        let bar = WatchTeamShortcuts(frame: .init(x: 0, y: 0, width: 1200, height: 42))
        let chooser = RinkChooser(surfaces: surfaces)
        let teams = [favorite(1, "Harbor", division: "12U"), favorite(2, "Harbor", division: "10U"),
                     favorite(3, "Foxes"), favorite(4, "Owls"), favorite(5, "Wolves"), favorite(6, "Lions"),
                     favorite(7, "Hawks"), favorite(8, "Otters"), favorite(9, "Harriers", club: true),
                     favorite(10, "Badgers", club: true), favorite(11, "Panthers", club: true),
                     favorite(12, "Otter Bay", club: true)]
        bar.update(teams)
        let pane = elements(NSSegmentedControl.self, in: bar).first!
        let table = elements(NSTableView.self, in: chooser.view).first!
        let search = elements(NSSearchField.self, in: chooser.view).first!
        var targets: [Int?] = [100, 200]
        var completed: [RinkChooser.TeamContext] = []
        bar.onPaneChange = { _ in lookup.cancel(); chooser.cancel() }
        bar.onPick = { favorite, target in
            lookup.start(favorite, now: now) { context in
                chooser.prepare(pane: target, selected: targets[target], team: context) { id in targets[target] = id }
                if case .loading = context.match { return }
                completed.append(context)
            }
        }

        func selectPane(_ index: Int) {
            pane.selectedSegment = index
            _ = pane.sendAction(pane.action, to: pane.target)
        }
        func pick(_ label: String) async -> RinkChooser.TeamContext {
            let count = completed.count
            button(label, in: bar).performClick(nil)
            await until("No schedule response for \(label)") { completed.count == count + 1 }
            return completed.last!
        }
        func play(_ index: Int) { button(index == 0 ? "Play on A" : "Play on B", in: chooser.view).performClick(nil) }

        let first = await pick("Harbor · 12U")
        guard case .exact(1830) = first.match else { fatalError("Expected an exact rink for the first registration") }
        precondition(first.detail.contains("Ice Cats") || first.title.contains("Ice Cats"))
        precondition(table.numberOfRows == 1 && targets == [100, 200])
        play(0)
        precondition(targets == [1830, 200])

        selectPane(1)
        let second = await pick("Harbor · 10U")
        guard case .exact(860) = second.match else { fatalError("The second registration needs its own venue") }
        play(1)
        precondition(targets == [1830, 860])

        let uncertain = await pick("Foxes")
        guard case .candidates(let choices) = uncertain.match else { fatalError("Both published ice sheets should be offered") }
        precondition(Set(choices) == [1830, 1831] && table.numberOfRows == 2 && table.selectedRow == -1)
        precondition(!button("Play on B", in: chooser.view).isEnabled && targets == [1830, 860])
        let row = (0..<table.numberOfRows).first { index in
            let cell = table.delegate?.tableView?(table, viewFor: table.tableColumns[0], row: index) ?? nil
            return cell.map { elements(NSTextField.self, in: $0).contains { $0.stringValue.contains("Tubbs") } } == true
        }!
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        play(1)
        precondition(targets == [1830, 1831])

        for label in ["Owls", "Wolves", "Lions", "Hawks"] {
            let fallback = await pick(label)
            guard case .manual = fallback.match else { fatalError("\(label) should fall back to manual rink search") }
            precondition(!fallback.detail.isEmpty && table.selectedRow == -1 && search.stringValue == fallback.search)
            precondition(!button("Play on B", in: chooser.view).isEnabled && targets == [1830, 1831])
            if !fallback.search.isEmpty {
                button("Search all rinks", in: chooser.view).performClick(nil)
            }
            precondition(table.numberOfRows == surfaces.count && table.selectedRow == -1)
        }
        let tbd = await pick("Harriers")
        guard case .candidates([860]) = tbd.match else { fatalError("A known venue with an unpublished time needs confirmation") }
        precondition(tbd.detail.contains("Time TBD") && table.selectedRow == -1 && !button("Play on B", in: chooser.view).isEnabled)
        let final = await pick("Badgers")
        guard case .manual = final.match else { fatalError("A final must take precedence over the original club fixture") }
        precondition(final.detail.contains("No live or upcoming"))
        let conflicts = await pick("Panthers")
        guard case .manual = conflicts.match else { fatalError("Two different opponents at the same time must not pick a rink") }
        precondition(conflicts.detail.contains("same time") && table.selectedRow == -1)
        let clubOnly = await pick("Otter Bay")
        guard case .exact(860) = clubOnly.match else { fatalError("A club schedule with a venue/address should work when GameSheet is unavailable") }
        precondition(targets == [1830, 1831])
        selectPane(0)
        _ = await pick("Owls")
        search.stringValue = "Wilson Park Ice Arena"
        chooser.controlTextDidChange(.init(name: NSControl.textDidChangeNotification, object: search))
        precondition(table.numberOfRows == 1)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        play(0)
        precondition(targets == [2517, 1831])

        let count = completed.count
        button("Otters", in: bar).performClick(nil)
        await until("Fixture request did not suspend") { await delayed.isWaiting }
        selectPane(1)
        _ = await pick("Harbor · 10U")
        await delayed.release()
        try await Task.sleep(nanoseconds: 70_000_000)
        precondition(completed.count == count + 1 && targets == [2517, 1831])
        play(1)
        precondition(targets == [2517, 860])
        lookup.cancel()
        chooser.cancel()
        print("PASS: Watch shortcuts resolve each registration's schedule, offer rink choices, keep panes independent, and discard a canceled lookup.")
    }
}
