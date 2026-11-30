import AppKit

final class CircularPlayButton: NSControl {
    private let imageView = NSImageView()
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

        imageView.contentTintColor = Palette.rust
        imageView.imageScaling = .scaleProportionallyDown
        addSubview(imageView)
        setSymbol("play.fill")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func setSymbol(_ name: String) {
        guard name != currentSymbol || imageView.image == nil else { return }
        currentSymbol = name
        imageView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(Self.symbolConfig)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        let size: CGFloat = 16
        // Optical centering: the play triangle's visual mass sits to its left, so nudge it 1pt right.
        let nudge: CGFloat = currentSymbol == "pause.fill" ? 0 : 1
        imageView.frame = NSRect(x: (bounds.width - size) / 2 + nudge, y: (bounds.height - size) / 2, width: size, height: size)
    }

    override func mouseDown(with event: NSEvent) {
        sendAction(action, to: target)
    }
}
