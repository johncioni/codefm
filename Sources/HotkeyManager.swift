import AppKit
import Carbon

final class HotkeyManager {
    static let shared = HotkeyManager()

    private var hotkeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) -> Bool {
        unregister()
        onTrigger = handler

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                manager.onTrigger?()
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
        guard handlerStatus == noErr else {
            onTrigger = nil
            return false
        }

        let hotKeyID = EventHotKeyID(signature: fourCharCode("CDFM"), id: 1)

        let hotkeyStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotkeyRef
        )
        guard hotkeyStatus == noErr else {
            unregister()
            return false
        }

        return true
    }

    func unregister() {
        if let ref = hotkeyRef {
            UnregisterEventHotKey(ref)
            hotkeyRef = nil
        }
        if let ref = handlerRef {
            RemoveEventHandler(ref)
            handlerRef = nil
        }
        onTrigger = nil
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        return carbon
    }

    static func isValidModifiers(_ modifiers: UInt32) -> Bool {
        modifiers & UInt32(cmdKey | controlKey) != 0
    }

    static func modifierFlagsDescription(for carbonMods: UInt32) -> String {
        var parts: [String] = []
        if carbonMods & UInt32(controlKey) != 0 { parts.append("⌃") }
        if carbonMods & UInt32(optionKey) != 0 { parts.append("⌥") }
        if carbonMods & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if carbonMods & UInt32(cmdKey) != 0 { parts.append("⌘") }
        return parts.joined()
    }

    // Non-printing keys have names independent of the active keyboard layout.
    private static let specialKeyNames: [UInt32: String] = [
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        117: "Forward Delete", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        76: "Enter", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    static func keyCodeDescription(
        for keyCode: UInt32,
        source: TISInputSource = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
    ) -> String {
        if let name = specialKeyNames[keyCode] { return name }
        guard let key = UInt16(exactly: keyCode) else { return "Key\(keyCode)" }
        if let name = translatedKey(key, source: source) { return name }
        // Input methods may not expose a Unicode layout; use their underlying
        // ASCII-capable layout, never a hard-coded US alphabet.
        let fallback = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        return translatedKey(key, source: fallback) ?? "Key\(keyCode)"
    }

    private static func translatedKey(_ key: UInt16, source: TISInputSource) -> String? {
        guard let rawData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(rawData).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 255)
        let result = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                                    characters.count, &length, &characters)
        guard result == noErr, length > 0 else { return nil }
        let name = String(utf16CodeUnits: characters, count: length)
        guard !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        let uppercased = name.uppercased()
        return uppercased.count == name.count ? uppercased : name
    }
}

/// Keeps the saved enabled state while Carbon registration is suspended for recording.
final class HotkeyRegistration {
    private let settings: Settings
    private let register: (HotkeyShortcut) -> Bool
    private let unregister: () -> Void
    private var isRecording = false

    init(settings: Settings, register: @escaping (HotkeyShortcut) -> Bool, unregister: @escaping () -> Void) {
        self.settings = settings
        self.register = register
        self.unregister = unregister
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        guard !isRecording else {
            settings.globalHotkeyEnabled = enabled
            return false
        }
        unregister()
        let didRegister = enabled && settings.hotkey.map(register) == true
        settings.globalHotkeyEnabled = didRegister
        return didRegister
    }

    func beginRecording() {
        isRecording = true
        unregister()
    }

    func endRecording(enablingHotkey: Bool) {
        guard isRecording else { return }
        isRecording = false
        setEnabled(enablingHotkey || settings.globalHotkeyEnabled)
    }
}

private func fourCharCode(_ string: String) -> OSType {
    var result: OSType = 0
    for char in string.utf8.prefix(4) {
        result = (result << 8) | OSType(char)
    }
    return result
}
