import AppKit
import WebKit

@main enum ScoresNavigationChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "org.icemicetv.test.navigation." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ScoreFavorites(defaults: defaults)
        let view = ScoresView(frame: .zero, store: store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        let tabs = NSTabView()
        tabs.tabViewType = .noTabsNoBorder
        let guide = NSTabViewItem(identifier: "guide")
        guide.view = NSView()
        let scores = NSTabViewItem(identifier: "scores")
        tabs.addTabViewItem(guide)
        tabs.addTabViewItem(scores)
        window.contentView = tabs
        scores.view = view
        func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
        func views<T: NSView>(_ type: T.Type) -> [T] { descendants(view).compactMap { $0 as? T } }
        func visible(_ node: NSView) -> Bool { !node.isHidden && (node.superview.map(visible) ?? true) }
        func click(_ title: String) {
            guard let button = views(NSButton.self).first(where: { $0.title == title && visible($0) && $0.isEnabled }) else {
                fatalError("Missing enabled button: \(title)")
            }
            button.performClick(nil)
        }

        precondition(view.currentURL == nil && views(WKWebView.self).isEmpty)
        view.openHome()
        tabs.selectTabViewItem(scores)
        tabs.layoutSubtreeIfNeeded()
        precondition(view.currentURL == GameSheetScores.directory)
        precondition(!views(RinkScoresView.self).contains(where: visible))
        let firstSearch = views(WKWebView.self).first!
        view.layoutSubtreeIfNeeded()
        precondition(firstSearch.frame.width >= 700 && firstSearch.frame.height >= 350)
        for button in views(NSButton.self).filter(visible) {
            let frame = button.convert(button.bounds, to: view)
            precondition(frame.minX >= -1 && frame.maxX <= view.bounds.maxX + 1)
        }
        let testRinks = [Surface(id: 900003, label: "First rink", location: nil),
                         Surface(id: 900004, label: "Second rink", location: nil)]
        view.openRink(testRinks, pane: 1)
        tabs.layoutSubtreeIfNeeded()
        precondition(view.currentURL == nil && views(WKWebView.self).isEmpty)
        let rinkPanel = views(RinkScoresView.self).first(where: visible)!
        precondition(abs(rinkPanel.frame.width - tabs.bounds.width) < 1)
        precondition(views(NSSegmentedControl.self).contains(where: { $0.selectedSegment == 1 && visible($0) }))
        view.webViewWebContentProcessDidTerminate(firstSearch)
        precondition(!views(NSTextField.self).contains(where: { $0.stringValue.contains("unexpectedly") && visible($0) }))
        click("Find a League")
        precondition(view.currentURL == GameSheetScores.directory)
        click("Back")
        precondition(view.currentURL == nil && views(RinkScoresView.self).contains(where: visible))
        view.deactivate()
        precondition(views(WKWebView.self).isEmpty)
        view.openHome()
        precondition(view.currentURL == GameSheetScores.directory && views(WKWebView.self).first !== firstSearch)

        let favorite = ScoreFavorite(kind: .league, name: "Sample league",
                                     link: "https://gamesheetstats.com/seasons/101/games")!
        store.save(favorite)
        view.openHome()
        precondition(view.currentURL == nil && views(WKWebView.self).isEmpty)
        precondition(views(FavoriteScoresView.self).contains(where: visible))
        for width: CGFloat in [1200, 720] {
            window.setContentSize(NSSize(width: width, height: 600))
            tabs.layoutSubtreeIfNeeded()
            let home = views(FavoriteScoresView.self).first!
            let homeFrame = home.convert(home.bounds, to: tabs)
            let sectionName = views(NSTextField.self).first { $0.stringValue == "Sample league" && visible($0) }!
            let nameFrame = sectionName.convert(sectionName.bounds, to: tabs)
            precondition(abs(homeFrame.minX) < 1 && abs(homeFrame.width - width) < 1)
            precondition(nameFrame.minX >= 20 && nameFrame.minX < 60)
        }
        view.openFavorite(favorite)
        precondition(view.currentURL == favorite.gamesURL)
        click("Back")
        precondition(view.currentURL == nil && views(FavoriteScoresView.self).contains(where: visible))
        click("Find Scores")
        let detailBrowser = views(WKWebView.self).first!
        precondition(view.currentURL == GameSheetScores.directory)
        view.webViewWebContentProcessDidTerminate(detailBrowser)
        precondition(views(NSTextField.self).contains(where: { $0.stringValue.contains("unexpectedly") && visible($0) }))
        click("Back")
        precondition(view.currentURL == nil && views(FavoriteScoresView.self).contains(where: visible))
        store.remove(favorite.id)
        view.openHome()
        precondition(view.currentURL == GameSheetScores.directory)
        view.deactivate()
        print("PASS · Full-width Scores in a native tab at two window sizes, blank directory, rink A/B, Guide favorite navigation, stale events and last-favorite removal.")
    }
}
