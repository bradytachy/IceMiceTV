import AppKit
import WebKit

// Present the original requesting WebView. Its navigation, cookies and callbacks stay in WebKit.
final class LiveBarnSignInSheet: NSObject {
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
                                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let host = NSView()
    private let cancel: (Int) -> Void
    private(set) var pane: Int?

    init(cancel: @escaping (Int) -> Void) {
        self.cancel = cancel
        super.init()
        let content = NSView()
        let badge = BrandBadge(mascot: NSImage(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("web/mascot.png")),
                               compact: true)
        let button = NSButton(title: "Cancel", target: self, action: #selector(cancelSignIn))
        button.keyEquivalent = "\u{1b}"
        for view: NSView in [host, badge, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            badge.topAnchor.constraint(equalTo: content.topAnchor, constant: 6),
            button.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            button.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            host.leadingAnchor.constraint(equalTo: content.leadingAnchor), host.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            host.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 6), host.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        panel.contentView = content
        panel.isReleasedWhenClosed = false
        panel.title = "LiveBarn Sign In"
    }

    func present(_ index: Int, player: WKWebView, in window: NSWindow) {
        guard pane == nil else { return }
        pane = index
        panel.setContentSize(NSSize(width: min(640, window.frame.width - 40),
                                    height: min(570, max(200, window.frame.height - 64))))
        panel.contentView?.layoutSubtreeIfNeeded()
        player.removeFromSuperview()
        player.translatesAutoresizingMaskIntoConstraints = true
        host.addSubview(player)
        player.frame = host.bounds
        player.autoresizingMask = [.width, .height]
        window.beginSheet(panel)
        panel.makeFirstResponder(player)
    }

    func dismiss() {
        guard pane != nil else { return }
        pane = nil
        panel.sheetParent?.endSheet(panel)
        panel.orderOut(nil)
    }

    @objc private func cancelSignIn() { if let pane { cancel(pane) } }
}
