import AppKit
import WebKit

/// Find a team by name in the published index, or choose any public GameSheet competition.
@MainActor
final class GameSheetFavoriteFinder: NSObject, WKNavigationDelegate, WKScriptMessageHandler, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    struct Choice: Equatable {
        let url: URL
        let name: String
        let division: String
        var competitionName: String = ""
    }
    private struct Suggestion {
        let team: Choice
        let competition: String
    }

    var acceptsDivision: ((Choice) -> Bool)?
    private let kind: ScoreFavorite.Kind
    let panel: NSPanel
    private let completion: (Choice?) -> Void
    private let findTeams: (Int, String) async throws -> [GameSheetTeamSearch.Match]
    private var catalog: GameSheetTeamCatalog?
    private let latestCatalog: () async -> GameSheetTeamCatalog?
    private var refresh: Task<Void, Never>?
    private var submittedText: String?
    private let content = NSView()
    private let lookup = NSView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let query = NSSearchField()
    private let results = NSTableView()
    private let use = NSButton()
    private let back = NSButton()
    private let browse = NSButton()
    private let reload = NSButton()
    private var web: WKWebView?
    private var competition: Choice?
    private var choice: Choice?
    private var matches: [Suggestion] = []
    private var pending: Task<Void, Never>?
    private var browsingStandings = false
    private var visibleURL: URL?
    private var lastReported: URL?
    private var finished = false

    init(kind: ScoreFavorite.Kind,
         findTeams: @escaping (Int, String) async throws -> [GameSheetTeamSearch.Match] = GameSheetTeamSearch.teams(season:query:),
         initialCatalog: GameSheetTeamCatalog? = GameSheetTeamCatalog.bundled(),
         latestCatalog: @escaping () async -> GameSheetTeamCatalog? = GameSheetTeamCatalog.latest,
         completion: @escaping (Choice?) -> Void) {
        self.kind = kind
        self.completion = completion
        self.findTeams = findTeams
        self.catalog = initialCatalog
        self.latestCatalog = latestCatalog
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 474),
                        styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 520, height: 360)
        panel.title = kind == .team ? "Find a GameSheet team" : "Find a GameSheet league or tournament"
        let heading = NSTextField(labelWithString: panel.title)
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 2
        configure(back, "Back", #selector(goBack))
        let directory = NSButton(title: kind == .team ? "Choose Competition…" : "Directory", target: self, action: #selector(openDirectory))
        configure(reload, "Reload", #selector(retry))
        configure(browse, "Browse Standings", #selector(openStandings))
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelFinder))
        cancel.keyEquivalent = "\u{1b}"
        configure(use, kind == .team ? "Use This Team" : "Use This Competition", #selector(accept))
        let buttons = NSStackView(views: [back, directory, reload, browse, NSView(), cancel, use])
        buttons.spacing = 6
        let body = NSStackView(views: [heading, status, content, buttons])
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 8
        body.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)
        panel.contentView = body
        for view in [status, content, buttons] {
            view.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -32).isActive = true
        }
        content.setContentHuggingPriority(.defaultLow, for: .vertical)
        setupSearch()
    }

    private func configure(_ button: NSButton, _ title: String, _ action: Selector) {
        button.title = title
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
    }

    private func fill(_ view: NSView, in container: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                                     view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                                     view.topAnchor.constraint(equalTo: container.topAnchor),
                                     view.bottomAnchor.constraint(equalTo: container.bottomAnchor)])
    }

    private func setupSearch() {
        fill(lookup, in: content)
        query.placeholderString = "Team name or division"
        query.setAccessibilityLabel("Team name to find")
        query.delegate = self
        query.target = self
        query.action = #selector(searchTeams)
        query.sendsWholeSearchString = true
        let search = NSButton(title: "Search", target: self, action: #selector(searchTeams))
        let bar = NSStackView(views: [query, search])
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        results.dataSource = self
        results.delegate = self
        results.usesAlternatingRowBackgroundColors = true
        results.rowHeight = 30
        results.target = self
        results.doubleAction = #selector(accept)
        results.setAccessibilityLabel("Matching teams, divisions and competitions")
        results.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        for (id, title, width) in [("team", "Team", 190), ("division", "Division", 145), ("scope", "Competition", 305)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.minWidth = 75
            column.width = CGFloat(width)
            results.addTableColumn(column)
        }
        scroll.documentView = results
        let stack = NSStackView(views: [bar, scroll])
        stack.orientation = .vertical
        stack.alignment = .width
        fill(stack, in: lookup)
    }

    func present(from editor: NSWindow, startingAt link: URL?, query: String = "") {
        let owner = editor.sheetParent ?? editor
        // The favorite editor stays open beneath this picker, including all unsaved fields.
        owner.beginCriticalSheet(panel) { [weak self] response in self?.finish(accepted: response == .OK) }
        start(at: link, query: query)
    }

    func start(at link: URL?, query text: String = "") {
        let scope = link.flatMap { Self.competition(url: $0, title: "") }
        if kind == .team {
            if let scope, Self.season(scope.url) == nil {
                competition = scope
                openStandings()
            } else { showSearch(scope, seed: text) }
        } else if let scope {
            load(scope.url)
            status.stringValue = "Open the competition you want to save."
        } else { openDirectory() }
    }

    static func competition(url: URL, title: String) -> Choice? {
        guard GameSheetScores.allowsNavigation(to: url) else { return nil }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let path: [String]
        if ["gamesheetinc.com", "www.gamesheetinc.com"].contains(url.host?.lowercased() ?? "") {
            guard let mapped = GameSheetScores.destination(for: url), mapped.host == "gamesheetstats.com" else { return nil }
            path = mapped.pathComponents
        } else { path = url.pathComponents }
        guard path.count >= 3, ["leagues", "seasons"].contains(path[1]), let id = positiveID(path[2]) else { return nil }
        let name = label(query.first { $0.name == "title" }?.value ?? title)
        return Choice(url: URL(string: "https://gamesheetstats.com/\(path[1])/\(id)/games")!,
                      name: name.isEmpty ? "GameSheet \(path[1] == "seasons" ? "season" : "league") \(id)" : name, division: "")
    }

    static func team(url: URL, name: String, division: String) -> Choice? {
        guard let url = GameSheetScores.destination(for: url) else { return nil }
        let p = url.pathComponents
        guard p.count >= 5, p[1] == "seasons", let season = positiveID(p[2]), p[3] == "teams", let id = positiveID(p[4]) else { return nil }
        let name = label(name)
        guard !name.isEmpty else { return nil }
        return Choice(url: URL(string: "https://gamesheetstats.com/seasons/\(season)/teams/\(id)/preview")!, name: name, division: label(division))
    }

    static func acceptsReport(top: URL, frame: URL, page: URL, main: Bool) -> Bool {
        guard [top, frame, page].allSatisfy(GameSheetScores.allowsNavigation),
              frame.host?.lowercased() == page.host?.lowercased() else { return false }
        if main { return page == top }
        // Only the directory embeds scoring widgets. A frame which is finishing a
        // previous tournament must never replace the one selected in the directory.
        guard ["gamesheetinc.com", "www.gamesheetinc.com"].contains(top.host?.lowercased() ?? ""),
              let child = competition(url: page, title: "") else { return false }
        if let parent = competition(url: top, title: ""), season(parent.url) != nil {
            return parent.url == child.url
        }
        return true
    }

    private static func positiveID(_ text: String) -> Int? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int(text), id > 0 else { return nil }
        return id
    }
    private static func season(_ url: URL) -> Int? {
        let path = url.pathComponents
        return path.count >= 3 && path[1] == "seasons" ? positiveID(path[2]) : nil
    }
    private static func label(_ text: String) -> String {
        String(text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ").prefix(120))
    }

    @objc private func openDirectory() {
        competition = nil
        browsingStandings = false
        load(GameSheetScores.directory)
        status.stringValue = "Search for your league or tournament and open the competition."
    }

    @objc private func openStandings() {
        guard let competition else { return }
        browsingStandings = true
        load(competition.url.deletingLastPathComponent().appendingPathComponent("standings"))
        status.stringValue = "Open your team in the standings, then choose Use This Team."
    }

    private func load(_ url: URL) {
        pending?.cancel()
        discardWeb()
        choice = nil
        use.isEnabled = false
        lastReported = nil
        visibleURL = url
        lookup.isHidden = true
        // Observe the public iframe and history routes as well as full-page navigations.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let controller = config.userContentController
        controller.add(self, contentWorld: .defaultClient, name: "scoreFinder")
        controller.addUserScript(WKUserScript(source: Self.discoveryScript, injectionTime: .atDocumentEnd,
                                               forMainFrameOnly: false, in: .defaultClient))
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.setAccessibilityLabel("GameSheet league and tournament directory")
        web = view
        fill(view, in: content)
        view.load(URLRequest(url: url))
        buttons()
    }

    private func showSearch(_ scope: Choice?, seed: String = "") {
        discardWeb()
        pending?.cancel()
        competition = scope
        browsingStandings = false
        lookup.isHidden = false
        resetMatches()
        submittedText = nil
        query.stringValue = seed
        status.stringValue = searchPrompt
        panel.makeFirstResponder(query)
        buttons()
        if !seed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { searchTeams() }
        if scope == nil { refreshIndex() }
    }

    private var searchPrompt: String {
        if let competition { return "Search for a team in \(competition.name)." }
        if let catalog { return "Tournament index · Updated \(catalog.date). Choose a competition for other events." }
        return "Loading the team index… You can also choose a competition."
    }

    private func refreshIndex() {
        guard refresh == nil else { return }
        refresh = Task { @MainActor [weak self, latestCatalog] in
            let latest = await latestCatalog()
            guard !Task.isCancelled, let self, !self.finished else { return }
            if let latest, latest.date >= (self.catalog?.date ?? "") { self.catalog = latest }
            // The picker might already be browsing another season, or the user may have
            // selected a row from the local index. Preserve that interaction.
            guard self.competition == nil, !self.lookup.isHidden, self.matches.isEmpty else { return }
            if let submitted = self.submittedText { self.searchCatalog(submitted) }
            else { self.status.stringValue = self.catalog == nil ? "Team index unavailable. Choose a competition to find a team." : self.searchPrompt }
        }
    }

    private func resetMatches() {
        matches = []
        results.deselectAll(nil)
        results.reloadData()
        choice = nil
        use.isEnabled = false
    }

    private func buttons() {
        back.isEnabled = web?.canGoBack == true || browsingStandings || competition != nil || (kind == .team && web != nil)
        reload.isHidden = web == nil
        browse.isHidden = kind != .team || competition == nil || browsingStandings
    }

    func controlTextDidChange(_ obj: Notification) {
        guard !lookup.isHidden else { return }
        pending?.cancel()
        resetMatches()
        submittedText = nil
        status.stringValue = searchPrompt
    }

    @objc private func searchTeams() {
        guard !lookup.isHidden else { return }
        let text = query.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        pending?.cancel()
        resetMatches()
        guard !text.isEmpty else { status.stringValue = "Enter a team name."; return }
        submittedText = text
        guard let competition, let season = Self.season(competition.url) else {
            searchCatalog(text)
            return
        }
        status.stringValue = "Searching \(competition.name)…"
        pending = Task { @MainActor [weak self, findTeams] in
            do {
                let found = try await findTeams(season, text)
                guard !Task.isCancelled, let self else { return }
                self.matches = found.compactMap { item in
                    guard Self.season(item.url) == season, let team = Self.team(url: item.url, name: item.name, division: item.division) else { return nil }
                    guard self.acceptsDivision?(team) != false else { return nil }
                    return Suggestion(team: team, competition: competition.name)
                }
                self.results.reloadData()
                self.status.stringValue = self.matches.isEmpty ? "No matching teams in \(competition.name). Try another name or browse standings." :
                    "\(competition.name) · Select your team and division below."
            } catch {
                guard !Task.isCancelled else { return }
                let issue = (error as? GameSheetTeamSearch.SearchError)?.errorDescription ?? "GameSheet search is unavailable."
                self?.status.stringValue = issue + " You can also browse standings."
            }
        }
    }

    private func searchCatalog(_ text: String) {
        guard let catalog else {
            status.stringValue = "Team index unavailable. Choose a competition to find a team."
            return
        }
        matches = catalog.matches(text).compactMap { item in
            guard let team = Self.team(url: item.url, name: item.name, division: item.division) else { return nil }
            guard acceptsDivision?(team) != false else { return nil }
            return Suggestion(team: team, competition: item.competition)
        }
        results.reloadData()
        status.stringValue = matches.isEmpty ? "No matches in the tournament index updated \(catalog.date). Choose a competition to search other events." :
            "Tournament index · Updated \(catalog.date). Select your team, division and competition."
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard matches.indices.contains(row), let column else { return nil }
        let item = matches[row]
        let value: String
        switch column.identifier.rawValue {
        case "team": value = item.team.name
        case "division": value = item.team.division
        default: value = item.competition
        }
        let field = NSTextField(labelWithString: value)
        field.lineBreakMode = .byTruncatingTail
        field.toolTip = value
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = results.selectedRow
        let item = matches.indices.contains(row) ? matches[row] : nil
        choice = item?.team
        if acceptsDivision != nil { choice?.competitionName = item?.competition ?? "" }
        use.isEnabled = choice != nil
    }

    @objc private func goBack() {
        if let web, web.canGoBack { choice = nil; use.isEnabled = false; web.goBack() }
        else if browsingStandings, let competition, Self.season(competition.url) != nil { showSearch(competition) }
        else if kind == .team { showSearch(nil, seed: query.stringValue) }
        else { openDirectory() }
    }

    @objc private func retry() {
        guard let current = visibleURL else { return }
        load(current)
        status.stringValue = "Loading GameSheet…"
    }

    @objc private func accept() {
        guard choice != nil else { return }
        close(accepted: true)
    }
    @objc private func cancelFinder() {
        close(accepted: false)
    }
    private func close(accepted: Bool) {
        if let parent = panel.sheetParent { parent.endSheet(panel, returnCode: accepted ? .OK : .cancel) }
        else { finish(accepted: accepted) }
    }
    private func finish(accepted: Bool) {
        guard !finished else { return }
        finished = true
        pending?.cancel()
        refresh?.cancel()
        discardWeb()
        completion(accepted ? choice : nil)
    }
    private func discardWeb() {
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "scoreFinder", contentWorld: .defaultClient)
        web?.navigationDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard view === web, let url = action.request.url else { decisionHandler(.cancel); return }
        // Embedded directory content can use ordinary subframes. Only trusted scoring
        // documents can supply a selection. Take a target=_blank link into the same window.
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard GameSheetScores.allowsNavigation(to: url) else { decisionHandler(.cancel); return }
        if action.targetFrame == nil { decisionHandler(.cancel); view.load(URLRequest(url: url)); return }
        choice = nil
        use.isEnabled = false
        visibleURL = url
        decisionHandler(.allow)
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        guard view === web else { return }
        buttons()
    }
    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard view === web else { decisionHandler(.cancel); return }
        if response.isForMainFrame,
           response.response.url.map(GameSheetScores.allowsNavigation) != true ||
           (response.response as? HTTPURLResponse).map({ $0.statusCode >= 400 }) == true {
            failed(view, nil)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(view, error) }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(view, error) }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { failed(view, nil) }
    private func failed(_ view: WKWebView, _ error: Error?) {
        guard view === web, (error as NSError?)?.code != NSURLErrorCancelled else { return }
        choice = nil
        use.isEnabled = false
        status.stringValue = "GameSheet couldn’t load. Choose Reload to try again."
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let web, message.webView === web, let top = web.url, let body = message.body as? [String: String],
              let raw = body["url"], let url = URL(string: raw),
              let frameURL = message.frameInfo.request.url,
              Self.acceptsReport(top: top, frame: frameURL, page: url, main: message.frameInfo.isMainFrame) else { return }
        if let selected = Self.team(url: url, name: body["name"] ?? "", division: body["division"] ?? ""), kind == .team {
            if let competition, let expected = Self.season(competition.url), Self.season(selected.url) != expected { return }
            choice = selected
            use.isEnabled = true
            status.stringValue = selected.division.isEmpty ? selected.name : "\(selected.name) · \(selected.division)"
            buttons()
            return
        }
        let scope = kind == .league ? Self.competition(url: top, title: body["competition"] ?? "") : nil
        guard let scope = scope ?? Self.competition(url: url, title: body["competition"] ?? "") else {
            if message.frameInfo.isMainFrame, lastReported != url {
                choice = nil; use.isEnabled = false; competition = nil
                status.stringValue = "Search for your league or tournament and open the competition."
            }
            lastReported = url
            buttons()
            return
        }
        if !browsingStandings || competition == nil { competition = scope }
        lastReported = url
        if kind == .league {
            choice = scope
            use.isEnabled = true
            status.stringValue = scope.name
        } else if !browsingStandings, Self.season(scope.url) != nil {
            showSearch(scope, seed: query.stringValue)
        } else {
            choice = nil
            use.isEnabled = false
            status.stringValue = "Open a team in the standings or choose a season."
        }
        buttons()
    }

    // Runs in an isolated world in each public frame. Reading the frame locally handles
    // cross-origin score widgets without reaching through the parent document.
    static let discoveryScript = #"""
    (() => {
      if (location.protocol !== 'https:') return;
      let pending = false, previous = '';
      function report() {
        pending = false;
        const heading = document.querySelector('main h2, h2');
        const team = /^\/seasons\/\d+\/teams\/\d+\b/.test(location.pathname);
        const title = document.title.trim();
        const name = team ? (heading?.textContent.trim() || title.split('|')[0].trim()) : '';
        const params = new URLSearchParams(location.search);
        const scope = params.get('title') || title.split('|').pop().split('»')[0].trim();
        const payload = {url: location.href, name, division: '', competition: scope};
        const key = JSON.stringify(payload);
        if (key === previous) return;
        previous = key;
        window.webkit.messageHandlers.scoreFinder.postMessage(payload);
      }
      function queue() {
        if (!pending) { pending = true; setTimeout(report, 80); }
      }
      new MutationObserver(queue).observe(document.documentElement, {childList:true,subtree:true,characterData:true});
      addEventListener('popstate', queue);
      addEventListener('hashchange', queue);
      queue();
    })();
    """#
}
