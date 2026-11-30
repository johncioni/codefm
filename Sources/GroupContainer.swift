import AppKit

// MARK: - Group container ------------------------------------------------------

final class GroupContainer: NSView {
    private var rows: [NSView] = []
    private let rowHeight: CGFloat = 34

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        excludeFromAccessibility()
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.5).cgColor
        layer?.masksToBounds = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func set(rows: [NSView]) {
        self.rows.forEach { $0.removeFromSuperview() }
        self.rows = rows
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight)
            row.autoresizingMask = [.width]
            addSubview(row)

            if index > 0 {
                let divider = NSView(frame: NSRect(x: 12, y: CGFloat(index) * rowHeight, width: bounds.width - 24, height: 0.5))
                divider.excludeFromAccessibility()
                divider.wantsLayer = true
                divider.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.06).cgColor
                divider.autoresizingMask = [.width]
                addSubview(divider)
            }
        }
    }

    var fittingHeight: CGFloat { CGFloat(rows.count) * rowHeight }

    override func layout() {
        super.layout()
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight)
        }
    }
}
