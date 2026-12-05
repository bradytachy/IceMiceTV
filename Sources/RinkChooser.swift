import AppKit

struct Surface: Decodable {
    let id: Int
    let label: String
    let location: String?
}

/// A searchable virtualized list shared by both panes. Opening it never retunes a player.
final class RinkChooser: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let surfaces: [Surface]
    private let searchKeys: [String]
    private var rows: [Int] = []
    private let search = NSSearchField()
    private let table = NSTableView()
    private let count = NSTextField(labelWithString: "")
    private let play = NSButton()
    private let stop = NSButton()
    private var onPick: ((Int?) -> Void)?

    init(surfaces: [Surface]) {
        self.surfaces = surfaces
        self.searchKeys = surfaces.map { Self.normalize($0.label + " " + ($0.location ?? "")) }
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 410, height: 316))
        search.placeholderString = "Search venues, surfaces or cities"
        search.setAccessibilityLabel("Find a surface")
        search.delegate = self

        let column = NSTableColumn(identifier: .init("surface"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.rowHeight = 44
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
        count.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        count.textColor = .secondaryLabelColor
        let actions = NSStackView(views: [count, NSView(), stop, play])
        for subview in [search, scroll, actions] {
            view.addSubview(subview)
            subview.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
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

    func prepare(pane: Int, selected: Int?, onPick: @escaping (Int?) -> Void) {
        _ = view
        self.onPick = onPick
        search.stringValue = ""
        play.title = pane == 0 ? "Play on A" : "Play on B"
        stop.isEnabled = selected != nil
        filter(preferred: selected)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(search)
    }

    func controlTextDidChange(_ notification: Notification) { filter(preferred: nil) }

    private func filter(preferred: Int?) {
        let terms = Self.normalize(search.stringValue).split(whereSeparator: { $0.isWhitespace })
        rows = surfaces.indices.filter { index in terms.allSatisfy { searchKeys[index].contains($0) } }
        count.stringValue = rows.count == 1 ? "1 surface" : "\(rows.count) surfaces"
        table.reloadData()
        play.isEnabled = !rows.isEmpty
        if !rows.isEmpty {
            let row = preferred.flatMap { id in rows.firstIndex { surfaces[$0].id == id } } ?? 0
            select(row)
        }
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
        guard rows.indices.contains(table.selectedRow) else { return }
        onPick?(surfaces[rows[table.selectedRow]].id)
    }
    @objc private func clearRink() { onPick?(nil) }
}
