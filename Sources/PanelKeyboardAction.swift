import AppKit

enum PanelKeyboardAction: Equatable {
    enum Control { case none, button, toggle, chooser, slider }
    case passThrough
    case press
    case openMenu
    case adjustVolume(Double)
    case setVolume(Double)

    static func decide(control: Control, key: UInt16, modifiers: NSEvent.ModifierFlags) -> Self {
        guard modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return .passThrough }
        switch control {
        case .button, .toggle:
            return key == 36 || key == 76 ? .press : .passThrough
        case .chooser:
            return key == 36 || key == 76 || key == 125 ? .openMenu : .passThrough
        case .slider:
            switch key {
            case 123, 125: return .adjustVolume(-0.05)
            case 124, 126: return .adjustVolume(0.05)
            case 115: return .setVolume(0)
            case 119: return .setVolume(1)
            default: return .passThrough
            }
        case .none:
            return .passThrough
        }
    }
}
