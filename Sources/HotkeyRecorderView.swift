import AppKit
import Carbon

/// Compact key-capture widget for the Settings window's General section.
/// Click the button → it becomes first responder; the next modified key combo is
/// written to `Settings.hotkey`. The owning window suspends registration for
/// the recording session and restores it when recording ends.
final class HotkeyRecorderView: NSView {
    private let label = NSTextField(labelWithString: "Global Hotkey:")
    private let shortcutButton = NSButton()
    private(set) var isRecording = false
    private var enableAfterRecording = false
    private var capturedKeyCode: UInt16?
    private let settings: Settings
    var onRecordingBegan: (() -> Void)?
    var onRecordingEnded: ((Bool) -> Void)?

    init(settings: Settings) {
        self.settings = settings
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 30))

        label.font = .systemFont(ofSize: 13)
        addSubview(label)

        shortcutButton.bezelStyle = .roundRect
        shortcutButton.font = .systemFont(ofSize: 13)
        shortcutButton.target = self
        shortcutButton.action = #selector(shortcutButtonClicked)
        addSubview(shortcutButton)

        refreshTitle()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: 360, height: 30) }

    override func layout() {
        super.layout()
        let labelWidth: CGFloat = 110
        label.frame = NSRect(x: 0, y: (bounds.height - 20) / 2, width: labelWidth, height: 20)
        let buttonX = labelWidth + 8
        shortcutButton.frame = NSRect(
            x: buttonX, y: (bounds.height - 26) / 2,
            width: max(0, bounds.width - buttonX), height: 26
        )
    }

    func refreshTitle() {
        if isRecording {
            shortcutButton.title = "Type shortcut..."
        } else {
            shortcutButton.title = settings.hotkey?.displayName ?? "Record shortcut..."
        }
    }

    @objc private func shortcutButtonClicked() {
        beginRecording()
    }

    func beginRecording(enablingHotkey: Bool = false) {
        guard !isRecording else { return }
        enableAfterRecording = enablingHotkey
        isRecording = true
        onRecordingBegan?()
        refreshTitle()
        if let window, !window.makeFirstResponder(self) { cancelRecording() }
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        enableAfterRecording = false
        refreshTitle()
        onRecordingEnded?(false)
    }

    override var acceptsFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        cancelRecording()
        return super.resignFirstResponder()
    }

    override func cancelOperation(_ sender: Any?) {
        cancelRecording()
    }

    override func keyDown(with event: NSEvent) {
        if consumesCapturedRepeat(event) { return }
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        capture(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown && consumesCapturedRepeat(event) { return true }
        guard isRecording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        capture(event)
        return true
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == capturedKeyCode { capturedKeyCode = nil }
        super.keyUp(with: event)
    }

    private func consumesCapturedRepeat(_ event: NSEvent) -> Bool {
        guard event.keyCode == capturedKeyCode else { return false }
        if event.isARepeat { return true }
        // A genuine second press must keep its ordinary menu/hotkey behavior,
        // even if focus changed before the first press's key-up reached us.
        capturedKeyCode = nil
        return false
    }

    private func capture(_ event: NSEvent) {
        if event.keyCode == 53 {
            cancelRecording()
            return
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let carbonMods = HotkeyManager.carbonModifiers(from: modifiers)
        guard HotkeyManager.isValidModifiers(carbonMods) else {
            NSSound.beep()
            return
        }

        let keyCode = UInt32(event.keyCode)
        capturedKeyCode = event.keyCode
        let enable = enableAfterRecording
        isRecording = false
        enableAfterRecording = false
        settings.hotkey = HotkeyShortcut(keyCode: keyCode, modifiers: carbonMods)
        refreshTitle()
        onRecordingEnded?(enable)
    }
}
