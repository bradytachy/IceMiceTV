import AppKit
import WebKit

final class ScoresView: NSView, WKNavigationDelegate, NSTextFieldDelegate {
    private let browser: WKWebView
    private lazy var rinkScores = RinkScoresView { [weak self] url in self?.load(url) }
    private let message = NSTextField(wrappingLabelWithString: "")
    private lazy var alternatePage = NSButton(title: "Open Sun Prairie Tournament Page", target: self,
                                             action: #selector(openTournamentPage))
    private let back = NSButton(title: "Back", target: nil, action: nil)
    private let progress = NSProgressIndicator()
    private var observations: [NSKeyValueObservation] = []
    private weak var openLinkButton: NSButton?
    private var requestedURL = GameSheetScores.sunPrairie
    private var failedURL: URL?
    private var lastDisplayedURL: URL?

    override init(frame: NSRect) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        browser = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: frame)

        browser.navigationDelegate = self
        browser.allowsBackForwardNavigationGestures = true
        browser.setAccessibilityLabel("GameSheet results")
        back.target = self
        back.action = #selector(goBack)
        back.keyEquivalent = "["
        back.toolTip = "Go back to the previous scores page (⌘[)"
        let find = NSButton(title: "Find a League", target: self, action: #selector(openDirectory))
        find.toolTip = "Search GameSheet by league or tournament name"
        let tournament = NSButton(title: "Sun Prairie", target: self, action: #selector(openTournament))
        tournament.toolTip = "Groundhog Games · Squirt A and PeeWee A · December 5–6, 2026"
        let paste = NSButton(title: "Open Link…", target: self, action: #selector(promptForLink))
        paste.keyEquivalent = "l"
        paste.toolTip = "Open a public GameSheet link (⌘L)"
        let refresh = NSButton(title: "Reload", target: self, action: #selector(reloadPage))
        refresh.keyEquivalent = "r"
        refresh.toolTip = "Reload the scores page (⌘R)"
        let external = NSButton(title: "Open in Browser", target: self, action: #selector(openInBrowser))
        external.toolTip = "Open this GameSheet page in your default browser"

        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        let spacer = NSView()
        let toolbar = NSStackView(views: [back, find, tournament, paste, spacer, progress, refresh, external])
        toolbar.spacing = 6
        message.alignment = .center
        message.isHidden = true
        alternatePage.isHidden = true
        rinkScores.currentPage = { [weak self] in self?.currentURL }
        for view in [toolbar, rinkScores, browser, message, alternatePage] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            rinkScores.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 8),
            rinkScores.leadingAnchor.constraint(equalTo: leadingAnchor),
            rinkScores.trailingAnchor.constraint(equalTo: trailingAnchor),
            browser.topAnchor.constraint(equalTo: rinkScores.bottomAnchor),
            browser.leadingAnchor.constraint(equalTo: leadingAnchor),
            browser.trailingAnchor.constraint(equalTo: trailingAnchor),
            browser.bottomAnchor.constraint(equalTo: bottomAnchor),
            message.centerXAnchor.constraint(equalTo: browser.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: browser.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
            alternatePage.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 8),
            alternatePage.centerXAnchor.constraint(equalTo: message.centerXAnchor)
        ])
        observations.append(browser.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, _ in
            self?.updateBackButton()
        })
        observations.append(browser.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
            if view.isLoading { self?.progress.startAnimation(nil) }
            else { self?.progress.stopAnimation(nil) }
        })
        load(GameSheetScores.sunPrairie)
    }

    required init?(coder: NSCoder) { fatalError("ScoresView is created programmatically") }

    func setRinks(_ selected: [Surface?], preferredPane: Int? = nil) {
        rinkScores.setRinks(selected, preferredPane: preferredPane)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    private var currentURL: URL {
        if let failedURL { return failedURL }
        if let url = browser.url, GameSheetScores.allowsNavigation(to: url), !browser.isLoading { return url }
        return requestedURL
    }

    private func load(_ url: URL) {
        requestedURL = url
        showPage()
        browser.load(URLRequest(url: url))
    }

    private func showPage() {
        failedURL = nil
        message.isHidden = true
        alternatePage.isHidden = true
        browser.isHidden = false
        updateBackButton()
    }

    private func showFailure(_ url: URL, reason: String) {
        failedURL = url
        message.stringValue = "\(reason)\nChoose Reload to try again or Open in Browser to visit GameSheet."
        message.isHidden = false
        alternatePage.isHidden = GameSheetScores.alternatePage(for: url) == nil
        browser.isHidden = true
        updateBackButton()
    }

    private func updateBackButton() {
        back.isEnabled = browser.canGoBack || (failedURL != nil && lastDisplayedURL != nil && failedURL != lastDisplayedURL)
    }

    @objc private func goBack() {
        if let failedURL, let lastDisplayedURL, failedURL != lastDisplayedURL {
            load(lastDisplayedURL)
        } else {
            showPage()
            browser.goBack()
        }
    }
    @objc private func openDirectory() { load(GameSheetScores.directory) }
    @objc private func openTournament() { load(GameSheetScores.sunPrairie) }
    @objc private func openTournamentPage() { load(GameSheetScores.sunPrairieTournamentPage) }

    @objc private func reloadPage() {
        rinkScores.reload()
        if failedURL != nil || browser.url == nil { load(currentURL) }
        else { browser.reload() }
    }

    @objc private func openInBrowser() {
        NSWorkspace.shared.open(GameSheetScores.alternatePage(for: currentURL) ?? currentURL)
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
        if action.targetFrame?.isMainFrame == false {
            decisionHandler(.allow)
            return
        }
        guard let url = action.request.url, GameSheetScores.allowsNavigation(to: url) else {
            decisionHandler(.cancel)
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            load(url)
            return
        }
        requestedURL = url
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame {
            guard let url = response.response.url, GameSheetScores.allowsNavigation(to: url) else {
                showFailure(requestedURL, reason: "This page redirected outside GameSheet scores.")
                decisionHandler(.cancel)
                return
            }
            if let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                showFailure(url, reason: "GameSheet could not display this page (HTTP \(http.statusCode)).")
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url, GameSheetScores.allowsNavigation(to: url) { lastDisplayedURL = url }
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        guard !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled),
              error.domain != "WebKitErrorDomain" || error.code != 102 else { return }
        showFailure(requestedURL, reason: error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        showFailure(currentURL, reason: "The GameSheet page closed unexpectedly.")
    }
}
