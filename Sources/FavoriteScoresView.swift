import AppKit

/// An editable team or league bookmark. Only the model's validated public score link is stored.
final class ScoreFavoriteEditor: NSObject, NSTextFieldDelegate {
    let alert = NSAlert()
    let kind = NSSegmentedControl(labels: ["Team", "League or tournament"], trackingMode: .selectOne, target: nil, action: nil)
    let name = NSTextField()
    let link = NSTextField()
    let division = NSTextField()
    private let nameLabel = NSTextField(labelWithString: "")
    private let divisionLabel = NSTextField(labelWithString: "Division (optional)")
    private let fields = NSStackView()
    private let proposedNames: [String]
    private var previousKind: Int

    init(favorite: ScoreFavorite?, page: URL?) {
        let publicPage = page.flatMap(GameSheetScores.destination)
        let parts = publicPage?.pathComponents ?? []
        let query = page.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        let teamName = query.first { $0.name == "filter[query]" }?.value ?? ""
        let pageTitle = query.first { $0.name == "title" }?.value ?? ""
        proposedNames = [teamName, pageTitle]
        let hasTeam = parts.contains("teams") || query.contains { $0.name == "filter[team]" } || !teamName.isEmpty
        let isTeam = favorite.map { $0.kind == .team } ?? (hasTeam || parts.count < 3)
        previousKind = isTeam ? 0 : 1
        super.init()
        alert.messageText = favorite == nil ? "Add a favorite" : "Edit favorite"
        alert.addButton(withTitle: favorite == nil ? "Add Favorite" : "Save")
        alert.addButton(withTitle: "Cancel")
        if favorite != nil { alert.addButton(withTitle: "Remove Favorite") }
        kind.selectedSegment = previousKind
        kind.setAccessibilityLabel("Favorite type")
        kind.target = self
        kind.action = #selector(changeKind)
        name.stringValue = favorite?.name ?? proposedNames[previousKind]
        division.stringValue = favorite?.division ?? ""
        let usablePage = parts.count >= 3 ? publicPage : nil
        link.stringValue = favorite?.gamesURL.absoluteString ?? usablePage?.absoluteString ?? ""
        link.placeholderString = "Paste a public GameSheet link"
        link.setAccessibilityLabel("GameSheet link")
        division.setAccessibilityLabel("Division (optional)")
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 5
        for view in [kind, nameLabel, name, NSTextField(labelWithString: "GameSheet link"), link, divisionLabel, division] as [NSView] {
            fields.addArrangedSubview(view)
        }
        for field in [name, link, division] {
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 360).isActive = true
        }
        // Reserve both team fields when sizing the sheet so changing type cannot
        // push the division outside the alert's accessory area.
        fields.setFrameSize(fields.fittingSize)
        updateFields()
        alert.accessoryView = fields
        alert.window.initialFirstResponder = name
    }

    var selection: ScoreFavorite? {
        ScoreFavorite(kind: kind.selectedSegment == 0 ? .team : .league, name: name.stringValue,
                      link: link.stringValue, division: kind.selectedSegment == 0 ? division.stringValue : "")
    }

    private func updateFields() {
        let isTeam = kind.selectedSegment == 0
        nameLabel.stringValue = isTeam ? "Team name on GameSheet" : "League or tournament name"
        name.setAccessibilityLabel(nameLabel.stringValue)
        link.toolTip = isTeam ? "Paste the team's GameSheet page or its season or tournament link." :
                                "Paste the GameSheet league, season or tournament link."
        division.isHidden = !isTeam
        divisionLabel.isHidden = !isTeam
        alert.buttons[0].isEnabled = selection != nil
    }

    @objc private func changeKind() {
        let current = kind.selectedSegment
        if name.stringValue.isEmpty || name.stringValue == proposedNames[previousKind] {
            name.stringValue = proposedNames[current]
        }
        previousKind = current
        updateFields()
    }

    func controlTextDidChange(_ notification: Notification) { alert.buttons[0].isEnabled = selection != nil }
}

private final class FavoriteScoreButton: NSButton {
    private let performAction: () -> Void

    init(_ title: String, _ action: @escaping () -> Void) {
        performAction = action
        super.init(frame: .zero)
        self.title = title
        target = self
        self.action = #selector(run)
        bezelStyle = .rounded
    }

    required init?(coder: NSCoder) { fatalError("FavoriteScoreButton is created programmatically") }
    @objc private func run() { performAction() }
}

private final class FavoriteList: NSStackView {
    override var isFlipped: Bool { true }
}

final class FavoriteScoresView: NSView {
    typealias LoadFinals = @MainActor (ScoreFavorite) async throws -> [GameSheetFinals.Row]

    var didChangeFavorites: (() -> Void)?
    var hasFavorites: Bool { !store.all.isEmpty }

    private let store: ScoreFavorites
    private let loadFinals: LoadFinals
    private let openURL: (URL) -> Void
    private let list = FavoriteList()
    private let scroll = NSScrollView()
    private var pending: Task<Void, Never>?
    private var active = false

    init(store: ScoreFavorites = ScoreFavorites(defaults: UserDefaults(suiteName: "org.icemicetv.viewer.preferences")!),
         loadFinals: @escaping LoadFinals = { try await $0.recent() },
         openURL: @escaping (URL) -> Void, searchDirectory: @escaping (String) -> Void) {
        self.store = store
        self.loadFinals = loadFinals
        self.openURL = openURL
        super.init(frame: .zero)

        let heading = NSTextField(labelWithString: "Recent finals")
        heading.font = .systemFont(ofSize: 21, weight: .semibold)
        let search = FavoriteScoreButton("Find Scores") { searchDirectory("") }
        search.toolTip = "Search GameSheet for a league or tournament"
        let add = FavoriteScoreButton("Add Favorite…") { [weak self] in self?.addFavorite(link: nil) }
        let reload = FavoriteScoreButton("Reload") { [weak self] in self?.reload() }
        let toolbar = NSStackView(views: [heading, NSView(), search, add, reload])
        toolbar.spacing = 8
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 16
        list.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        scroll.documentView = list
        for view in [toolbar, scroll] as [NSView] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        list.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            scroll.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("FavoriteScoresView is created programmatically") }

    func activate() { active = true; reload() }

    func deactivate() {
        active = false
        pending?.cancel()
        pending = nil
    }

    func addFavorite(link: URL?) { edit(nil, link: link) }

    private func edit(_ favorite: ScoreFavorite?, link: URL?) {
        guard let window else { return }
        let editor = ScoreFavoriteEditor(favorite: favorite, page: link)
        editor.alert.beginSheetModal(for: window) { [weak self] response in
            self?.finishEditing(editor, original: favorite, response: response)
        }
    }

    func finishEditing(_ editor: ScoreFavoriteEditor, original: ScoreFavorite?, response: NSApplication.ModalResponse) {
        switch response {
        case .alertFirstButtonReturn:
            guard let selection = editor.selection else { return }
            store.save(selection, replacing: original?.id)
        case .alertThirdButtonReturn:
            guard let original else { return }
            store.remove(original.id)
        default: return
        }
        if let changed = didChangeFavorites { changed() }
        else if active { reload() }
    }

    func reload() {
        guard active else { return }
        pending?.cancel()
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let groups = store.all.map { favorite -> (ScoreFavorite, NSStackView) in
            let rows = NSStackView()
            rows.orientation = .vertical
            rows.alignment = .leading
            rows.spacing = 4
            let summary = NSTextField(labelWithString: favorite.division.isEmpty ? favorite.name : "\(favorite.name) · \(favorite.division)")
            summary.font = .boldSystemFont(ofSize: 15)
            summary.lineBreakMode = .byTruncatingTail
            summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let games = FavoriteScoreButton("All Games") { [weak self] in self?.openURL(favorite.gamesURL) }
            games.toolTip = "Open all games for \(favorite.name)"
            let edit = FavoriteScoreButton("Edit…") { [weak self] in self?.edit(favorite, link: nil) }
            edit.setAccessibilityLabel("Edit favorite \(favorite.name)")
            let header = NSStackView(views: [summary, NSView(), games, edit])
            header.spacing = 8
            let divider = NSBox()
            divider.boxType = .separator
            let section = NSStackView(views: [header, divider, rows])
            section.orientation = .vertical
            section.alignment = .leading
            section.spacing = 5
            list.addArrangedSubview(section)
            NSLayoutConstraint.activate([section.widthAnchor.constraint(equalTo: list.widthAnchor),
                                         header.widthAnchor.constraint(equalTo: section.widthAnchor),
                                         divider.widthAnchor.constraint(equalTo: section.widthAnchor),
                                         rows.widthAnchor.constraint(equalTo: section.widthAnchor)])
            Self.status("Loading scores…", in: rows)
            return (favorite, rows)
        }

        guard !groups.isEmpty else { return }
        // Fetch at most three groups at once. Emit each response as soon as it arrives.
        pending = Task { @MainActor [weak self, loadFinals] in
            await withTaskGroup(of: (Int, [GameSheetFinals.Row]?).self) { group in
                var next = 0
                func enqueue(_ index: Int) {
                    let favorite = groups[index].0
                    group.addTask {
                        let scores = try? await loadFinals(favorite)
                        return (index, scores)
                    }
                }
                while next < min(3, groups.count) { enqueue(next); next += 1 }
                for await (index, result) in group {
                    guard !Task.isCancelled, let self else { group.cancelAll(); return }
                    let rows = groups[index].1
                    rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
                    if let result, !result.isEmpty { self.display(result, in: rows) }
                    else { Self.status(result == nil ? "Scores unavailable. Try Reload or open All Games." : "No completed games yet.", in: rows) }
                    if next < groups.count { enqueue(next); next += 1 }
                }
            }
        }
    }

    private static func status(_ string: String, in rows: NSStackView) {
        let label = NSTextField(labelWithString: string)
        label.textColor = .secondaryLabelColor
        rows.addArrangedSubview(label)
    }

    private func display(_ games: [GameSheetFinals.Row], in rows: NSStackView) {
        for game in games {
            let sameDivision = game.awayDivision == game.homeDivision
            let away = sameDivision || game.awayDivision.isEmpty ? game.away : "\(game.away) (\(game.awayDivision))"
            let home = sameDivision || game.homeDivision.isEmpty ? game.home : "\(game.home) (\(game.homeDivision))"
            let title = "\(away) \(game.awayScore) – \(game.homeScore) \(home)"
            let details = [sameDivision ? game.homeDivision : "", game.date]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            let line = details.isEmpty ? title : title + "   ·   " + details
            if let url = GameSheetScores.pastedLink(game.url) {
                let button = FavoriteScoreButton(line) { [weak self] in self?.openURL(url) }
                button.bezelStyle = .inline
                button.toolTip = "Open box score · " + line
                button.cell?.lineBreakMode = .byTruncatingTail
                rows.addArrangedSubview(button)
                button.widthAnchor.constraint(lessThanOrEqualTo: rows.widthAnchor).isActive = true
            } else {
                let label = NSTextField(labelWithString: line)
                label.lineBreakMode = .byTruncatingTail
                rows.addArrangedSubview(label)
                label.widthAnchor.constraint(lessThanOrEqualTo: rows.widthAnchor).isActive = true
            }
        }
    }
}
