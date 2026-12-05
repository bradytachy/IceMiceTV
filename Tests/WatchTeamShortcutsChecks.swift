import AppKit

@main
struct WatchTeamShortcutsChecks {
    @MainActor private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor private static func button(_ title: String, in view: NSView) -> NSButton {
        descendants(view).compactMap { $0 as? NSButton }.first { $0.title == title }!
    }

    @MainActor private static func shortcuts() {
        func team(_ id: Int, _ name: String) -> ScoreFavorite {
            ScoreFavorite(kind: .team, name: name, link: "https://gamesheetstats.com/seasons/400/teams/\(id)/preview")!
        }
        let league = ScoreFavorite(kind: .league, name: "Sample League", link: "https://gamesheetstats.com/leagues/55")!
        let favorites = (1...24).map { team($0, "Example team \($0)") }
        let bar = WatchTeamShortcuts(frame: NSRect(x: 0, y: 0, width: 720, height: 42))
        var picks: [(String, Int)] = []
        var paneChanges: [Int] = []
        bar.onPick = { favorite, pane in picks.append((favorite.id, pane)) }
        bar.onPaneChange = { paneChanges.append($0) }

        bar.update([league])
        precondition(bar.isHidden)
        bar.update(favorites + [league])
        precondition(!bar.isHidden)
        bar.layoutSubtreeIfNeeded()
        let views = descendants(bar)
        let buttons = views.compactMap { $0 as? NSButton }.map(\.title)
        precondition(!buttons.contains(league.name) && favorites.allSatisfy { buttons.contains($0.name) })
        let selector = views.compactMap { $0 as? NSSegmentedControl }.first!
        precondition(selector.segmentCount == 2 && selector.label(forSegment: 0) == "Rink A" && selector.label(forSegment: 1) == "Rink B")
        precondition(selector.selectedSegment == 0)
        let selectorRect = selector.convert(selector.bounds, to: bar)
        precondition(bar.bounds.contains(selectorRect) && selectorRect.width > 0)
        let first = button(favorites[0].name, in: bar), last = button(favorites.last!.name, in: bar)
        let scroll = views.compactMap { $0 as? NSScrollView }.first!
        let clip = scroll.contentView
        precondition(scroll.documentView!.frame.width > clip.bounds.width && clip.bounds.width > 0)
        let scrollRect = scroll.convert(scroll.bounds, to: bar)
        precondition(bar.bounds.contains(scrollRect) && !scrollRect.intersects(selectorRect))
        first.performClick(nil)
        selector.selectedSegment = 1
        _ = selector.sendAction(selector.action, to: selector.target)
        precondition(paneChanges == [1] && picks.count == 1)
        // Scroll to the end as a user dragging the horizontal scroller would.
        // An offscreen AppKit control can defer scrollToVisible until it has a window.
        let document = scroll.documentView!
        document.layoutSubtreeIfNeeded()
        clip.scroll(to: NSPoint(x: document.bounds.maxX - clip.bounds.width, y: clip.bounds.minY))
        scroll.reflectScrolledClipView(clip)
        // AppKit lays out rounded buttons by their alignment rect. The frame includes
        // transparent focus-ring margins which differ between macOS versions.
        let buttonContent = last.alignmentRect(forFrame: last.frame)
        let lastRect = last.superview!.convert(buttonContent, to: clip)
        let visible = lastRect.intersection(clip.bounds)
        precondition(clip.bounds.minX > 0 && visible.width >= lastRect.width - 1 && visible.height >= 15,
                     "Last team control at \(lastRect) is outside the scrolled viewport \(clip.bounds)")
        last.performClick(nil)
        precondition(picks.map { $0.0 } == [favorites.first!.id, favorites.last!.id] && picks.map { $0.1 } == [0, 1])

        let renamed = team(1, "Renamed team")
        bar.update([renamed, league])
        let remaining = descendants(bar).compactMap { $0 as? NSButton }.map(\.title)
        precondition(remaining.contains(renamed.name) && !remaining.contains(favorites[0].name) && !remaining.contains(favorites[1].name))
        button(renamed.name, in: bar).performClick(nil)
        precondition(picks.last?.0 == renamed.id)
        let twins = ["12U", "10U"].enumerated().map { i, level in
            ScoreFavorite(kind: .team, name: "Lake Club", link: "https://gamesheetstats.com/seasons/400/teams/\(105 + i)", division: level)!
        }
        bar.update(twins)
        for favorite in twins {
            button("\(favorite.name) · \(favorite.division)", in: bar).performClick(nil)
            precondition(picks.last?.0 == favorite.id)
        }
        bar.update([])
        precondition(bar.isHidden)
    }

    @MainActor private static func chooser() {
        let surfaces = [Surface(id: 15, label: "Central Rink · East", location: "Lake City"),
                        Surface(id: 20, label: "Central Rink · West", location: "Lake City"),
                        Surface(id: 52, label: "Ice Pavilion · Main", location: "Mountain City")]
        let chooser = RinkChooser(surfaces: surfaces)
        var picks: [Int?] = []
        let receive: (Int?) -> Void = { picks.append($0) }
        let gameDetail = "Example team vs. Lake Club\nJanuary 16, 2027 at 12:15 PM\nCentral Rink · West"
        func context(_ match: RinkChooser.TeamContext.Match) -> RinkChooser.TeamContext {
            RinkChooser.TeamContext(title: "Example team", detail: gameDetail, match: match)
        }

        chooser.prepare(pane: 0, selected: 15, team: context(.loading), onPick: receive)
        let view = chooser.view
        let table = descendants(view).compactMap { $0 as? NSTableView }.first!
        let search = descendants(view).compactMap { $0 as? NSSearchField }.first!
        precondition(!search.isEnabled && !table.isEnabled && table.numberOfRows == 0)
        precondition(!button("Play on A", in: view).isEnabled && picks.isEmpty)
        chooser.cancel()
        precondition(picks.isEmpty)

        chooser.prepare(pane: 1, selected: 52, team: context(.exact(20)), onPick: receive)
        precondition(picks.isEmpty)
        let play = button("Play on B", in: view)
        precondition(table.numberOfRows == 1 && table.selectedRow == 0 && play.isEnabled)
        view.layoutSubtreeIfNeeded()
        let detail = descendants(view).compactMap { $0 as? NSTextField }.first { $0.stringValue == gameDetail }!
        let tableScroll = table.enclosingScrollView!
        let detailBox = detail.convert(detail.bounds, to: view)
        let searchBox = search.convert(search.bounds, to: view)
        let tableBox = tableScroll.convert(tableScroll.bounds, to: view)
        let playBox = play.convert(play.bounds, to: view)
        precondition(detailBox.height >= 36 && detailBox.minY >= searchBox.maxY && view.bounds.contains(detailBox))
        precondition(tableBox.height >= 100 && tableBox.maxY <= searchBox.minY && tableBox.minY >= playBox.maxY)
        precondition(playBox.height >= 18 && view.bounds.contains(playBox))
        play.performClick(nil)
        precondition(picks == [20])

        chooser.prepare(pane: 0, selected: 52, team: context(.candidates([15, 20])), onPick: receive)
        precondition(table.numberOfRows == 2 && table.selectedRow == -1 && picks == [20])
        precondition(!button("Play on A", in: view).isEnabled)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        button("Play on A", in: view).performClick(nil)
        precondition(picks == [20, 20])

        chooser.prepare(pane: 1, selected: 20, team: context(.candidates([15, 20])), onPick: receive)
        let expand = button("Search all rinks", in: view)
        expand.performClick(nil)
        search.stringValue = "Mountain"
        chooser.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        precondition(table.numberOfRows == 1 && picks.count == 2)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        button("Play on B", in: view).performClick(nil)
        precondition(picks == [20, 20, 52])

        for match: RinkChooser.TeamContext.Match in [.manual, .exact(9876), .candidates([8765])] {
            chooser.prepare(pane: 1, selected: 15, team: context(match), onPick: receive)
            precondition(table.numberOfRows == 3 && table.selectedRow == -1 && search.isEnabled)
            precondition(!button("Play on B", in: view).isEnabled && picks.count == 3)
        }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        precondition(button("Play on B", in: view).isEnabled)
        chooser.cancel()
        precondition(!button("Play on B", in: view).isEnabled)
        button("Play on B", in: view).performClick(nil)
        precondition(picks.count == 3)

        chooser.prepare(pane: 0, selected: 52, onPick: receive)
        precondition(table.numberOfRows == 3 && table.selectedRow == 2 && search.stringValue.isEmpty && search.isEnabled)
        precondition(picks.count == 3)
        button("Play on A", in: view).performClick(nil)
        precondition(picks == [20, 20, 52, 52])
    }

    @MainActor static func main() {
        _ = NSApplication.shared
        shortcuts()
        chooser()
        print("PASS · Watch favorite buttons, rink targets, scrolling, updates, suggested surfaces, manual search, and cancellation.")
    }
}
