import AppKit

/// An editable team or league bookmark. Only the model's validated public score link is stored.
final class ScoreFavoriteEditor: NSObject, NSTextFieldDelegate {
    let alert = NSAlert()
    let kind = NSSegmentedControl(labels: ["Team", "League or tournament"], trackingMode: .selectOne, target: nil, action: nil)
    let name = NSTextField()
    let link = NSTextField()
    let division = NSTextField()
    let clubLink = NSTextField()
    let clubZone = NSPopUpButton()
    private let nameLabel = NSTextField(labelWithString: "")
    private let divisionLabel = NSTextField(labelWithString: "Division (optional)")
    private let clubLabel = NSTextField(labelWithString: "Crossbar team schedule (optional)")
    private let zoneLabel = NSTextField(labelWithString: "Club schedule time zone")
    private let fields = NSStackView()
    private let find = NSButton()
    private var finder: GameSheetFavoriteFinder?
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
        clubLink.stringValue = favorite?.clubScheduleURL?.absoluteString ?? ""
        clubLink.placeholderString = "Paste the club’s public team or games page"
        clubLink.setAccessibilityLabel("Crossbar team schedule link")
        let zone = favorite?.clubTimeZone ?? TimeZone.current
        clubZone.addItems(withTitles: Set(TimeZone.knownTimeZoneIdentifiers + [zone.identifier]).sorted())
        clubZone.selectItem(withTitle: zone.identifier)
        clubZone.setAccessibilityLabel("Club schedule time zone")
        clubZone.toolTip = "Use the time zone shown by the club for its game times."
        let usablePage = parts.count >= 3 ? publicPage : nil
        link.stringValue = favorite?.gamesURL.absoluteString ?? usablePage?.absoluteString ?? ""
        link.placeholderString = "Paste a public GameSheet link"
        link.setAccessibilityLabel("GameSheet link")
        division.setAccessibilityLabel("Division (optional)")
        find.bezelStyle = .rounded
        find.target = self
        find.action = #selector(findLink)
        find.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.target = self
        name.action = #selector(submitName)
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 5
        let nameRow = NSStackView(views: [name, find])
        nameRow.widthAnchor.constraint(equalToConstant: 360).isActive = true
        for view in [kind, nameLabel, nameRow, NSTextField(labelWithString: "GameSheet link"), link,
                     divisionLabel, division, clubLabel, clubLink, zoneLabel, clubZone] as [NSView] {
            fields.addArrangedSubview(view)
        }
        for field in [name, link, division, clubLink] {
            field.delegate = self
            if field !== name { field.widthAnchor.constraint(equalToConstant: 360).isActive = true }
        }
        // Reserve the full team form when sizing the sheet. Switching types or
        // entering a schedule can reveal its fields while the sheet is open.
        fields.setFrameSize(fields.fittingSize)
        updateFields()
        alert.accessoryView = fields
        alert.window.initialFirstResponder = name
    }

    var selection: ScoreFavorite? {
        let team = kind.selectedSegment == 0
        return ScoreFavorite(kind: team ? .team : .league, name: name.stringValue,
                             link: link.stringValue, division: team ? division.stringValue : "",
                             clubScheduleLink: team ? clubLink.stringValue : "",
                             clubTimeZone: clubZone.titleOfSelectedItem.flatMap(TimeZone.init(identifier:)) ?? .current)
    }

    private func updateFields() {
        let isTeam = kind.selectedSegment == 0
        find.title = isTeam ? "Find My Team…" : "Find Competition…"
        let usesTeamID = isTeam && ScoreFavorite(kind: .team, name: "Team", link: link.stringValue)?.hasTeamID == true
        nameLabel.stringValue = isTeam ? (usesTeamID ? "Display name" : (link.stringValue.isEmpty ? "Search by team name" : "Team name on GameSheet")) : "League or tournament name"
        name.placeholderString = isTeam && link.stringValue.isEmpty ? "Type a team name" : nil
        name.setAccessibilityLabel(nameLabel.stringValue)
        link.toolTip = isTeam ? "Paste the team's GameSheet page or its season or tournament link." :
                                "Paste the GameSheet league, season or tournament link."
        division.isHidden = !isTeam
        divisionLabel.isHidden = !isTeam
        clubLabel.isHidden = !isTeam
        clubLink.isHidden = !isTeam
        let hasClub = isTeam && !clubLink.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        clubZone.isHidden = !hasClub
        zoneLabel.isHidden = !hasClub
        clubLabel.stringValue = hasClub && ScoreFavorite.clubURL(clubLink.stringValue) == nil
            ? "Use the public Crossbar /team/123/games link" : "Crossbar team schedule (optional)"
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

    @MainActor @objc private func findLink() {
        guard finder == nil else { return }
        let picker = GameSheetFavoriteFinder(kind: kind.selectedSegment == 0 ? .team : .league) { [weak self] choice in
            self?.finder = nil
            if let choice { self?.useFoundLink(choice) }
        }
        finder = picker
        picker.present(from: alert.window, startingAt: GameSheetScores.pastedLink(link.stringValue), query: name.stringValue)
    }

    @MainActor @objc private func submitName() {
        if link.stringValue.isEmpty { findLink() }
        else if let save = alert.buttons.first, save.isEnabled { save.performClick(nil) }
    }

    func useFoundLink(_ choice: GameSheetFavoriteFinder.Choice) {
        // Preserve a custom display name when reopening the same team in the finder.
        let original = selection
        let new = ScoreFavorite(kind: kind.selectedSegment == 0 ? .team : .league, name: choice.name,
                                link: choice.url.absoluteString, division: choice.division)
        if original?.id != new?.id || name.stringValue.isEmpty {
            name.stringValue = choice.name
            division.stringValue = choice.division
        }
        link.stringValue = choice.url.absoluteString
        updateFields()
    }

    func controlTextDidChange(_ notification: Notification) { updateFields() }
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

/// NSBox draws an adaptive background in both light and dark system appearances.
private final class FavoriteScoreCard: NSBox {
    let rows = NSStackView()

    init(favorite: ScoreFavorite, allGames: @escaping () -> Void, openClub: @escaping (URL) -> Void, edit: @escaping () -> Void) {
        super.init(frame: .zero)
        boxType = .custom
        titlePosition = .noTitle
        borderWidth = 1
        borderColor = .separatorColor
        fillColor = .controlBackgroundColor
        cornerRadius = 10
        contentViewMargins = .zero
        setAccessibilityRole(.group)
        setAccessibilityLabel(favorite.name)

        let name = NSTextField(labelWithString: favorite.name)
        name.font = .systemFont(ofSize: 19, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.toolTip = favorite.name
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let identity = NSStackView(views: [name])
        identity.orientation = .vertical
        identity.alignment = .leading
        identity.spacing = 3
        if !favorite.division.isEmpty {
            let division = NSTextField(labelWithString: favorite.division)
            division.textColor = .secondaryLabelColor
            division.lineBreakMode = .byTruncatingTail
            division.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            identity.addArrangedSubview(division)
        }
        let gamesButton = FavoriteScoreButton("All Games", allGames)
        gamesButton.setAccessibilityLabel("All games for \(favorite.name)")
        let editButton = FavoriteScoreButton("Edit…", edit)
        editButton.setAccessibilityLabel("Edit favorite \(favorite.name)")
        let header = NSStackView(views: [identity, NSView()])
        if let page = favorite.clubScheduleURL {
            let club = FavoriteScoreButton("Club schedule ↗") { openClub(page) }
            club.setAccessibilityLabel("Open the club schedule for \(favorite.name) in your browser")
            header.addArrangedSubview(club)
        }
        header.addArrangedSubview(gamesButton)
        header.addArrangedSubview(editButton)
        header.spacing = 10
        let divider = NSBox()
        divider.boxType = .separator
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 8
        let content = contentView!
        for view in [header, divider, rows] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            rows.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 8),
            rows.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            rows.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("FavoriteScoreCard is created programmatically") }
}

final class FavoriteScoresView: NSView {
    typealias LoadFinals = @MainActor (ScoreFavorite) async throws -> [GameSheetFinals.Row]

    var didChangeFavorites: (() -> Void)?
    var hasFavorites: Bool { !store.all.isEmpty }

    private let store: ScoreFavorites
    private let loadFinals: LoadFinals
    private let openURL: (URL) -> Void
    private let openClub: (URL) -> Void
    private let list = FavoriteList()
    private let scroll = NSScrollView()
    private var pending: Task<Void, Never>?
    private var active = false

    init(store: ScoreFavorites = ScoreFavorites(defaults: UserDefaults(suiteName: "org.icemicetv.viewer.preferences")!),
         loadFinals: @escaping LoadFinals = { try await $0.recent() },
         openClub: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         openURL: @escaping (URL) -> Void, searchDirectory: @escaping (String) -> Void) {
        self.store = store
        self.loadFinals = loadFinals
        self.openURL = openURL
        self.openClub = openClub
        super.init(frame: .zero)

        let heading = NSTextField(labelWithString: "Recent finals")
        heading.font = .systemFont(ofSize: 25, weight: .bold)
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
        list.spacing = 12
        list.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)
        scroll.documentView = list
        for view in [toolbar, scroll] as [NSView] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        list.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            scroll.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 18),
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
        var groups: [(ScoreFavorite, NSStackView)] = []
        let favorites = store.all
        for kind in [ScoreFavorite.Kind.team, .league] {
            let members = favorites.filter { $0.kind == kind }
            guard !members.isEmpty else { continue }
            let heading = NSTextField(labelWithString: kind == .team ? "Favorite teams" : "Favorite leagues and tournaments")
            heading.font = .systemFont(ofSize: 16, weight: .semibold)
            list.addArrangedSubview(heading)
            for favorite in members {
                let card = FavoriteScoreCard(favorite: favorite, allGames: { [weak self] in self?.openURL(favorite.gamesURL) },
                                             openClub: openClub,
                                             edit: { [weak self] in self?.edit(favorite, link: nil) })
                list.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                Self.status("Loading scores…", in: card.rows)
                groups.append((favorite, card.rows))
            }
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
            let line = [title, details].filter { !$0.isEmpty }.joined(separator: " · ")
            let score = NSTextField(labelWithString: title)
            score.font = .systemFont(ofSize: 16, weight: .medium)
            score.lineBreakMode = .byTruncatingTail
            score.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let summary = NSStackView(views: [score])
            summary.orientation = .vertical
            summary.alignment = .leading
            summary.spacing = 3
            if !details.isEmpty {
                let metadata = NSTextField(labelWithString: details)
                metadata.font = .systemFont(ofSize: 12)
                metadata.textColor = .secondaryLabelColor
                metadata.lineBreakMode = .byTruncatingTail
                metadata.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                summary.addArrangedSubview(metadata)
            }
            let row = NSStackView(views: [summary, NSView()])
            row.spacing = 12
            row.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
            row.toolTip = line
            if let url = GameSheetScores.pastedLink(game.url) {
                let button = FavoriteScoreButton("Box score") { [weak self] in self?.openURL(url) }
                button.setAccessibilityLabel("Open box score: " + line)
                button.toolTip = line
                row.addArrangedSubview(button)
                // Keep the score itself clickable as well as the native keyboard-accessible button.
                let open = NSClickGestureRecognizer(target: button, action: #selector(NSButton.performClick(_:)))
                summary.addGestureRecognizer(open)
            }
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }
    }
}
