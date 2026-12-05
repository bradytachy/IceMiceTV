import AppKit

final class WatchTeamShortcuts: NSView {
    var onPick: ((ScoreFavorite, Int) -> Void)?
    var onPaneChange: ((Int) -> Void)?

    private let scroll = NSScrollView()
    private let buttons = NSStackView()
    private let pane = NSSegmentedControl(labels: ["Rink A", "Rink B"], trackingMode: .selectOne, target: nil, action: nil)
    private var teams: [ScoreFavorite] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        let title = NSTextField(labelWithString: "Favorite teams")
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.setContentHuggingPriority(.required, for: .horizontal)
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        pane.selectedSegment = 0
        pane.target = self
        pane.action = #selector(paneChanged)
        pane.setAccessibilityLabel("Rink for the selected favorite team")
        pane.toolTip = "Choose where to watch the team's game"
        pane.setContentHuggingPriority(.required, for: .horizontal)
        pane.setContentCompressionResistancePriority(.required, for: .horizontal)
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 5
        buttons.edgeInsets = .init(top: 0, left: 2, bottom: 0, right: 2)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = buttons
        scroll.setAccessibilityLabel("Favorite team shortcuts")
        for child in [title, scroll, pane] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: pane.leadingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            pane.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            pane.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 42) }

    func update(_ favorites: [ScoreFavorite]) {
        let next = favorites.filter { $0.kind == .team }
        if next == teams { return }
        teams = next
        for button in buttons.arrangedSubviews { button.removeFromSuperview() }
        let names = Dictionary(grouping: teams, by: \.name)
        for (index, team) in teams.enumerated() {
            let suffix = (names[team.name]?.count ?? 0) > 1 && !team.division.isEmpty ? " · " + team.division : ""
            let button = NSButton(title: team.name + suffix, target: self, action: #selector(pick(_:)))
            button.bezelStyle = .rounded
            button.tag = index
            button.cell?.lineBreakMode = .byTruncatingTail
            button.widthAnchor.constraint(equalToConstant: min(245, button.intrinsicContentSize.width)).isActive = true
            let description = [team.name, team.division].filter { !$0.isEmpty }.joined(separator: " · ")
            button.toolTip = "Find a game for " + description
            button.setAccessibilityLabel(description)
            buttons.addArrangedSubview(button)
        }
        isHidden = teams.isEmpty
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = max(1, buttons.fittingSize.width)
        buttons.setFrameSize(NSSize(width: width, height: max(1, scroll.contentSize.height)))
    }

    @objc private func pick(_ sender: NSButton) {
        guard teams.indices.contains(sender.tag), buttons.arrangedSubviews[sender.tag] === sender,
              (0...1).contains(pane.selectedSegment) else { return }
        sender.scrollToVisible(sender.bounds)
        onPick?(teams[sender.tag], pane.selectedSegment)
    }

    @objc private func paneChanged() { onPaneChange?(pane.selectedSegment) }
}
