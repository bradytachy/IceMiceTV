import AppKit

struct Surface: Decodable {
    let id: Int
    let label: String
    let location: String?
}

/// A searchable virtualized list shared by both panes. Opening it never retunes a player.
final class RinkChooser: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    struct TeamContext {
        enum Match { case loading, exact(Int), candidates([Int]), manual }
        let title: String
        let detail: String
        let match: Match
        struct SheetPreference {
            let savedID: Int?
            let save: (Int?) -> Void
        }
        var sheetPreference: SheetPreference? = nil
        var search = ""
    }

    private let surfaces: [Surface]
    private let searchKeys: [String]
    private let surfaceIDs: Set<Int>
    private var rows: [Int] = []
    private var teamContext: TeamContext?
    private var suggestedIDs: Set<Int>?
    private var loading = false
    private let gameTitle = NSTextField(wrappingLabelWithString: "")
    private let remember = NSButton(checkboxWithTitle: "Remember this sheet for this team", target: nil, action: nil)
    private let gameDetail = NSTextField(wrappingLabelWithString: "")
    private let summary = NSStackView()
    private var normalSearchTop: NSLayoutConstraint!
    private var gameSearchTop: NSLayoutConstraint!
    private let search = NSSearchField()
    private let table = NSTableView()
    private let count = NSTextField(labelWithString: "")
    private let play = NSButton()
    private let stop = NSButton()
    private let searchAll = NSButton()
    private var onPick: ((Int?) -> Void)?

    init(surfaces: [Surface]) {
        self.surfaces = surfaces
        surfaceIDs = Set(surfaces.map(\.id))
        self.searchKeys = surfaces.map { Self.normalize($0.label + " " + ($0.location ?? "")) }
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 410, height: 316))
        gameTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        gameTitle.maximumNumberOfLines = 2
        gameDetail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        gameDetail.textColor = .secondaryLabelColor
        gameDetail.maximumNumberOfLines = 4
        summary.orientation = .vertical
        summary.alignment = .leading
        summary.spacing = 3
        summary.addArrangedSubview(gameTitle)
        summary.addArrangedSubview(gameDetail)
        remember.toolTip = "When you click Play, save this choice for games that list only this arena. Uncheck to forget it."
        summary.addArrangedSubview(remember)
        search.placeholderString = "Search venues, surfaces or cities"
        search.setAccessibilityLabel("Find a surface")
        search.delegate = self

        let column = NSTableColumn(identifier: .init("surface"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.rowHeight = 44
        table.allowsEmptySelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(playSelected)
        table.setAccessibilityLabel("Matching surfaces")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        play.bezelStyle = .rounded
        play.target = self
        play.action = #selector(playSelected)
        play.keyEquivalent = "\r"
        stop.title = "Clear rink"
        stop.bezelStyle = .rounded
        stop.target = self
        stop.action = #selector(clearRink)
        searchAll.title = "Search all rinks"
        searchAll.bezelStyle = .rounded
        searchAll.target = self
        searchAll.action = #selector(showAllRinks)
        count.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        count.textColor = .secondaryLabelColor
        let actions = NSStackView(views: [count, NSView(), searchAll, stop, play])
        for subview in [summary, search, scroll, actions] {
            view.addSubview(subview)
            subview.translatesAutoresizingMaskIntoConstraints = false
        }
        normalSearchTop = search.topAnchor.constraint(equalTo: view.topAnchor, constant: 12)
        gameSearchTop = search.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 8)
        NSLayoutConstraint.activate([
            normalSearchTop,
            summary.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            summary.leadingAnchor.constraint(equalTo: search.leadingAnchor),
            summary.trailingAnchor.constraint(equalTo: search.trailingAnchor),
            gameTitle.widthAnchor.constraint(equalTo: summary.widthAnchor),
            gameDetail.widthAnchor.constraint(equalTo: summary.widthAnchor),
            search.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: search.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: search.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -8),
            actions.leadingAnchor.constraint(equalTo: search.leadingAnchor),
            actions.trailingAnchor.constraint(equalTo: search.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
    }

    func prepare(pane: Int, selected: Int?, team: TeamContext? = nil, onPick: @escaping (Int?) -> Void) {
        _ = view
        let wasLoading = loading
        self.onPick = onPick
        teamContext = team
        suggestedIDs = nil
        loading = false
        var preferred: Int? = team == nil ? selected : nil
        if let team {
            switch team.match {
            case .loading: loading = true
            case let .exact(id) where surfaceIDs.contains(id):
                preferred = id
                suggestedIDs = [id]
            case let .candidates(ids):
                let available = surfaceIDs.intersection(ids)
                if !available.isEmpty { suggestedIDs = available }
            default: break
            }
        }
        normalSearchTop.isActive = false
        gameSearchTop.isActive = false
        summary.isHidden = team == nil
        gameTitle.stringValue = team?.title ?? ""
        gameDetail.stringValue = team?.detail ?? ""
        let preference = team?.sheetPreference
        remember.isHidden = preference == nil
        remember.state = .off
        if let id = preference?.savedID, suggestedIDs?.contains(id) == true {
            preferred = id
            remember.state = .on
        }
        (team == nil ? normalSearchTop : gameSearchTop)?.isActive = true
        let size = team == nil ? NSSize(width: 410, height: 316) : NSSize(width: 440, height: 390)
        preferredContentSize = size
        view.setFrameSize(size)
        search.stringValue = team?.search ?? ""
        search.isEnabled = !loading
        table.isEnabled = !loading
        searchAll.isHidden = suggestedIDs == nil && search.stringValue.isEmpty
        stop.isHidden = team != nil
        play.title = pane == 0 ? "Play on A" : "Play on B"
        stop.isEnabled = team == nil && selected != nil
        filter(preferred: preferred)
        if wasLoading && !loading && view.window?.isKeyWindow == true { view.window?.makeFirstResponder(search) }
    }

    func cancel() {
        onPick = nil
        if isViewLoaded {
            table.deselectAll(nil)
            stop.isEnabled = false
            play.isEnabled = false
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if search.isEnabled { view.window?.makeFirstResponder(search) }
    }

    func controlTextDidChange(_ notification: Notification) { filter(preferred: nil) }

    private func filter(preferred: Int?) {
        let terms = Self.normalize(search.stringValue).split { !$0.isLetter && !$0.isNumber }
        // The supplied label describes verified candidates; their player labels needn't use
        // the same spelling. Subsequent edits filter normally.
        let seeded = teamContext != nil && search.stringValue == teamContext?.search && suggestedIDs != nil
        rows = loading ? [] : surfaces.indices.filter { index in
            (suggestedIDs?.contains(surfaces[index].id) ?? true) && (seeded || terms.allSatisfy { searchKeys[index].contains($0) })
        }
        search.placeholderString = suggestedIDs == nil ? "Search venues, surfaces or cities" : "Search suggested surfaces"
        let unit = suggestedIDs == nil ? "surface" : "suggested surface"
        count.stringValue = loading ? "" : "\(rows.count) \(unit)\(rows.count == 1 ? "" : "s")"
        table.reloadData()
        table.deselectAll(nil)
        if let row = preferred.flatMap({ id in rows.firstIndex { surfaces[$0].id == id } }) {
            select(row)
        } else if teamContext == nil && !rows.isEmpty {
            select(0)
        }
        syncPlay()
    }

    @objc private func showAllRinks() {
        suggestedIDs = nil
        remember.isHidden = true
        searchAll.isHidden = true
        search.stringValue = ""
        filter(preferred: nil)
        view.window?.makeFirstResponder(search)
    }

    func tableViewSelectionDidChange(_ notification: Notification) { syncPlay() }

    private func syncPlay() {
        play.isEnabled = onPick != nil && !loading && rows.indices.contains(table.selectedRow)
        remember.isEnabled = play.isEnabled
    }

    private func select(_ row: Int) {
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !rows.isEmpty else { return true }
            let delta = command == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            select(max(0, min(rows.count - 1, table.selectedRow + delta)))
        case #selector(NSResponder.insertNewline(_:)): playSelected()
        default: return false
        }
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("surface-text")
        let stack: NSStackView
        if let reused = tableView.makeView(withIdentifier: id, owner: self) as? NSStackView {
            stack = reused
        } else {
            let name = NSTextField(labelWithString: "")
            name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            let location = NSTextField(labelWithString: "")
            location.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            location.textColor = .secondaryLabelColor
            for label in [name, location] { label.lineBreakMode = .byTruncatingTail }
            stack = NSStackView(views: [name, location])
            stack.identifier = id
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 1
        }
        let surface = surfaces[rows[row]]
        (stack.arrangedSubviews[0] as? NSTextField)?.stringValue = surface.label
        (stack.arrangedSubviews[1] as? NSTextField)?.stringValue = surface.location ?? ""
        return stack
    }

    @objc private func playSelected() {
        guard play.isEnabled, rows.indices.contains(table.selectedRow) else { return }
        let id = surfaces[rows[table.selectedRow]].id
        if suggestedIDs?.contains(id) == true {
            teamContext?.sheetPreference?.save(remember.state == .on ? id : nil)
        }
        onPick?(id)
    }
    @objc private func clearRink() {
        if stop.isEnabled { onPick?(nil) }
    }
}
