import AppKit

// MARK: - Row base class -------------------------------------------------------

class GlassRow: NSView {
    fileprivate let iconView = NSImageView()
    let labelField = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private static let iconConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)

    init(icon: String, label: String) {
        super.init(frame: .zero)
        wantsLayer = true

        iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(Self.iconConfig)
        iconView.contentTintColor = Palette.mutedGrey
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)

        labelField.stringValue = label
        labelField.font = .systemFont(ofSize: 13)
        labelField.textColor = Palette.primaryText
        labelField.maximumNumberOfLines = 1
        labelField.lineBreakMode = .byTruncatingTail
        addSubview(labelField)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let padX: CGFloat = 12
        let iconSize: CGFloat = 14
        iconView.frame = NSRect(x: padX, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
        let labelX = iconView.frame.maxX + 10
        layoutTrail()
        let labelW = max(0, trailMinX - 8 - labelX)
        labelField.frame = NSRect(x: labelX, y: (bounds.height - 16) / 2, width: labelW, height: 16)
    }

    func layoutTrail() {}
    var trailMinX: CGFloat { bounds.width - 12 }

    // Route all clicks within the row to the row itself — NSTextField / NSImageView
    // descendants would otherwise swallow mouse events and leave dead zones.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea = trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.05).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = .clear
    }
}
