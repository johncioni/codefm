import AppKit

final class ToggleRow: GlassRow {
    let toggle = NSSwitch()
    var onToggle: ((Bool) -> Void)?

    var isOn: Bool {
        get { toggle.state == .on }
        set {
            let state: NSControl.StateValue = newValue ? .on : .off
            guard toggle.state != state else { return }
            toggle.state = state
            NSAccessibility.post(element: toggle, notification: .valueChanged)
        }
    }

    override init(icon: String, label: String) {
        super.init(icon: icon, label: label)
        toggle.setAccessibilityLabel(label)
        toggle.target = self
        toggle.action = #selector(toggled)
        addSubview(toggle)
    }

    @objc private func toggled() {
        onToggle?(isOn)
    }

    override var trailMinX: CGFloat { toggle.frame.minX }

    override func layoutTrail() {
        toggle.sizeToFit()
        toggle.setFrameOrigin(NSPoint(x: bounds.width - 12 - toggle.frame.width,
                                      y: (bounds.height - toggle.frame.height) / 2))
    }
}
