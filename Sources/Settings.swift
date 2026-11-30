import Foundation
import Carbon

final class Settings {
    static let shared = Settings()
    private static let defaultVolume: Float = 1.0
    private static let allowedHotkeyModifiers = UInt32(cmdKey | optionKey | controlKey | shiftKey)

    // Distinct from the app's bundle id (com.johncioni.codefm). macOS rejects a
    // suite whose name equals the bundle id ("does not make sense and will not
    // work"), causing UserDefaults(suiteName:) to return nil and silently fall
    // back to .standard.
    static let suiteName = "com.johncioni.codefm.preferences"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = UserDefaults(suiteName: Settings.suiteName) ?? .standard) {
        self.defaults = defaults
    }

    private enum Keys {
        static let volume = "volume"
        static let playAtStart = "playAtStart"
        static let globalHotkeyEnabled = "globalHotkeyEnabled"
        static let hotkeyKeyCode = "hotkeyKeyCode"
        static let hotkeyModifiers = "hotkeyModifiers"
        static let defaultStreamId = "defaultStreamId"      // nil = use catalog default; "random" = random
        static let lastNonRandomStreamId = "lastNonRandomStreamId"
    }

    func registerDefaults() {
        // Older versions registered (but did not persist) ⇧⌘P. Keep it only
        // for people who had enabled it; an unused default becomes no shortcut.
        if globalHotkeyEnabled,
           defaults.object(forKey: Keys.hotkeyKeyCode) == nil,
           defaults.object(forKey: Keys.hotkeyModifiers) == nil {
            hotkey = HotkeyShortcut(keyCode: 35, modifiers: UInt32(cmdKey | shiftKey))
        }
        defaults.register(defaults: [
            Keys.volume: Self.defaultVolume,
            Keys.playAtStart: false,
            Keys.globalHotkeyEnabled: false,
            // defaultStreamId intentionally absent; missing = "use catalog's defaultStreamId"
        ])
    }

    var defaultStreamId: String? {
        get { defaults.string(forKey: Keys.defaultStreamId) }
        set {
            if let newValue { defaults.set(newValue, forKey: Keys.defaultStreamId) }
            else { defaults.removeObject(forKey: Keys.defaultStreamId) }
            notifyControlsChanged()
        }
    }

    /// Remembers the user's last specific (non-random) default so toggling
    /// "Play a random stream on launch" off can restore it. Spec §8.2.
    var lastNonRandomStreamId: String? {
        get { defaults.string(forKey: Keys.lastNonRandomStreamId) }
        set {
            if let newValue { defaults.set(newValue, forKey: Keys.lastNonRandomStreamId) }
            else { defaults.removeObject(forKey: Keys.lastNonRandomStreamId) }
        }
    }

    var volume: Float {
        get { Self.clampedVolume(defaults.float(forKey: Keys.volume)) }
        set { defaults.set(Self.clampedVolume(newValue), forKey: Keys.volume) }
    }

    var playAtStart: Bool {
        get { defaults.bool(forKey: Keys.playAtStart) }
        set {
            defaults.set(newValue, forKey: Keys.playAtStart)
            notifyControlsChanged()
        }
    }

    var globalHotkeyEnabled: Bool {
        get { defaults.bool(forKey: Keys.globalHotkeyEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.globalHotkeyEnabled)
            notifyControlsChanged()
        }
    }

    var hotkey: HotkeyShortcut? {
        get {
            guard let keyCode = uint32Value(forKey: Keys.hotkeyKeyCode),
                  let rawModifiers = uint32Value(forKey: Keys.hotkeyModifiers) else { return nil }
            let modifiers = rawModifiers & Self.allowedHotkeyModifiers
            guard HotkeyManager.isValidModifiers(modifiers) else { return nil }
            return HotkeyShortcut(keyCode: keyCode, modifiers: modifiers)
        }
        set {
            if let newValue {
                defaults.set(Int(newValue.keyCode), forKey: Keys.hotkeyKeyCode)
                defaults.set(Int(newValue.modifiers & Self.allowedHotkeyModifiers), forKey: Keys.hotkeyModifiers)
            } else {
                defaults.removeObject(forKey: Keys.hotkeyKeyCode)
                defaults.removeObject(forKey: Keys.hotkeyModifiers)
            }
            notifyControlsChanged()
        }
    }

    static func clampedVolume(_ value: Float) -> Float {
        guard value.isFinite else { return defaultVolume }
        return min(max(value, 0.0), 1.0)
    }

    private func uint32Value(forKey key: String) -> UInt32? {
        guard defaults.object(forKey: key) != nil else { return nil }
        let value = defaults.integer(forKey: key)
        guard value >= 0, value <= Int(UInt16.max) else { return nil }
        return UInt32(value)
    }

    private func notifyControlsChanged() {
        // Separate from the registration request: a failed registration writes
        // globalHotkeyEnabled back to false and must only refresh the controls.
        NotificationCenter.default.post(name: .codeFMSettingsChanged, object: self)
    }
}

struct HotkeyShortcut: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32

    var displayName: String {
        HotkeyManager.modifierFlagsDescription(for: modifiers) + HotkeyManager.keyCodeDescription(for: keyCode)
    }
}

extension Notification.Name {
    static let codeFMSettingsChanged = Notification.Name("CodeFMSettingsChanged")
}
