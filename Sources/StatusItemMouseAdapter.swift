import AppKit

/// Consumes status-button mouse sequences before NSButton can send its secondary
/// action. Keyboard and accessibility actions never pass through this adapter.
final class StatusItemMouseAdapter {
    enum Action { case togglePlayback, togglePanel, ignore }
    private var pressedButton: Int?
    private var pendingAction: Action = .ignore
    private let activate: (Action) -> Void
    var isPressed: Bool { pressedButton != nil }

    init(activate: @escaping (Action) -> Void) {
        self.activate = activate
    }

    static func action(buttonNumber: Int, modifiers: NSEvent.ModifierFlags) -> Action {
        if modifiers.contains(.control) || buttonNumber == 1 { return .togglePanel }
        return buttonNumber == 0 ? .togglePlayback : .ignore
    }

    /// True means the original event must not reach the native button.
    func handle(_ event: NSEvent, isInside: Bool) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard isInside else { return false }
            pressedButton = event.buttonNumber
            pendingAction = Self.action(buttonNumber: event.buttonNumber, modifiers: event.modifierFlags)
            return true
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard pressedButton == event.buttonNumber else { return false }
            let action = pendingAction
            pressedButton = nil
            pendingAction = .ignore
            if isInside && action != .ignore { activate(action) }
            return true
        default:
            return false
        }
    }
}
