import AppKit

final class LiquidGlassSliderCell: NSSliderCell {
    private static let knobSize: CGFloat = 14
    private static let trackHeight: CGFloat = 4

    private func progressFraction() -> CGFloat {
        let range = Float(maxValue - minValue)
        guard range > 0 else { return 0 }
        return CGFloat((floatValue - Float(minValue)) / range)
    }

    override func drawBar(inside aRect: NSRect, flipped: Bool) {
        // Anchor the track to the slider's own bounds so it lines up with the
        // knob's vertical centerline; inset by half the knob's width on each
        // side so the track endpoints meet the knob's center at 0% / 100%.
        guard let bounds = controlView?.bounds else { return }
        let knobHalf = Self.knobSize / 2
        let track = NSRect(
            x: knobHalf,
            y: bounds.midY - Self.trackHeight / 2,
            width: max(0, bounds.width - Self.knobSize),
            height: Self.trackHeight
        )
        let trackPath = NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2)
        NSColor.black.withAlphaComponent(0.12).setFill()
        trackPath.fill()

        let fraction = progressFraction()
        if fraction > 0 {
            let progressRect = NSRect(
                x: track.minX,
                y: track.minY,
                width: track.width * fraction,
                height: track.height
            )
            let path = NSBezierPath(roundedRect: progressRect, xRadius: 2, yRadius: 2)
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let gradient = NSGradient(colors: [Palette.rust, Palette.rustLight])
            gradient?.draw(in: progressRect, angle: 0)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    override func drawKnob(_ knobRect: NSRect) {
        let path = NSBezierPath(ovalIn: knobRect)

        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 3
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.white.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.withAlphaComponent(0.1).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    override func knobRect(flipped: Bool) -> NSRect {
        // Position the knob so its left edge is at 0 at 0% and its right edge
        // is at bounds.width at 100% — the knob travels the full width.
        guard let bounds = controlView?.bounds else {
            return super.knobRect(flipped: flipped)
        }
        let travel = max(0, bounds.width - Self.knobSize)
        let x = progressFraction() * travel
        let y = bounds.midY - Self.knobSize / 2
        return NSRect(x: x, y: y, width: Self.knobSize, height: Self.knobSize)
    }

    override func drawTickMarks() {}
}
