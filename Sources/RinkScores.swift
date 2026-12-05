import AppKit
import WebKit

struct RinkTeam: Codable, Equatable {
    let season: Int
    let name: String
    let division: String
    let teamID: Int?

    init?(season: Int, name: String, division: String = "", teamID: Int? = nil) {
        let trim = CharacterSet.whitespacesAndNewlines
        let name = name.trimmingCharacters(in: trim)
        let division = division.trimmingCharacters(in: trim)
        guard season > 0, teamID.map({ $0 > 0 }) != false, !name.isEmpty, name.count <= 120, division.count <= 120,
              (name + division).rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        self.season = season
        self.name = name
        self.division = division
        self.teamID = teamID
    }

    static func seasonID(_ link: String) -> Int? {
        guard let url = GameSheetScores.pastedLink(link) else { return nil }
        let path = url.pathComponents
        guard path.count >= 3, path[1] == "seasons" else { return nil }
        return Int(path[2])
    }

    static func teamID(_ link: String) -> Int? {
        guard let url = GameSheetScores.pastedLink(link), seasonID(link) != nil else { return nil }
        let path = url.pathComponents
        let teamParam = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "filter[team]" }?.value
        let raw = path.count >= 5 && path[3] == "teams" ? path[4] : teamParam
        guard let raw, raw.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int(raw), id > 0 else { return nil }
        return id
    }

    var gamesURL: URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "gamesheetstats.com"
        parts.path = "/seasons/\(season)/games"
        let teamFilter = teamID.map { URLQueryItem(name: "filter[team]", value: String($0)) }
            ?? URLQueryItem(name: "filter[query]", value: name)
        parts.queryItems = [URLQueryItem(name: "filter[status]", value: "completed"), teamFilter]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    func boxScore(_ link: String) -> URL? {
        guard let url = GameSheetScores.pastedLink(link) else { return nil }
        let path = url.pathComponents
        guard path.count == 5, path[1] == "seasons", path[2] == String(season),
              path[3] == "games", Int(path[4]).map({ $0 > 0 }) == true else { return nil }
        return url
    }

    var title: String { division.isEmpty ? name : "\(name) · \(division)" }
}

struct RinkTeamLinks {
    let defaults: UserDefaults

    func team(for surface: Int) -> RinkTeam? {
        let key = "scores.team.\(surface)"
        if let saved = defaults.object(forKey: key) {
            guard let data = saved as? Data, let team = try? JSONDecoder().decode(RinkTeam.self, from: data) else { return nil }
            return RinkTeam(season: team.season, name: team.name, division: team.division, teamID: team.teamID)
        }
        // The Groundhog Games are hosted by Sun Prairie Youth Hockey at this arena.
        // Results cover the linked team in the tournament, across its playing surfaces.
        switch surface {
        case 1830, 1831: return RinkTeam(season: 17096, name: "Sun Prairie")
        case 2517: return RinkTeam(season: 17096, name: "SHAW", division: "Pee Wee") // Wilson Park, SHAW's home ice.
        default: return nil
        }
    }

    func save(_ team: RinkTeam?, for surface: Int) {
        let key = "scores.team.\(surface)"
        if let team, let data = try? JSONEncoder().encode(team) { defaults.set(data, forKey: key) }
        else { defaults.set(false, forKey: key) } // Remember an explicit unlink on a preconfigured rink.
    }

    static func activePane(_ preferred: Int, surfaces: [Surface?]) -> Int {
        if surfaces.indices.contains(preferred), surfaces[preferred] != nil { return preferred }
        return surfaces.firstIndex(where: { $0 != nil }) ?? 0
    }
}

final class RinkTeamEditor: NSObject, NSTextFieldDelegate {
    let alert = NSAlert()
    let name = NSTextField()
    let division = NSTextField()
    let link = NSTextField()

    init(rink: String, team: RinkTeam?, currentPage: URL?) {
        super.init()
        alert.messageText = "Link a team to this rink"
        alert.informativeText = rink
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if team != nil { alert.addButton(withTitle: "Unlink Team") }
        name.stringValue = team?.name ?? ""
        division.stringValue = team?.division ?? ""
        if let team { link.stringValue = team.gamesURL.absoluteString }
        else if let url = currentPage, RinkTeam.seasonID(url.absoluteString) != nil { link.stringValue = url.absoluteString }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        for (title, field) in [("Team name as shown on GameSheet", name), ("Division (optional)", division),
                               ("GameSheet season or tournament link", link)] {
            stack.addArrangedSubview(NSTextField(labelWithString: title))
            field.setAccessibilityLabel(title)
            field.delegate = self
            stack.addArrangedSubview(field)
            field.widthAnchor.constraint(equalToConstant: 360).isActive = true
        }
        stack.setFrameSize(stack.fittingSize)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = name
        alert.buttons[0].isEnabled = selection != nil
    }

    var selection: RinkTeam? {
        guard let season = RinkTeam.seasonID(link.stringValue) else { return nil }
        return RinkTeam(season: season, name: name.stringValue, division: division.stringValue, teamID: RinkTeam.teamID(link.stringValue))
    }
    func controlTextDidChange(_ notification: Notification) { alert.buttons[0].isEnabled = selection != nil }
}

final class RinkScoresView: NSView, WKNavigationDelegate {
    var currentPage: (() -> URL?)?
    typealias LoadFinals = @MainActor (RinkTeam) async throws -> [GameSheetFinals.Row]
    private let openGames: (URL) -> Void
    private let goalieLines: (@MainActor (GameSheetFinals.Row) async throws -> [String])?
    private var goalieTasks: [Task<Void, Never>] = []
    private let loadFinals: LoadFinals
    private var fetch: Task<Void, Never>?
    private let links: RinkTeamLinks
    private let pane = NSSegmentedControl(labels: ["Rink A", "Rink B"], trackingMode: .selectOne, target: nil, action: nil)
    private let rinkLabel = NSTextField(labelWithString: "")
    private let edit = NSButton(title: "Link Team…", target: nil, action: nil)
    private let all = NSButton(title: "Team Games", target: nil, action: nil)
    private let rows = NSStackView()
    private let retries = 20
    private var surfaces: [Surface?] = []
    private var selectedPane = 0
    private var currentSurface: Int?
    private var currentTeam: RinkTeam?
    private var lastFetch = Date.distantPast
    private var reader: WKWebView?
    private var details: [URL] = []
    private let scriptWorld = WKContentWorld.world(name: "IceMiceTV public GameSheet results")

    init(links: RinkTeamLinks = RinkTeamLinks(defaults: UserDefaults(suiteName: "org.icemicetv.viewer.preferences")!),
         loadFinals: @escaping LoadFinals = { team in
            try await GameSheetFinals.recent(season: team.season, name: team.name, division: team.division, teamID: team.teamID)
         },
         goalieLines: (@MainActor (GameSheetFinals.Row) async throws -> [String])? = nil,
         openGames: @escaping (URL) -> Void) {
        self.goalieLines = goalieLines
        self.links = links
        self.loadFinals = loadFinals
        self.openGames = openGames
        super.init(frame: .zero)
        let heading = NSTextField(labelWithString: "Recent finals")
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        pane.target = self
        pane.action = #selector(changePane)
        pane.setAccessibilityLabel("Selected rink for team scores")
        edit.target = self
        edit.action = #selector(editTeam)
        all.target = self
        all.action = #selector(openAll)
        all.toolTip = "Open this team’s games on GameSheet"
        rinkLabel.lineBreakMode = .byTruncatingTail
        rinkLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rinkLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [heading, pane, rinkLabel, edit, all])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 2
        let content = NSStackView(views: [controls, rows])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 3
        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            controls.widthAnchor.constraint(equalTo: content.widthAnchor),
            rows.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        setRinks([])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setRinks(_ selected: [Surface?], preferredPane: Int? = nil) {
        surfaces = selected
        selectedPane = RinkTeamLinks.activePane(preferredPane ?? selectedPane, surfaces: selected)
        for i in 0..<2 { pane.setEnabled(surfaces.indices.contains(i) && surfaces[i] != nil, forSegment: i) }
        pane.selectedSegment = selectedPane
        present(force: false)
    }

    @objc private func changePane() { selectRink(pane.selectedSegment) }

    func selectRink(_ index: Int) {
        selectedPane = RinkTeamLinks.activePane(index, surfaces: surfaces)
        pane.selectedSegment = selectedPane
        present(force: false)
    }

    private func clearRows() {
        goalieTasks.forEach { $0.cancel() }
        goalieTasks.removeAll()
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        details.removeAll()
    }

    private func addRow(_ row: NSControl, title: String) {
        row.cell?.lineBreakMode = .byTruncatingTail
        row.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.toolTip = title
        rows.addArrangedSubview(row)
        row.widthAnchor.constraint(lessThanOrEqualTo: rows.widthAnchor).isActive = true
    }

    private func status(_ message: String) {
        clearRows()
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        addRow(label, title: message)
    }

    func reload() { present(force: true) }

    private func present(force: Bool) {
        let surface = surfaces.indices.contains(selectedPane) ? surfaces[selectedPane] : nil
        let team = surface.flatMap { links.team(for: $0.id) }
        edit.isEnabled = surface != nil
        edit.title = team == nil ? "Link Team…" : "Change Team…"
        all.isHidden = team == nil
        rinkLabel.stringValue = surface.map { rink in team.map { "\($0.title) · \(rink.label)" } ?? rink.label } ?? "Choose a rink in Watch"
        rinkLabel.toolTip = rinkLabel.stringValue
        let unchanged = surface?.id == currentSurface && team == currentTeam
        if unchanged, team != nil, !force, Date().timeIntervalSince(lastFetch) < 60 { return }
        fetch?.cancel()
        fetch = nil
        releaseReader()
        currentSurface = surface?.id
        currentTeam = team
        guard surface != nil else { clearRows(); return }
        guard let team else { status("Link a GameSheet team and season to see its recent finals here."); return }
        lastFetch = Date()
        status("Loading finals for \(team.title)…")
        fetch = Task { @MainActor [weak self, loadFinals] in
            do {
                let games = try await loadFinals(team)
                guard !Task.isCancelled, let self else { return }
                if games.isEmpty { self.status("No published finals for \(team.title) in this season.") }
                else { self.display(games, for: team) }
            } catch {
                guard !Task.isCancelled else { return }
                self?.readPublicPage(team: team)
            }
        }
    }

    private func readPublicPage(team: RinkTeam) {
        guard let resource = Bundle.main.url(forResource: "scores-results", withExtension: "js", subdirectory: "web"),
              let script = try? String(contentsOf: resource, encoding: .utf8) else {
            status("Open Team Games to view \(team.title)’s results.")
            return
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                                                forMainFrameOnly: true, in: scriptWorld))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        web.navigationDelegate = self
        web.isHidden = true
        web.setAccessibilityElement(false)
        addSubview(web, positioned: .below, relativeTo: nil)
        reader = web
        web.load(URLRequest(url: team.gamesURL, timeoutInterval: 18))
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self, weak web] in
            guard let self, let web, web === self.reader, web.isLoading else { return }
            web.stopLoading()
            self.didFail(web, error: nil)
        }
    }

    private func releaseReader() {
        reader?.navigationDelegate = nil
        reader?.stopLoading()
        reader?.removeFromSuperview()
        reader = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url,
              GameSheetScores.allowsNavigation(to: url),
              ["www.gamesheetstats.com", "next.gamesheetstats.com", "gamesheetstats.com"].contains(url.host?.lowercased() ?? "") else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === reader, let team = currentTeam { read(webView, team: team, attempt: 0) }
    }

    private func read(_ web: WKWebView, team: RinkTeam, attempt: Int) {
        guard web === reader else { return }
        web.callAsyncJavaScript("return window.iceMiceTVScores.extract(team, division);",
                                arguments: ["team": team.name, "division": team.division], in: nil, in: scriptWorld) { [weak self, weak web] result in
            guard let self, let web, web === self.reader else { return }
            let snapshot = (try? result.get()) as? [String: Any]
            let ready = snapshot?["ready"] as? Bool == true
            let games: [GameSheetFinals.Row] = (snapshot?["games"] as? [[String: Any]] ?? []).compactMap { game in
                guard let away = game["away"] as? String, let home = game["home"] as? String,
                      let awayScore = game["awayScore"] as? Int, let homeScore = game["homeScore"] as? Int else { return nil }
                return GameSheetFinals.Row(away: away, home: home, awayScore: awayScore, homeScore: homeScore,
                                          date: game["date"] as? String ?? "", url: game["url"] as? String ?? "",
                                          awayDivision: game["awayDivision"] as? String ?? "", homeDivision: game["homeDivision"] as? String ?? "")
            }
            if ready, !games.isEmpty {
                self.display(games, for: team)
                self.releaseReader()
                return
            }
            if attempt < self.retries {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self, weak web] in
                    if let self, let web { self.read(web, team: team, attempt: attempt + 1) }
                }
            } else {
                self.status(snapshot?["confirmedEmpty"] as? Bool == true ? "No matching finals for \(team.title) in these results." :
                                "Couldn’t read finals for \(team.title). Open Team Games to view GameSheet.")
                self.releaseReader()
            }
        }
    }

    private func display(_ games: [GameSheetFinals.Row], for team: RinkTeam) {
        guard currentTeam == team else { return }
        clearRows()
        for game in games.prefix(3) {
            let sharedDivision = game.awayDivision == game.homeDivision
            let visitor = !sharedDivision && !game.awayDivision.isEmpty ? "\(game.away) (\(game.awayDivision))" : game.away
            let host = !sharedDivision && !game.homeDivision.isEmpty ? "\(game.home) (\(game.homeDivision))" : game.home
            let title = ["\(visitor) \(game.awayScore) – \(game.homeScore) \(host)", sharedDivision ? game.awayDivision : "", game.date]
                .filter { !$0.isEmpty }.joined(separator: "   ·   ")
            let link = team.boxScore(game.url)
            if let link {
                let button = NSButton(title: title, target: self, action: #selector(openGame(_:)))
                button.bezelStyle = .inline
                button.tag = details.count
                details.append(link)
                addRow(button, title: title + " · Open game details on GameSheet")
                if let goalieLines {
                    let stats = NSTextField(labelWithString: "Loading shot and goalie stats…")
                    stats.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                    stats.textColor = .secondaryLabelColor
                    addRow(stats, title: "")
                    goalieTasks.append(Task {
                        let lines = try? await goalieLines(game)
                        guard !Task.isCancelled else { return }
                        let text = lines.map { $0.isEmpty ? "Shot and goalie stats were not published." : $0.joined(separator: " · ") } ??
                            "Goalie stats unavailable · Open box score or reload."
                        stats.stringValue = text
                        stats.toolTip = lines?.joined(separator: "\n") ?? text
                    })
                }
            } else {
                addRow(NSTextField(labelWithString: title), title: title)
            }
        }
        if rows.arrangedSubviews.isEmpty { status("Open Team Games to view \(team.title)’s results.") }
    }

    @objc private func openGame(_ sender: NSButton) {
        if details.indices.contains(sender.tag) { openGames(details[sender.tag]) }
    }

    @objc private func openAll() { if let team = currentTeam { openGames(team.gamesURL) } }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        didFail(webView, error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        didFail(webView, error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { didFail(webView, error: nil) }

    private func didFail(_ web: WKWebView, error: Error?) {
        guard web === reader, (error as NSError?)?.code != NSURLErrorCancelled else { return }
        releaseReader()
        status("GameSheet results are unavailable. Use Reload to try again.")
    }

    @objc private func editTeam() {
        guard let window, let surface = currentSurface else { return }
        let editor = RinkTeamEditor(rink: surfaces.compactMap { $0 }.first { $0.id == surface }?.label ?? rinkLabel.stringValue,
                                    team: currentTeam, currentPage: currentPage?())
        editor.alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                guard let team = editor.selection else { return }
                self.links.save(team, for: surface)
            case .alertThirdButtonReturn: self.links.save(nil, for: surface)
            default: return
            }
            self.present(force: true)
        }
    }
}
