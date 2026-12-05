import AppKit
import WebKit

// Build with Sources/WatchBoard.swift and Sources/WatchPane.swift.
@main struct WatchLayoutChecks {
    static func main() {
        let board = WatchBoard()
        let dataStore = WKWebsiteDataStore.nonPersistent()
        var panes: [WatchPane] = []
        var players: [WKWebView] = []
        var buttons: [NSButton] = []
        var finalsButtons: [NSButton] = []
        for rink in ["Rink A", "Rink B"] {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = dataStore
            let player = WKWebView(frame: .zero, configuration: config)
            let picker = NSButton(title: "North Valley Community Recreation and Aquatics Centre · Main Rink",
                                  target: nil, action: nil)
            picker.cell?.lineBreakMode = .byTruncatingTail
            picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let controls = ["Play", "Mute", "Retry", "GameSheet", "Finals"].map { NSButton(title: $0, target: nil, action: nil) }
            let status = NSTextField(labelWithString: "Playing · North Valley Community Recreation and Aquatics Centre")
            let pane = WatchPane(rink: rink, player: player, picker: picker, status: status,
                                 play: controls[0], mute: controls[1], retry: controls[2], gameSheet: controls[3], finals: controls[4])
            precondition(!controls[3].isEnabled && !controls[4].isEnabled)
            pane.setRinkSelected(true)
            precondition(controls[3].isEnabled && controls[4].isEnabled)
            finalsButtons.append(controls[4])
            board.addSubview(pane)
            panes.append(pane)
            players.append(player)
            buttons.append(contentsOf: controls)
        }

        func check(width: CGFloat, height: CGFloat, preference: RinkLayout, stacked: Bool, fullscreen: Bool) {
            let size = NSSize(width: width, height: height)
            board.frame.size = size
            board.preference = preference
            board.showPlayers(immersive: fullscreen, soloPane: nil)
            board.layoutSubtreeIfNeeded()
            let a = panes[0].frame, b = panes[1].frame
            precondition(a.origin == .zero && b.maxX == width && b.maxY == height)
            let gap: CGFloat = fullscreen ? 0 : 1
            if stacked {
                precondition(a.width == width && b.width == width && b.minY == a.maxY + gap)
                precondition(abs(a.height - b.height) <= 1)
            } else {
                precondition(a.height == height && b.height == height && b.minX == a.maxX + gap)
                precondition(abs(a.width - b.width) <= 1)
            }
            for (pane, player) in zip(panes, players) {
                precondition(player.frame.width == pane.frame.width)
                precondition(player.frame.height == pane.frame.height - (fullscreen ? 0 : WatchPane.controlHeight))
            }
            precondition(buttons.allSatisfy { $0.isHiddenOrHasHiddenAncestor == fullscreen })
            if !fullscreen {
                for (pane, finals) in zip(panes, finalsButtons) {
                    let buttonFrame = finals.convert(finals.bounds, to: pane)
                    precondition(pane.bounds.contains(buttonFrame) && buttonFrame.width >= finals.intrinsicContentSize.width)
                }
            }
        }

        check(width: 2048, height: 1280, preference: .automatic, stacked: true, fullscreen: true)
        let largeBadge = NSRect(x: 12, y: 7, width: 205, height: 117)
        precondition(!board.isInVideoMargin(largeBadge), "Wait for a fitted video before enlarging the badge")
        board.setPlayerFitted(true, for: 0)
        precondition(board.isInVideoMargin(largeBadge), "Large badge fits in stacked rink A's pillarbox")
        precondition(!board.isInVideoMargin(NSRect(x: 490, y: 7, width: 205, height: 117)))
        precondition(!board.isInVideoMargin(NSRect(x: 12, y: 647, width: 205, height: 117)))
        board.setPlayerFitted(true, for: 1)
        check(width: 2048, height: 1280, preference: .sideBySide, stacked: false, fullscreen: true)
        precondition(board.isInVideoMargin(largeBadge), "Large badge fits in side-by-side top letterbox")
        board.showPlayers(immersive: true, soloPane: 1)
        board.layoutSubtreeIfNeeded()
        precondition(!board.isInVideoMargin(largeBadge), "Solo picture leaves too little space for the large badge")
        board.setAspectRatio(3.5, for: 1)
        board.layoutSubtreeIfNeeded()
        precondition(board.isInVideoMargin(largeBadge), "A real ratio change can make room for the larger mascot")
        board.setAspectRatio(nil, for: 1)
        check(width: 2048, height: 1280, preference: .automatic, stacked: true, fullscreen: true)
        board.setFrameSize(NSSize(width: 3440, height: 1440))
        board.layoutSubtreeIfNeeded()
        precondition(panes[1].frame.minX == 1720 && panes[1].frame.minY == 0)
        board.preference = .stacked
        board.layoutSubtreeIfNeeded()
        precondition(panes[1].frame.minX == 0 && panes[1].frame.minY == 720)
        check(width: 1920, height: 1080, preference: .automatic, stacked: false, fullscreen: true)
        check(width: 3440, height: 1440, preference: .automatic, stacked: false, fullscreen: true)
        check(width: 1000, height: 1800, preference: .automatic, stacked: true, fullscreen: true)
        check(width: 720, height: 480, preference: .automatic, stacked: false, fullscreen: false)
        check(width: 721, height: 481, preference: .stacked, stacked: true, fullscreen: false)
        check(width: 1000, height: 1800, preference: .sideBySide, stacked: false, fullscreen: true)
        for pane in [0, 1] { board.setAspectRatio(3, for: pane) }
        check(width: 1920, height: 1080, preference: .automatic, stacked: true, fullscreen: true)
        for pane in [0, 1] { board.setAspectRatio(nil, for: pane) }
        for i in [0, 1] {
            board.showPlayers(immersive: true, soloPane: i)
            board.layoutSubtreeIfNeeded()
            precondition(!panes[i].isHidden && panes[1-i].isHidden)
            precondition(panes[i].frame == board.bounds && players[i].frame.size == board.bounds.size)
        }
        check(width: 1160, height: 650, preference: .automatic, stacked: false, fullscreen: false)
        for pane in panes {
            let placeholder = "This rink is waiting for sign-in."
            pane.showPlaceholder(placeholder)
            guard let label = pane.subviews.flatMap({ $0.subviews }).compactMap({ $0 as? NSTextField })
                    .first(where: { $0.stringValue == placeholder }) else { preconditionFailure("Missing placeholder") }
            precondition(!label.isHiddenOrHasHiddenAncestor)
            pane.setImmersive(true)
            pane.showPlaceholder(placeholder, offerSignIn: true)
            guard let authorize = pane.subviews.flatMap({ $0.subviews }).compactMap({ $0 as? NSButton })
                    .first(where: { $0.title == "Sign In for This Rink" }) else { preconditionFailure("Missing sign-in action") }
            precondition(!authorize.isHiddenOrHasHiddenAncestor)
            pane.showPlaceholder(nil)
            precondition(label.isHiddenOrHasHiddenAncestor && authorize.isHiddenOrHasHiddenAncestor)
        }
        print("PASS · auto, wide and stacked player layout at six window sizes; fullscreen, stream ratios, manual overrides, solo views and placeholders")
    }
}
