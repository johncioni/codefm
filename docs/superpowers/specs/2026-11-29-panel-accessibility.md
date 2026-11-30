# Operate the Code FM panel with VoiceOver and a keyboard

FM-54 design proposal for the implementer and reviewer, dated 2026-11-29. Make every existing panel action reachable without a pointer on macOS 13 and later. Keep the menubar app, existing playback rules, glass appearance, and dependency-free AppKit implementation. This document authorizes no FM-54 implementation; FM-57 remains a separate fix.

## Choose native controls inside the existing layout

Use `NSButton` for action rows and playback, `NSSwitch` for preferences, and retain the existing `NSSlider` for volume. Keep the decorative glass containers. Native controls supply press actions, enabled state, keyboard behavior, and accessibility semantics; the implementation still supplies labels, focus order, and visible focus rings.

The alternative is to keep `GlassRow`, `TogglePill`, and `CircularPlayButton` as custom interactive views and implement roles, values, press actions, keyboard activation, and focus rendering on each. That preserves their drawing but duplicates AppKit behavior. Prefer native controls; accept native switch appearance over a custom pill. Do not preserve `GlassRow.hitTest` interception around native child controls.

## Move files before changing behavior

Make the first implementation commit a pure move, preserving layout, actions, access semantics, and FM-57 behavior. Move these types into matching files under `Sources/`:

- `NowPlayingCardView.swift` and `CircularPlayButton.swift`
- `GlassVolumeRow.swift` and `LiquidGlassSliderCell.swift`
- `GroupContainer.swift` and `GlassRow.swift`
- `ToggleRow.swift` and `TogglePill.swift`
- `MenuRow.swift`, keeping its `MenuRowTrail` enum alongside it
- `Palette.swift`

Leave panel assembly, state synchronization, station menu construction, and dismissal in `LiquidGlassMenuPanel.swift`; keep FM-57 policy helpers separate. Widen file-private declarations only where cross-file use requires it. Retain the existing shared `FlippedView`. Build, test, lint, and compare the displayed panel before the next commit. Replace interactive implementations only in later commits, deleting obsolete drawing types then.

## Define the focus loop and keys

On open, focus the play/pause button. Set an explicit cyclic key-view loop in visual order: playback, station chooser, volume, Play at Start, Start at Login, Enable Global Hotkey, Configure Hotkey, About, What’s New, Quit. Skip disabled controls. Show a focus ring that remains visible against the glass and is not clipped by group containers.

- Tab advances; Shift-Tab reverses, including wraparound. Support the complete loop with macOS Keyboard Navigation both enabled and disabled, without changing the system setting.
- Space activates the focused button or switch. Return activates the focused action button or switch, never a different default button. Route through the control’s action once.
- The volume slider owns arrow keys, with one-percentage-point steps and clamping at 0–100%; Home and End select the endpoints. It exposes accessibility increment/decrement actions. Space and Return do not toggle playback from the slider.
- Space, Return, or Down Arrow on the station chooser opens the existing native `NSMenu`. Let that menu handle arrows, type selection, Return, and Escape. Restore chooser focus after menu cancellation or selection if the panel remains visible.
- Escape dismisses the panel only when the panel owns the event. A station menu gets its own first Escape; other windows keep their Escape behavior.
- Command-Q quits through the main menu. Command-W closes the key Code FM window; when the panel is key, it dismisses the panel.

Do not capture unmodified arrow keys globally. VoiceOver navigation remains owned by VoiceOver. Dismissal must preserve FM-57’s other-window click, resign-key, and app-deactivation behavior.

## Expose each row once to VoiceOver

Use the native panel/window role with the title “Code FM controls”. Decorative icons, dots, duplicate text, background views, and shortcut pills are not separate accessibility elements. Static status text is readable but outside the keyboard loop. Preserve complete station names in accessibility labels even when visual text truncates.

| Row or element | Role and label | Value and action |
| --- | --- | --- |
| Now Playing status | Static text, “Playback status” | Playing, Loading, Stopped, or Offline; no action |
| Playback button | Button, “Pause” while playing/loading; “Play” while stopped; “Retry playback” while offline | No value; press invokes existing toggle callback |
| Station chooser | Pop-up button, “Station” | Current station name, with “Offline” when applicable; press/show-menu opens station menu |
| Station menu entries | Native menu items with full station names | Current station checked; press selects; genre headings disabled |
| Random / Open Stream Library | Native menu items, “Random station” / “Open Stream Library…” | No value; select random station / open Settings at Library |
| Volume | Slider, “Volume” | Numeric 0–1 with a percent value description; set/increment/decrement uses existing persistence callback |
| Play at Start | Native switch, “Play at Start” | Off/on from settings; press toggles |
| Start at Login | Native switch, “Start at Login” | Off/on from actual `SMAppService` status; press invokes existing registration and resync |
| Enable Global Hotkey | Native switch, “Enable Global Hotkey” | Off/on after registration succeeds or rolls back; press invokes existing callback |
| Configure Hotkey | Button, “Configure Hotkey” | No value; current shortcut in help text, with modifier names spoken; opens General Settings |
| About | Button, “About Code FM” | No value; opens About |
| What’s New | Button, “What’s New” | No value; version in help text; opens What’s New |
| Quit | Button, “Quit Code FM” | No value; press quits; Command-Q is a real menu shortcut |

Keep switch values authoritative after denied login registration or failed hotkey registration. Send accessibility value-change notifications for state changes without repeatedly announcing unchanged state. Native switch roles may appear as checkbox roles on some macOS versions; verify their toggle action and on/off value rather than forcing a spoken role.

## Open from the status button without a pointer

In `StatusBarController.swift`, classify right mouse-up and Control-left mouse-up as secondary clicks. Both toggle the panel; plain left mouse-up keeps toggling playback. Extract and test that classification, including other modifiers combined with Control. Accessibility invocation must not depend on `NSApp.currentEvent`.

Expose a labeled status accessibility element, “Code FM”, with playback state as its value, a primary press action for playback, and the standard show-menu action to open and focus the panel. Show-menu is idempotent when already open. Apple defines [show-menu as the menu-opening action](https://developer.apple.com/documentation/appkit/nsaccessibility-swift.struct/action/showmenu).

AppKit owns the `NSStatusBarButton` instance. Use a dedicated accessibility adapter element with press/show-menu callbacks, attached as its accessible child; suppress the duplicate parent element. Keep native mouse target/action handling on the button. Do not use runtime class replacement or swizzling. Verify that the adapter is discoverable in the extras menu bar on macOS 13 before committing to this approach; if AppKit suppresses it, review a custom child control with the same actions before proceeding.

Keyboard entry uses the system status-menu focus command (Control-F8, or Fn-Control-F8 depending on keyboard settings), arrow navigation to Code FM, then Down Arrow to show the panel. Handle that key only on the focused status control. VoiceOver uses the status element’s show-menu action. Verify both paths from another foreground app, including focus transfer into this nonactivating panel.

## Install the application menu at startup

In `Sources/main.swift`, after creating `NSApplication` and setting its activation policy, install `app.mainMenu` before `app.run()`. Add an application submenu with “Quit Code FM”, key equivalent `q`, Command modifier, targeting `NSApplication.terminate(_:)`. Add a Window submenu with “Close Window”, key equivalent `w`, Command modifier, and a nil target for responder-chain `performClose(_:)` routing.

Give the borderless panel a `performClose(_:)` path to its existing dismissal method. Keep Settings, About, and What’s New on their standard window close path. Validate Close Window only when a closable Code FM window is key. Do not add a Dock icon, a new global shortcut, or app activation merely to install the menu. Verify command routing from the nonactivating panel while another app is frontmost.

## Verify the built application

Run the repository’s four required gates after the pure move and after behavior changes. Unit tests assert exact click classifications, focus-order decisions, state-to-label/value mappings, and action routing; they do not stand in for accessibility inspection.

The coordinator reads the built app’s accessibility tree and records roles, labels, values, enabled states, and supported actions for every table row. Exercise those actions through the tree, including all switches, volume endpoints, station choice, and status show-menu. Confirm one element per action and no decorative duplicates. Check denied login registration and failed hotkey registration leave truthful values.

Manually traverse forward and backward with Keyboard Navigation off and on; confirm visible focus, Return/Space, slider keys, and submenu cancellation. Test VoiceOver speech and focus as well as the tree. Test right-click, Control-click, plain click, repeated show-menu, Offline on first open, clicks in another Code FM window, Command-Tab, and Escape in both panel and Settings. Verify Command-Q and Command-W in the panel and all three auxiliary windows. Run on macOS 13 and a current macOS release; record any unavailable coverage.

## Risks and review boundaries

Nonactivating panels can own keys while another app remains active; status focus and menu shortcuts need runtime proof. Native menu tracking may interact with resign-key dismissal, so station-menu cancellation and selection are release blockers if broken. The status accessibility adapter is the highest-risk integration and needs an early built-app check. Native controls can change spacing and focus-ring clipping; compare screenshots with long station names and increased contrast. The pure move may expose Swift access-control dependencies, so keep it separate for review. `StatusBarController.swift` must be coordinated with its owner before FM-54 implementation starts.
