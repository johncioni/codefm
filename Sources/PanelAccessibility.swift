import AppKit
import Carbon

extension NSControl {
    /// Cell-backed AppKit controls expose their cell, while NSSwitch exposes itself.
    var accessibleControl: NSAccessibilityProtocol {
        if let cell { return cell }
        return self
    }
}

extension NSView {
    func excludeFromAccessibility() {
        setAccessibilityElement(false)
        (self as? NSControl)?.cell?.setAccessibilityElement(false)
    }
}

extension PlayerState {
    var panelStatus: String {
        switch self {
        case .playing: return "Playing"
        case .loading: return "Loading"
        case .stopped: return "Stopped"
        case .offline: return "Offline"
        }
    }

    var panelActionLabel: String {
        switch self {
        case .playing: return "Pause"
        case .loading: return "Stop"
        case .stopped: return "Play"
        case .offline: return "Retry playback"
        }
    }
}

extension HotkeyShortcut {
    var spokenName: String {
        var parts: [String] = []
        for (mask, name) in [(controlKey, "Control"), (optionKey, "Option"),
                             (shiftKey, "Shift"), (cmdKey, "Command")] where modifiers & UInt32(mask) != 0 {
            parts.append(name)
        }
        parts.append(HotkeyManager.keyCodeDescription(for: keyCode))
        return parts.joined(separator: " ")
    }
}
