import AppKit
import WebKit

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
    private let originalFavorite: ScoreFavorite?
    private let proposedNames: [String]
    private var previousKind: Int

    init(favorite: ScoreFavorite?, page: URL?) {
        originalFavorite = favorite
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
        var selected = ScoreFavorite(kind: team ? .team : .league, name: name.stringValue,
                             link: link.stringValue, division: team ? division.stringValue : "",
                             clubScheduleLink: team ? clubLink.stringValue : "",
                             clubTimeZone: clubZone.titleOfSelectedItem.flatMap(TimeZone.init(identifier:)) ?? .current)
        if let originalFavorite, originalFavorite.id == selected?.id { selected?.additional = originalFavorite.additional }
        return selected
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
        let type: ScoreFavorite.Kind = kind.selectedSegment == 0 ? .team : .league
        let original = ScoreFavorite(kind: type, name: name.stringValue, link: link.stringValue, division: division.stringValue)
        let new = ScoreFavorite(kind: type, name: choice.name,
                                link: choice.url.absoluteString, division: choice.division)
        if let original, let new, original.id != new.id {
            clubLink.stringValue = ""
            clubZone.selectItem(withTitle: TimeZone.current.identifier)
        }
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

/// Uses the official GameSheet page without reading or modifying its contents.
private final class FavoriteScoreTicker: NSStackView, WKNavigationDelegate, WKUIDelegate {
    private static let key = "scores.tickers.v1"
    private let favoriteID: String
    private let defaults: UserDefaults
    private let entries: [ScoreFavorite.TickerEntry]
    private let openOfficial: (URL) -> Void
    private var web: WKWebView?
    private let requestTicker: (WKWebView, URL) -> Void
    private var expanded: Bool
    private var hasPreference: Bool
    private var index: Int
    private let selector = NSPopUpButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private lazy var toggle = FavoriteScoreButton("Show score ticker") { [weak self] in
        guard let self else { return }
        self.expanded.toggle(); self.save(); self.update()
    }
    private lazy var retry = FavoriteScoreButton("Retry ticker") { [weak self] in self?.loadFrame() }

    init(favoriteID: String, defaults: UserDefaults, entries: [ScoreFavorite.TickerEntry], openOfficial: @escaping (URL) -> Void,
         requestTicker: @escaping (WKWebView, URL) -> Void) {
        self.favoriteID = favoriteID
        self.defaults = defaults
        self.entries = entries
        self.openOfficial = openOfficial
        self.requestTicker = requestTicker
        let saved = (defaults.dictionary(forKey: Self.key)?[favoriteID] as? [String: Any]) ?? [:]
        expanded = saved["expanded"] as? Bool ?? false
        hasPreference = saved["expanded"] is Bool
        index = entries.firstIndex { $0.key == saved["registration"] as? String } ?? 0
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 5
        selector.addItems(withTitles: entries.map(\.title))
        selector.selectItem(at: index)
        selector.target = self
        selector.action = #selector(changeCompetition)
        selector.setAccessibilityLabel("Ticker competition")
        selector.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let official = FavoriteScoreButton("Official schedule and box scores ↗") { [weak self] in
            guard let self else { return }
            self.openOfficial(self.entries[self.index].gamesURL)
        }
        let controls = NSStackView(views: [toggle, selector, official, retry, NSView()])
        controls.spacing = 6
        addArrangedSubview(controls)
        controls.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        addArrangedSubview(status)
        status.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        update()
    }

    required init?(coder: NSCoder) { fatalError("FavoriteScoreTicker is created programmatically") }

    private func save() {
        hasPreference = true
        var stored = defaults.dictionary(forKey: Self.key) ?? [:]
        stored[favoriteID] = ["expanded":expanded, "registration":entries[index].key]
        defaults.set(stored, forKey: Self.key)
    }

    @objc private func changeCompetition() {
        guard entries.indices.contains(selector.indexOfSelectedItem) else { return }
        index = selector.indexOfSelectedItem
        save(); update()
    }

    func showIfDetailsUnavailable() {
        guard !hasPreference, !expanded else { return }
        expanded = true; update()
    }

    private func update() {
        toggle.title = expanded ? "Hide score ticker" : "Show score ticker"
        selector.isHidden = !expanded || entries.count < 2
        retry.isHidden = !expanded
        status.isHidden = !expanded
        if expanded { loadFrame() }
        else { stop() }
    }

    func stop() {
        if let web {
            web.navigationDelegate = nil
            web.uiDelegate = nil
            web.stopLoading()
            removeArrangedSubview(web)
            web.removeFromSuperview()
        }
        web = nil
    }

    private func loadFrame() {
        guard expanded else { return }
        stop()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.setAccessibilityLabel("Official GameSheet score ticker")
        web = view
        addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        view.heightAnchor.constraint(equalToConstant: 150).isActive = true
        status.stringValue = "Loading official score ticker…"
        requestTicker(view, entries[index].url)
    }

    private func failed() { status.stringValue = "Ticker unavailable. Retry or open the official schedule." }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        if action.targetFrame?.isMainFrame == true, url == entries[index].url { decisionHandler(.allow); return }
        if action.targetFrame == nil { decisionHandler(.allow); return }
        if action.navigationType == .linkActivated,
           let page = GameSheetScores.destination(for: url) { openOfficial(page) }
        else { failed() }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url, let page = GameSheetScores.destination(for: url) {
            openOfficial(page)
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            failed(); decisionHandler(.cancel)
        } else { decisionHandler(.allow) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { status.stringValue = "If the ticker does not load, retry or open the official schedule." }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }
}

/// NSBox draws an adaptive background in both light and dark system appearances.
private final class FavoriteScoreCard: NSBox {
    let rows = NSStackView()
    let nextGame = NSStackView()
    private(set) var ticker: FavoriteScoreTicker?

    init(favorite: ScoreFavorite, defaults: UserDefaults, allGames: @escaping () -> Void, openClub: @escaping (URL) -> Void,
         requestTicker: @escaping (WKWebView, URL) -> Void, registrations: @escaping () -> Void, edit: @escaping () -> Void) {
        super.init(frame: .zero)
        boxType = .custom
        titlePosition = .noTitle
        borderWidth = 1
        borderColor = .separatorColor
        fillColor = .controlBackgroundColor
        cornerRadius = 10
        contentViewMargins = .zero
        setAccessibilityRole(.group)
        identifier = NSUserInterfaceItemIdentifier(favorite.id)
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
        if favorite.kind == .team {
            header.addArrangedSubview(FavoriteScoreButton("Competitions…", registrations))
        }
        header.addArrangedSubview(gamesButton)
        header.addArrangedSubview(editButton)
        header.spacing = 10
        let divider = NSBox()
        divider.boxType = .separator
        let body = NSStackView()
        for stack in [body, nextGame, rows] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 5
        }
        func section(_ title: String, _ items: NSStackView) {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 14, weight: .semibold)
            body.addArrangedSubview(label)
            body.addArrangedSubview(items)
            items.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
        if favorite.kind == .team {
            section("Next scheduled game", nextGame)
            body.setCustomSpacing(14, after: nextGame)
        }
        section("Recent finals", rows)
        if !favorite.tickerEntries.isEmpty {
            let ticker = FavoriteScoreTicker(favoriteID: favorite.id, defaults: defaults, entries: favorite.tickerEntries,
                                             openOfficial: openClub, requestTicker: requestTicker)
            self.ticker = ticker
            body.setCustomSpacing(10, after: rows)
            body.addArrangedSubview(ticker)
            ticker.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
        let content = contentView!
        for view in [header, divider, body] as [NSView] {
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
            body.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 10),
            body.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("FavoriteScoreCard is created programmatically") }
}

final class FavoriteScoresView: NSView {
    typealias LoadFinals = @MainActor (ScoreFavorite) async throws -> [GameSheetFinals.Row]
    typealias LoadSchedule = @MainActor (ScoreFavorite, Date) async throws -> [ScheduledTeamGame]
    private typealias Target = (favorite: ScoreFavorite, rows: NSStackView)

    var didChangeFavorites: (() -> Void)?
    var watchGame: ((ScoreFavorite, ScheduledTeamGame, Int) -> Void)?
    var hasFavorites: Bool { !store.all.isEmpty }

    private var registrationFinder: GameSheetFavoriteFinder?
    private var registrationCheck: Task<Void, Never>?
    private let store: ScoreFavorites
    private let loadFinals: LoadFinals
    private let goalieLines: @MainActor (GameSheetFinals.Row) async throws -> [String]
    private let loadSchedule: LoadSchedule
    private let scheduledRinks: ScheduledRinkResolver?
    private let openURL: (URL) -> Void
    private let openClub: (URL) -> Void
    private let requestTicker: (WKWebView, URL) -> Void
    private let list = FavoriteList()
    private let scroll = NSScrollView()
    private var pending: [Task<Void, Never>] = []
    private var active = false

    init(store: ScoreFavorites = ScoreFavorites(defaults: UserDefaults(suiteName: "org.icemicetv.viewer.preferences")!),
         scheduledRinks: ScheduledRinkResolver? = nil,
         loadFinals: @escaping LoadFinals = { try await $0.recent() },
         loadSchedule: @escaping LoadSchedule = { try await WatchSchedules.games($0, $1) },
         goalieLines: @escaping @MainActor (GameSheetFinals.Row) async throws -> [String] = GameSheetGoalies.lines,
         openClub: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         requestTicker: @escaping (WKWebView, URL) -> Void = { view, url in view.load(URLRequest(url: url, timeoutInterval: 15)) },
         openURL: @escaping (URL) -> Void, searchDirectory: @escaping (String) -> Void) {
        self.store = store
        self.loadFinals = loadFinals
        self.goalieLines = goalieLines
        self.loadSchedule = loadSchedule
        self.scheduledRinks = scheduledRinks
        self.openURL = openURL
        self.openClub = openClub
        self.requestTicker = requestTicker
        super.init(frame: .zero)

        let heading = NSTextField(labelWithString: "Scores")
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

    func reveal(_ favorite: ScoreFavorite) {
        guard let card = list.arrangedSubviews.first(where: { $0.identifier?.rawValue == favorite.id }) else { return }
        layoutSubtreeIfNeeded()
        card.scrollToVisible(card.bounds)
    }

    func deactivate() {
        active = false
        registrationCheck?.cancel()
        pending.forEach { $0.cancel() }
        pending.removeAll()
        stopTickers()
    }

    private func stopTickers() {
        for case let card as FavoriteScoreCard in list.arrangedSubviews { card.ticker?.stop() }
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
            if let owner = store.all.first(where: { $0.id != original?.id && $0.id != selection.id && !$0.sourceIDs.isDisjoint(with: selection.sourceIDs) }) {
                notice("Already linked to " + owner.name)
                return
            }
            store.save(selection, replacing: original?.id)
        case .alertThirdButtonReturn:
            guard let original else { return }
            store.remove(original.id)
        default: return
        }
        if let changed = didChangeFavorites { changed() }
        else if active { reload() }
    }

    private func notice(_ text: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = text
        alert.beginSheetModal(for: window)
    }

    private func showGames(_ favorite: ScoreFavorite) {
        if favorite.additional.isEmpty { openURL(favorite.gamesURL) }
        else { manage(favorite) }
    }

    private func manage(_ favorite: ScoreFavorite) {
        guard let window else { return }
        let panel = NSAlert()
        panel.messageText = "Competitions for " + favorite.name
        panel.informativeText = "Choose a registration to view its games, or find another league or tournament for this team."
        let picker = NSPopUpButton()
        picker.addItem(withTitle: "Primary · " + favorite.id)
        for item in favorite.additional { picker.addItem(withTitle: item.title + " · " + String(item.season)) }
        picker.frame.size = NSSize(width: 360, height: 28)
        panel.accessoryView = picker
        panel.addButton(withTitle: "Link competition…")
        panel.addButton(withTitle: "Open games")
        if !favorite.additional.isEmpty { panel.addButton(withTitle: "Unlink selected") }
        let cancel = panel.addButton(withTitle: "Done")
        cancel.keyEquivalent = "\u{1b}"
        panel.beginSheetModal(for: window) { [weak self] reply in
            guard let self, var current = self.store.all.first(where: { $0.id == favorite.id }) else { return }
            let index = picker.indexOfSelectedItem - 1
            let selected = favorite.additional.indices.contains(index) ? favorite.additional[index] : nil
            if reply == .alertFirstButtonReturn { self.findRegistration(current) }
            else if reply == .alertSecondButtonReturn {
                if let selected, let source = current.sources.first(where: { $0.id == selected.id }) { self.openURL(source.gamesURL) }
                else { self.openURL(current.gamesURL) }
            } else if reply == .alertThirdButtonReturn && !favorite.additional.isEmpty {
                guard let selected else { self.notice("The primary registration can be changed in Edit Favorite."); return }
                current.additional.removeAll { $0.id == selected.id }
                self.store.save(current)
                self.reload()
            }
        }
    }

    private func findRegistration(_ favorite: ScoreFavorite) {
        guard let window, registrationFinder == nil else { return }
        let finder = GameSheetFavoriteFinder(kind: .team) { [weak self] choice in
            self?.registrationFinder = nil
            if let choice { self?.review(choice, for: favorite) }
        }
        let profile = favorite.name + " " + favorite.division
        let existing = Set(store.all.flatMap { $0.sourceIDs })
        finder.acceptsDivision = { choice in
            guard let entry = ScoreFavorite.Registration(url: choice.url, title: choice.name) else { return false }
            return !existing.contains(entry.id) && !CatalogMatch.divisionConflicts(favorite: profile, candidate: choice.name, division: choice.division)
        }
        registrationFinder = finder
        finder.present(from: window, startingAt: nil, query: CatalogMatch.clubQuery(favorite.name))
    }

    private func review(_ choice: GameSheetFavoriteFinder.Choice, for favorite: ScoreFavorite) {
        let title = [choice.name, choice.division, choice.competitionName].filter { !$0.isEmpty }.joined(separator: " · ")
        guard let entry = ScoreFavorite.Registration(url: choice.url, title: title),
              let candidate = ScoreFavorite(kind: .team, name: choice.name, link: choice.url.absoluteString) else { return }
        if let owner = store.all.first(where: { $0.sourceIDs.contains(entry.id) }) {
            notice("Already linked to " + owner.name); return
        }
        guard !CatalogMatch.divisionConflicts(favorite: favorite.name + " " + favorite.division,
                                              candidate: choice.name, division: choice.division) else {
            notice("This registration lists a different division."); return
        }
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Link this registration to " + favorite.name + "?"
        let intro = title + "\nSeason \(entry.season) · Team \(entry.team)"
        let evidence = NSTextField(wrappingLabelWithString: favorite.clubScheduleURL == nil ?
            "No club schedule is linked. Confirm the team and competition before linking." : "Checking the opponent and start time against your club schedule…")
        evidence.frame = CGRect(x: 0, y: 0, width: 370, height: 90)
        alert.informativeText = intro
        alert.accessoryView = evidence
        alert.addButton(withTitle: "Link registration")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        registrationCheck?.cancel()
        if favorite.clubScheduleURL != nil {
            registrationCheck = Task {
                async let club = CrossbarSchedule.games(for: favorite)
                async let tournament = WatchSchedules.registrationEvidenceGames(candidate)
                do {
                    let (clubGames, tournamentGames) = try await (club, tournament)
                    guard !Task.isCancelled else { return }
                    let matches = WatchSchedules.evidence(tournamentGames, clubGames)
                    evidence.stringValue = matches.isEmpty ? "No matching opponent and start time found. Link only if you recognize this registration." :
                        "Matches your club schedule:\n" + matches.prefix(3).map {
                            "vs. " + $0.opponent + " · " + ($0.displayTime(in: favorite.clubTimeZone ?? .current) ?? "")
                        }.joined(separator: "\n")
                } catch {
                    if !Task.isCancelled { evidence.stringValue = "Schedule comparison unavailable. Check the team and division before linking." }
                }
            }
        }
        alert.beginSheetModal(for: window) { [weak self] reply in
            guard let self else { return }
            self.registrationCheck?.cancel()
            guard reply == .alertFirstButtonReturn, var current = self.store.all.first(where: { $0.id == favorite.id }),
                  !self.store.all.contains(where: { $0.sourceIDs.contains(entry.id) }) else { return }
            current.additional.append(entry)
            self.store.save(current)
            self.reload()
        }
    }

    func reload() {
        guard active else { return }
        pending.forEach { $0.cancel() }
        pending.removeAll()
        stopTickers()
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var finals: [Target] = [], schedules: [Target] = []
        let favorites = store.all
        for kind in [ScoreFavorite.Kind.team, .league] {
            let members = favorites.filter { $0.kind == kind }
            guard !members.isEmpty else { continue }
            let heading = NSTextField(labelWithString: kind == .team ? "Favorite teams" : "Favorite leagues and tournaments")
            heading.font = .systemFont(ofSize: 16, weight: .semibold)
            list.addArrangedSubview(heading)
            for favorite in members {
                let card = FavoriteScoreCard(favorite: favorite, defaults: store.defaults, allGames: { [weak self] in self?.showGames(favorite) },
                                             openClub: openClub, requestTicker: requestTicker, registrations: { [weak self] in self?.manage(favorite) },
                                             edit: { [weak self] in self?.edit(favorite, link: nil) })
                list.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                Self.status("Loading scores…", in: card.rows)
                finals.append((favorite, card.rows))
                if favorite.kind == .team {
                    Self.status("Checking schedule…", in: card.nextGame)
                    schedules.append((favorite, card.nextGame))
                }
            }
        }

        guard !finals.isEmpty else { return }
        pending.append(Self.load(finals, fetch: loadFinals) { [weak self] target, result in
            if let result, !result.isEmpty { self?.display(result, favorite: target.favorite, in: target.rows) }
            else {
                Self.status(result == nil ? "Detailed statistics unavailable. Try Reload or open All Games." : "No completed games yet.", in: target.rows)
                if result == nil {
                    let card = self?.list.arrangedSubviews.compactMap { $0 as? FavoriteScoreCard }.first { $0.rows === target.rows }
                    card?.ticker?.showIfDetailsUnavailable()
                }
            }
        })
        if !schedules.isEmpty {
            let now = Date()
            pending.append(Self.load(schedules, fetch: { [loadSchedule] in try await loadSchedule($0, now) }) { [weak self] target, games in
                guard let games else { Self.status("Schedule unavailable. Try Reload.", in: target.rows); return }
                switch WatchSchedules.featured(in: games, now: now) {
                case .game(let game): self?.display(game, favorite: target.favorite, in: target.rows)
                case .conflicting: Self.status("The schedules list different games at the same time.", in: target.rows)
                case .empty: Self.status("No upcoming game in the next four weeks.", in: target.rows)
                }
            })
        }
    }

    // Give finals and schedules independent request limits. Each result updates only its own card section.
    private static func load<Value>(_ groups: [Target], fetch: @escaping @MainActor (ScoreFavorite) async throws -> Value,
                                    present: @escaping @MainActor (Target, Value?) -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            guard !Task.isCancelled else { return }
            await withTaskGroup(of: (Int, Value?).self) { group in
                var next = 0
                func enqueue(_ index: Int) {
                    let favorite = groups[index].0
                    _ = group.addTaskUnlessCancelled {
                        return (index, try? await fetch(favorite))
                    }
                }
                while next < min(3, groups.count) { enqueue(next); next += 1 }
                for await (index, result) in group {
                    guard !Task.isCancelled else { group.cancelAll(); return }
                    let target = groups[index]
                    target.rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
                    present(target, result)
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

    private func display(_ game: ScheduledTeamGame, favorite: ScoreFavorite, in rows: NSStackView) {
        let opponent = "vs. " + game.opponent
        let title = NSTextField(labelWithString: game.status == .live ? "Live · " + opponent : opponent)
        title.font = .systemFont(ofSize: 16, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let line = NSStackView(views: [title, NSView()])
        line.spacing = 8
        if let url = game.sourceURL {
            if url == favorite.clubScheduleURL {
                line.addArrangedSubview(FavoriteScoreButton("View on Crossbar ↗") { [weak self] in self?.openClub(url) })
            } else if let page = GameSheetScores.destination(for: url) {
                line.addArrangedSubview(FavoriteScoreButton("View on GameSheet") { [weak self] in self?.openURL(page) })
            }
        }
        rows.addArrangedSubview(line)
        line.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        let match = scheduledRinks?.match(location: game.location, address: game.address, sheet: game.sheet)
        let place = match?.displayLocation ?? game.location
        var details = [game.displayTime(in: favorite.clubTimeZone ?? .current), place.isEmpty ? "Rink TBD" : place].compactMap { $0 }
        if let match, match.preferenceVenueKey != nil,
           case let .candidates(sheets) = match.resolution, sheets.count > 1 {
            details.append("Sheet TBD")
        }
        let metadata = NSTextField(wrappingLabelWithString: details.joined(separator: " · "))
        metadata.textColor = .secondaryLabelColor
        metadata.font = .systemFont(ofSize: 12)
        rows.addArrangedSubview(metadata)
        metadata.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        if watchGame != nil {
            let watch = NSStackView(views: ["A", "B"].enumerated().map { pane, label in
                FavoriteScoreButton("Watch on Rink " + label) { [weak self] in
                    guard let self, self.active else { return }
                    self.watchGame?(favorite, game, pane)
                }
            })
            watch.spacing = 6
            rows.addArrangedSubview(watch)
        }
        line.toolTip = "\(favorite.name) \(title.stringValue) · \(metadata.stringValue)"
    }

    private func display(_ games: [GameSheetFinals.Row], favorite: ScoreFavorite, in rows: NSStackView) {
        if games.contains(where: { $0.partialHistory }) {
            Self.status("One or more linked competitions could not be loaded.", in: rows)
        }
        var detailsToLoad: [(GameSheetFinals.Row, NSTextField)] = []
        for game in games {
            let sameDivision = game.awayDivision == game.homeDivision
            let away = sameDivision || game.awayDivision.isEmpty ? game.away : "\(game.away) (\(game.awayDivision))"
            let home = sameDivision || game.homeDivision.isEmpty ? game.home : "\(game.home) (\(game.homeDivision))"
            let title = "\(away) \(game.awayScore) – \(game.homeScore) \(home)"
            let season = URL(string: game.url)?.pathComponents.dropFirst(2).first
            let competition = season.flatMap { season in favorite.additional.first { String($0.season) == season }?.title ?? "Season " + season }
            let details = [sameDivision ? game.homeDivision : "", game.date, competition ?? ""]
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
            let stats = NSTextField(wrappingLabelWithString: "Loading shot and goalie stats…")
            stats.font = .systemFont(ofSize: 13)
            stats.textColor = .secondaryLabelColor
            rows.addArrangedSubview(stats)
            stats.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            rows.setCustomSpacing(12, after: stats)
            detailsToLoad.append((game, stats))
        }
        pending.append(Task { [goalieLines] in
            for (game, label) in detailsToLoad {
                guard !Task.isCancelled else { return }
                do {
                    let lines = try await goalieLines(game)
                    guard !Task.isCancelled else { return }
                    label.stringValue = lines.isEmpty ? "Shot and goalie stats were not published." : lines.joined(separator: "\n")
                } catch {
                    guard !Task.isCancelled else { return }
                    label.stringValue = "Goalie stats unavailable · Open box score or reload."
                }
            }
        })
    }
}
