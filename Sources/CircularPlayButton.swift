import AppKit

final class CircularPlayButton: PanelActionButton {
    private var currentSymbol: String = "play.fill"
    private static let symbolConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .bold)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = frameRect.height / 2
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.25
        layer?.shadowOffset = NSSize(width: 0, height: -1)
        layer?.shadowRadius = 3

        contentTintColor = Palette.rust
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        setSymbol("play.fill")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func setSymbol(_ name: String) {
        guard name != currentSymbol || image == nil else { return }
        currentSymbol = name
        image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(Self.symbolConfig)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func drawFocusRingMask() {
        NSBezierPath(ovalIn: bounds).fill()
    }
}
