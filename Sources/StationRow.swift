import AppKit

final class StationRow: NSView {
    let chooser = NSPopUpButton(frame: .zero, pullsDown: true)
    private let icon = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        excludeFromAccessibility()
        chooser.isBordered = false
        chooser.font = .systemFont(ofSize: 13)
        chooser.lineBreakMode = .byTruncatingTail
        chooser.accessibleControl.setAccessibilityLabel("Station")
        chooser.addItem(withTitle: "—")
        chooser.imagePosition = .imageLeading
        chooser.image = icon
        chooser.menu?.autoenablesItems = false
        addSubview(chooser)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func setStation(_ name: String, offline: Bool) {
        let value = offline ? "\(name) — Offline" : name
        let previousValue = chooser.accessibleControl.accessibilityValue() as? String
        chooser.title = value
        chooser.image = icon
        if previousValue != value {
            chooser.accessibleControl.setAccessibilityValue(value)
            NSAccessibility.post(element: chooser.accessibleControl, notification: .valueChanged)
        }
        chooser.toolTip = value
    }

    override func layout() {
        super.layout()
        chooser.frame = bounds.insetBy(dx: 8, dy: 3)
    }
}
