import AppKit
import WebKit

final class WatchPane: NSView {
    static let controlHeight: CGFloat = 72
    private let strip = NSView()
    private let cover = NSView()
    private let playerHost = NSView()
    private let signIn = NSButton()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let gameSheet: NSButton
    private let finals: NSButton
    private var dismissNotice: DispatchWorkItem?
    private var stripHeight: NSLayoutConstraint!

    init(rink: String, player: WKWebView, picker: NSControl, status: NSTextField,
         play: NSButton, mute: NSButton, retry: NSButton, gameSheet: NSButton, finals: NSButton) {
        self.gameSheet = gameSheet
        self.finals = finals
        super.init(frame: .zero)
        let title = NSTextField(labelWithString: rink)
        title.font = .boldSystemFont(ofSize: 13)
        title.textColor = NSColor(srgbRed: 0.54, green: 0.90, blue: 0.87, alpha: 1)
        strip.appearance = NSAppearance(named: .darkAqua)
        strip.wantsLayer = true
        strip.layer?.backgroundColor = NSColor(srgbRed: 0.06, green: 0.14, blue: 0.20, alpha: 1).cgColor
        status.lineBreakMode = .byTruncatingTail
        status.maximumNumberOfLines = 1
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.textColor = .secondaryLabelColor
        picker.setAccessibilityLabel("\(rink) selection")
        mute.setAccessibilityLabel("Mute \(rink)")
        retry.setAccessibilityLabel("Retry \(rink)")
        picker.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let top = NSStackView(views: [title, status, gameSheet, finals])
        top.spacing = 6
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [picker, play, mute, retry])
        controls.spacing = 6
        player.underPageBackgroundColor = .black
        player.setAccessibilityLabel("\(rink) player")
        cover.wantsLayer = true
        cover.layer?.backgroundColor = NSColor.black.cgColor
        message.alignment = .center
        message.font = .systemFont(ofSize: 16, weight: .medium)
        message.textColor = NSColor(white: 0.77, alpha: 1)
        message.stringValue = "Choose a rink to start."
        notice.alignment = .center
        notice.textColor = .white
        notice.backgroundColor = NSColor(white: 0.08, alpha: 0.94)
        notice.drawsBackground = true
        notice.isHidden = true
        signIn.title = "Sign In for This Rink"
        signIn.bezelStyle = .rounded
        signIn.isHidden = true
        for view in [strip, playerHost, cover, message, notice, signIn, top, controls] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(playerHost)
        addSubview(cover)
        addSubview(strip)
        strip.addSubview(top)
        strip.addSubview(controls)
        cover.addSubview(message)
        cover.addSubview(signIn)
        addSubview(notice)
        stripHeight = strip.heightAnchor.constraint(equalToConstant: Self.controlHeight)
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: topAnchor), strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor), stripHeight,
            top.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -12),
            top.topAnchor.constraint(equalTo: strip.topAnchor, constant: 5),
            controls.leadingAnchor.constraint(equalTo: top.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -12),
            controls.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 4),
            playerHost.leadingAnchor.constraint(equalTo: leadingAnchor), playerHost.trailingAnchor.constraint(equalTo: trailingAnchor),
            playerHost.topAnchor.constraint(equalTo: strip.bottomAnchor), playerHost.bottomAnchor.constraint(equalTo: bottomAnchor),
            cover.leadingAnchor.constraint(equalTo: playerHost.leadingAnchor), cover.trailingAnchor.constraint(equalTo: playerHost.trailingAnchor),
            cover.topAnchor.constraint(equalTo: playerHost.topAnchor), cover.bottomAnchor.constraint(equalTo: playerHost.bottomAnchor),
            message.leadingAnchor.constraint(equalTo: cover.leadingAnchor, constant: 20),
            message.trailingAnchor.constraint(equalTo: cover.trailingAnchor, constant: -20),
            message.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            signIn.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            signIn.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 8),
            notice.centerXAnchor.constraint(equalTo: playerHost.centerXAnchor),
            notice.widthAnchor.constraint(lessThanOrEqualTo: playerHost.widthAnchor, constant: -24),
            notice.bottomAnchor.constraint(equalTo: playerHost.bottomAnchor, constant: -16)
        ])
        restorePlayer(player)
        setRinkSelected(false)
    }

    required init?(coder: NSCoder) { fatalError("WatchPane requires a rink and player") }

    func setRinkSelected(_ selected: Bool) {
        gameSheet.isEnabled = selected
        finals.isEnabled = selected
    }

    func setImmersive(_ enabled: Bool) {
        strip.isHidden = enabled
        stripHeight.constant = enabled ? 0 : Self.controlHeight
    }

    func configureSignIn(target: AnyObject, action: Selector, pane: Int) {
        signIn.target = target
        signIn.action = action
        signIn.tag = pane
    }

    func restorePlayer(_ player: WKWebView) {
        player.removeFromSuperview()
        player.translatesAutoresizingMaskIntoConstraints = true
        player.frame = playerHost.bounds
        player.autoresizingMask = [.width, .height]
        playerHost.addSubview(player)
    }

    func showPlaceholder(_ text: String?, offerSignIn: Bool = false) {
        showNotice(nil)
        signIn.isHidden = !offerSignIn
        if let text { message.stringValue = text }
        cover.isHidden = text == nil
    }

    func showNotice(_ text: String?) {
        dismissNotice?.cancel()
        notice.isHidden = text == nil
        guard let text else { return }
        notice.stringValue = text
        let dismiss = DispatchWorkItem { [weak self] in self?.notice.isHidden = true }
        dismissNotice = dismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: dismiss)
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}
