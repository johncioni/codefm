import AppKit

// MARK: - Menu row -------------------------------------------------------------

enum MenuRowTrail {
    case none
    case keyHint(String)
    case pill(String)
}

final class MenuRow: GlassRow {
    let button = PanelActionButton()
    private var trail: MenuRowTrail = .none
    private let trailLabel = NSTextField(labelWithString: "")
    private let pillLabel = NSTextField(labelWithString: "")
    private let pillView = NSView()
    var onClick: (() -> Void)?

    init(icon: String, label: String, trail: MenuRowTrail = .none) {
        super.init(icon: icon, label: label)
        self.trail = trail

        // Native macOS menus use the system font at menu-item size with a muted color for shortcuts.
        trailLabel.font = .systemFont(ofSize: 13, weight: .regular)
        trailLabel.textColor = Palette.secondaryText
        trailLabel.alignment = .right
        addSubview(trailLabel)

        pillView.wantsLayer = true
        pillView.layer?.cornerRadius = 8
        pillView.layer?.backgroundColor = Palette.rust.withAlphaComponent(0.15).cgColor
        addSubview(pillView)

        pillLabel.font = .monospacedSystemFont(ofSize: 9, weight: .semibold)
        pillLabel.textColor = Palette.rust
        pillLabel.alignment = .center
        pillView.addSubview(pillLabel)

        setTrail(trail)
        trailLabel.excludeFromAccessibility()
        pillLabel.excludeFromAccessibility()
        pillView.excludeFromAccessibility()
        button.accessibleControl.setAccessibilityLabel(label)
        button.target = self
        button.action = #selector(activate)
        addSubview(button)
    }

    func setTrail(_ trail: MenuRowTrail) {
        self.trail = trail
        switch trail {
        case .none:
            trailLabel.isHidden = true
            pillView.isHidden = true
        case .keyHint(let text):
            trailLabel.stringValue = text
            trailLabel.isHidden = text.isEmpty
            pillView.isHidden = true
        case .pill(let text):
            pillLabel.stringValue = text
            pillView.isHidden = text.isEmpty
            trailLabel.isHidden = true
        }
        needsLayout = true
    }

    override var trailMinX: CGFloat {
        switch trail {
        case .none: return bounds.width - 12
        case .keyHint: return trailLabel.frame.minX
        case .pill: return pillView.frame.minX
        }
    }

    override func layoutTrail() {
        let padX: CGFloat = 12
        switch trail {
        case .none:
            break
        case .keyHint(let text):
            let size = (text as NSString).size(withAttributes: [.font: trailLabel.font as Any])
            let w = ceil(size.width) + 4
            let h: CGFloat = 16
            trailLabel.frame = NSRect(x: bounds.width - padX - w, y: (bounds.height - h) / 2, width: w, height: h)
        case .pill(let text):
            let size = (text as NSString).size(withAttributes: [.font: pillLabel.font as Any])
            let w = ceil(size.width) + 12
            let h: CGFloat = 16
            pillView.frame = NSRect(x: bounds.width - padX - w, y: (bounds.height - h) / 2, width: w, height: h)
            pillView.layer?.cornerRadius = h / 2
            pillLabel.frame = pillView.bounds
        }
    }

    override func layout() {
        super.layout()
        button.frame = bounds
    }

    @objc private func activate() {
        onClick?()
    }
}
