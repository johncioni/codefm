import AppKit

// MARK: - Volume row -----------------------------------------------------------

final class GlassVolumeRow: NSView {
    private let speakerIcon = NSImageView()
    let slider = NSSlider()
    private let percentLabel = NSTextField(labelWithString: "0%")
    private var currentSpeakerName: String?
    private static let speakerConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)

    var onVolumeChanged: ((Float) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        excludeFromAccessibility()
        speakerIcon.excludeFromAccessibility()
        percentLabel.excludeFromAccessibility()
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.5).cgColor

        speakerIcon.contentTintColor = Palette.mutedGrey
        speakerIcon.imageScaling = .scaleProportionallyDown
        addSubview(speakerIcon)

        slider.cell = LiquidGlassSliderCell()
        slider.accessibleControl.setAccessibilityLabel("Volume")
        slider.minValue = 0
        slider.maxValue = 1
        slider.floatValue = 1
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderChanged)
        addSubview(slider)

        percentLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        percentLabel.textColor = Palette.mutedGrey
        percentLabel.alignment = .right
        addSubview(percentLabel)

        updateSpeakerIcon()
        updatePercentLabel()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let padX: CGFloat = 12
        let iconSize: CGFloat = 14
        speakerIcon.frame = NSRect(x: padX, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)

        let labelW: CGFloat = 36
        percentLabel.frame = NSRect(x: bounds.width - padX - labelW, y: (bounds.height - 14) / 2, width: labelW, height: 14)

        let sliderX = speakerIcon.frame.maxX + 10
        let sliderW = percentLabel.frame.minX - 8 - sliderX
        slider.frame = NSRect(x: sliderX, y: (bounds.height - 18) / 2, width: sliderW, height: 18)
    }

    func setValue(_ value: Float) {
        slider.floatValue = value
        updatePercentLabel()
        updateSpeakerIcon()
    }

    func changeValue(to value: Double) {
        slider.doubleValue = min(1, max(0, value))
        sliderChanged()
    }

    @objc private func sliderChanged() {
        updatePercentLabel()
        updateSpeakerIcon()
        onVolumeChanged?(slider.floatValue)
    }

    private func updatePercentLabel() {
        let pct = Int((slider.floatValue * 100).rounded())
        percentLabel.stringValue = "\(pct)%"
        slider.accessibleControl.setAccessibilityValueDescription(percentLabel.stringValue)
    }

    private func updateSpeakerIcon() {
        let vol = slider.floatValue
        let name: String
        if vol == 0 { name = "speaker.slash.fill" }
        else if vol < 0.33 { name = "speaker.wave.1.fill" }
        else if vol < 0.66 { name = "speaker.wave.2.fill" }
        else { name = "speaker.wave.3.fill" }
        guard name != currentSpeakerName else { return }
        currentSpeakerName = name
        speakerIcon.image = NSImage(systemSymbolName: name, accessibilityDescription: "Volume")?
            .withSymbolConfiguration(Self.speakerConfig)
    }
}
