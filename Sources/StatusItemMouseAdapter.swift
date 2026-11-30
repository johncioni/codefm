import AppKit

/// Consumes status-button mouse sequences before NSButton can send its secondary
/// action. Keyboard and accessibility actions never pass through this adapter.
final class StatusItemMouseAdapter {
    enum Action { case togglePlayback, togglePanel, ignore }
    enum Button: Equatable {
        case primary, secondary, other(Int)

        init?(event: NSEvent) {
            // Synthesized right/other events can report buttonNumber 0; their type owns the family.
            switch event.type {
            case .leftMouseDown, .leftMouseUp: self = .primary
            case .rightMouseDown, .rightMouseUp: self = .secondary
            case .otherMouseDown, .otherMouseUp: self = .other(event.buttonNumber)
            default: return nil
            }
        }
    }
    private var pressedButton: Button?
    private var pendingAction: Action = .ignore
    private let activate: (Action) -> Void
    var isPressed: Bool { pressedButton != nil }

    init(activate: @escaping (Action) -> Void) {
        self.activate = activate
    }

    static func action(button: Button, modifiers: NSEvent.ModifierFlags) -> Action {
        if modifiers.contains(.control) || button == .secondary { return .togglePanel }
        return button == .primary ? .togglePlayback : .ignore
    }

    /// True means the original event must not reach the native button.
    func handle(_ event: NSEvent, isInside: Bool) -> Bool {
        guard let button = Button(event: event) else { return false }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard isInside else {
                pressedButton = nil
                pendingAction = .ignore
                return false
            }
            pressedButton = button
            pendingAction = Self.action(button: button, modifiers: event.modifierFlags)
            return true
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard pressedButton == button else { return false }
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
