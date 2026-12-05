import AppKit

@main
struct GameSheetFavoriteFinderChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        typealias Finder = GameSheetFavoriteFinder
        func url(_ text: String) -> URL { URL(string: text)! }
        let directory = GameSheetScores.directory
        let event = url("https://www.gamesheetinc.com/stats?seasonId=321-winter-cup&title=Winter%20Cup")
        let standings = url("https://gamesheetstats.com/seasons/321/standings")
        let team = url("https://gamesheetstats.com/seasons/321/teams/65/preview")
        let league = url("https://www.gamesheetinc.com/stats?leagueId=47-city-hockey&title=City%20Hockey")
        let unrelated = url("https://gamesheetstats.com/seasons/218/standings")
        precondition(Finder.competition(url: directory, title: "") == nil)
        precondition(Finder.competition(url: event, title: "GameSheet")?.name == "Winter Cup")
        precondition(Finder.competition(url: league, title: "")?.url.path == "/leagues/47/games")
        precondition(Finder.competition(url: standings, title: "Winter Cup")?.url.path == "/seasons/321/games")
        precondition(Finder.team(url: standings, name: "Cubs", division: "") == nil)
        precondition(Finder.team(url: url("https://example.com/seasons/321/teams/65"), name: "Cubs", division: "") == nil)
        precondition(Finder.acceptsReport(top: event, frame: standings, page: team, main: false))
        precondition(!Finder.acceptsReport(top: event, frame: unrelated, page: unrelated, main: false))
        precondition(!Finder.acceptsReport(top: team, frame: standings, page: standings, main: true))
        precondition(!Finder.acceptsReport(top: standings, frame: team, page: team, main: false))
        precondition(!Finder.acceptsReport(top: directory, frame: url("https://example.com"), page: team, main: false))
        precondition(Finder.acceptsReport(top: league, frame: standings, page: team, main: false))
        let chosen = Finder.team(url: team, name: "Cubs", division: "Pee Wee")!
        precondition(chosen.url == team && chosen.division == "Pee Wee")

        let editor = ScoreFavoriteEditor(favorite: nil, page: nil)
        editor.useFoundLink(chosen)
        precondition(editor.name.stringValue == "Cubs" && editor.division.stringValue == "Pee Wee")
        precondition(editor.alert.buttons[0].isEnabled && editor.selection?.hasTeamID == true)
        editor.name.stringValue = "Home team"
        editor.useFoundLink(chosen)
        precondition(editor.name.stringValue == "Home team")

        var picked: Finder.Choice?
        var attempts = 0
        var specific: [String] = []
        let finder = Finder(kind: .team, findTeams: { season, query in
            precondition(season == 321)
            specific.append(query)
            return [.init(name: "Cubs", division: "Squirt", url: url("https://gamesheetstats.com/seasons/321/teams/22")),
                    .init(name: "Cubs", division: "Pee Wee", url: team)]
        }) { picked = $0; attempts += 1 }
        func until(_ predicate: () -> Bool) {
            let limit = Date(timeIntervalSinceNow: 3)
            while !predicate(), Date() < limit { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
            precondition(predicate())
        }
        func tree(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(tree) }
        // Exercise the native picker offscreen on build hosts without a window server.
        finder.start(at: standings)
        let sheet = finder.panel
        let views = tree(sheet.contentView!)
        let field = views.compactMap { $0 as? NSSearchField }.first!
        let table = views.compactMap { $0 as? NSTableView }.first!
        func button(_ title: String) -> NSButton { views.compactMap { $0 as? NSButton }.first { $0.title == title }! }
        field.stringValue = "Cubs"
        button("Search").performClick(nil)
        until { table.numberOfRows == 2 }
        precondition(specific == ["Cubs"] && !button("Use This Team").isEnabled)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        until { button("Use This Team").isEnabled }
        sheet.setContentSize(NSSize(width: 520, height: 360))
        sheet.contentView!.layoutSubtreeIfNeeded()
        precondition(table.visibleRect.width > 360 && table.visibleRect.height > 80)
        for control in [button("Use This Team"), button("Browse Standings"), button("Search"), button("Cancel")] {
            let frame = control.convert(control.bounds, to: sheet.contentView)
            precondition(sheet.contentView!.bounds.insetBy(dx: -1, dy: -1).contains(frame) && frame.width > 35)
        }
        button("Use This Team").performClick(nil)
        until { attempts == 1 }
        precondition(picked == chosen)
        let cancel = Finder(kind: .team) { picked = $0; attempts += 1 }
        cancel.start(at: standings)
        let cancelPanel = cancel.panel
        tree(cancelPanel.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "Cancel" }!.performClick(nil)
        until { attempts == 2 }
        precondition(picked == nil && editor.name.stringValue == "Home team")

        // A fresh favorite needs only the spectator's query. The same club can have
        // distinct public registrations in two competitions, even in one division.
        func catalog(_ day: String, _ firstID: Int) -> GameSheetTeamCatalog {
            let json = """
              {"version":1,"date":"\(day)","events":[
                {"id":321,"title":"Winter Cup","teams":[{"id":\(firstID),"name":"Cubs","division":"Pee Wee"}]},
                {"id":654,"title":"City Invitational","teams":[{"id":87,"name":"Cubs","division":"Squirt"}]}
              ]}
              """
            return try! GameSheetTeamCatalog(data: Data(json.utf8))
        }
        let current = catalog("2026-12-05", 65), newer = catalog("2026-12-12", 888)
        var update: CheckedContinuation<GameSheetTeamCatalog?, Never>?
        var catalogPick: Finder.Choice?
        let global = Finder(kind: .team, findTeams: { _, _ in preconditionFailure("Required a season for a global team name") },
                            initialCatalog: current, latestCatalog: { await withCheckedContinuation { update = $0 } }) { catalogPick = $0 }
        global.start(at: nil, query: "Cubs")
        let controls = tree(global.panel.contentView!)
        let searchField = controls.compactMap { $0 as? NSSearchField }.first!
        let resultList = controls.compactMap { $0 as? NSTableView }.first!
        func globalButton(_ title: String) -> NSButton { controls.compactMap { $0 as? NSButton }.first { $0.title == title }! }
        precondition(searchField.stringValue == "Cubs" && resultList.numberOfRows == 2 && !globalButton("Use This Team").isEnabled)
        precondition(!globalButton("Choose Competition…").isHidden && resultList.tableColumns.map(\.title) == ["Team", "Division", "Competition"])
        let eventColumn = resultList.tableColumns[2]
        let rowLabels = (0..<2).map {
            (global.tableView(resultList, viewFor: eventColumn, row: $0) as? NSTextField)?.stringValue
        }
        precondition(Set(rowLabels.compactMap { $0 }) == ["Winter Cup", "City Invitational"])
        resultList.selectRowIndexes(IndexSet(integer: rowLabels.firstIndex(of: "Winter Cup")!), byExtendingSelection: false)
        until { update != nil }
        update?.resume(returning: newer)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        globalButton("Use This Team").performClick(nil)
        precondition(catalogPick == chosen, "Background refresh replaced a selection")

        let missing = Finder(kind: .team, initialCatalog: nil, latestCatalog: { nil }) { _ in }
        missing.start(at: nil, query: "Never Seen")
        let missingUI = tree(missing.panel.contentView!)
        precondition(missingUI.compactMap { $0 as? NSTableView }.first?.numberOfRows == 0)
        precondition(missingUI.compactMap { $0 as? NSButton }.first { $0.title == "Use This Team" }?.isEnabled == false)
        until { missingUI.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("Choose a competition") } }

        let unknown = Finder(kind: .team, initialCatalog: current, latestCatalog: { nil }) { _ in }
        unknown.start(at: nil, query: "No Such Hockey Club")
        let unknownUI = tree(unknown.panel.contentView!)
        precondition(unknownUI.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("No matches") })
        precondition(unknownUI.compactMap { $0 as? NSTableView }.first?.numberOfRows == 0)
        print("PASS · Team-name-only search, competitions and divisions, dated index, missing data, background refresh, scoped and embedded pages, selection, cancel, editable label and layout.")
    }
}
