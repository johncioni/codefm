import AppKit
import QuartzCore

final class TogglePill: NSView {
    private let knob = NSView()
    var isOn: Bool = false {
        didSet {
            guard oldValue != isOn else { return }
            applyState(animated: true)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        knob.wantsLayer = true
        knob.layer?.cornerRadius = 8
        knob.layer?.backgroundColor = NSColor.white.cgColor
        knob.layer?.shadowColor = NSColor.black.cgColor
        knob.layer?.shadowOpacity = 0.25
        knob.layer?.shadowOffset = NSSize(width: 0, height: -1)
        knob.layer?.shadowRadius = 2
        addSubview(knob)
        applyState(animated: false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    private func applyState(animated: Bool) {
        let bg = isOn ? Palette.systemGreen.cgColor : NSColor.black.withAlphaComponent(0.18).cgColor
        let knobX: CGFloat = isOn ? 13 : 1
        let knobRect = NSRect(x: knobX, y: 1, width: 16, height: 16)
        if animated {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.15)
            layer?.backgroundColor = bg
            knob.frame = knobRect
            CATransaction.commit()
        } else {
            layer?.backgroundColor = bg
            knob.frame = knobRect
        }
    }
}
