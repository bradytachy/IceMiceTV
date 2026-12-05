import AppKit
import ObjectiveC
import WebKit

// Only the sheet presentation is replaced. The real editor and picker stay connected
// through their controls and production callbacks on hosts without a WindowServer.
@MainActor private var presentedAlert: NSAlert?
@MainActor private var respondToAlert: ((NSApplication.ModalResponse) -> Void)?
@MainActor private var presentedPicker: NSPanel?

private extension NSAlert {
    @MainActor @objc func captureFavoriteEditor(_ window: NSWindow, handler: ((NSApplication.ModalResponse) -> Void)?) {
        presentedAlert = self
        respondToAlert = handler
    }
}

private extension NSWindow {
    @MainActor @objc func captureFavoritePicker(_ sheet: NSWindow, handler: ((NSApplication.ModalResponse) -> Void)?) {
        presentedPicker = sheet as? NSPanel
    }
}

@main @MainActor private enum FavoriteFinderJourneyChecks {
    struct Registration {
        let query, name, division, competition, id: String
    }

    static let registrations = [
        Registration(query: "Harbor Peewee A", name: "Harbor", division: "Pee Wee",
                     competition: "Harbor Invitational", id: "seasons/91001/teams/101"),
        Registration(query: "Harbor Squirt B", name: "Harbor", division: "Squirt B-WI, B2-MN",
                     competition: "Winter Classic", id: "seasons/91002/teams/102"),
        Registration(query: "North Shore Black", name: "North Shore Black", division: "Squirt B-WI, B2-MN",
                     competition: "Winter Classic", id: "seasons/91002/teams/103")
    ]

    static func intercept(_ cls: AnyClass, _ action: Selector, with replacement: Selector) {
        let original = class_getInstanceMethod(cls, action)!
        let standIn = class_getInstanceMethod(cls, replacement)!
        method_exchangeImplementations(original, standIn)
    }

    static func views<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        guard !root.isHidden else { return [] }
        return (root as? T).map { [$0] } ?? root.subviews.flatMap { views(type, in: $0) }
    }

    static func click(_ title: String, in root: NSView) {
        guard let button = views(NSButton.self, in: root).first(where: { $0.title == title && $0.isEnabled }) else {
            fatalError("Missing enabled button: \(title)")
        }
        button.performClick(nil)
    }

    static func until(_ message: String, _ condition: () -> Bool) {
        let timeout = Date().addingTimeInterval(5)
        while !condition(), Date() < timeout { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        precondition(condition(), message)
    }

    static func match(_ team: Registration, in table: NSTableView) -> Int? {
        (0..<table.numberOfRows).first { row in
            let fields = table.tableColumns.map { column -> String in
                let cell = table.delegate?.tableView?(table, viewFor: column, row: row) ?? nil
                return (cell as? NSTextField)?.stringValue ?? ""
            }
            return fields.count == 3 && fields[0] == team.name && fields[1] == team.division
                && fields[2].contains(team.competition)
        }
    }

    static func add(_ team: Registration, in scores: ScoresView, searchFromEditor: Bool) {
        presentedAlert = nil
        presentedPicker = nil
        respondToAlert = nil
        click("Add Favorite…", in: scores)
        guard let alert = presentedAlert, let form = alert.accessoryView, let save = respondToAlert else {
            fatalError("Add Favorite did not open the editor")
        }
        let name = views(NSTextField.self, in: form).first { $0.placeholderString == "Type a team name" }!
        if searchFromEditor { name.stringValue = team.query }
        click("Find My Team…", in: form)
        guard let finder = presentedPicker?.contentView else { fatalError("The team finder did not open") }
        precondition(views(WKWebView.self, in: finder).isEmpty && views(NSSecureTextField.self, in: finder).isEmpty)
        let query = views(NSSearchField.self, in: finder).first!
        if searchFromEditor {
            precondition(query.stringValue == team.query)
        } else {
            precondition(query.stringValue.isEmpty)
            query.stringValue = team.query
            click("Search", in: finder)
        }
        let table = views(NSTableView.self, in: finder).first!
        until("Could not find the expected team, division and competition for \(team.query)") {
            match(team, in: table) != nil
        }
        table.selectRowIndexes(IndexSet(integer: match(team, in: table)!), byExtendingSelection: false)
        click("Use This Team", in: finder)
        let link = views(NSTextField.self, in: form).first { $0.accessibilityLabel() == "GameSheet link" }!
        precondition(link.stringValue == "https://gamesheetstats.com/\(team.id)/preview")
        precondition(name.stringValue == team.name && alert.buttons[0].isEnabled)
        name.stringValue = team.query
        save(.alertFirstButtonReturn)
        precondition(views(NSTextField.self, in: scores).contains { $0.stringValue == team.query })
    }

    static func linkTournament(store: ScoreFavorites, scores: ScoresView) {
        let source = registrations[0]
        func openManager() {
            guard let card = views(NSBox.self, in: scores).first(where: { $0.accessibilityLabel() == source.query }) else {
                fatalError("Missing team card")
            }
            click("Competitions…", in: card)
        }
        let choice = Registration(query: "Harbor", name: "Harbor", division: "Pee Wee", competition: "Spring Cup",
                                  id: "seasons/91003/teams/104")
        for accepted in [false, true] {
            openManager()
            respondToAlert?(.alertFirstButtonReturn)
            guard let finder = presentedPicker?.contentView, let table = views(NSTableView.self, in: finder).first else {
                fatalError("Registration finder did not open")
            }
            until("Missing spring registration") { match(choice, in: table) != nil }
            precondition(match(registrations[1], in: table) == nil)
            table.selectRowIndexes(IndexSet(integer: match(choice, in: table)!), byExtendingSelection: false)
            click("Use This Team", in: finder)
            precondition(presentedAlert?.messageText.contains(source.query) == true && presentedAlert?.buttons.first?.title == "Link registration")
            precondition(store.all.first { $0.id == source.id }?.additional.isEmpty == true)
            respondToAlert?(accepted ? .alertFirstButtonReturn : .alertSecondButtonReturn)
            precondition(store.all.first { $0.id == source.id }?.additional.count == (accepted ? 1 : 0))
        }
        precondition(store.all.first { $0.id == registrations[1].id }?.additional.isEmpty == true)
        scores.openFavorite(store.all.first { $0.id == source.id }!)
        precondition(views(NSTextField.self, in: scores).contains { $0.stringValue == source.query })
        openManager()
        let picker = presentedAlert?.accessoryView as! NSPopUpButton
        picker.selectItem(at: 1)
        respondToAlert?(.alertThirdButtonReturn)
        precondition(store.all.first { $0.id == source.id }?.additional.isEmpty == true)
    }

    static func openFromGuide(store: ScoreFavorites, scores: ScoresView) throws {
        // In-process WebKit renders the bundled Guide JS in CI without an external WebContent service.
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/web")
        let markup = try String(contentsOf: base.appendingPathComponent("index.html"), encoding: .utf8)
        let script = try String(contentsOf: base.appendingPathComponent("app.js"), encoding: .utf8)
        let bridge = """
        window.iceMiceTVEmbeddedGuide = true;
        window.webkit = {messageHandlers: {iceMiceTVTeams: {postMessage: id => window.clickedTeam = id}}};
        """
        let html = markup
            .replacingOccurrences(of: "<head>", with: "<head><script>" + bridge + "</script>")
            .replacingOccurrences(of: "<script defer src=\"catalog.js\"></script>",
                                  with: "<script>const catalog = {date:'2026-01-01', venues:[]}</script>")
            .replacingOccurrences(of: "<script defer src=\"app.js\"></script>", with: "")
            .replacingOccurrences(of: "</body>", with: "<script>" + script + "</script></body>")
        let web = WebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600), frameName: nil, groupName: nil)!
        web.mainFrame.loadHTMLString(html, baseURL: base.appendingPathComponent("index.html"))
        until("The native Guide shortcuts were unavailable") {
            web.stringByEvaluatingJavaScript(from: "typeof window.iceMiceTVShowTeams") == "function"
        }
        let teams = store.all.filter { $0.kind == .team }.map { ["id": $0.id, "name": $0.name, "division": $0.division] }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: teams), as: UTF8.self)
        let ids = web.stringByEvaluatingJavaScript(from: """
            window.iceMiceTVShowTeams(\(json));
            JSON.stringify(Array.from(document.querySelectorAll('.team-shortcut'), button => {
                button.click();
                return [button.getAttribute('aria-label'), window.clickedTeam];
            }));
            """)!
        let shortcuts = try JSONDecoder().decode([[String]].self, from: Data(ids.utf8))
        precondition(shortcuts.count == teams.count)
        for fields in shortcuts {
            guard fields.count == 2, let favorite = store.all.first(where: { $0.id == fields[1] }) else {
                fatalError("The Guide posted an unrecognized favorite ID")
            }
            precondition(fields[0].contains(favorite.name))
            scores.openFavorite(favorite)
            precondition(scores.currentURL == favorite.gamesURL)
            click("Back", in: scores)
            precondition(views(NSTextField.self, in: scores).contains { $0.stringValue == favorite.name })
        }
    }

    static func main() throws {
        _ = NSApplication.shared
        intercept(NSAlert.self, #selector(NSAlert.beginSheetModal(for:completionHandler:)),
                  with: #selector(NSAlert.captureFavoriteEditor(_:handler:)))
        intercept(NSWindow.self, #selector(NSWindow.beginCriticalSheet(_:completionHandler:)),
                  with: #selector(NSWindow.captureFavoritePicker(_:handler:)))
        let suite = "org.icemicetv.test.journey." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ScoreFavorites(defaults: defaults)
        let old = ScoreFavorite(kind: .team, name: "Previous favorite",
                                link: "https://gamesheetstats.com/seasons/90001/teams/840/preview")!
        store.save(old)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        let scores = ScoresView(frame: window.contentRect(forFrameRect: window.frame), store: store)
        window.contentView = scores
        scores.openHome()
        for (index, registration) in registrations.enumerated() {
            add(registration, in: scores, searchFromEditor: index == 0)
        }
        linkTournament(store: store, scores: scores)
        scores.deactivate()
        let restored = ScoreFavorites(defaults: UserDefaults(suiteName: suite)!)
        precondition(restored.all.count == 4 && restored.all.contains(old))
        for team in registrations {
            precondition(restored.all.contains { $0.id == team.id && $0.name == team.query && $0.division == team.division })
        }
        scores.openHome()
        try openFromGuide(store: restored, scores: scores)
        scores.deactivate()
        print("PASS: three searches from Add Favorite filled and saved direct team links. Guide shortcuts opened each team's scores.")
    }
}
