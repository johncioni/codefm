import AppKit

/// The application/clock boundary for activation and returning focus after dismissal.
struct PanelApplication {
    var isActive: () -> Bool = { NSApp.isActive }
    var activate: () -> Void = { NSApp.activate(ignoringOtherApps: true) }
    var hide: () -> Void = { NSApp.hide(nil) }
    var schedule: (TimeInterval, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }
}

enum PanelDismissalPolicy {
    static func shouldHideApplication(activatedForPanel: Bool, hasVisibleWindows: Bool,
                                      openingAnotherWindow: Bool) -> Bool {
        activatedForPanel && !hasVisibleWindows && !openingAnotherWindow
    }
}
