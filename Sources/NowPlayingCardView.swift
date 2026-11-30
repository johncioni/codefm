import AppKit
import QuartzCore

// MARK: - Now Playing card -----------------------------------------------------

final class NowPlayingCardView: NSView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Code FM")
    private let stateDot = NSView()
    private let stateLabel = NSTextField(labelWithString: "Now Playing")
    private let stateCell = PlaybackStatusCell(textCell: "Now Playing")
    let playButton = CircularPlayButton()
    private let gradientLayer = CAGradientLayer()

    var onTogglePlayPause: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        excludeFromAccessibility()
        iconView.excludeFromAccessibility()
        titleLabel.excludeFromAccessibility()
        stateDot.excludeFromAccessibility()
        stateCell.isEditable = false
        stateCell.isSelectable = false
        stateCell.isBordered = false
        stateCell.drawsBackground = false
        stateLabel.cell = stateCell
        stateLabel.accessibleControl.setAccessibilityLabel("Playback status")

        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        gradientLayer.colors = [
            Palette.rust.withAlphaComponent(0.97).cgColor,
            Palette.rustDark.withAlphaComponent(0.97).cgColor
        ]
        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
        gradientLayer.endPoint = CGPoint(x: 1, y: 1)
        gradientLayer.cornerRadius = 10
        gradientLayer.cornerCurve = .continuous
        layer?.addSublayer(gradientLayer)

        // Inset top highlight
        let highlight = CALayer()
        highlight.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        layer?.addSublayer(highlight)
        self.highlightLayer = highlight

        // Icon (app icon)
        if let icon = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage {
            iconView.image = icon
        }
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 6
        iconView.layer?.cornerCurve = .continuous
        iconView.layer?.masksToBounds = true
        addSubview(iconView)

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.maximumNumberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        stateDot.wantsLayer = true
        stateDot.layer?.cornerRadius = 3
        stateDot.layer?.backgroundColor = Palette.dotPlaying.cgColor
        stateDot.layer?.shadowColor = Palette.dotPlaying.cgColor
        stateDot.layer?.shadowOpacity = 0.9
        stateDot.layer?.shadowRadius = 3
        stateDot.layer?.shadowOffset = .zero
        addSubview(stateDot)

        stateLabel.font = .systemFont(ofSize: 11, weight: .regular)
        stateLabel.textColor = NSColor.white.withAlphaComponent(0.78)
        addSubview(stateLabel)

        playButton.target = self
        playButton.action = #selector(playPauseTapped)
        addSubview(playButton)
    }

    private var highlightLayer: CALayer?

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        gradientLayer.frame = bounds
        highlightLayer?.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)

        let padX: CGFloat = 10
        let iconSize: CGFloat = 40
        iconView.frame = NSRect(x: padX, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)

        let buttonSize: CGFloat = 36
        playButton.frame = NSRect(x: bounds.width - padX - buttonSize, y: (bounds.height - buttonSize) / 2, width: buttonSize, height: buttonSize)

        let textX = iconView.frame.maxX + 10
        let textW = playButton.frame.minX - 8 - textX
        titleLabel.frame = NSRect(x: textX, y: bounds.height / 2 + 1, width: textW, height: 16)

        let dotSize: CGFloat = 6
        stateDot.frame = NSRect(x: textX, y: bounds.height / 2 - 13, width: dotSize, height: dotSize)
        stateLabel.frame = NSRect(x: textX + dotSize + 6, y: bounds.height / 2 - 17, width: textW - dotSize - 6, height: 14)
    }

    func apply(state: PlayerState) {
        if playButton.accessibleControl.accessibilityLabel() != state.panelActionLabel {
            playButton.accessibleControl.setAccessibilityLabel(state.panelActionLabel)
        }
        let visibleStatus = state == .playing ? "Now Playing" : (state == .loading ? "Loading…" : state.panelStatus)
        stateCell.spokenStatus = state.panelStatus
        if stateLabel.stringValue != visibleStatus { stateLabel.stringValue = visibleStatus }
        switch state {
        case .playing:
            playButton.setSymbol("pause.fill")
            setStateDotColor(Palette.dotPlaying)
        case .loading:
            playButton.setSymbol("stop.fill")
            setStateDotColor(Palette.dotLoading)
        case .stopped:
            playButton.setSymbol("play.fill")
            setStateDotColor(Palette.dotStopped)
        case .offline:
            playButton.setSymbol("play.fill")
            setStateDotColor(Palette.dotOffline)
        }
    }

    private func setStateDotColor(_ color: NSColor) {
        stateDot.layer?.backgroundColor = color.cgColor
        stateDot.layer?.shadowColor = color.cgColor
    }

    @objc private func playPauseTapped() {
        onTogglePlayPause?()
    }
}

private final class PlaybackStatusCell: NSTextFieldCell {
    var spokenStatus = "Playing"
    override func accessibilityValue() -> Any? { spokenStatus }
}
