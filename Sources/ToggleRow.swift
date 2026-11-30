import AppKit

// MARK: - Toggle row -----------------------------------------------------------

final class ToggleRow: GlassRow {
    private let pill = TogglePill()
    var onToggle: ((Bool) -> Void)?

    var isOn: Bool {
        get { pill.isOn }
        set {
            pill.isOn = newValue
            needsLayout = true
        }
    }

    override init(icon: String, label: String) {
        super.init(icon: icon, label: label)
        addSubview(pill)
    }

    override func mouseUp(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard bounds.contains(location) else { return }
        pill.isOn.toggle()
        needsLayout = true
        onToggle?(pill.isOn)
    }

    override var trailMinX: CGFloat { pill.frame.minX }

    override func layoutTrail() {
        let pillSize = NSSize(width: 30, height: 18)
        pill.frame = NSRect(x: bounds.width - 12 - pillSize.width, y: (bounds.height - pillSize.height) / 2, width: pillSize.width, height: pillSize.height)
    }
}
