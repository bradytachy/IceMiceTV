import AppKit

@main struct RinkChooserChecks {
    static func main() {
        _ = NSApplication.shared
        let list = (0..<4663).map { i in
            Surface(id: i, label: "Arena \(i) · Main", location: i == 3491 ? "Montréal, Québec, Canada" : "Example")
        }
        let picker = RinkChooser(surfaces: list)
        var selections: [Int?] = []
        picker.prepare(pane: 1, selected: 1337) { selections.append($0) }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let views = descendants(picker.view)
        let search = views.compactMap { $0 as? NSSearchField }.first!
        let table = views.compactMap { $0 as? NSTableView }.first!
        let play = views.compactMap { $0 as? NSButton }.first { $0.title == "Play on B" }!
        let clear = views.compactMap { $0 as? NSButton }.first { $0.title == "Clear rink" }!
        precondition(table.numberOfRows == list.count && table.selectedRow == 1337)
        search.stringValue = "montreal 3491"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        precondition(table.numberOfRows == 1)
        play.performClick(nil)
        precondition(selections == [3491])
        clear.performClick(nil)
        precondition(selections == [3491, nil])
        picker.prepare(pane: 0, selected: nil) { selections.append($0) }
        precondition(!clear.isEnabled && table.numberOfRows == list.count && table.selectedRow == 0)
        search.stringValue = "not a surface"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        precondition(table.numberOfRows == 0 && !play.isEnabled)
        print("PASS · Native picker handles 4,663 surfaces, accent-insensitive search, selected targets, empty results and clearing.")
    }
}
