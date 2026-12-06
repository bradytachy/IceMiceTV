import AppKit
import WebKit


final class Viewer: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 740),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
    private let tabs = NSTabView()
    private let scoresTab = NSTabViewItem(identifier: "scores")
    private let header = NSView()
    private lazy var brand = BrandBadge(mascot: NSImage(contentsOf: Self.resource.appendingPathComponent("web/mascot.png")),
                                        compact: false)
    private var headerHeight: NSLayoutConstraint!
    private var navigation: NSSegmentedControl!
    private let board = WatchBoard()
    private let watchShortcuts = WatchTeamShortcuts(frame: .zero)
    private var shortcutsHeight: NSLayoutConstraint!
    private var scheduleLookup: WatchScheduleLookup?
    private let layoutPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let layoutControls = NSStackView()
    private var layoutItems: [NSMenuItem] = []
    private var panes: [WatchPane] = []
    private var transportButtons: [NSButton] = []
    private var immersive = false
    private var escapeMonitor: Any?
    private var showFullPage = false
    private var muteChoices: [Bool?] = [nil, nil]
    private var guide: WKWebView!
    private var players: [WKWebView] = []
    private var selectors: [NSButton] = []
    private lazy var rinkChooser = RinkChooser(surfaces: surfaces)
    private let rinkPopover = NSPopover()
    private var labels: [NSTextField] = []
    private var playbackStore: WKWebsiteDataStore!
    private let world = WKContentWorld.world(name: "IceMiceTV Viewer")
    private let privatePrefs = UserDefaults(suiteName: CommandLine.arguments.contains("--isolated-preferences") ?
        "org.icemicetv.viewer.test.preferences" : "org.icemicetv.viewer.preferences")!
    private lazy var scoreFavorites = ScoreFavorites(defaults: privatePrefs)
    private var surfaces: [Surface] = []
    private lazy var scheduledRinks = ScheduledRinkResolver(surfaces: surfaces)
    private var byID: [Int: Surface] = [:]
    private var flow = FeedQueue()
    private lazy var signInSheet = LiveBarnSignInSheet { [weak self] pane in self?.cancelSignIn(pane) }
    private var visitedSignIn = [false, false]
    private var epochs = [0, 0]
    private var observers: [NSKeyValueObservation] = []
    private var frameTimes: [Int: TimeInterval] = [:]
    private var pairConfirmed = false
    private var checkTimer: Timer?
    private var dashboard: DashboardProcess!
    private static let resource = Bundle.main.resourceURL!
    private static let guidePage = resource.appendingPathComponent("web/index.html").standardizedFileURL
    private var isFeedCheck = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let content = try Data(contentsOf: Self.resource.appendingPathComponent("surfaces.json"))
            surfaces = try JSONDecoder().decode([Surface].self, from: content)
            byID = Dictionary(uniqueKeysWithValues: surfaces.map { ($0.id, $0) })
            let monitor = try String(contentsOf: Self.resource.appendingPathComponent("player.js"), encoding: .utf8)
            let gameSheet = try String(contentsOf: Self.resource.appendingPathComponent("gamesheet.js"), encoding: .utf8)
            // Reuse the provider's session between panes for this run.
            playbackStore = .nonPersistent()
            if let saved = privatePrefs.string(forKey: "rinkLayout"), let layout = RinkLayout(rawValue: saved) {
                board.preference = layout
            }
            makeGuide()
            makePlayers(sources: [monitor, gameSheet])
            scoresTab.label = "GameSheet scores"
            tabs.addTabViewItem(scoresTab)
            dashboard = DashboardProcess(resources: Self.resource, tune: { [weak self] pane, id in
                self?.tune(pane, id)
            }, report: { [weak self] message in self?.show(message) })
            makeMenus()
            window.title = "IceMiceTV"
            window.minSize = NSSize(width: 720, height: 480)
            window.delegate = self
            window.collectionBehavior.insert(.fullScreenPrimary)
            makeWindowContent()
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if CommandLine.arguments.contains("--check-feeds") { checkPair(nil) }
        } catch {
            show("The viewer could not open its bundled resources. \(error.localizedDescription)")
            NSApp.terminate(nil)
        }
    }

    private func makeGuide() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let favorites = privatePrefs.array(forKey: "favorites") as? [Int] ?? []
        let list = favorites.map(String.init).joined(separator: ",")
        let script = "window.iceMiceTVEmbeddedGuide = true; window.iceMiceTVSavedFavorites = [\(list)];"
        config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(self, name: "iceMiceTVFavorites")
        config.userContentController.add(self, name: "iceMiceTVTeams")
        guide = WKWebView(frame: .zero, configuration: config)
        guide.navigationDelegate = self
        let web = Self.resource.appendingPathComponent("web", isDirectory: true)
        guide.loadFileURL(Self.guidePage, allowingReadAccessTo: web)
        let tab = NSTabViewItem(identifier: "guide")
        tab.label = "Venue guide"
        tab.view = guide
        tabs.addTabViewItem(tab)
    }

    private func refreshGuideTeams() {
        guard guide.url?.standardizedFileURL == Self.guidePage else { return }
        let teams = scoreFavorites.all.filter { $0.kind == .team }.map {
            ["id": $0.id, "name": $0.name, "division": $0.division]
        }
        guide.callAsyncJavaScript("window.iceMiceTVShowTeams?.(teams)",
                                  arguments: ["teams": teams], in: nil, in: .page, completionHandler: nil)
    }

    private func button(_ title: String, _ action: Selector, _ pane: Int) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.tag = pane
        return button
    }

    private func makeWindowContent() {
        let container = NSView()
        tabs.tabViewType = .noTabsNoBorder
        tabs.drawsBackground = false
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        header.appearance = NSAppearance(named: .darkAqua)
        header.wantsLayer = true
        header.layer?.backgroundColor = NSColor(srgbRed: 0.02, green: 0.07, blue: 0.15, alpha: 1).cgColor
        navigation = NSSegmentedControl(labels: ["Guide", "Watch", "Scores"], trackingMode: .selectOne,
                                         target: self, action: #selector(changeTab(_:)))
        navigation.selectedSegment = 0
        navigation.setAccessibilityLabel("IceMiceTV view")
        let fullscreen = button("Full Screen", #selector(toggleBoardFullscreen(_:)), 0)
        fullscreen.toolTip = "Watch the selected rinks together in full screen (⌃⌘F)"
        let layoutLabel = NSTextField(labelWithString: "Layout")
        layoutPicker.setAccessibilityLabel("Rink layout")
        layoutPicker.target = self
        layoutPicker.action = #selector(changeLayout(_:))
        for choice in RinkLayout.allCases {
            layoutPicker.addItem(withTitle: choice.title)
            layoutPicker.lastItem?.representedObject = choice.rawValue
        }
        layoutPicker.selectItem(withTitle: board.preference.title)
        layoutControls.addArrangedSubview(layoutLabel)
        layoutControls.addArrangedSubview(layoutPicker)
        layoutControls.spacing = 5
        layoutControls.isHidden = true
        let actions = NSStackView(views: [layoutControls, fullscreen])
        actions.spacing = 12
        for view: NSView in [header, tabs, navigation, actions] { view.translatesAutoresizingMaskIntoConstraints = false }
        container.addSubview(tabs)
        container.addSubview(header)
        brand.pinOverContent(in: container)
        board.didArrangePlayers = { [weak self] in self?.updateBrandSize() }
        header.addSubview(navigation)
        header.addSubview(actions)
        headerHeight = header.heightAnchor.constraint(equalToConstant: 52)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor), headerHeight,
            navigation.leadingAnchor.constraint(equalTo: brand.trailingAnchor, constant: 16),
            navigation.trailingAnchor.constraint(lessThanOrEqualTo: actions.leadingAnchor, constant: -8),
            navigation.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            actions.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            actions.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            tabs.topAnchor.constraint(equalTo: header.bottomAnchor), tabs.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            tabs.leadingAnchor.constraint(equalTo: container.leadingAnchor), tabs.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
        window.contentView = container
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, self.immersive, event.window === self.window,
                  self.window.attachedSheet == nil, !event.isARepeat else { return event }
            self.window.toggleFullScreen(nil)
            return nil
        }
    }

    private func makePlayers(sources: [String]) {
        for i in 0..<2 {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = playbackStore
            config.mediaTypesRequiringUserActionForPlayback = []
            config.allowsAirPlayForMediaPlayback = true
            if #available(macOS 12.3, *) { config.preferences.isElementFullscreenEnabled = false }
            let scripts = config.userContentController
            scripts.addScriptMessageHandler(self, contentWorld: world, name: "iceMiceTVSignIn")
            scripts.add(self, contentWorld: world, name: "iceMiceTVMedia")
            for source in sources {
                scripts.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd,
                                                   forMainFrameOnly: true, in: world))
            }
            let player = WKWebView(frame: .zero, configuration: config)
            player.navigationDelegate = self
            players.append(player)
            observers.append(player.observe(\.url, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async { self?.navigated(view) }
            })
            let picker = button("Choose a rink…", #selector(choose(_:)), i)
            picker.cell?.lineBreakMode = .byTruncatingTail
            picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            selectors.append(picker)
            let status = NSTextField(labelWithString: "No rink selected")
            status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            labels.append(status)
            let mute = button("Mute", #selector(muteRink(_:)), i)
            mute.setButtonType(.toggle)
            let play = button("Play", #selector(togglePlayback(_:)), i)
            play.isEnabled = false
            play.toolTip = i == 0 ? "Play or pause rink A" : "Play or pause rink B"
            transportButtons.append(play)
            let gameSheet = button("GameSheet", #selector(openGameSheet(_:)), i)
            gameSheet.toolTip = i == 0 ? "GameSheet details for rink A (⌘1)" : "GameSheet details for rink B (⌘2)"
            let finals = button("Finals", #selector(openFinals(_:)), i)
            let finalsLabel = i == 0 ? "Recent team finals for rink A" : "Recent team finals for rink B"
            finals.toolTip = finalsLabel
            finals.setAccessibilityLabel(finalsLabel)
            let pane = WatchPane(rink: i == 0 ? "Rink A" : "Rink B", player: player, picker: picker, status: status,
                                 play: play, mute: mute, retry: button("Retry", #selector(retry(_:)), i),
                                 gameSheet: gameSheet, finals: finals)
            pane.configureSignIn(target: self, action: #selector(authorizeRink(_:)), pane: i)
            board.addSubview(pane)
            panes.append(pane)
        }
        let tab = NSTabViewItem(identifier: "watch")
        tab.label = "Two-rink viewer"
        let watch = NSView()
        for child in [watchShortcuts, board] {
            child.translatesAutoresizingMaskIntoConstraints = false
            watch.addSubview(child)
        }
        shortcutsHeight = watchShortcuts.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            watchShortcuts.topAnchor.constraint(equalTo: watch.topAnchor),
            watchShortcuts.leadingAnchor.constraint(equalTo: watch.leadingAnchor),
            watchShortcuts.trailingAnchor.constraint(equalTo: watch.trailingAnchor), shortcutsHeight,
            board.topAnchor.constraint(equalTo: watchShortcuts.bottomAnchor),
            board.leadingAnchor.constraint(equalTo: watch.leadingAnchor),
            board.trailingAnchor.constraint(equalTo: watch.trailingAnchor),
            board.bottomAnchor.constraint(equalTo: watch.bottomAnchor)
        ])
        watchShortcuts.onPick = { [weak self] favorite, pane in self?.chooseFavorite(favorite, pane: pane) }
        watchShortcuts.onPaneChange = { [weak self] _ in self?.closeRinkChooser() }
        tab.view = watch
        tabs.addTabViewItem(tab)
    }

    private func makeMenus() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        let app = submenu("IceMiceTV")
        func item(_ menu: NSMenu, _ name: String, _ selector: Selector, _ key: String = "") {
            menu.addItem(withTitle: name, action: selector, keyEquivalent: key).target = self
        }
        item(app, "Check Both Selected Feeds", #selector(checkPair(_:)))
        item(app, "Open LiveBarn in Safari", #selector(openRink(_:)), "o")
        app.addItem(.separator())
        item(app, "Open web dashboard on this Mac", #selector(localDashboard(_:)), "d")
        item(app, "Share guide on home Wi-Fi", #selector(lanDashboard(_:)))
        item(app, "Stop web dashboard", #selector(stopDashboard(_:)))
        app.addItem(.separator())
        app.addItem(withTitle: "Quit IceMiceTV", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = submenu("Edit")
        for (title, action, key) in [("Copy","copy:","c"), ("Paste","paste:","v"), ("Select All","selectAll:","a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let viewMenu = submenu("View")
        let fullscreen = viewMenu.addItem(withTitle: "Toggle Full Screen", action: #selector(toggleBoardFullscreen(_:)), keyEquivalent: "f")
        fullscreen.target = self
        fullscreen.keyEquivalentModifierMask = [.command, .control]
        item(viewMenu, "Show Full Player Page", #selector(toggleFullPage(_:)))
        let layouts = NSMenu(title: "Rink Layout")
        let layoutMenu = viewMenu.addItem(withTitle: layouts.title, action: nil, keyEquivalent: "")
        layoutMenu.submenu = layouts
        for (index, choice) in RinkLayout.allCases.enumerated() {
            let item = layouts.addItem(withTitle: choice.title, action: #selector(changeLayout(_:)), keyEquivalent: String(index))
            item.keyEquivalentModifierMask = [.command, .option]
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == board.preference ? .on : .off
            layoutItems.append(item)
        }
        viewMenu.addItem(.separator())
        for (pane, rink) in ["A", "B"].enumerated() {
            let sheet = viewMenu.addItem(withTitle: "GameSheet for Rink " + rink, action: #selector(openGameSheet(_:)),
                                         keyEquivalent: String(pane + 1))
            sheet.tag = pane
            sheet.target = self
        }
        NSApp.mainMenu = main
    }

    private func selectTab(_ index: Int, scoresRink: Int? = nil, favorite: ScoreFavorite? = nil) {
        if index != 1 && rinkPopover.isShown { closeRinkChooser() }
        if index == 2 {
            let scores = scoresTab.view as? ScoresView ?? ScoresView(store: scoreFavorites, scheduledRinks: scheduledRinks)
            if scoresTab.view !== scores {
                scores.watchGame = { [weak self] favorite, game, pane in
                    self?.chooseScheduledGame(favorite, game: game, pane: pane)
                }
                scoresTab.view = scores
            }
            if let scoresRink {
                scores.openRink(flow.targets.map { id in id.flatMap { byID[$0] } }, pane: scoresRink)
            } else if let favorite {
                scores.openFavorite(favorite)
            } else {
                scores.openHome()
            }
        } else if tabs.selectedTabViewItem === scoresTab {
            (scoresTab.view as? ScoresView)?.deactivate()
        }
        tabs.selectTabViewItem(at: index)
        if index == 0 { refreshGuideTeams() }
        if index == 1 {
            watchShortcuts.update(scoreFavorites.all)
            updateShortcutVisibility()
        }
        navigation?.selectedSegment = index
        layoutControls.isHidden = index != 1
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkPair(_:)) { return flow.targets.allSatisfy { $0 != nil } }
        if menuItem.action == #selector(openGameSheet(_:)) { return flow.targets[menuItem.tag] != nil }
        return true
    }

    @objc private func changeTab(_ sender: NSSegmentedControl) { selectTab(sender.selectedSegment) }

    @objc private func changeLayout(_ sender: Any) {
        let item = (sender as? NSPopUpButton)?.selectedItem ?? sender as? NSMenuItem
        guard let value = item?.representedObject as? String, let choice = RinkLayout(rawValue: value) else { return }
        board.preference = choice
        privatePrefs.set(choice.rawValue, forKey: "rinkLayout")
        layoutPicker.selectItem(withTitle: choice.title)
        for option in layoutItems {
            option.state = option.representedObject as? String == choice.rawValue ? .on : .off
        }
        selectTab(1)
    }

    @objc private func toggleBoardFullscreen(_ sender: Any?) {
        selectTab(1)
        window.toggleFullScreen(sender)
    }

    private func updateBoardLayout() {
        let selected = flow.targets.compactMap { $0 }.count
        let hideControls = immersive && selected > 0
        updateShortcutVisibility()
        header.isHidden = hideControls
        if !hideControls { brand.style = .header }
        headerHeight.constant = hideControls ? 0 : 52
        let solo = hideControls && selected == 1 ? flow.targets.firstIndex(where: { $0 != nil }) : nil
        board.showPlayers(immersive: hideControls, soloPane: solo)
        updateBrandSize()
    }

    private func updateShortcutVisibility() {
        let hidden = (immersive && flow.targets.contains(where: { $0 != nil }))
            || !scoreFavorites.all.contains(where: { $0.kind == .team })
        watchShortcuts.isHidden = hidden
        shortcutsHeight.constant = hidden ? 0 : watchShortcuts.intrinsicContentSize.height
    }

    private func updateBrandSize() {
        guard header.isHidden else { return }
        brand.style = !showFullPage && board.isInVideoMargin(brand.gutterFrame(in: board)) ? .gutter : .compact
    }

    private func setImmersive(_ enabled: Bool) {
        immersive = enabled
        if enabled { selectTab(1) }
        updateBoardLayout()
    }

    func windowWillEnterFullScreen(_ notification: Notification) { setImmersive(true) }
    func windowDidExitFullScreen(_ notification: Notification) { setImmersive(false) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { setImmersive(false) }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { setImmersive(true) }

    @objc private func toggleFullPage(_ sender: NSMenuItem) {
        showFullPage.toggle()
        updateBrandSize()
        sender.state = showFullPage ? .on : .off
        for player in players { applyPlayerPresentation(to: player) }
    }

    @objc private func muteRink(_ sender: NSButton) {
        let i = sender.tag
        muteChoices[i] = sender.state == .on
        applyPlayerPresentation(to: players[i])
    }

    @objc private func togglePlayback(_ sender: NSButton) {
        let player = players[sender.tag]
        guard let id = flow.targets[sender.tag], let url = player.url, LiveBarn.surfaceID(url) == id else { return }
        player.callAsyncJavaScript("return await globalThis.iceMiceTVTogglePlayback?.();",
                                   arguments: [:], in: nil, in: world, completionHandler: nil)
    }

    @objc private func openFinals(_ sender: NSButton) {
        let pane = sender.tag
        guard flow.targets.indices.contains(pane), flow.targets[pane] != nil else { return }
        selectTab(2, scoresRink: pane)
    }

    @objc private func openGameSheet(_ sender: Any) {
        guard let pane = (sender as? NSControl)?.tag ?? (sender as? NSMenuItem)?.tag else { return }
        selectTab(1)
        let player = players[pane]
        guard let id = flow.targets[pane], !flow.waiting.contains(pane),
              let url = player.url, LiveBarn.surfaceID(url) == id else {
            panes[pane].showNotice("Open this rink before viewing GameSheet.")
            return
        }
        let epoch = epochs[pane]
        player.callAsyncJavaScript("return await globalThis.iceMiceTVOpenGameSheet?.(surface);",
                                   arguments: ["surface": id], in: nil, in: world) { [weak self] result in
            guard let self, self.epochs[pane] == epoch, self.flow.targets[pane] == id else { return }
            let state = (try? result.get()) as? String
            let message: String?
            switch state {
            case "opened", "open": message = nil
            case "stale": return
            case "blocked": message = "Complete the prompt in this rink to open GameSheet."
            case "unconfirmed": message = "GameSheet did not open. Try the Game Info control on the video."
            default: message = "GameSheet is unavailable for this feed right now."
            }
            self.panes[pane].showNotice(message)
        }
    }

    private func applyPlayerPresentation(to player: WKWebView) {
        guard let i = players.firstIndex(of: player), let url = player.url,
              LiveBarn.allowed(url), url.host == LiveBarn.playerHost else { return }
        let args: [String: Any] = ["theater": !showFullPage, "mute": muteChoices[i].map { $0 as Any } ?? NSNull()]
        let script = """
            globalThis.iceMiceTVSetTheater?.(theater);
            if (mute !== null) globalThis.iceMiceTVSetMuted?.(mute);
            """
        player.callAsyncJavaScript(script, arguments: args, in: nil, in: world, completionHandler: nil)
    }

    @objc private func localDashboard(_ sender: Any?) { dashboard.start(lan: false) }
    @objc private func lanDashboard(_ sender: Any?) { dashboard.start(lan: true) }
    @objc private func stopDashboard(_ sender: Any?) { dashboard.stop() }
    private func closeRinkChooser() {
        scheduleLookup?.cancel()
        rinkChooser.cancel()
        rinkPopover.close()
    }

    private func prepareRinkChooser(pane: Int, team: RinkChooser.TeamContext? = nil) {
        rinkChooser.prepare(pane: pane, selected: flow.targets[pane], team: team) { [weak self] id in
            guard let self else { return }
            self.closeRinkChooser()
            if team != nil && self.flow.targets[pane] == id { return }
            self.tune(pane, id)
        }
    }

    private func showRinkChooser(at sender: NSButton) {
        rinkPopover.behavior = .transient
        rinkPopover.contentViewController = rinkChooser
        rinkPopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    @objc private func choose(_ sender: NSButton) {
        closeRinkChooser()
        prepareRinkChooser(pane: sender.tag)
        showRinkChooser(at: sender)
    }

    private func watchLookup() -> WatchScheduleLookup {
        if let scheduleLookup { return scheduleLookup }
        let lookup = WatchScheduleLookup(resolver: scheduledRinks, preferences: privatePrefs)
        scheduleLookup = lookup
        return lookup
    }

    private func chooseScheduledGame(_ favorite: ScoreFavorite, game: ScheduledTeamGame, pane: Int) {
        guard selectors.indices.contains(pane) else { return }
        closeRinkChooser()
        selectTab(1)
        window.contentView?.layoutSubtreeIfNeeded()
        prepareRinkChooser(pane: pane, team: watchLookup().start(favorite, game: game))
        showRinkChooser(at: selectors[pane])
    }

    private func chooseFavorite(_ favorite: ScoreFavorite, pane: Int) {
        guard selectors.indices.contains(pane) else { return }
        closeRinkChooser()
        watchLookup().start(favorite) { [weak self] context in
            guard let self else { return }
            if case .loading = context.match {
                self.prepareRinkChooser(pane: pane, team: context)
                self.showRinkChooser(at: self.selectors[pane])
            } else if self.rinkPopover.isShown && self.navigation.selectedSegment == 1 {
                self.prepareRinkChooser(pane: pane, team: context)
            }
        }
    }

    @objc private func retry(_ sender: NSButton) { if let id = flow.targets[sender.tag] { tune(sender.tag, id) } }
    @objc private func checkPair(_ sender: Any?) {
        isFeedCheck = true
        if checkTimer == nil {
            checkTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.updatePairStatus() }
        }
        updatePairStatus()
    }

    @objc private func openRink(_ sender: Any?) {
        let id = (sender as? NSButton).flatMap { flow.targets[$0.tag] }
        safari(id.map(LiveBarn.watch) ?? URL(string: "https://watch.livebarn.com/en")!)
    }

    private func safari(_ url: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else {
            NSWorkspace.shared.open(url); return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { self.show(error.localizedDescription) } }
        }
    }

    private func tune(_ pane: Int, _ id: Int?) {
        guard players.indices.contains(pane), id == nil || byID[id!] != nil else { return }
        if rinkPopover.isShown { closeRinkChooser() }
        finishSignIn(pane)
        epochs[pane] += 1
        board.setAspectRatio(nil, for: pane)
        board.setPlayerFitted(false, for: pane)
        frameTimes.removeValue(forKey: pane)
        transportButtons[pane].isEnabled = false
        transportButtons[pane].title = "Play"
        panes[pane].setRinkSelected(id != nil)
        pairConfirmed = false
        selectors[pane].title = id.flatMap { byID[$0]?.label } ?? "Choose a rink…"
        selectors[pane].toolTip = id.flatMap { byID[$0]?.location } ?? "Search the venue catalog"
        selectTab(1)
        apply(flow.select(pane, id))
        updatePairStatus()
        updateBoardLayout()
    }

    private func apply(_ actions: [PaneAction]) {
        for action in actions {
            switch action {
            case let .load(i, id):
                board.setPlayerFitted(false, for: i)
                finishSignIn(i)
                panes[i].showPlaceholder(nil)
                labels[i].stringValue = "Opening \(byID[id]?.label ?? "rink")…"
                players[i].load(URLRequest(url: LiveBarn.watch(id)))
            case let .waiting(i):
                board.setPlayerFitted(false, for: i)
                finishSignIn(i)
                players[i].stopLoading()
                players[i].loadHTMLString("", baseURL: nil)
                let owner = flow.owner == 0 ? "A" : "B"
                labels[i].stringValue = "Waiting for rink \(owner) to finish opening LiveBarn…"
                panes[i].showPlaceholder(labels[i].stringValue)
            case let .needsAuthorization(i):
                board.setPlayerFitted(false, for: i)
                finishSignIn(i)
                players[i].stopLoading()
                players[i].loadHTMLString("", baseURL: nil)
                labels[i].stringValue = "LiveBarn requires sign-in for this player."
                panes[i].showPlaceholder("Continue to authorize this rink with LiveBarn.", offerSignIn: true)
            case let .empty(i):
                board.setPlayerFitted(false, for: i)
                finishSignIn(i)
                panes[i].showPlaceholder("Choose a rink to start.")
                players[i].stopLoading()
                players[i].loadHTMLString("", baseURL: nil)
                labels[i].stringValue = "Choose a rink to start."
            }
        }
    }

    @objc private func authorizeRink(_ sender: NSButton) {
        let pane = sender.tag
        guard flow.needsAuthorization.contains(pane) else { return }
        epochs[pane] += 1
        apply(flow.authorize(pane))
    }

    private func finishSignIn(_ pane: Int) {
        visitedSignIn[pane] = false
        guard signInSheet.pane == pane else { return }
        panes[pane].restorePlayer(players[pane])
        signInSheet.dismiss()
        panes[pane].showPlaceholder(nil)
    }

    private func cancelSignIn(_ pane: Int) {
        epochs[pane] += 1
        apply(flow.parkLogin(pane))
    }

    private func prepareLogin(in pane: Int, onForm: Bool = true, beforeDeclining: (() -> Void)? = nil) -> Bool {
        let actions = flow.requestLogin(pane)
        guard flow.signingIn == pane else {
            beforeDeclining?()
            apply(actions)
            return false
        }
        if onForm && players[pane].url.map(LiveBarn.loginPage) == true { visitedSignIn[pane] = true }
        labels[pane].stringValue = "LiveBarn Sign In"
        if signInSheet.pane == nil {
            board.setPlayerFitted(false, for: pane)
            panes[pane].showPlaceholder("Sign in to LiveBarn in the account sheet.")
            signInSheet.present(pane, player: players[pane], in: window)
        }
        return true
    }

    private func navigated(_ view: WKWebView, documentReady: Bool = false) {
        guard let i = players.firstIndex(of: view), flow.targets[i] != nil, !flow.waiting.contains(i), !flow.needsAuthorization.contains(i),
              let url = view.url, LiveBarn.allowed(url) else { return }
        if LiveBarn.loginPage(url) {
            _ = prepareLogin(in: i)
        } else {
            // Complete provider callbacks before sending the user back to the selected rink.
            if documentReady || !view.isLoading { apply(flow.landed(i, url: url)) }
            if let target = flow.targets[i], flow.owner == i, LiveBarn.surfaceID(url) == target {
                if documentReady && visitedSignIn[i] { finishSignIn(i) }
                let epoch = epochs[i]
                // A rink showing a blackout or offline message may never create a video.
                DispatchQueue.main.asyncAfter(deadline: .now() + 18) { [weak self] in
                    guard let self, self.epochs[i] == epoch, self.flow.owner == i, self.signInSheet.pane != i,
                          self.players[i].url.flatMap(LiveBarn.surfaceID) == target else { return }
                    self.apply(self.flow.failed(i))
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === guide { refreshGuideTeams(); return }
        applyPlayerPresentation(to: webView)
        navigated(webView, documentReady: true)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if webView === guide {
            if url.isFileURL && url.standardizedFileURL == Self.guidePage {
                decisionHandler(.allow); return
            }
            decisionHandler(.cancel)
            if url.scheme == "icemicetv", url.host == "screen", url.pathComponents.count == 3,
               let pane = Int(url.pathComponents[1]), (1...2).contains(pane),
               let id = Int(url.lastPathComponent) { tune(pane - 1, id) }
            else if let surface = LiveBarn.surfaceID(url), byID[surface] != nil { tune(0, surface) }
            else if url.scheme == "https" { safari(url) }
            return
        }
        // Subframes and media remain under the site's own playback policy.
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        if let i = players.firstIndex(of: webView), url.absoluteString != "about:blank" {
            if flow.needsAuthorization.contains(i) || flow.waiting.contains(i) {
                decisionHandler(.cancel); return
            }
            if LiveBarn.loginPage(url), !prepareLogin(in: i, beforeDeclining: { decisionHandler(.cancel) }) { return }
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if LiveBarn.allowed(url) { webView.load(action.request) }
            else if url.scheme == "https", action.navigationType == .linkActivated { safari(url) }
            return
        }
        if url.absoluteString == "about:blank" || url.scheme == "https" { decisionHandler(.allow) }
        else { decisionHandler(.cancel) }
    }

    private func navigationError(_ view: WKWebView, _ error: Error) {
        let failure = error as NSError
        guard failure.code != NSURLErrorCancelled, let i = players.firstIndex(of: view),
              !flow.waiting.contains(i), !flow.needsAuthorization.contains(i), flow.targets[i] != nil else { return }
        finishSignIn(i)
        frameTimes.removeValue(forKey: i)
        labels[i].stringValue = "Could not load this rink. \(failure.localizedDescription)"
        board.setPlayerFitted(false, for: i)
        panes[i].showPlaceholder(labels[i].stringValue)
        apply(flow.failed(i))
        if isFeedCheck { print("Rink \(i + 1): navigation failed (\(failure.domain), \(failure.code)).") }
    }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { navigationError(view, error) }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { navigationError(view, error) }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        guard let i = players.firstIndex(of: view), flow.targets[i] != nil,
              !flow.needsAuthorization.contains(i), !flow.waiting.contains(i) else { return }
        finishSignIn(i)
        frameTimes.removeValue(forKey: i)
        labels[i].stringValue = "The player closed. Click Retry to reopen this rink."
        board.setPlayerFitted(false, for: i)
        panes[i].showPlaceholder(labels[i].stringValue)
        apply(flow.failed(i))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler reply: @escaping (Any?, String?) -> Void) {
        guard message.name == "iceMiceTVSignIn", message.frameInfo.isMainFrame, let view = message.webView,
              let i = players.firstIndex(of: view), let url = view.url, LiveBarn.allowed(url),
              let frameURL = message.frameInfo.request.url, LiveBarn.allowed(frameURL), frameURL.host == url.host,
              message.frameInfo.securityOrigin.protocol == "https", message.frameInfo.securityOrigin.host == url.host,
              [0, 443].contains(message.frameInfo.securityOrigin.port), message.body as? String == "open",
              let target = flow.targets[i], LiveBarn.surfaceID(url) == target,
              LiveBarn.surfaceID(frameURL) == target else {
            reply("manual", nil); return
        }
        reply(prepareLogin(in: i, onForm: false) ? "allow" : "manual", nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.webView === guide {
            guard message.frameInfo.isMainFrame, guide.url?.standardizedFileURL == Self.guidePage,
                  message.frameInfo.request.url?.standardizedFileURL == Self.guidePage else { return }
            if message.name == "iceMiceTVFavorites", let ids = message.body as? [Int] {
                privatePrefs.set(Array(Set(ids.filter { $0 > 0 })), forKey: "favorites")
            } else if message.name == "iceMiceTVTeams", let id = message.body as? String {
                if id == "add" {
                    selectTab(2)
                    (scoresTab.view as? ScoresView)?.addFavorite()
                } else if let team = scoreFavorites.all.first(where: { $0.kind == .team && $0.id == id }) {
                    selectTab(2, favorite: team)
                }
            }
            return
        }
        guard message.name == "iceMiceTVMedia", message.frameInfo.isMainFrame,
              let view = message.webView, let i = players.firstIndex(of: view),
              let id = flow.targets[i], !flow.waiting.contains(i), !flow.needsAuthorization.contains(i),
              let url = view.url, url.scheme == "https", url.host == LiveBarn.playerHost,
              message.frameInfo.securityOrigin.protocol == "https", message.frameInfo.securityOrigin.host == LiveBarn.playerHost,
              let info = message.body as? [String: Any], let state = info["state"] as? String else { return }
        if state == "navigation" {
            board.setPlayerFitted(false, for: i)
            transportButtons[i].isEnabled = false
            applyPlayerPresentation(to: view)
            frameTimes.removeValue(forKey: i)
            updatePairStatus()
            navigated(view, documentReady: true)
            return
        }
        guard LiveBarn.surfaceID(url) == id, let reportedID = info["surface"] as? Int, reportedID == id else { return }
        if let aspect = info["aspect"] as? Double { board.setAspectRatio(CGFloat(aspect), for: i) }
        board.setPlayerFitted(info["fitted"] as? Bool == true, for: i)
        transportButtons[i].isEnabled = ["playing", "paused", "clock", "buffering"].contains(state)
        transportButtons[i].title = state == "paused" || !transportButtons[i].isEnabled ? "Play" : "Pause"
        if state != "playing" { frameTimes.removeValue(forKey: i) }
        switch state {
        case "playing":
            if signInSheet.pane == i { finishSignIn(i) }
            labels[i].stringValue = "Playing · \(byID[id]?.label ?? "Live")"
            frameTimes[i] = ProcessInfo.processInfo.systemUptime
            apply(flow.mediaReady(i))
        case "clock":
            if signInSheet.pane == i { finishSignIn(i) }
            labels[i].stringValue = "Player clock advancing · frame count unavailable"
            apply(flow.mediaReady(i))
        case "paused": labels[i].stringValue = "Paused"
        case "noVideo": labels[i].stringValue = "Waiting for the rink player…"
        case "buffering": labels[i].stringValue = "Waiting for video frames…"
        case "ended": labels[i].stringValue = "This stream ended."; apply(flow.failed(i))
        case "error": labels[i].stringValue = "LiveBarn could not play this video. Retry or open it in Safari."; apply(flow.failed(i))
        default: break
        }
        updatePairStatus()
    }

    private func updatePairStatus() {
        guard isFeedCheck else { return }
        guard flow.targets.allSatisfy({ $0 != nil }) else {
            window.title = "IceMiceTV"
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let confirmed = [0, 1].allSatisfy { i in frameTimes[i].map { now - $0 < 3.5 } ?? false }
        window.title = confirmed ? "IceMiceTV · Both feeds playing" : "IceMiceTV · Checking both feeds…"
        if confirmed && !pairConfirmed {
            print("Both selected feeds are advancing video frames.")
            fflush(stdout)
        }
        pairConfirmed = confirmed
    }

    private func show(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "IceMiceTV"
        alert.informativeText = text
        alert.runModal()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        if rinkPopover.isShown { closeRinkChooser() }
        checkTimer?.invalidate()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        dashboard?.stop()
    }
}
