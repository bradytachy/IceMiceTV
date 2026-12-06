import AppKit
import WebKit

final class ScoresView: NSView, WKNavigationDelegate, NSTextFieldDelegate {
    private enum Landing { case search, favorites, rink }
    private var landing: Landing?
    private var browser: WKWebView?
    private let content = NSView()
    private let toolbar = NSStackView()
    private lazy var rinkScores = RinkScoresView(links: RinkTeamLinks(defaults: store.defaults), goalieLines: GameSheetGoalies.lines) { [weak self] url in self?.load(url) }
    private lazy var rinkWidth = rinkScores.widthAnchor.constraint(equalTo: widthAnchor)
    private let store: ScoreFavorites
    private let scheduledRinks: ScheduledRinkResolver?
    var watchGame: ((ScoreFavorite, ScheduledTeamGame, Int) -> Void)? {
        didSet { favorites.watchGame = watchGame }
    }
    private lazy var favorites = FavoriteScoresView(store: store, scheduledRinks: scheduledRinks, openURL: { [weak self] url in
        self?.load(url)
    }, searchDirectory: { [weak self] _ in self?.openDirectory() })
    private let message = NSTextField(wrappingLabelWithString: "")
    private lazy var alternatePage = NSButton(title: "Open Sun Prairie Tournament Page", target: self,
                                              action: #selector(openTournamentPage))
    private let back = NSButton(title: "Back", target: nil, action: nil)
    private lazy var find = NSButton(title: "Find a League", target: self, action: #selector(openDirectory))
    private lazy var external = NSButton(title: "Open in Browser", target: self, action: #selector(openInBrowser))
    private let progress = NSProgressIndicator()
    private var observations: [NSKeyValueObservation] = []
    private weak var openLinkButton: NSButton?
    private var requestedURL: URL?
    private var failedURL: URL?
    private var lastDisplayedURL: URL?

    init(frame: NSRect = .zero, store: ScoreFavorites, scheduledRinks: ScheduledRinkResolver? = nil) {
        self.scheduledRinks = scheduledRinks
        self.store = store
        super.init(frame: frame)
        favorites.didChangeFavorites = { [weak self] in self?.openHome() }
        rinkScores.currentPage = { [weak self] in self?.currentURL }
        back.target = self
        back.action = #selector(goBack)
        back.keyEquivalent = "["
        back.toolTip = "Go back to the previous scores page (⌘[)"
        find.toolTip = "Search GameSheet by league or tournament name"
        let save = NSButton(title: "Add Favorite…", target: self, action: #selector(addFavorite))
        let paste = NSButton(title: "Open Link…", target: self, action: #selector(promptForLink))
        paste.keyEquivalent = "l"
        paste.toolTip = "Open a public GameSheet link (⌘L)"
        let refresh = NSButton(title: "Reload", target: self, action: #selector(reloadPage))
        refresh.keyEquivalent = "r"
        refresh.toolTip = "Reload the scores page (⌘R)"
        external.toolTip = "Open this GameSheet page in your default browser"
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        for view in [back, find, paste, save, NSView(), progress, refresh, external] as [NSView] {
            toolbar.addArrangedSubview(view)
        }
        toolbar.spacing = 6
        toolbar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 4, right: 12)
        message.alignment = .center
        message.isHidden = true
        alternatePage.isHidden = true
        let stack = NSStackView(views: [toolbar, rinkScores, content])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for view in [favorites, message, alternatePage] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            // Hidden toolbar/rink views can leave a trailing, intrinsic-width column in an NSTabView.
            content.widthAnchor.constraint(equalTo: widthAnchor),
            favorites.topAnchor.constraint(equalTo: content.topAnchor), favorites.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            favorites.leadingAnchor.constraint(equalTo: content.leadingAnchor), favorites.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            message.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -48),
            alternatePage.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 8),
            alternatePage.centerXAnchor.constraint(equalTo: message.centerXAnchor)
        ])
        toolbar.isHidden = true
        rinkScores.isHidden = true
        favorites.isHidden = true
    }

    override convenience init(frame: NSRect) {
        self.init(frame: frame, store: ScoreFavorites(defaults: UserDefaults(suiteName: "org.icemicetv.viewer.preferences")!))
    }

    required init?(coder: NSCoder) { fatalError("ScoresView is created programmatically") }

    func openHome() {
        deactivate()
        if favorites.hasFavorites {
            landing = .favorites
            favorites.isHidden = false
            favorites.activate()
        } else {
            landing = .search
            load(GameSheetScores.directory)
        }
    }

    func openRink(_ selected: [Surface?], pane: Int) {
        deactivate()
        landing = .rink
        toolbar.isHidden = false
        rinkScores.isHidden = false
        rinkWidth.isActive = true
        rinkScores.setRinks(selected, preferredPane: pane)
        updateControls()
    }

    func openFavorite(_ favorite: ScoreFavorite) {
        if !favorite.additional.isEmpty {
            openHome()
            favorites.reveal(favorite)
            return
        }
        deactivate()
        landing = .favorites
        load(favorite.gamesURL)
    }

    func deactivate() {
        if landing == .rink {
            rinkWidth.isActive = false
            rinkScores.setRinks([])
        }
        landing = nil
        discardBrowser()
        favorites.deactivate()
        favorites.isHidden = true
        rinkScores.isHidden = true
        toolbar.isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    var currentURL: URL? {
        if let failedURL { return failedURL }
        if let browser, !browser.isLoading, let url = browser.url, GameSheetScores.allowsNavigation(to: url) { return url }
        return requestedURL
    }

    private func makeBrowser() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        browser = web
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.setAccessibilityLabel("GameSheet results")
        web.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(web, positioned: .below, relativeTo: message)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: content.topAnchor), web.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: content.leadingAnchor), web.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        observations.append(web.observe(\.canGoBack, options: [.new]) { [weak self] web, _ in
            if self?.browser === web { self?.updateControls() }
        })
        observations.append(web.observe(\.url, options: [.new]) { [weak self] web, _ in
            if self?.browser === web { self?.updateControls() }
        })
        observations.append(web.observe(\.isLoading, options: [.new]) { [weak self] web, _ in
            guard let self, self.browser === web else { return }
            if web.isLoading { self.progress.startAnimation(nil) }
            else { self.progress.stopAnimation(nil) }
        })
        return web
    }

    private func discardBrowser() {
        observations.removeAll()
        browser?.navigationDelegate = nil
        browser?.stopLoading()
        browser?.removeFromSuperview()
        browser = nil
        requestedURL = nil
        failedURL = nil
        lastDisplayedURL = nil
        progress.stopAnimation(nil)
        message.isHidden = true
        alternatePage.isHidden = true
    }

    private func load(_ url: URL) {
        guard landing != nil, GameSheetScores.allowsNavigation(to: url) else { return }
        if !favorites.isHidden {
            favorites.deactivate()
            favorites.isHidden = true
        }
        let web = browser ?? makeBrowser()
        requestedURL = url
        toolbar.isHidden = false
        showPage()
        web.load(URLRequest(url: url))
    }

    private func showPage() {
        failedURL = nil
        message.isHidden = true
        alternatePage.isHidden = true
        browser?.isHidden = false
        updateControls()
    }

    private func showFailure(_ url: URL, reason: String) {
        failedURL = url
        message.stringValue = "\(reason)\nChoose Reload to try again or Open in Browser to visit GameSheet."
        message.isHidden = false
        alternatePage.isHidden = GameSheetScores.alternatePage(for: url) == nil
        browser?.isHidden = true
        updateControls()
    }

    private func updateControls() {
        let url = currentURL
        external.isEnabled = url != nil
        find.isHidden = url == GameSheetScores.directory
        back.isEnabled = landing != .search || browser?.canGoBack == true || (url != nil && url != GameSheetScores.directory)
    }

    @objc private func goBack() {
        if let failedURL, let lastDisplayedURL, failedURL != lastDisplayedURL {
            load(lastDisplayedURL)
        } else if let browser, browser.canGoBack {
            showPage()
            browser.goBack()
        } else if landing == .rink, browser != nil {
            discardBrowser()
            updateControls()
        } else {
            openHome()
        }
    }

    @objc private func openDirectory() { load(GameSheetScores.directory) }
    @objc private func openTournamentPage() { load(GameSheetScores.sunPrairieTournamentPage) }

    @objc func addFavorite() {
        let link = currentURL
        favorites.addFavorite(link: link == GameSheetScores.directory ? nil : link)
    }

    @objc private func reloadPage() {
        if landing == .rink { rinkScores.reload() }
        if failedURL != nil, let url = currentURL { load(url) }
        else { browser?.reload() }
    }

    @objc private func openInBrowser() {
        if let url = currentURL { NSWorkspace.shared.open(GameSheetScores.alternatePage(for: url) ?? url) }
    }

    @objc private func promptForLink() {
        guard let window else { return }
        let sheet = NSAlert()
        sheet.messageText = "Open a GameSheet link"
        sheet.informativeText = "Paste a public GameSheet league, tournament, or individual game link."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.placeholderString = "https://www.gamesheetinc.com/stats?seasonId=…"
        field.setAccessibilityLabel("GameSheet link")
        field.delegate = self
        sheet.accessoryView = field
        let open = sheet.addButton(withTitle: "Open")
        open.isEnabled = false
        openLinkButton = open
        sheet.addButton(withTitle: "Cancel")
        sheet.window.initialFirstResponder = field
        sheet.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let url = GameSheetScores.pastedLink(field.stringValue) else { return }
            self?.load(url)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        openLinkButton?.isEnabled = GameSheetScores.pastedLink(field.stringValue) != nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard webView === browser else { decisionHandler(.cancel); return }
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard let url = action.request.url, GameSheetScores.allowsNavigation(to: url) else {
            decisionHandler(.cancel)
            return
        }
        if action.targetFrame == nil { decisionHandler(.cancel); load(url); return }
        requestedURL = url
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard webView === browser else { decisionHandler(.cancel); return }
        if response.isForMainFrame {
            guard let url = response.response.url, GameSheetScores.allowsNavigation(to: url) else {
                if let requestedURL { showFailure(requestedURL, reason: "This page redirected outside GameSheet scores.") }
                decisionHandler(.cancel)
                return
            }
            if let http = response.response as? HTTPURLResponse, http.statusCode >= 400, let url = http.url {
                showFailure(url, reason: "GameSheet could not display this page (HTTP \(http.statusCode)).")
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === browser else { return }
        if let url = webView.url, GameSheetScores.allowsNavigation(to: url) { lastDisplayedURL = url }
        updateControls()
    }

    private func failed(_ web: WKWebView, _ error: Error) {
        guard web === browser, let requestedURL else { return }
        let error = error as NSError
        guard !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled),
              error.domain != "WebKitErrorDomain" || error.code != 102 else { return }
        showFailure(requestedURL, reason: error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(webView, error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView, error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === browser, let url = currentURL { showFailure(url, reason: "The GameSheet page closed unexpectedly.") }
    }
}
