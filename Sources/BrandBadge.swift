import AppKit

/// A single accessible brand mark that lets the player receive clicks through it.
final class BrandBadge: NSView {
    enum Style { case header, compact, gutter }
    private let mascot: NSImage?
    private let leadingInset: CGFloat = 12
    private let topInset: CGFloat = 7
    var style: Style {
        didSet {
            guard style != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    init(mascot: NSImage?, compact: Bool) {
        self.mascot = mascot
        self.style = compact ? .compact : .header
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("IceMiceTV by BR4DY, Ice Mice hockey mascot")
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError("BrandBadge requires the mascot image") }

    func pinOverContent(in container: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(self, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leadingInset),
            topAnchor.constraint(equalTo: container.topAnchor, constant: topInset)
        ])
    }

    private func wordmark(for style: Style) -> NSAttributedString {
        let text = NSMutableAttributedString(string: "IceMiceTV", attributes: [
            .font: NSFont.systemFont(ofSize: style == .header ? 23 : (style == .gutter ? 20 : 17), weight: .heavy),
            .foregroundColor: NSColor.white
        ])
        text.append(NSAttributedString(string: "  by BR4DY", attributes: [
            .font: NSFont.systemFont(ofSize: style == .compact ? 11 : 13, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 1, green: 0.77, blue: 0.48, alpha: 1)
        ]))
        return text
    }

    private func size(for style: Style) -> NSSize {
        let text = wordmark(for: style).size()
        switch style {
        case .header: return NSSize(width: ceil(38 + 7 + text.width), height: 38)
        case .compact: return NSSize(width: ceil(10 + 30 + 7 + text.width), height: 40)
        case .gutter: return NSSize(width: ceil(16 + text.width), height: ceil(16 + 72 + 3 + text.height))
        }
    }

    override var intrinsicContentSize: NSSize { size(for: style) }

    /// The prospective larger badge in the watch board's coordinate system.
    func gutterFrame(in view: NSView) -> NSRect {
        guard let parent = superview else { return .zero }
        let size = size(for: .gutter)
        let y = parent.isFlipped ? parent.bounds.minY + topInset : parent.bounds.maxY - topInset - size.height
        let box = NSRect(origin: NSPoint(x: parent.bounds.minX + leadingInset, y: y), size: size)
        return view.convert(box, from: parent)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if style != .header {
            let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
            NSColor(srgbRed: 0.02, green: 0.07, blue: 0.15, alpha: 0.88).setFill()
            shape.fill()
            NSColor(white: 1, alpha: 0.25).setStroke()
            shape.stroke()
        }
        let label = wordmark(for: style)
        let icon: NSRect
        let textOrigin: NSPoint
        switch style {
        case .gutter:
            icon = NSRect(x: floor((bounds.width - 72) / 2), y: bounds.height - 80, width: 72, height: 72)
            textOrigin = NSPoint(x: floor((bounds.width - label.size().width) / 2), y: 8)
        case .compact, .header:
            let imageSize: CGFloat = style == .compact ? 30 : 38
            icon = NSRect(x: style == .compact ? 5 : 0, y: (bounds.height - imageSize) / 2, width: imageSize, height: imageSize)
            textOrigin = NSPoint(x: icon.maxX + 7, y: floor((bounds.height - label.size().height) / 2))
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: icon, xRadius: 5, yRadius: 5).addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        mascot?.draw(in: icon)
        NSGraphicsContext.restoreGraphicsState()

        label.draw(at: textOrigin)
    }
}
