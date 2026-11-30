import AppKit

enum MenuPanelPolicy {
    enum EventAction {
        case passThrough
        case dismiss
        case dismissAndConsume
    }

    static func isOffline(_ state: PlayerState) -> Bool {
        state == .offline
    }

    static func action(for type: NSEvent.EventType, keyCode: UInt16 = 0,
                       isPanelWindow: Bool, isStatusItem: Bool) -> EventAction {
        if type == .keyDown && keyCode == 53 && isPanelWindow {
            return .dismissAndConsume
        }
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return isPanelWindow || isStatusItem ? .passThrough : .dismiss
        default:
            return .passThrough
        }
    }
}
