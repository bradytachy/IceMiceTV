import AppKit

enum RinkLayout: String, CaseIterable {
    case automatic, sideBySide, stacked

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .sideBySide: return "Side by Side"
        case .stacked: return "Stacked"
        }
    }
}

final class WatchBoard: NSView {
    var preference: RinkLayout = .automatic { didSet { needsLayout = true } }
    private static let widescreen: CGFloat = 16.0 / 9.0
    private var aspectRatios = [widescreen, widescreen]
    private var fittedPlayers = [false, false]
    private var immersive = false
    var didArrangePlayers: (() -> Void)?
    override var isFlipped: Bool { true }

    func setAspectRatio(_ ratio: CGFloat?, for pane: Int) {
        let aspect = ratio.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? Self.widescreen
        if abs(aspectRatios[pane] - aspect) < 0.001 { return }
        aspectRatios[pane] = aspect
        needsLayout = true
    }

    func setPlayerFitted(_ fitted: Bool, for pane: Int) {
        guard fittedPlayers[pane] != fitted else { return }
        fittedPlayers[pane] = fitted
        needsLayout = true
    }

    func showPlayers(immersive: Bool, soloPane: Int?) {
        self.immersive = immersive
        for (i, view) in subviews.enumerated() {
            (view as? WatchPane)?.setImmersive(immersive)
            view.isHidden = soloPane != nil && soloPane != i
        }
        needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    func isInVideoMargin(_ rect: NSRect) -> Bool {
        guard immersive, !rect.isEmpty, bounds.contains(rect) else { return false }
        var overlapsPlayerPane = false
        for (i, pane) in subviews.enumerated() where !pane.isHidden {
            let box = pane.frame
            guard box.intersects(rect) else { continue }
            overlapsPlayerPane = true
            guard fittedPlayers[i] else { return false }
            let ratio = aspectRatios[i]
            let height = min(box.height, box.width / ratio)
            let width = height * ratio
            let picture = NSRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
            if picture.insetBy(dx: -3, dy: -3).intersects(rect) { return false }
        }
        return overlapsPlayerPane
    }

    override func layout() {
        super.layout()
        defer { didArrangePlayers?() }
        let visible = subviews.filter { !$0.isHidden }
        guard visible.count == 2 else {
            visible.first?.frame = bounds
            return
        }
        let gap: CGFloat = immersive ? 0 : 1
        let halfWidth = max(0, (bounds.width - gap) / 2).rounded(.down)
        let halfHeight = max(0, (bounds.height - gap) / 2).rounded(.down)
        let stacked: Bool
        switch preference {
        case .automatic:
            let strip = immersive ? 0 : WatchPane.controlHeight
            func pictureArea(width: CGFloat, height: CGFloat) -> CGFloat {
                aspectRatios.reduce(0) { total, aspect in
                    let pictureHeight = max(0, min(height - strip, width / aspect))
                    return total + pictureHeight * pictureHeight * aspect
                }
            }
            stacked = pictureArea(width: bounds.width, height: halfHeight)
                > pictureArea(width: halfWidth, height: bounds.height) + 1
        case .sideBySide: stacked = false
        case .stacked: stacked = true
        }

        if stacked {
            visible[0].frame = NSRect(x: 0, y: 0, width: bounds.width, height: halfHeight)
            let start = halfHeight + gap
            visible[1].frame = NSRect(x: 0, y: start, width: bounds.width, height: max(0, bounds.height - start))
        } else {
            visible[0].frame = NSRect(x: 0, y: 0, width: halfWidth, height: bounds.height)
            let start = halfWidth + gap
            visible[1].frame = NSRect(x: start, y: 0, width: max(0, bounds.width - start), height: bounds.height)
        }
    }
}
